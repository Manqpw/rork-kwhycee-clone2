import Foundation
import UIKit
import WebKit

/// Draws the living still at 30 fps and hands the picture to the page.
///
/// The page's own clock is not touched. Heat may slow tracking; it does not
/// slow this draw. Face numbers stay on the phone.
@MainActor
final class LivingStillDriver {
    private weak var viewModel: BrowserViewModel?
    private weak var tracking: FaceTrackingController?
    private let server = StillFrameServer()
    private var task: Task<Void, Never>?
    /// The pose glide: asymmetric attack/release, tracker-noise deadband and
    /// a velocity ceiling. The one place motion is smoothed, so the mesh never
    /// twitches and never lags like a pager.
    private var smoother = FaceMotionSmoother()
    private var previous: StillDrive?
    private var previousImageID: ObjectIdentifier?
    private var heartbeat = HeartbeatSignal()
    private var attached = false
    private var isDrivingDrawFps = false
    private var pollInFlight = false
    private var pollMisses = 0
    private var lastGeneration = 0
    /// Open generation stamped on the live layer after handoff.
    private var lastFeedOpenGeneration = 0
    private var tickCount = 0
    private var encodeSeq = 0
    private var publishedSeq = 0
    /// Recent tick timestamps, for the measured draw rate the readouts show.
    private var fpsSamples: [TimeInterval] = []
    /// One entry per media slot (so the cache never outgrows the four slots),
    /// stamped with the memory store's change count so a strength edit in the
    /// sheet takes effect on the very next frame, and with the photo's identity
    /// so a newly loaded photo in the same slot is looked up afresh.
    private struct StrengthSlot: Hashable {
        let facing: BrowserViewModel.CameraFacing
        let slot: Int
    }
    private struct CachedStrength {
        let image: ObjectIdentifier
        let change: Int
        let value: Double
    }
    private var strengthCache: [StrengthSlot: CachedStrength] = [:]
    /// Deep-trace render stats, reported in bulk every 150 frames so the
    /// kernel trace never costs more than the frames it describes.
    private var renderedFrames = 0
    private var renderTotalMs: Double = 0
    private var renderMaxMs: Double = 0
    private var lastRenderMs: Double?
    private var lastJpegBytes: Int?
    private var lastAttachResult: String?
    private var lastFeedPollAnswer: String?
    private var isDriverRunning = false
    /// The neutral baseline belongs to the photo, not to the session.
    private var baseline = PhotoBaselineCorrelation()

    func start(viewModel: BrowserViewModel, tracking: FaceTrackingController) {
        guard LivingStills.isAvailable else { return }
        self.viewModel = viewModel
        self.tracking = tracking
        renderedFrames = 0
        renderTotalMs = 0
        renderMaxMs = 0
        lastRenderMs = nil
        lastJpegBytes = nil
        lastAttachResult = nil
        lastFeedPollAnswer = nil
        isDriverRunning = true
        syncTelemetry(isFeedingPage: false, gateReason: "Driver started — waiting for active still feed")
        trace("draw: living-still loop started at 30 fps")
        task?.cancel()
        task = Task { [weak self] in
            let clock = ContinuousClock()
            let period = Duration.seconds(1 / StillRetarget.drawRate)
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
                if next < clock.now { next = clock.now + period }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if renderedFrames > 0 {
            trace(String(format: "draw: loop stopped — %d frames rendered this session", renderedFrames))
        }
        restoreIfNeeded()
        lastFeedOpenGeneration = 0
        FrameRelay.shared.clear()
        server.stop()
        isDrivingDrawFps = false
        isDriverRunning = false
        smoother.reset()
        viewModel?.livingPreview = nil
        viewModel?.drawFps = 0
        fpsSamples = []
        syncTelemetry(isFeedingPage: false, gateReason: "Driver stopped")
    }

    private func tick() {
        guard let viewModel, let tracking else { return }
        tickCount += 1
        if tickCount == 1 || tickCount % 6 == 0 { pollFeed() }
        if viewModel.mediaGeneration != lastGeneration {
            lastGeneration = viewModel.mediaGeneration
            attached = false
        }

        StillRenderer.preferDocumentDetail(viewModel.livingFeed?.facing == .back || viewModel.activeStreamFacing == .back)

        guard let still = activeStill(in: viewModel) else {
            let reason: String
            if !viewModel.isLiveStreamActive && viewModel.livingFeed == nil {
                reason = "No active page camera feed"
            } else {
                reason = "Active camera slot does not hold a still photo"
            }
            idle(reason: reason)
            return
        }
        guard let rig = viewModel.frameCache.rig(for: still.image) else {
            if stillNeedsMap(in: viewModel) {
                syncTelemetry(isFeedingPage: false, gateReason: "Mapping face landmarks on still photo…")
                return
            }
            let entry = viewModel.frameCache.lookup(still.image)
            let reason = entry?.mapSearching == true
                ? "Mapping face landmarks on still photo…"
                : (viewModel.frameCache.mapNote(for: still.image) ?? "No face rig found in still photo")
            idle(reason: reason)
            return
        }
        let strength = strength(for: still, in: viewModel)
        var pose = tracking.outputPose
        // The pill's expression macros and 2D joystick ride on top of the live
        // face: expression channels take max(live, pump) so a real expression
        // is never pulled down, while head/eye angles add cleanly.
        if let pump = viewModel.facePumpPose(at: FaceClock.now()) {
            FacePumpState.merge(pump: pump, into: &pose)
        }
        // One glide over the merged pose, before retargeting. Smoothing the
        // channels — not the mesh — is what makes movement natural: the mesh
        // pass downstream then only has to carry a smooth input.
        let poseAt = FaceClock.now()
        pose = smoother.smooth(pose, at: poseAt)
        // A held-still face is not a photograph: breathing sways the head a
        // fraction of a degree. Two unmatched slow periods, so the sway never
        // visibly repeats, and only when the operator is genuinely still —
        // real motion is never fought.
        if tracking.isEnabled, pose.hasFace, !pose.isMoving {
            let t = poseAt
            let yaw = 0.006 * sin(t * 0.21) + 0.004 * sin(t * 0.079 + 1.7)
            let pitch = 0.004 * sin(t * 0.16 + 0.5) + 0.003 * sin(t * 0.061)
            let roll = 0.003 * sin(t * 0.11 + 2.1)
            pose[.headYaw] += Float(yaw)
            pose[.headPitch] += Float(pitch)
            pose[.headRoll] += Float(roll)
        }
        baseline.reconcile(
            for: still.image,
            tracking: tracking,
            storedCalibration: { viewModel.livingCalibration(for: $0) },
            saveCalibration: { viewModel.setLivingCalibration($0, for: $1) }
        )
        let imageID = ObjectIdentifier(still.image)
        if imageID != previousImageID {
            // A different photo is a different mesh: last frame's shape must
            // never blend into the new one's first frame.
            previousImageID = imageID
            previous = nil
            smoother.reset()
        }
        let drive = StillRetarget.drive(
            rig: rig,
            live: pose,
            rest: .neutral,
            strength: strength,
            headPosePresent: !tracking.isExpressionOnly || viewModel.facePump != nil
        )
        // The blended frame is carried forward — a light final glide on top of
        // the smoothed pose. Pulse and colour drift below ride on top and are
        // never smoothed.
        var frame = previous.map { StillRetarget.blended($0, drive, amount: 0.7) } ?? drive
        previous = frame
        // The skin's colour rhythm rides the rendered frame; the expression
        // blend stays pulse-free so the heartbeat never smooths.
        let now = FaceClock.now()
        let pulse = heartbeat.sample(at: now)
        frame.pulse = pulse.core
        frame.pulseCheeks = pulse.cheeks
        frame.pulseForehead = pulse.forehead
        frame.colourDrift = Self.colourDrift(at: now)

        let wantsPage = shouldFeedPage(
            tracking: tracking,
            strength: strength,
            drive: drive,
            rig: rig,
            pumping: viewModel.facePump != nil
        )
        guard wantsPage else {
            let reason = idleGateReason(
                tracking: tracking,
                strength: strength,
                drive: drive,
                rig: rig,
                pumping: viewModel.facePump != nil,
                in: viewModel
            )
            idle(reason: reason)
            return
        }

        isDrivingDrawFps = true
        measureDrawRate(in: viewModel)

        let renderStart = Date()
        guard let picture = StillRenderer.picture(image: still.image, drive: frame, rig: rig) else {
            syncTelemetry(isFeedingPage: false, gateReason: "StillRenderer returned nil frame")
            return
        }
        let renderMs = Date().timeIntervalSince(renderStart) * 1000
        renderedFrames += 1
        renderTotalMs += renderMs
        renderMaxMs = max(renderMaxMs, renderMs)
        lastRenderMs = renderMs
        if renderedFrames % 150 == 0 {
            trace(String(
                format: "kernel: %d frames rendered, avg %.2f ms, max %.2f ms",
                renderedFrames,
                renderTotalMs / Double(renderedFrames),
                renderMaxMs
            ))
        }
        // The rendered picture is the feed truth: the look-in shows it.
        viewModel.livingPreview = picture
        let generation = viewModel.mediaGeneration
        let rendered = picture
        encodeSeq += 1
        let ticket = encodeSeq
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let jpeg = rendered.jpegData(compressionQuality: 0.72) else { return }
            await MainActor.run {
                guard let self, ticket >= self.publishedSeq else { return }
                self.publishedSeq = ticket
                self.lastJpegBytes = jpeg.count
                FrameRelay.shared.publish(jpeg, generation: generation)
            }
        }
        attachIfNeeded()
        if tickCount % 6 == 0 || renderedFrames <= 3 {
            syncTelemetry(isFeedingPage: true, gateReason: "Feeding page at 30 fps")
        }
    }

    private func idle(reason: String = "Idle") {
        restoreIfNeeded()
        previous = nil
        previousImageID = nil
        smoother.reset()
        if viewModel?.livingPreview != nil {
            viewModel?.livingPreview = nil
        }
        if isDrivingDrawFps {
            isDrivingDrawFps = false
            fpsSamples.removeAll()
            if viewModel?.drawFps != 0 {
                viewModel?.drawFps = 0
            }
        }
        if tickCount % 15 == 0 {
            syncTelemetry(isFeedingPage: false, gateReason: reason)
        }
    }

    private func idleGateReason(
        tracking: FaceTrackingController,
        strength: Double,
        drive: StillDrive,
        rig: FaceRig,
        pumping: Bool,
        in viewModel: BrowserViewModel
    ) -> String {
        if strength <= 0.001 {
            return "Photo living strength is 0%"
        }
        if !viewModel.stillOnActiveFeed {
            return "No still on an active page feed"
        }
        if !tracking.isEnabled && !pumping {
            return "Tracking is switched off and no expression preset/joystick is active"
        }
        if StillRetarget.isIdentity(drive, rest: rig.deformedVertices()) {
            return "Current pose is neutral rest (no mesh deformation)"
        }
        return "Waiting for pose motion"
    }

    private func syncTelemetry(isFeedingPage: Bool, gateReason: String) {
        guard let viewModel else { return }
        let avg = renderedFrames > 0 ? (renderTotalMs / Double(renderedFrames)) : nil
        let maxVal = renderedFrames > 0 ? renderMaxMs : nil
        let next = LivingStillRenderTelemetry(
            isDriverRunning: isDriverRunning,
            isFeedingPage: isFeedingPage,
            gateReason: gateReason,
            renderBackend: StillRenderer.activeBackendName,
            longSideCap: StillRenderer.currentLongSideCap,
            renderedFrames: renderedFrames,
            drawFps: viewModel.drawFps,
            lastRenderMs: lastRenderMs,
            avgRenderMs: avg,
            maxRenderMs: maxVal,
            lastJpegBytes: lastJpegBytes,
            frameServerPort: server.port,
            frameServerHasClient: server.hasClient,
            frameServerClientCount: server.clientCount,
            framesServedToPage: max(server.framesServedToPage, FrameRelay.shared.framesServed),
            isWebViewAttached: attached,
            lastAttachResult: lastAttachResult,
            lastFeedPollAnswer: lastFeedPollAnswer,
            feedPollMisses: pollMisses
        )
        if viewModel.livingStillTelemetry != next {
            viewModel.livingStillTelemetry = next
        }
    }

    /// The slow white-balance wander a real sensor shows: two long, unmatched
    /// periods so the drift never visibly repeats. Kept to about ±1; the
    /// shader turns that into a fraction of a percent of colour shift.
    private static func colourDrift(at t: TimeInterval) -> Float {
        let drift = 0.6 * sin(t * 0.011) + 0.4 * sin(t * 0.0037 + 1.1)
        return Float(min(1, max(-1, drift)))
    }

    /// The proven draw rate: ticks counted over a rolling two-second window,
    /// refreshed twice a second. Zero while the draw is idle, so a readout
    /// never shows a stale number.
    private func measureDrawRate(in viewModel: BrowserViewModel) {
        let now = FaceClock.now()
        fpsSamples.append(now)
        if viewModel.behavior.settings.isSitePipelineDebugActive {
            viewModel.diagnostics.recordFrameTiming(now)
        }
        while fpsSamples.count > 2, now - fpsSamples[0] > 2 {
            fpsSamples.removeFirst()
        }
        guard fpsSamples.count >= 2, tickCount % 15 == 0 else { return }
        let span = now - fpsSamples[0]
        let measured = span > 0 ? Double(fpsSamples.count - 1) / span : 0
        viewModel.drawFps = (measured * 10).rounded() / 10
    }

    private func shouldFeedPage(
        tracking: FaceTrackingController,
        strength: Double,
        drive: StillDrive,
        rig: FaceRig,
        pumping: Bool = false
    ) -> Bool {
        guard strength > 0.001, viewModel?.stillOnActiveFeed == true else { return false }
        // A pump press is motion on its own: the still must move for it even
        // when the operator's face is sitting still or live tracking is off.
        if pumping, !StillRetarget.isIdentity(drive, rest: rig.deformedVertices()) { return true }
        guard tracking.isEnabled else { return false }
        if attached { return true }
        if tracking.state.isTracking || tracking.state == .lost { return !StillRetarget.isIdentity(drive, rest: rig.deformedVertices()) }
        return tracking.outputPose.isMoving && !StillRetarget.isIdentity(drive, rest: rig.deformedVertices())
    }

    private func activeStill(in viewModel: BrowserViewModel) -> (image: UIImage, facing: BrowserViewModel.CameraFacing, slot: Int)? {
        if let feed = viewModel.livingFeed,
           viewModel.isStill(facing: feed.facing, slot: feed.slot),
           let image = viewModel.previewImage(facing: feed.facing, slot: feed.slot) {
            return (image, feed.facing, feed.slot)
        }
        if viewModel.isLiveStreamActive, let facing = viewModel.activeStreamFacing {
            let slot = facing == .back ? viewModel.backQueueIndex : viewModel.frontQueueIndex
            if viewModel.isStill(facing: facing, slot: slot),
               let image = viewModel.previewImage(facing: facing, slot: slot) {
                return (image, facing, slot)
            }
        }
        return nil
    }

    private func stillNeedsMap(in viewModel: BrowserViewModel) -> Bool {
        guard let still = activeStill(in: viewModel),
              viewModel.frameCache.rig(for: still.image) == nil,
              !viewModel.frameCache.hasSearchedMap(for: still.image) else { return false }
        viewModel.ensureFaceMap(for: still.image)
        return true
    }

    private func strength(
        for still: (image: UIImage, facing: BrowserViewModel.CameraFacing, slot: Int),
        in viewModel: BrowserViewModel
    ) -> Double {
        let key = StrengthSlot(facing: still.facing, slot: still.slot)
        let imageID = ObjectIdentifier(still.image)
        let change = viewModel.photoMemory.changeCount
        if let cached = strengthCache[key], cached.image == imageID, cached.change == change {
            return cached.value
        }
        let value: Double
        if let fingerprint = PhotoFingerprint.make(from: still.image),
           let memory = viewModel.photoMemory.match(fingerprint) {
            value = min(1, max(0, memory.strength))
        } else {
            value = PhotoMemory.defaultStrength
        }
        strengthCache[key] = CachedStrength(image: imageID, change: change, value: value)
        return value
    }

    private func pollFeed() {
        guard let webView = viewModel?.webView, !pollInFlight else { return }
        pollInFlight = true
        webView.evaluateJavaScript(StillDelivery.feedScript()) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                self.pollInFlight = false
                self.applyFeed(result as? String)
            }
        }
    }

    private func applyFeed(_ answer: String?) {
        guard let answer else {
            pollMisses += 1
            if pollMisses > 3 {
                trace("feed: page stopped answering frame polls — detached")
                viewModel?.livingFeed = nil
            }
            return
        }
        pollMisses = 0
        lastFeedPollAnswer = answer
        let parts = answer.split(separator: ":")
        guard parts.count >= 2, let slot = Int(parts[1]) else {
            if answer == "idle" || answer == "other" { viewModel?.livingFeed = nil }
            return
        }
        let facing: BrowserViewModel.CameraFacing = parts[0] == "b" ? .back : .front
        viewModel?.livingFeed = LivingFeedSignal(facing: facing, slot: slot)
        // The open generation is stamped on the layer only after handoff, so a
        // change here means the bridged still was replaced. Status pings are
        // optional and cannot be the only signal that reattaches the bridge.
        if parts.count >= 5, let open = Int(parts[4]), open > 0 {
            if lastFeedOpenGeneration > 0, open != lastFeedOpenGeneration {
                viewModel?.mediaGeneration += 1
                attached = false
            }
            lastFeedOpenGeneration = open
        }
    }

    private func attachIfNeeded() {
        guard !attached, let webView = viewModel?.webView else { return }
        // Port 0 means the loopback listener is not ready. The bridge can
        // still arm without it; the attach script returns idle if neither
        // path is available, and the next tick tries again.
        let port = server.port ?? 0
        attached = true
        webView.evaluateJavaScript(StillDelivery.attachScript(port: port)) { [weak self] result, _ in
            Task { @MainActor in
                let reply = result as? String
                self?.lastAttachResult = reply
                if reply == "idle" {
                    self?.attached = false
                } else {
                    self?.trace("feed: frame bridge attached")
                }
            }
        }
    }

    /// One deep-trace line, tagged with the site the draw is serving.
    private func trace(_ message: String) {
        viewModel?.pipelineLog.addTrace(site: viewModel?.currentURL?.host() ?? "", message)
    }

    private func restoreIfNeeded() {
        guard attached, let webView = viewModel?.webView else {
            attached = false
            return
        }
        attached = false
        webView.evaluateJavaScript(StillDelivery.restoreScript(), completionHandler: nil)
    }
}
