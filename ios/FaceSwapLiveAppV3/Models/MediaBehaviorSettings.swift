import Foundation

/// How much hand-held movement the live feed adds to a still photo.
nonisolated enum MotionStrength: String, Codable, Sendable, CaseIterable, Identifiable {
    case barelyThere
    case natural
    case handHeld

    nonisolated var id: String { rawValue }

    nonisolated var label: String {
        switch self {
        case .barelyThere: "Barely There"
        case .natural: "Natural"
        case .handHeld: "Hand-held"
        }
    }

    nonisolated var detail: String {
        switch self {
        case .barelyThere: "Almost imperceptible, and crops barely anything."
        case .natural: "A steady hand resting on a surface. Crops a little more."
        case .handHeld: "Held up and moving. Most alive, most visible, crops most. Ships as the default."
        }
    }

    /// Multiplier applied to every motion component.
    nonisolated var multiplier: Double {
        switch self {
        case .barelyThere: 0.45
        case .natural: 1.0
        case .handHeld: 1.9
        }
    }
}

/// Every switch added by the device-matched media work.
///
/// `allOff` reproduces the app's behaviour from before this feature set,
/// byte-for-byte. `default` is what ships.
///
/// New keys decode as off when missing, so an existing saved settings blob
/// is not reset just because this struct grew.
nonisolated struct MediaBehaviorSettings: Codable, Sendable, Equatable {
    /// Report the audited camera list and clamp values to audited limits.
    var useAuditProfile: Bool = true

    /// Pin exact raw/reference 40-character device and group identifiers
    /// instead of salting them per website origin.
    var pinRawDeviceIds: Bool = false

    /// Floating quick-access pill over the browser.
    var showControlPill: Bool = true

    /// Ask before a site opens a live camera feed.
    var promptLiveRequests: Bool = true
    /// Ask before handing a file to a photo/file input.
    var promptFileRequests: Bool = true
    /// Maximum seconds the card waits before proceeding on site defaults.
    var promptHoldSeconds: Double = 20

    /// Hand-held movement for stills shown as a live feed. Live feed only.
    ///
    /// Ships at full hand-held strength: the feed reads as a phone in the hand
    /// rather than a tripod. Every other strength remains one tap away, and
    /// "Restore shipped defaults" returns here.
    var liveMotion: Bool = true
    var motionStrength: MotionStrength = .handHeld

    /// Sensor grain, baked in once when the feed starts. Live feed only.
    var sensorGrain: Bool = false
    /// Irregular frame delivery for the live feed. Live feed only.
    var frameTimingJitter: Bool = true
    /// Warmth pass, baked in once when the feed starts. Live feed only.
    var skinRealism: Bool = true

    /// Brightness and warmth drift, plus the settle after a hand-over.
    ///
    /// Live feed only. Costs nothing per frame: the drift rides on the wipe the
    /// draw already does and the opacity of the blit it already makes.
    var exposureBreathing: Bool = true

    /// Graphics chip, screen and codec answers sourced from the audit.
    var graphicsAlignment: Bool = true
    /// Refuse requests the audited hardware refused, with the identical error.
    var capabilityValidation: Bool = true

    /// Safari version reported to sites. Empty means the audited value.
    ///
    /// Kept here rather than baked into the reference sheet so it can be changed
    /// without a rebuild. The user agent and the photo stamp both read from it,
    /// so the two can never end up claiming different versions.
    var safariVersionOverride: String = ""

    /// Tiny overlay of what the page is told about the live feed.
    var showObservedHUD: Bool = false
    /// Stop wrapping after every loaded item on used cameras has been served.
    var autoOffAfterOnePass: Bool = false
    /// Show an honest asked-vs-sent timeline when injection turns off.
    var showSequenceRecap: Bool = false
    /// Optional front-still smirk/smile prep. Off = no extra buttons.
    var frontFaceButtons: Bool = false

    /// Found / lost / calibrated ticks for face tracking. Silent with Reduce
    /// Motion either way; never on blinks.
    var faceTrackingHaptics: Bool = true

    /// Tiny draggable peek at the injected feed, captured natively from the
    /// web view. Off means nothing is captured and nothing is shown.
    var showLivePeek: Bool = false

    /// Invisible heartbeat that re-sends the feed when a hook drops.
    /// App-side only: the page cannot observe it.
    var watchdogAutoRepair: Bool = true

    /// Legacy persisted fields — superseded by `diagnosticsRecording` (site
    /// pipeline debug). Still decoded so older settings blobs migrate cleanly.
    var pipelineErrorLog: Bool = false
    var pipelineDeepTrace: Bool = false
    var constraintHistoryLog: Bool = true

    /// One switch for debugging injection issues on a live site. When on, the
    /// app records constraint asks with route and timing, swallowed pipeline
    /// errors, deep native trace, live feed status pings, frame-timing drift,
    /// and the site-observed HUD. All app-only — the page never sees any of it.
    var diagnosticsRecording: Bool = false

    /// Experimental: Linux host harness — CDP inspection, unified-log codes,
    /// JSONL ring buffer, and loopback HTTP reached through USB forwarding.
    var hostLinuxHarnessEnabled: Bool = false

    /// TCP port for `/health` and `/v1/*` when `hostLinuxHarnessEnabled` is on.
    var hostDiagnosticsPort: UInt16 = 8765

    /// Guided multi-angle face mapping for the living still. Off by default.
    var guidedFaceMapping: Bool = false

    /// Hides every floating control over the page — the quick-access pill, the
    /// status capsule, the look-in, the HUDs and tips. One small restore dot
    /// stays so the controls come back with a tap. A screenshot-clean page,
    /// on demand.
    var hideFloatingControls: Bool = false

    /// Same as `diagnosticsRecording` — the user-facing “site pipeline debug” bundle.
    var isSitePipelineDebugActive: Bool { diagnosticsRecording }

    var isErrorLogActive: Bool { diagnosticsRecording }
    var isDeepTraceActive: Bool { diagnosticsRecording }
    var isConstraintHistoryActive: Bool { diagnosticsRecording }

    /// Upgrades older settings that used separate logging toggles.
    mutating func normalizeSitePipelineDebug() {
        if diagnosticsRecording { return }
        if pipelineErrorLog || pipelineDeepTrace || constraintHistoryLog {
            diagnosticsRecording = true
        }
    }

    static let `default` = MediaBehaviorSettings()

    /// Pre-upgrade behaviour. Nothing new runs.
    static let allOff = MediaBehaviorSettings(
        useAuditProfile: false,
        showControlPill: false,
        promptLiveRequests: false,
        promptFileRequests: false,
        promptHoldSeconds: 20,
        liveMotion: false,
        motionStrength: .barelyThere,
        sensorGrain: false,
        frameTimingJitter: false,
        skinRealism: false,
        exposureBreathing: false,
        graphicsAlignment: false,
        capabilityValidation: false,
        safariVersionOverride: "",
        showObservedHUD: false,
        autoOffAfterOnePass: false,
        showSequenceRecap: false,
        frontFaceButtons: false,
        faceTrackingHaptics: false,
        showLivePeek: false,
        watchdogAutoRepair: false,
        pipelineErrorLog: false,
        pipelineDeepTrace: false
    )

    /// True when the app behaves exactly as it did before this feature set.
    ///
    /// Only the switches that actually change behaviour are compared. The hold
    /// time, the motion strength and the version override do nothing while their
    /// own switch is off, so changing any of them must not stop this reading as
    /// pre-upgrade.
    var isPreUpgradeBehavior: Bool {
        !useAuditProfile
            && !showControlPill
            && !promptLiveRequests
            && !promptFileRequests
            && !liveMotion
            && !sensorGrain
            && !frameTimingJitter
            && !skinRealism
            && !exposureBreathing
            && !graphicsAlignment
            && !capabilityValidation
            && !showObservedHUD
            && !autoOffAfterOnePass
            && !showSequenceRecap
            && !frontFaceButtons
            && !faceTrackingHaptics
            && !showLivePeek
            && !watchdogAutoRepair
            && !diagnosticsRecording
            && !hideFloatingControls
            && !guidedFaceMapping
            && !pinRawDeviceIds
    }

    enum CodingKeys: String, CodingKey {
        case useAuditProfile
        case pinRawDeviceIds
        case showControlPill
        case promptLiveRequests
        case promptFileRequests
        case promptHoldSeconds
        case liveMotion
        case motionStrength
        case sensorGrain
        case frameTimingJitter
        case skinRealism
        case exposureBreathing
        case graphicsAlignment
        case capabilityValidation
        case safariVersionOverride
        case showObservedHUD
        case autoOffAfterOnePass
        case showSequenceRecap
        case frontFaceButtons
        case faceTrackingHaptics
        case showLivePeek
        case watchdogAutoRepair
        case pipelineErrorLog
        case pipelineDeepTrace
        case diagnosticsRecording
        case constraintHistoryLog
        case guidedFaceMapping
        case hideFloatingControls
        case hostLinuxHarnessEnabled
        case hostDiagnosticsPort
    }

    init(
        useAuditProfile: Bool = true,
        showControlPill: Bool = true,
        promptLiveRequests: Bool = true,
        promptFileRequests: Bool = true,
        promptHoldSeconds: Double = 20,
        liveMotion: Bool = true,
        motionStrength: MotionStrength = .handHeld,
        sensorGrain: Bool = false,
        frameTimingJitter: Bool = true,
        skinRealism: Bool = true,
        exposureBreathing: Bool = true,
        graphicsAlignment: Bool = true,
        capabilityValidation: Bool = true,
        safariVersionOverride: String = "",
        showObservedHUD: Bool = false,
        autoOffAfterOnePass: Bool = false,
        showSequenceRecap: Bool = false,
        frontFaceButtons: Bool = false,
        faceTrackingHaptics: Bool = true,
        showLivePeek: Bool = false,
        watchdogAutoRepair: Bool = true,
        pipelineErrorLog: Bool = false,
        pipelineDeepTrace: Bool = false
    ) {
        self.useAuditProfile = useAuditProfile
        self.showControlPill = showControlPill
        self.promptLiveRequests = promptLiveRequests
        self.promptFileRequests = promptFileRequests
        self.promptHoldSeconds = promptHoldSeconds
        self.liveMotion = liveMotion
        self.motionStrength = motionStrength
        self.sensorGrain = sensorGrain
        self.frameTimingJitter = frameTimingJitter
        self.skinRealism = skinRealism
        self.exposureBreathing = exposureBreathing
        self.graphicsAlignment = graphicsAlignment
        self.capabilityValidation = capabilityValidation
        self.safariVersionOverride = safariVersionOverride
        self.showObservedHUD = showObservedHUD
        self.autoOffAfterOnePass = autoOffAfterOnePass
        self.showSequenceRecap = showSequenceRecap
        self.frontFaceButtons = frontFaceButtons
        self.faceTrackingHaptics = faceTrackingHaptics
        self.showLivePeek = showLivePeek
        self.watchdogAutoRepair = watchdogAutoRepair
        self.pipelineErrorLog = pipelineErrorLog
        self.pipelineDeepTrace = pipelineDeepTrace
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        useAuditProfile = try c.decodeIfPresent(Bool.self, forKey: .useAuditProfile) ?? true
        pinRawDeviceIds = try c.decodeIfPresent(Bool.self, forKey: .pinRawDeviceIds) ?? false
        showControlPill = try c.decodeIfPresent(Bool.self, forKey: .showControlPill) ?? true
        promptLiveRequests = try c.decodeIfPresent(Bool.self, forKey: .promptLiveRequests) ?? true
        promptFileRequests = try c.decodeIfPresent(Bool.self, forKey: .promptFileRequests) ?? true
        promptHoldSeconds = try c.decodeIfPresent(Double.self, forKey: .promptHoldSeconds) ?? 20
        liveMotion = try c.decodeIfPresent(Bool.self, forKey: .liveMotion) ?? true
        motionStrength = try c.decodeIfPresent(MotionStrength.self, forKey: .motionStrength) ?? .handHeld
        sensorGrain = try c.decodeIfPresent(Bool.self, forKey: .sensorGrain) ?? false
        frameTimingJitter = try c.decodeIfPresent(Bool.self, forKey: .frameTimingJitter) ?? true
        skinRealism = try c.decodeIfPresent(Bool.self, forKey: .skinRealism) ?? true
        exposureBreathing = try c.decodeIfPresent(Bool.self, forKey: .exposureBreathing) ?? true
        graphicsAlignment = try c.decodeIfPresent(Bool.self, forKey: .graphicsAlignment) ?? true
        capabilityValidation = try c.decodeIfPresent(Bool.self, forKey: .capabilityValidation) ?? true
        safariVersionOverride = try c.decodeIfPresent(String.self, forKey: .safariVersionOverride) ?? ""
        showObservedHUD = try c.decodeIfPresent(Bool.self, forKey: .showObservedHUD) ?? false
        autoOffAfterOnePass = try c.decodeIfPresent(Bool.self, forKey: .autoOffAfterOnePass) ?? false
        showSequenceRecap = try c.decodeIfPresent(Bool.self, forKey: .showSequenceRecap) ?? false
        frontFaceButtons = try c.decodeIfPresent(Bool.self, forKey: .frontFaceButtons) ?? false
        faceTrackingHaptics = try c.decodeIfPresent(Bool.self, forKey: .faceTrackingHaptics) ?? true
        showLivePeek = try c.decodeIfPresent(Bool.self, forKey: .showLivePeek) ?? false
        watchdogAutoRepair = try c.decodeIfPresent(Bool.self, forKey: .watchdogAutoRepair) ?? true
        constraintHistoryLog = try c.decodeIfPresent(Bool.self, forKey: .constraintHistoryLog) ?? true
        guidedFaceMapping = try c.decodeIfPresent(Bool.self, forKey: .guidedFaceMapping) ?? false
        hideFloatingControls = try c.decodeIfPresent(Bool.self, forKey: .hideFloatingControls) ?? false
        if let master = try c.decodeIfPresent(Bool.self, forKey: .diagnosticsRecording) {
            diagnosticsRecording = master
            pipelineErrorLog = try c.decodeIfPresent(Bool.self, forKey: .pipelineErrorLog) ?? false
            pipelineDeepTrace = try c.decodeIfPresent(Bool.self, forKey: .pipelineDeepTrace) ?? false
        } else {
            // One-time migration: older installs had logging on by default.
            diagnosticsRecording = false
            pipelineErrorLog = false
            pipelineDeepTrace = false
        }
        hostLinuxHarnessEnabled = try c.decodeIfPresent(Bool.self, forKey: .hostLinuxHarnessEnabled) ?? false
        hostDiagnosticsPort = UInt16(clamping: try c.decodeIfPresent(Int.self, forKey: .hostDiagnosticsPort) ?? 8765)
    }
}

/// Where the user parked the floating pill.
nonisolated struct PillPlacement: Codable, Sendable, Equatable {
    /// Vertical position as a fraction of the usable height, 0 = top.
    var verticalFraction: Double = 0.82
    /// Which side it snapped to.
    var isLeftEdge: Bool = false
    /// Tucked away into the edge tab.
    var isTucked: Bool = false

    static let `default` = PillPlacement()
}
