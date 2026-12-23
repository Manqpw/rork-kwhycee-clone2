import Foundation
import Network
import Observation
import UIKit

/// Owns face tracking end to end: which source runs, when it is allowed to,
/// and the single blended pose the 30 fps draw reads.
///
/// Readings from either source are smoothed, re-centred on the calibrated
/// rest pose, resampled onto the draw clock and blended with the idle so the
/// face never freezes mid-expression. Nothing here knows about ARKit or the
/// network; those live behind `FaceSourceEvent`.
@Observable
@MainActor
final class FaceTrackingController {
    /// The draw's fixed rate.
    static let drawRate: Double = 30

    /// How far behind real time the draw samples, so there is a reading on
    /// both sides to blend between.
    static let renderLatency: TimeInterval = 1 / drawRate

    private static let modeKey = "faceTracking.mode"
    private static let portKey = "faceTracking.port"
    private static let greenDotNoteKey = "faceTracking.greenDotNoteSeen"
    private static let pillTipKey = "faceTracking.pillTipSeen"

    // MARK: - Settings

    /// Where readings come from. Switching restarts a running source.
    var mode: FaceTrackingMode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Self.modeKey)
            restartIfRunning()
        }
    }

    /// UDP port for Live Link Face packets.
    var port: UInt16 {
        didSet {
            guard port != oldValue else { return }
            defaults.set(Int(port), forKey: Self.portKey)
            if mode == .secondPhone { restartIfRunning() }
        }
    }

    /// The user's switch. Not remembered across launches: the camera should
    /// never come on by itself. App Store builds keep living stills off.
    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled, !LivingStills.isAvailable {
                isEnabled = false
                return
            }
            reconcile()
        }
    }

    // MARK: - Lifecycle gate

    /// A still is being drawn into a feed the page is pulling.
    var stillOnActiveFeed = false {
        didSet {
            guard stillOnActiveFeed != oldValue else { return }
            reconcile()
        }
    }

    /// The app is on screen.
    var isForeground = true {
        didSet {
            guard isForeground != oldValue else { return }
            reconcile()
        }
    }

    /// Another screen wants the camera (the Preview tab).
    var isCameraNeededElsewhere = false {
        didSet {
            guard isCameraNeededElsewhere != oldValue else { return }
            reconcile()
        }
    }

    /// Explicit operator bench override: allows the Live Link listener (or
    /// local tracker) to open on the Live Link tab for troubleshooting and
    /// loopback testing even before a webpage camera feed is active. Defaults
    /// to `false` so normal lifecycle gating is unchanged.
    var isBenchModeEnabled = false {
        didSet {
            guard isBenchModeEnabled != oldValue else { return }
            logEvent(
                category: .lifecycle,
                severity: .info,
                message: isBenchModeEnabled
                    ? "Bench test mode enabled (source allowed without active page feed)"
                    : "Bench test mode turned off"
            )
            reconcile()
        }
    }

    /// How many times the Preview tab has asked for the camera. A late stop
    /// from an earlier visit must not release a newer one.
    private(set) var previewCameraHold = 0
    private var isPreviewHoldingCamera = false
    private var isPreviewTabSelected = false

    /// Everything the gate needs is true.
    var isAllowedToRun: Bool {
        isEnabled && (stillOnActiveFeed || isBenchModeEnabled) && isForeground && !isCameraNeededElsewhere
    }

    // MARK: - Outputs

    private(set) var state: FaceTrackingState = .off

    /// The pose to draw, refreshed 30 times a second while a source runs.
    private(set) var outputPose: FacePose = .neutral

    /// The newest smoothed, calibrated reading — for meters.
    private(set) var latestTrackedPose: FacePose?

    /// Readings in the last second.
    private(set) var readingsPerSecond: Int = 0

    /// The second iPhone's name, once a packet has arrived and been locked.
    private(set) var senderName: String?

    /// Dropped Live Link Face datagrams, by reason.
    private(set) var packetRejections = PacketRejectionCounts()

    /// True once the UDP listener reported itself bound and ready.
    private(set) var isListenerOpen = false

    /// When the listener first opened on this run.
    private(set) var listeningSince: Date?

    /// First and newest packet arrivals on this run, for the link diagnostics.
    private(set) var firstPacketDate: Date?
    private(set) var lastPacketDate: Date?

    /// How many times the link came back on its own — a sender dropout the
    /// idle blend bridged, or a dead socket the watchdog reopened.
    private(set) var recoveries = 0
    private var listenerHasOpenedOnce = false

    /// How the second iPhone's packets are arriving: rate, estimated loss,
    /// jitter and last-seen age.
    private(set) var packetHealth = PacketHealth.empty

    /// Last 10 seconds of packet rate (1-second buckets, oldest to newest)
    /// from the shared `PacketHealthTracker`. All zeros when no data arrived.
    private(set) var packetRateHistory: [Double] = [Double](
        repeating: 0,
        count: PacketHealthTracker.sparklineBuckets
    )

    /// Shared status colour tier for the Live Link telemetry row and sparkline.
    var liveLinkStatusLevel: LiveLinkStatusLevel {
        LiveLinkStatusLevel.evaluate(
            isListening: isListenerOpen,
            secondsSinceLastPacket: packetHealth.secondsSinceLastPacket
        )
    }

    /// Listener state label for the top telemetry row.
    var liveLinkListenerLabel: String {
        isListenerOpen ? "Listening" : "Not listening"
    }

    /// Packets-per-second label for the top telemetry row. Never guesses.
    var liveLinkRateLabel: String {
        guard packetHealth.packetCount > 0, packetHealth.secondsSinceLastPacket.isFinite else {
            return "no data"
        }
        if packetHealth.secondsSinceLastPacket > LiveLinkStatusLevel.criticalAgeSeconds {
            return "0 / s"
        }
        return "\(Int(packetHealth.ratePerSecond.rounded())) / s"
    }

    /// Last-packet age label for the top telemetry row. Never guesses.
    var liveLinkLastSeenLabel: String {
        guard packetHealth.packetCount > 0, packetHealth.secondsSinceLastPacket.isFinite else {
            return "no data"
        }
        return String(format: "%.1f s ago", packetHealth.secondsSinceLastPacket)
    }

    /// True while the UDP listener is open and advertising `_kwlink._udp` on
    /// the local network via Bonjour.
    var isBonjourAdvertising: Bool {
        mode == .secondPhone && isListenerOpen
    }

    /// Verdicts for the listener self-test.
    enum SelfTestState: Equatable {
        case idle
        case sending
        case passed
        case failed
    }

    /// Reserved subject name for the self-test packet. It is answered once
    /// and never allowed to drive the still or take the sender lock.
    static let selfTestSubject = "kwhycee-self-test"

    /// Result of the last listener self-test.
    private(set) var selfTestState: SelfTestState = .idle
    /// Round-trip loopback time of the last passing self-test, in milliseconds.
    private(set) var selfTestLatencyMs: Double?
    private var selfTestStartedAt: TimeInterval?
    private var selfTestTimeoutTask: Task<Void, Never>?

    // MARK: - Deep Live Link Telemetry & Debug Ring Buffer

    /// Real-time Bonjour local network permission status from `NWBrowser`.
    private(set) var localNetworkPermission: LiveLinkLocalNetworkPermissionState = .unknown

    /// Number of active UDP sender flows currently tracked by `LiveLinkListener`.
    private(set) var activeFlowCount: Int = 0

    /// Remote `IP:port` of the most recent UDP sender flow.
    private(set) var lastSenderEndpoint: String?

    /// Total raw UDP datagrams received on the listener socket (accepted + rejected).
    private(set) var rawDatagramsReceived: Int = 0

    /// Wire header facts from the most recent valid `LiveLinkFacePacket`.
    private(set) var lastWirePacket: LiveLinkPacketWireMetadata?

    /// Name of the most recent sender rejected by `SenderLock`.
    private(set) var lastRejectedSenderName: String?

    /// Human-readable description of the most recent packet rejection.
    private(set) var lastRejectionDetail: String?

    /// True once `SenderClock` has anchored to a sender's qualified frame time.
    var senderClockAnchored: Bool { senderClock.isAnchored }

    /// How many times `SenderClock` had to re-anchor due to timecode jumps.
    var senderClockReanchors: Int { senderClock.reanchorCount }

    /// Timestamped ring buffer of Live Link & Living Still diagnostic events
    /// (newest first, capped at 250 entries).
    private(set) var debugEvents: [LiveLinkDebugEvent] = []
    private static let maxDebugEvents = 250
    private var lastLoggedRejectionAt: TimeInterval = 0

    /// Most recent interactive end-to-end probe report.
    var lastProbeReport: LiveLinkProbeReport?
    var isRunningProbe: Bool = false

    /// Most recent runtime-trace check (the four remediation spot-checks:
    /// native path absence, served-gum span, watchdog live state, rVFC cadence).
    var lastRuntimeCheckReport: LiveLinkRuntimeCheckReport?
    var isRunningRuntimeCheck: Bool = false

    func logEvent(
        category: LiveLinkDebugEvent.Category,
        severity: LiveLinkDebugEvent.Severity,
        message: String,
        detail: String? = nil
    ) {
        let entry = LiveLinkDebugEvent(
            category: category,
            severity: severity,
            message: message,
            detail: detail
        )
        debugEvents.insert(entry, at: 0)
        if debugEvents.count > Self.maxDebugEvents {
            debugEvents.removeLast(debugEvents.count - Self.maxDebugEvents)
        }
    }

    func clearDebugEvents() {
        debugEvents.removeAll()
    }

    /// A real face has arrived since the source started.
    var hasLiveFace: Bool { hasSeenLiveFace }

    /// Link mode has a face, but Stream Head Rotation is off.
    var isExpressionOnly: Bool {
        mode == .secondPhone && hasSeenLiveFace && !headPose.hasSeenHeadPose
    }

    /// Still until a face has been seen, idle when life is playing, tracked while live.
    var outputCaption: String {
        if isIdling { return "Idle" }
        if state.isTracking { return "Tracked" }
        return "Still"
    }

    /// Wording for the meter and, later, the status capsule.
    var statusLabel: String {
        if mode == .secondPhone, state == .receiving, !hasSeenLiveFace {
            return "Receiving · no face"
        }
        if isExpressionOnly, state == .receiving {
            if let senderName {
                return "Receiving from \(senderName) · expression only"
            }
            return "Receiving · expression only"
        }
        return state.label
    }

    /// The status capsule's line, or nil when the capsule stays hidden.
    var capsuleLine: String? {
        FaceTrackingCapsule.line(
            state: state,
            rate: readingsPerSecond,
            address: addresses.first?.address,
            port: port,
            senderName: senderName,
            isExpressionOnly: isExpressionOnly,
            hasSeenFace: hasSeenLiveFace
        )
    }

    /// What colour the pill button and the capsule should wear.
    var mood: FaceTrackingMood { FaceTrackingCapsule.mood(state: state) }

    /// True when a found / lost / calibrated tick may fire: the user's switch
    /// on and Reduce Motion off. Blinks never buzz either way.
    nonisolated static func shouldBuzz(enabled: Bool, reduceMotion: Bool) -> Bool {
        enabled && !reduceMotion
    }

    /// The user's haptics switch, mirrored from the media settings.
    var isHapticsEnabled = true

    /// What this phone can do for same-iPhone tracking.
    var capability: FaceTrackingCapability { FaceTrackingCapability.current() }

    /// Addresses a second iPhone can send to.
    private(set) var addresses: [LocalAddress] = []

    /// 0…1 while calibrating, nil otherwise.
    private(set) var calibrationProgress: Double?

    /// The one-time green-dot note in This iPhone mode has been shown.
    private(set) var hasSeenGreenDotNote: Bool

    /// The first-time tip under the pill has been shown.
    private(set) var hasSeenPillTip: Bool

    func markGreenDotNoteSeen() {
        guard !hasSeenGreenDotNote else { return }
        hasSeenGreenDotNote = true
        defaults.set(true, forKey: Self.greenDotNoteKey)
    }

    func markPillTipSeen() {
        guard !hasSeenPillTip else { return }
        hasSeenPillTip = true
        defaults.set(true, forKey: Self.pillTipKey)
    }

    /// The rest pose readings are re-centred on.
    private(set) var neutralBaseline: FacePose?

    /// True while the output is the idle rather than a tracked face.
    private(set) var isIdling = true

    // MARK: - Private

    private let defaults: UserDefaults
    private var arkit: ARKitFaceSource?
    private var liveLink: LiveLinkListener?
    private var readerTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var isSourceRunning = false
    private var isInterrupted = false

    private var smoother = PoseSmoother()
    private var resampler = PoseResampler()
    private var mixer = PoseMixer()
    private var idle = IdlePoseGenerator(seed: 0x5EED_FACE, startingAt: FaceClock.now())
    private var calibrator = NeutralCalibrator()

    private var lastPoseAt: TimeInterval?
    private var lastPacketAt: TimeInterval?
    private var hasSeenLiveFace = false
    private var recentReadings: [TimeInterval] = []
    private var tickCount = 0
    private var appliedTrackerRate = 0
    private var senderLock = SenderLock()
    private var senderClock = SenderClock()
    private var packetHealthTracker = PacketHealthTracker()
    private var headPose = HeadPosePresence()
    private var lostSince: TimeInterval?
    private var didWarnForThisLoss = false

    /// A flicker shorter than this does not buzz.
    private static let lostHapticDelay: TimeInterval = 1.5

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = FaceTrackingMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .thisPhone
        let storedPort = defaults.integer(forKey: Self.portKey)
        port = Self.sanitizedPort(storedPort) ?? LiveLinkFacePacket.defaultPort
        hasSeenGreenDotNote = defaults.bool(forKey: Self.greenDotNoteKey)
        hasSeenPillTip = defaults.bool(forKey: Self.pillTipKey)
        CameraArbiter.shared.registerStop(.faceTracking) { [weak self] in
            guard let self else { return }
            self.stopSource()
            // `stopSource` clears the running flag and leaves `state` alone.
            // The gate is often still open, so the UI must not keep showing
            // the tracking state from before the yield.
            self.state = self.isEnabled ? .standby : .off
        }
        CameraArbiter.shared.registerFree { [weak self] in
            // The page or Preview gave the camera back. The gate properties
            // did not change, so nothing else would call reconcile.
            self?.reconcile()
        }
    }

    /// Re-open the listener after the user returns from Settings so a Local
    /// Network grant is picked up without a relaunch.
    func reprobeLocalNetwork() {
        guard mode == .secondPhone, isEnabled else { return }
        // Only a denied grant needs a re-probe. `resetPipeline` puts the
        // state back to unknown while a healthy listener is running, and
        // restarting on that would drop the sender every time the app
        // returns to the foreground.
        guard localNetworkPermission == .denied else { return }
        localNetworkPermission = .unknown
        if isSourceRunning {
            stopSource()
        }
        reconcile()
    }

    // MARK: - Calibration

    /// Starts the two-second neutral hold. Ignored unless a face is being read.
    func calibrateNeutral() {
        guard state.isTracking else { return }
        calibrator.begin(at: FaceClock.now())
        calibrationProgress = 0
    }

    func cancelCalibration() {
        calibrator.cancel()
        calibrationProgress = nil
    }

    func clearNeutralBaseline() {
        neutralBaseline = nil
    }

    /// Forgets the locked sender so the next packet can take over.
    func releaseSenderLock() {
        let prior = senderName
        senderLock.release()
        senderName = nil
        lastRejectedSenderName = nil
        if let prior {
            logEvent(
                category: .packet,
                severity: .info,
                message: "Released sender lock from '\(prior)'"
            )
        }
    }

    /// The typed port when it names a usable UDP port, nil otherwise.
    nonisolated static func sanitizedPort(_ raw: Int) -> UInt16? {
        (1...Int(UInt16.max)).contains(raw) ? UInt16(raw) : nil
    }

    /// Tries the source again after an unavailable verdict, e.g. a port that
    /// was busy a moment ago.
    func retryConnection() {
        guard case .unavailable(let problem) = state, problem.isRetryable else { return }
        stopSource()
        state = isEnabled ? .standby : .off
        reconcile()
    }

    /// Why packets are not arriving, from the state this controller already
    /// holds. Pure so tests can pin every rule.
    nonisolated enum LinkProblem: Sendable, Equatable {
        /// Packets are flowing — nothing to diagnose.
        case receiving
        /// The listener socket is not open yet.
        case listenerClosed
        /// This phone has no address the sender could reach.
        case noNetwork
        /// Listening for a long while with zero packets: Local Network
        /// permission is the most likely cause.
        case localNetworkDenied
        /// The socket is open but no packet has ever arrived.
        case senderNotLive
    }

    /// The failure window after which “no packets” starts pointing at the
    /// Local Network permission rather than a sender that has not started.
    nonisolated static let deniedAfterSeconds: TimeInterval = 8

    nonisolated static func linkProblem(
        isListenerOpen: Bool,
        secondsListening: TimeInterval,
        addressCount: Int,
        hasPackets: Bool,
        permissionDenied: Bool = false
    ) -> LinkProblem {
        if hasPackets { return .receiving }
        if !isListenerOpen { return .listenerClosed }
        if addressCount == 0 { return .noNetwork }
        if permissionDenied || secondsListening >= deniedAfterSeconds { return .localNetworkDenied }
        return .senderNotLive
    }

    /// The link diagnosis for the Live Link tab right now.
    var linkProblem: LinkProblem {
        let seconds = listeningSince.map { Date().timeIntervalSince($0) } ?? 0
        return Self.linkProblem(
            isListenerOpen: isListenerOpen,
            secondsListening: seconds,
            addressCount: addresses.count,
            hasPackets: firstPacketDate != nil,
            permissionDenied: localNetworkPermission == .denied
        )
    }

    /// Sends one synthetic Live Link Face packet to this phone's own listener.
    /// A pass proves the port is open and packets decode; a silent real sender
    /// then points at the sender app or the network, never at this app.
    /// When `allowBenchStart` is true and the listener is in standby only
    /// because no browser feed is open yet, Bench Mode is enabled so the
    /// operator can test the listener directly from the Live Link tab.
    func sendSelfTest(allowBenchStart: Bool = false) {
        if allowBenchStart, mode == .secondPhone, !isSourceRunning, LivingStills.isAvailable {
            if !isBenchModeEnabled { isBenchModeEnabled = true }
            if !isEnabled { isEnabled = true }
        }
        guard mode == .secondPhone, isSourceRunning else { return }
        selfTestTimeoutTask?.cancel()
        selfTestState = .sending
        selfTestLatencyMs = nil
        selfTestStartedAt = FaceClock.now()
        let port = port
        logEvent(
            category: .probe,
            severity: .info,
            message: "Sending loopback UDP self-test packet to 127.0.0.1:\(port)"
        )
        selfTestTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            if self.selfTestState == .sending {
                self.selfTestState = .failed
                self.logEvent(
                    category: .probe,
                    severity: .error,
                    message: "Loopback UDP self-test timed out after 2.0 s on port \(port)"
                )
            }
        }
        Task { [weak self] in
            // If the listener was just started via Bench Mode, give NWListener a brief beat to bind.
            for _ in 0..<15 {
                if self?.isListenerOpen == true { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            self?.selfTestStartedAt = FaceClock.now()
            let packet = LiveLinkFacePacket(
                deviceID: "kwhycee",
                subjectName: Self.selfTestSubject,
                frameNumber: 0,
                subFrame: 0,
                frameRateNumerator: 30,
                frameRateDenominator: 1,
                values: [Float](repeating: 0, count: FaceChannel.count)
            )
            let datagram = packet.encoded()
            guard let loopback = NWEndpoint.Port(rawValue: port) else { return }
            let connection = NWConnection(host: "127.0.0.1", port: loopback, using: .udp)
            connection.stateUpdateHandler = { [weak connection] state in
                guard let connection, case .ready = state else { return }
                connection.send(content: datagram, completion: .contentProcessed { _ in
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                })
            }
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
        }
    }

    /// Stops face tracking before the Preview tab opens its own camera.
    func beginPreviewCameraUse() -> Int {
        previewCameraHold += 1
        isPreviewHoldingCamera = true
        isCameraNeededElsewhere = true
        return previewCameraHold
    }

    /// Called after the Preview camera has stopped. Ignored if a newer visit started.
    func endPreviewCameraUse(hold: Int) {
        guard hold == previewCameraHold else { return }
        isPreviewHoldingCamera = false
        if !isPreviewTabSelected {
            isCameraNeededElsewhere = false
        }
    }

    /// The Preview tab was selected or left. Leaving does not release the
    /// camera while that tab's session is still shutting down.
    func setPreviewTabSelected(_ selected: Bool) {
        isPreviewTabSelected = selected
        if selected {
            isCameraNeededElsewhere = true
        } else if !isPreviewHoldingCamera {
            isCameraNeededElsewhere = false
        }
    }

    /// Reuses a baseline remembered for a photo.
    func setNeutralBaseline(_ baseline: FacePose?) {
        neutralBaseline = baseline
    }

    // MARK: - Gate

    private func reconcile() {
        if isAllowedToRun {
            if !isSourceRunning { startSource() }
        } else {
            if isSourceRunning { stopSource() }
            state = isEnabled ? .standby : .off
        }
    }

    private func restartIfRunning() {
        guard isSourceRunning else { return }
        stopSource()
        reconcile()
    }

    private func startSource() {
        isSourceRunning = true
        isInterrupted = false
        resetPipeline()
        state = .starting

        switch mode {
        case .thisPhone:
            guard ARKitFaceSource.isSupported else {
                state = .unavailable(.notSupported)
                isSourceRunning = false
                return
            }
            let source = ARKitFaceSource()
            arkit = source
            consume(source.events)
            startTask = Task { [weak self] in
                await source.start()
                guard let self, !Task.isCancelled else { return }
                self.updateInterfaceOrientation()
            }
        case .secondPhone:
            let listener = LiveLinkListener()
            liveLink = listener
            addresses = LocalNetworkAddresses.current()
            consume(listener.events)
            let port = port
            startTask = Task {
                await listener.start(port: port)
            }
        }

        startTicking()
    }

    private func stopSource() {
        tickTask?.cancel()
        tickTask = nil
        startTask?.cancel()
        startTask = nil
        readerTask?.cancel()
        readerTask = nil

        if let arkit {
            arkit.stop()
            self.arkit = nil
        }
        if let liveLink {
            Task { await liveLink.stop() }
            self.liveLink = nil
        }

        isSourceRunning = false
        cancelCalibration()
        resetPipeline()
        outputPose = .neutral
        isIdling = true
    }

    private func resetPipeline() {
        smoother.reset()
        resampler.reset()
        mixer.reset()
        lastPoseAt = nil
        lastPacketAt = nil
        hasSeenLiveFace = false
        isListenerOpen = false
        listeningSince = nil
        firstPacketDate = nil
        lastPacketDate = nil
        listenerHasOpenedOnce = false
        recentReadings.removeAll()
        latestTrackedPose = nil
        readingsPerSecond = 0
        senderName = nil
        senderLock.release()
        senderClock.reset()
        packetHealthTracker.reset()
        packetHealth = .empty
        packetRateHistory = [Double](repeating: 0, count: PacketHealthTracker.sparklineBuckets)
        headPose.reset()
        packetRejections.reset()
        appliedTrackerRate = 0
        lostSince = nil
        didWarnForThisLoss = false
        selfTestTimeoutTask?.cancel()
        selfTestTimeoutTask = nil
        selfTestState = .idle
        selfTestLatencyMs = nil
        selfTestStartedAt = nil
        localNetworkPermission = .unknown
        activeFlowCount = 0
        lastSenderEndpoint = nil
        rawDatagramsReceived = 0
        lastWirePacket = nil
        lastRejectedSenderName = nil
        lastRejectionDetail = nil
    }

    // MARK: - Source events

    private func consume(_ events: AsyncStream<FaceSourceEvent>) {
        readerTask?.cancel()
        readerTask = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: FaceSourceEvent) {
        guard isSourceRunning else { return }
        let now = FaceClock.now()

        switch event {
        case .pose(var pose, let sender, let senderTime, let wire):
            if mode == .secondPhone {
                rawDatagramsReceived += 1
                if sender == Self.selfTestSubject {
                    selfTestTimeoutTask?.cancel()
                    let rttMs = selfTestStartedAt.map { max(0.1, (now - $0) * 1000) }
                    selfTestLatencyMs = rttMs
                    selfTestState = .passed
                    let rttDetail = rttMs.map { String(format: "RTT %.2f ms", $0) }
                    logEvent(
                        category: .probe,
                        severity: .ok,
                        message: "Loopback UDP self-test passed on port \(port)",
                        detail: rttDetail
                    )
                    return
                }
                if let sender, !senderLock.accept(sender) {
                    packetRejections.record(.wrongSender)
                    lastRejectedSenderName = sender
                    lastRejectionDetail = "Ignored sender '\(sender)' (locked to '\(senderLock.lockedName ?? "first sender")')"
                    if now - lastLoggedRejectionAt > 2.0 {
                        lastLoggedRejectionAt = now
                        logEvent(
                            category: .packet,
                            severity: .warning,
                            message: "Rejected packet from other sender '\(sender)'",
                            detail: "Locked to '\(senderLock.lockedName ?? "")'"
                        )
                    }
                    return
                }
                let priorSender = senderName
                if let locked = senderLock.lockedName { senderName = locked }
                if let wire {
                    lastWirePacket = wire
                    if let endpoint = wire.remoteEndpoint {
                        lastSenderEndpoint = endpoint
                    }
                }
                if priorSender == nil, let locked = senderName {
                    logEvent(
                        category: .packet,
                        severity: .ok,
                        message: "Locked to sender '\(locked)'",
                        detail: wire.map { "\($0.layout), \($0.byteCount) B" }
                    )
                }
                let prevReanchors = senderClock.reanchorCount
                pose.timestamp = senderClock.localTime(qualified: senderTime, receivedAt: now)
                if senderClock.reanchorCount > prevReanchors {
                    logEvent(
                        category: .pose,
                        severity: .warning,
                        message: "Sender clock jumped — re-anchored to local monotonic clock",
                        detail: "reanchor #\(senderClock.reanchorCount)"
                    )
                }
            }
            let wasFirstPacket = (firstPacketDate == nil)
            lastPacketAt = now
            if firstPacketDate == nil { firstPacketDate = Date() }
            lastPacketDate = Date()
            if wasFirstPacket, mode == .secondPhone {
                logEvent(
                    category: .packet,
                    severity: .ok,
                    message: "First Live Link packet arrived",
                    detail: wire.map { "\($0.byteCount) B from \($0.remoteEndpoint ?? "sender")" }
                )
            }
            if mode == .secondPhone { packetHealthTracker.record(at: now) }
            guard pose.hasFace else {
                smoother.reset()
                return
            }
            let wasFirstLiveFace = !hasSeenLiveFace
            hasSeenLiveFace = true
            let hadHeadPoseBefore = headPose.hasSeenHeadPose
            if mode == .secondPhone { headPose.observe(pose) }
            if wasFirstLiveFace {
                logEvent(
                    category: .pose,
                    severity: .ok,
                    message: "Live face detected in incoming stream",
                    detail: mode == .secondPhone
                        ? (headPose.hasSeenHeadPose ? "Head rotation included" : "Expression only (head rotation all-zero)")
                        : "ARKit front camera"
                )
            } else if mode == .secondPhone, !hadHeadPoseBefore, headPose.hasSeenHeadPose {
                logEvent(
                    category: .pose,
                    severity: .ok,
                    message: "Head rotation channels became active"
                )
            }
            let smoothed = smoother.smooth(pose)
            if calibrator.isRunning {
                if let baseline = calibrator.add(smoothed, at: now) {
                    neutralBaseline = baseline
                    calibrationProgress = nil
                    logEvent(
                        category: .pose,
                        severity: .ok,
                        message: "Neutral rest pose calibrated"
                    )
                    if Self.shouldBuzz(enabled: isHapticsEnabled, reduceMotion: UIAccessibility.isReduceMotionEnabled) {
                        Haptics.snap()
                    }
                } else {
                    calibrationProgress = calibrator.progress(at: now)
                }
            }
            let calibrated = neutralBaseline.map { smoothed.calibrated(against: $0) } ?? smoothed
            resampler.add(calibrated)
            latestTrackedPose = calibrated
            lastPoseAt = pose.timestamp
            recentReadings.append(now)

        case .searching:
            smoother.reset()
            if state == .starting { transition(to: .searching) }

        case .interrupted:
            isInterrupted = true
            smoother.reset()
            logEvent(category: .lifecycle, severity: .warning, message: "Face tracking source interrupted")
            transition(to: .lost)

        case .resumed:
            isInterrupted = false
            logEvent(category: .lifecycle, severity: .info, message: "Face tracking source resumed after interruption")
            // The phone may have been turned while interrupted; re-read the
            // interface so head angles come back against the right up.
            updateInterfaceOrientation()

        case .listening(let boundPort):
            if listenerHasOpenedOnce { recoveries += 1 }
            listenerHasOpenedOnce = true
            isListenerOpen = true
            if listeningSince == nil { listeningSince = Date() }
            logEvent(
                category: .network,
                severity: .ok,
                message: "UDP listener bound and ready on port \(boundPort)",
                detail: "Bonjour \(LiveLinkListener.bonjourServiceType)"
            )
            if state == .starting { transition(to: .listening) }

        case .portUnavailable(let port):
            logEvent(
                category: .network,
                severity: .error,
                message: "UDP port \(port) is already in use (EADDRINUSE)"
            )
            fail(.portInUse(port))

        case .cameraDenied:
            logEvent(
                category: .lifecycle,
                severity: .error,
                message: "Front camera access denied in iOS Settings"
            )
            fail(.cameraDenied)

        case .failed(let reason):
            logEvent(
                category: .network,
                severity: .error,
                message: "Source failed: \(reason)"
            )
            fail(.failed(reason))

        case .packetRejected(let reason, let byteCount, let versionByte, let remoteEndpoint):
            rawDatagramsReceived += 1
            packetRejections.record(reason)
            if let remoteEndpoint { lastSenderEndpoint = remoteEndpoint }
            let verText = versionByte.map { "v\($0)" } ?? "empty"
            let endpointText = remoteEndpoint ?? "unknown peer"
            let detail = "\(reason.label) · \(byteCount) B (\(verText)) from \(endpointText)"
            lastRejectionDetail = detail
            if now - lastLoggedRejectionAt > 2.0 {
                lastLoggedRejectionAt = now
                logEvent(
                    category: .packet,
                    severity: .warning,
                    message: "Dropped UDP datagram: \(reason.label)",
                    detail: "\(byteCount) B (\(verText)) from \(endpointText)"
                )
            }

        case .localNetworkPermission(let permState):
            let changed = (localNetworkPermission != permState)
            localNetworkPermission = permState
            if changed {
                let sev: LiveLinkDebugEvent.Severity
                switch permState {
                case .granted: sev = .ok
                case .denied, .failed: sev = .error
                case .prompting, .unknown: sev = .info
                }
                logEvent(
                    category: .network,
                    severity: sev,
                    message: "Local Network permission: \(permState.rawValue)"
                )
            }

        case .flowCountChanged(let count, let latestEndpoint):
            activeFlowCount = count
            if let latestEndpoint {
                lastSenderEndpoint = latestEndpoint
            }
        }
    }

    private func fail(_ problem: FaceTrackingState.Problem) {
        stopSource()
        state = .unavailable(problem)
    }

    // MARK: - 30 fps tick

    private func startTicking() {
        tickTask?.cancel()
        tickCount = 0
        tickTask = Task { [weak self] in
            let clock = ContinuousClock()
            let period = Duration.seconds(1 / Self.drawRate)
            var next = clock.now + period
            while !Task.isCancelled {
                do {
                    try await clock.sleep(until: next, tolerance: .milliseconds(2))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.tick()
                next += period
                let now = clock.now
                if next < now { next = now + period }
            }
        }
    }

    private func tick() {
        guard isSourceRunning else { return }
        let now = FaceClock.now()
        tickCount += 1

        let tracked = resampler.sample(at: now - Self.renderLatency)
        mixer.advance(to: now, lastPoseAt: lastPoseAt)
        let allowIdle = IdlePolicy.allowsIdle(
            hasSeenLiveFace: hasSeenLiveFace,
            reduceMotion: UIAccessibility.isReduceMotionEnabled
        )
        let idlePose = allowIdle ? idle.pose(at: now) : .neutral
        outputPose = mixer.mix(tracked: tracked, idle: idlePose)
        isIdling = mixer.isIdling && allowIdle

        let window = now - 1
        recentReadings.removeAll { $0 < window }
        readingsPerSecond = recentReadings.count
        if tickCount % 6 == 0 {
            packetHealth = packetHealthTracker.snapshot(at: now)
            packetRateHistory = packetHealthTracker.rateHistory(at: now)
        }

        if calibrator.isRunning {
            calibrationProgress = calibrator.progress(at: now)
        }

        updateState(at: now)

        // A phone turn should never leave head angles read against a stale
        // up for more than a third of a second.
        if tickCount % 10 == 0 {
            updateInterfaceOrientation()
        }
        if mode == .thisPhone, tickCount % 30 == 0, arkit?.isRunning == true {
            let fps = TrackerRate.framesPerSecond(for: ProcessInfo.processInfo.thermalState)
            if fps != appliedTrackerRate {
                appliedTrackerRate = fps
                arkit?.setPreferredFrameRate(fps)
            }
        }
        if mode == .secondPhone, tickCount % 150 == 0 {
            addresses = LocalNetworkAddresses.current()
        }
        // The link heals itself: a busy port or a dead socket retries every
        // five seconds without the user, and a quiet sender is bridged by the
        // idle blend until packets return.
        if mode == .secondPhone, tickCount % 150 == 0 {
            if case .unavailable(let problem) = state, problem.isRetryable {
                retryConnection()
            }
        }
        fireDeferredLossHaptic(at: now)
    }

    private func updateState(at now: TimeInterval) {
        if case .unavailable = state { return }
        if isInterrupted {
            transition(to: .lost)
            return
        }

        switch mode {
        case .thisPhone:
            guard let lastPoseAt else {
                if state == .live || state == .lost { transition(to: .lost) }
                return
            }
            let age = now - lastPoseAt
            transition(to: age < PoseMixer.freshWindow ? .live : .lost)

        case .secondPhone:
            guard let lastPacketAt else {
                if state == .receiving || state == .lost { transition(to: .lost) }
                return
            }
            let age = now - lastPacketAt
            transition(to: age < 1 ? .receiving : .lost)
        }
    }

    /// Changes state with the matching haptic: success on finding a face or
    /// a link, warning on losing one.
    private func transition(to newState: FaceTrackingState) {
        guard newState != state else { return }
        let wasTracking = state.isTracking
        let wasLost = state == .lost
        state = newState
        if newState.isTracking, wasLost {
            // A dropout the idle blend bridged: the link healed on its own.
            recoveries += 1
            logEvent(
                category: .pose,
                severity: .ok,
                message: "Stream recovered after dropout (recovery #\(recoveries))"
            )
        }
        if newState.isTracking, !wasTracking {
            lostSince = nil
            didWarnForThisLoss = false
            if Self.shouldBuzz(enabled: isHapticsEnabled, reduceMotion: UIAccessibility.isReduceMotionEnabled) {
                Haptics.success()
            }
        } else if newState == .lost, wasTracking {
            lostSince = FaceClock.now()
            didWarnForThisLoss = false
            if calibrator.isRunning { cancelCalibration() }
            logEvent(
                category: .pose,
                severity: .warning,
                message: "Stream went quiet — bridging with idle motion"
            )
        }
    }

    /// A brief dropout is bridged by the idle blend. The warning waits.
    private func fireDeferredLossHaptic(at now: TimeInterval) {
        guard state == .lost, !didWarnForThisLoss, let lostSince else { return }
        guard now - lostSince >= Self.lostHapticDelay else { return }
        didWarnForThisLoss = true
        if Self.shouldBuzz(enabled: isHapticsEnabled, reduceMotion: UIAccessibility.isReduceMotionEnabled) {
            Haptics.warning()
        }
    }

    // MARK: - Orientation

    /// Head angles are read against the screen's up, so the front camera
    /// source is told how the phone is held.
    private func updateInterfaceOrientation() {
        guard let arkit else { return }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        arkit.setInterfaceOrientation(scene?.interfaceOrientation ?? .portrait)
    }
}
