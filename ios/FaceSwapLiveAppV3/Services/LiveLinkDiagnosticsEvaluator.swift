import Foundation
import Network
import UIKit
import WebKit

// MARK: - 7-Stage Evaluator & Snapshot Builder

/// Builds the 7-stage Live Link & Living Still pipeline checklist and the
/// unified snapshot from live controller state. Pure where possible so tests
/// can pin every rule; the probe runner is the only impure piece.
@MainActor
enum LiveLinkDiagnosticsEvaluator {

    // MARK: Stage 1 — Lifecycle gate

    static func gateStage(tracking: FaceTrackingController) -> LiveLinkTroubleshootingStage {
        var metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Mode", value: tracking.mode.rawValue),
            .init(label: "Enabled", value: tracking.isEnabled ? "on" : "off"),
            .init(label: "Bench mode", value: tracking.isBenchModeEnabled ? "on" : "off"),
            .init(label: "Still on feed", value: tracking.stillOnActiveFeed ? "yes" : "no"),
            .init(label: "Foreground", value: tracking.isForeground ? "yes" : "no"),
            .init(label: "Preview holds camera", value: tracking.isCameraNeededElsewhere ? "yes" : "no"),
        ]

        guard LivingStills.isAvailable else {
            return LiveLinkTroubleshootingStage(
                id: .gate, number: 1, title: "Lifecycle gate",
                status: .failed,
                headline: "Living stills are unavailable in this build",
                metrics: metrics,
                remediation: "Living stills are compiled off in this build; tracking cannot run."
            )
        }

        if tracking.isAllowedToRun {
            let headline = tracking.stillOnActiveFeed
                ? "Gate open — a still is on an active page feed"
                : "Gate open — bench test mode is holding the source"
            return LiveLinkTroubleshootingStage(
                id: .gate, number: 1, title: "Lifecycle gate",
                status: .healthy, headline: headline,
                metrics: metrics, remediation: nil
            )
        }

        var reasons: [String] = []
        if !tracking.isEnabled { reasons.append("tracking switch is off") }
        if !tracking.stillOnActiveFeed && !tracking.isBenchModeEnabled { reasons.append("no still on an active feed (enable Bench Test Mode to test without one)") }
        if !tracking.isForeground { reasons.append("app is in the background") }
        if tracking.isCameraNeededElsewhere { reasons.append("the Preview tab is holding the camera") }
        metrics.append(.init(label: "Verdict", value: "blocked"))
        return LiveLinkTroubleshootingStage(
            id: .gate, number: 1, title: "Lifecycle gate",
            status: .blocked,
            headline: "Gate closed: " + reasons.joined(separator: "; "),
            metrics: metrics,
            remediation: "Switch on Listen, put a still on a live feed (or turn on Bench Test Mode), return to the foreground, and leave the Preview tab."
        )
    }

    // MARK: Stage 2 — Network & listener

    static func networkStage(tracking: FaceTrackingController) -> LiveLinkTroubleshootingStage {
        let metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Port", value: "\(tracking.port)"),
            .init(label: "Socket", value: tracking.isListenerOpen ? "open" : "closed"),
            .init(label: "Bonjour", value: tracking.isBonjourAdvertising ? "advertising" : "idle"),
            .init(label: "Local Network", value: tracking.localNetworkPermission.rawValue),
            .init(label: "Addresses", value: tracking.addresses.isEmpty ? "none" : "\(tracking.addresses.count)"),
            .init(label: "UDP flows", value: "\(tracking.activeFlowCount)"),
            .init(label: "Last endpoint", value: tracking.lastSenderEndpoint ?? "no data"),
        ]

        if case .unavailable = tracking.state {
            let label = tracking.state.label
            let noAuth = label.contains("-65555") || label.contains("NoAuth")
                || tracking.localNetworkPermission.isDenied
            if noAuth {
                return LiveLinkTroubleshootingStage(
                    id: .network, number: 2, title: "Network & listener",
                    status: .failed,
                    headline: "Local Network is off for this app (NoAuth -65555)",
                    metrics: metrics,
                    remediation: "iPhone Settings > Privacy & Security > Local Network > turn this app on, then tap Try again."
                )
            }
            return LiveLinkTroubleshootingStage(
                id: .network, number: 2, title: "Network & listener",
                status: .failed,
                headline: "Listener unavailable: \(tracking.state.label)",
                metrics: metrics,
                remediation: "Free the port (or grant camera access) and tap Try again."
            )
        }

        if !tracking.isListenerOpen {
            return LiveLinkTroubleshootingStage(
                id: .network, number: 2, title: "Network & listener",
                status: .standby,
                headline: "Listener not open yet",
                metrics: metrics,
                remediation: "Open the gate first (stage 1); the UDP listener binds on its own."
            )
        }

        if tracking.localNetworkPermission.isDenied {
            return LiveLinkTroubleshootingStage(
                id: .network, number: 2, title: "Network & listener",
                status: .failed,
                headline: "Local Network permission is denied (iOS refused Bonjour)",
                metrics: metrics,
                remediation: "iPhone Settings > Privacy & Security > Local Network > turn this app on, then tap Try again."
            )
        }

        if tracking.firstPacketDate == nil {
            let problem = tracking.linkProblem
            let headline: String
            let remediation: String
            switch problem {
            case .noNetwork:
                headline = "Listening but this phone has no reachable address"
                remediation = "Join Wi-Fi, or turn on Personal Hotspot and join it from the sender."
            case .localNetworkDenied:
                headline = "Listening, no packets — Local Network permission is the likely cause"
                remediation = "Allow Local Network on both phones and confirm the sender is LIVE."
            default:
                headline = "Listening, port open, no packets yet"
                remediation = "On the sender, add this address:port in Live Link Face and tap LIVE."
            }
            return LiveLinkTroubleshootingStage(
                id: .network, number: 2, title: "Network & listener",
                status: .warning, headline: headline,
                metrics: metrics, remediation: remediation
            )
        }

        return LiveLinkTroubleshootingStage(
            id: .network, number: 2, title: "Network & listener",
            status: .healthy,
            headline: "Listener open and datagrams arriving",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Stage 3 — Decoder, sender lock & clock

    static func decoderStage(tracking: FaceTrackingController) -> LiveLinkTroubleshootingStage {
        let accepted = max(0, tracking.rawDatagramsReceived - tracking.packetRejections.total)
        let metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Raw datagrams", value: "\(tracking.rawDatagramsReceived)"),
            .init(label: "Accepted", value: "\(accepted)"),
            .init(label: "Rejections", value: tracking.packetRejections.summary),
            .init(label: "Layout", value: tracking.lastWirePacket?.layout ?? "no data"),
            .init(label: "Last size", value: tracking.lastWirePacket.map { "\($0.byteCount) B" } ?? "no data"),
            .init(label: "Sender device ID", value: tracking.lastWirePacket?.deviceID ?? "no data"),
            .init(label: "Nominal FPS", value: tracking.lastWirePacket?.nominalFps
                    .map { String(format: "%.0f", $0) } ?? "no data"),
            .init(label: "Last frame #", value: tracking.lastWirePacket
                    .map { "\($0.frameNumber).\($0.subFrame)" } ?? "no data"),
            .init(label: "Sender clock", value: tracking.senderClockAnchored
                    ? "anchored (\(tracking.senderClockReanchors) re-anchors)" : "not anchored"),
            .init(label: "Locked sender", value: tracking.senderName ?? "no data"),
            .init(label: "Last rejected", value: tracking.lastRejectionDetail ?? "no data"),
        ]

        if tracking.rawDatagramsReceived == 0 {
            return LiveLinkTroubleshootingStage(
                id: .decoder, number: 3, title: "Decoder & sender lock",
                status: .standby,
                headline: "No datagrams received yet",
                metrics: metrics,
                remediation: "Send the listener self-test, or start the sender app."
            )
        }

        if accepted == 0 {
            return LiveLinkTroubleshootingStage(
                id: .decoder, number: 3, title: "Decoder & sender lock",
                status: .warning,
                headline: "Datagrams arrive but none decode",
                metrics: metrics,
                remediation: "The sender is not Live Link Face ARKit output — check Capture Mode on the sender."
            )
        }

        if tracking.senderClockReanchors > 4 {
            return LiveLinkTroubleshootingStage(
                id: .decoder, number: 3, title: "Decoder & sender lock",
                status: .warning,
                headline: "Decoding, but the sender clock re-anchored \(tracking.senderClockReanchors)×",
                metrics: metrics,
                remediation: "Frequent re-anchors mean sender timecode jumps; keep the sender app foreground."
            )
        }

        return LiveLinkTroubleshootingStage(
            id: .decoder, number: 3, title: "Decoder & sender lock",
            status: .healthy,
            headline: "Packets decode and the sender lock holds",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Stage 4 — Pose pipeline

    static func poseStage(tracking: FaceTrackingController) -> LiveLinkTroubleshootingStage {
        let metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Readings/s", value: "\(tracking.readingsPerSecond)"),
            .init(label: "Live face", value: tracking.hasLiveFace ? "yes" : "no"),
            .init(label: "Head pose", value: tracking.isExpressionOnly ? "missing (expression only)" : (tracking.hasLiveFace ? "included" : "no data")),
            .init(label: "Neutral baseline", value: tracking.neutralBaseline == nil ? "not calibrated" : "calibrated"),
            .init(label: "Output", value: tracking.outputCaption),
        ]

        if tracking.firstPacketDate == nil {
            return LiveLinkTroubleshootingStage(
                id: .pose, number: 4, title: "Pose pipeline",
                status: .standby,
                headline: "No pose data yet",
                metrics: metrics,
                remediation: "Stage 3 must decode packets first."
            )
        }

        if !tracking.hasLiveFace {
            return LiveLinkTroubleshootingStage(
                id: .pose, number: 4, title: "Pose pipeline",
                status: .warning,
                headline: "Packets arriving, no face in them",
                metrics: metrics,
                remediation: "Point the sender's front camera at a face in good light."
            )
        }

        if tracking.isExpressionOnly {
            return LiveLinkTroubleshootingStage(
                id: .pose, number: 4, title: "Pose pipeline",
                status: .warning,
                headline: "Expressions arrive but head rotation is missing",
                metrics: metrics,
                remediation: "Turn on Stream Head Rotation in Live Link Face's settings."
            )
        }

        return LiveLinkTroubleshootingStage(
            id: .pose, number: 4, title: "Pose pipeline",
            status: .healthy,
            headline: "Face and head pose are flowing into the smoothing pipeline",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Stage 5 — Photo rig

    static func rigStage(viewModel: BrowserViewModel) -> LiveLinkTroubleshootingStage {
        guard let still = viewModel.activeLivingStill else {
            return LiveLinkTroubleshootingStage(
                id: .rig, number: 5, title: "Photo rig",
                status: .standby,
                headline: "No still is on the feed",
                metrics: [.init(label: "Target", value: "no data")],
                remediation: "Put a photo on a slot and open a site that uses the camera, or use Bench Test Mode."
            )
        }

        let rig = viewModel.frameCache.rig(for: still.image)
        var metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Target", value: "\(still.facing == .front ? "Front" : "Back") slot \(still.slot + 1)"),
            .init(label: "Photo size", value: "\(Int(still.image.size.width * still.image.scale))×\(Int(still.image.size.height * still.image.scale))"),
            .init(label: "Strength", value: "\(Int((viewModel.livingStrength(for: still.image) * 100).rounded()))%"),
        ]

        if let rig {
            metrics.append(.init(label: "Rig", value: "mapped"))
            metrics.append(.init(label: "Handles", value: "\(rig.handleIndex.count)/\(FaceHandle.allCases.count)"))
            metrics.append(.init(label: "Hand nudges", value: "\(rig.nudges.count)"))
            return LiveLinkTroubleshootingStage(
                id: .rig, number: 5, title: "Photo rig",
                status: .healthy,
                headline: "Face rig mapped with \(rig.handleIndex.count) steerable handles",
                metrics: metrics, remediation: nil
            )
        }

        let entry = viewModel.frameCache.lookup(still.image)
        if entry?.mapSearching == true {
            return LiveLinkTroubleshootingStage(
                id: .rig, number: 5, title: "Photo rig",
                status: .standby,
                headline: "Reading the photo's face…",
                metrics: metrics, remediation: nil
            )
        }
        if entry?.mapSearched == true {
            metrics.append(.init(label: "Rig", value: "no face"))
            return LiveLinkTroubleshootingStage(
                id: .rig, number: 5, title: "Photo rig",
                status: .failed,
                headline: viewModel.frameCache.mapNote(for: still.image) ?? "No face found in this photo",
                metrics: metrics,
                remediation: "Choose a photo with a clear, front-facing face."
            )
        }
        return LiveLinkTroubleshootingStage(
            id: .rig, number: 5, title: "Photo rig",
            status: .standby,
            headline: "Face mapping has not started yet",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Stage 6 — Renderer

    static func rendererStage(telemetry: LivingStillRenderTelemetry) -> LiveLinkTroubleshootingStage {
        let metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Backend", value: telemetry.renderBackend),
            .init(label: "Long-side cap", value: "\(telemetry.longSideCap) px"),
            .init(label: "Frames drawn", value: "\(telemetry.renderedFrames)"),
            .init(label: "Draw rate", value: telemetry.drawFps > 0 ? String(format: "%.1f fps", telemetry.drawFps) : "no data"),
            .init(label: "Avg frame", value: telemetry.avgRenderMs.map { String(format: "%.2f ms", $0) } ?? "not timed"),
            .init(label: "Max frame", value: telemetry.maxRenderMs.map { String(format: "%.2f ms", $0) } ?? "not timed"),
            .init(label: "Last JPEG", value: telemetry.lastJpegBytes.map { "\($0) B" } ?? "not timed"),
        ]

        if !telemetry.isDriverRunning {
            return LiveLinkTroubleshootingStage(
                id: .renderer, number: 6, title: "Renderer",
                status: .standby,
                headline: "The living-still draw is not running",
                metrics: metrics,
                remediation: "The draw starts when a still is on an active feed (or Bench Test Mode holds the gate)."
            )
        }

        if let avg = telemetry.avgRenderMs, avg > StillRetarget.maxFrameMilliseconds * 4 {
            return LiveLinkTroubleshootingStage(
                id: .renderer, number: 6, title: "Renderer",
                status: .warning,
                headline: String(format: "Frame renders average %.0f ms — over the budget", avg),
                metrics: metrics,
                remediation: "Close background apps; if it persists, the CPU fallback backend is in use."
            )
        }

        return LiveLinkTroubleshootingStage(
            id: .renderer, number: 6, title: "Renderer",
            status: .healthy,
            headline: "Render loop running on \(telemetry.renderBackend)",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Stage 7 — Delivery (loopback MJPEG server)

    static func deliveryStage(telemetry: LivingStillRenderTelemetry) -> LiveLinkTroubleshootingStage {
        let metrics: [LiveLinkTroubleshootingStage.Metric] = [
            .init(label: "Port", value: telemetry.frameServerPort.map { String($0) } ?? "not bound"),
            .init(label: "Clients", value: "\(telemetry.frameServerClientCount)"),
            .init(label: "Frames served", value: "\(telemetry.framesServedToPage)"),
            .init(label: "WebView attached", value: telemetry.isWebViewAttached ? "yes" : "no"),
            .init(label: "Last attach", value: telemetry.lastAttachResult ?? "no data"),
            .init(label: "Feed poll", value: telemetry.lastFeedPollAnswer ?? "no data"),
            .init(label: "Poll misses", value: "\(telemetry.feedPollMisses)"),
        ]

        guard let port = telemetry.frameServerPort else {
            return LiveLinkTroubleshootingStage(
                id: .delivery, number: 7, title: "Delivery",
                status: .standby,
                headline: "Loopback frame server not bound",
                metrics: metrics,
                remediation: "The server binds when the living-still driver starts."
            )
        }

        if !telemetry.isWebViewAttached {
            return LiveLinkTroubleshootingStage(
                id: .delivery, number: 7, title: "Delivery",
                status: .warning,
                headline: "Frame server live on \(port) but the web view is not attached",
                metrics: metrics,
                remediation: "Open a page with a camera feed so the delivery hook attaches."
            )
        }

        if telemetry.framesServedToPage == 0 {
            return LiveLinkTroubleshootingStage(
                id: .delivery, number: 7, title: "Delivery",
                status: .warning,
                headline: "Attached but no frames served yet",
                metrics: metrics,
                remediation: "The page is not polling the feed — check the last poll answer."
            )
        }

        return LiveLinkTroubleshootingStage(
            id: .delivery, number: 7, title: "Delivery",
            status: .healthy,
            headline: "Serving frames to the page on 127.0.0.1:\(port)",
            metrics: metrics, remediation: nil
        )
    }

    // MARK: Full checklist

    static func makeStages(tracking: FaceTrackingController, viewModel: BrowserViewModel) -> [LiveLinkTroubleshootingStage] {
        [
            gateStage(tracking: tracking),
            networkStage(tracking: tracking),
            decoderStage(tracking: tracking),
            poseStage(tracking: tracking),
            rigStage(viewModel: viewModel),
            rendererStage(telemetry: viewModel.livingStillTelemetry),
            deliveryStage(telemetry: viewModel.livingStillTelemetry),
        ]
    }

    // MARK: Snapshot

    static func snapshot(tracking: FaceTrackingController, viewModel: BrowserViewModel) -> LiveLinkDiagnosticsSnapshot {
        let telemetry = viewModel.livingStillTelemetry
        let accepted = max(0, tracking.rawDatagramsReceived - tracking.packetRejections.total)
        let health = tracking.packetHealth
        let hasHealth = health.packetCount > 0

        var slotDescription = "no data"
        var photoDimensions = "no data"
        var rigStatus = "no data"
        var handleCount = 0
        var nudgeCount = 0
        var strengthPercent = "no data"
        if let still = viewModel.activeLivingStill {
            slotDescription = "\(still.facing == .front ? "Front" : "Back") slot \(still.slot + 1)"
            photoDimensions = "\(Int(still.image.size.width * still.image.scale))×\(Int(still.image.size.height * still.image.scale))"
            strengthPercent = "\(Int((viewModel.livingStrength(for: still.image) * 100).rounded()))%"
            if let rig = viewModel.frameCache.rig(for: still.image) {
                rigStatus = "mapped"
                handleCount = rig.handleIndex.count
                nudgeCount = rig.nudges.count
            } else if viewModel.frameCache.lookup(still.image)?.mapSearched == true {
                rigStatus = "no face found"
            } else {
                rigStatus = "reading face"
            }
        }

        let expressionPump: String
        switch viewModel.facePump?.mode {
        case .preset: expressionPump = "preset active"
        case .joystick: expressionPump = "joystick active"
        case nil: expressionPump = "idle"
        }

        return LiveLinkDiagnosticsSnapshot(
            capturedAt: Date(),
            mode: tracking.mode.rawValue,
            trackingState: tracking.state.label,
            statusLabel: tracking.statusLabel,
            isEnabled: tracking.isEnabled,
            isBenchModeEnabled: tracking.isBenchModeEnabled,
            stillOnActiveFeed: tracking.stillOnActiveFeed,
            isForeground: tracking.isForeground,
            isCameraNeededElsewhere: tracking.isCameraNeededElsewhere,
            isAllowedToRun: tracking.isAllowedToRun,
            port: tracking.port,
            isListenerOpen: tracking.isListenerOpen,
            isBonjourAdvertising: tracking.isBonjourAdvertising,
            localNetworkPermission: tracking.localNetworkPermission.rawValue,
            localAddresses: tracking.addresses.map(\.address),
            activeFlowCount: tracking.activeFlowCount,
            lastSenderEndpoint: tracking.lastSenderEndpoint ?? "no data",
            selfTestState: String(describing: tracking.selfTestState),
            selfTestLatencyMs: tracking.selfTestLatencyMs.map { String(format: "%.2f ms", $0) } ?? "not timed",
            rawDatagramsReceived: tracking.rawDatagramsReceived,
            acceptedPacketCount: accepted,
            lockedSenderName: tracking.senderName ?? "no data",
            lastRejectedSenderName: tracking.lastRejectedSenderName ?? "no data",
            lastPacketLayout: tracking.lastWirePacket?.layout ?? "no data",
            lastDatagramBytes: tracking.lastWirePacket.map { "\($0.byteCount) B" } ?? "no data",
            lastSenderDeviceID: tracking.lastWirePacket?.deviceID ?? "no data",
            lastSenderNominalFps: tracking.lastWirePacket?.nominalFps
                .map { String(format: "%.0f", $0) } ?? "no data",
            lastFrameNumber: tracking.lastWirePacket
                .map { "\($0.frameNumber).\($0.subFrame)" } ?? "no data",
            packetRateHz: hasHealth ? String(format: "%.0f/s", health.ratePerSecond) : "no data",
            packetLossPercent: hasHealth ? String(format: "%.0f%%", health.lostFraction * 100) : "no data",
            packetJitterMs: hasHealth ? "\(Int(health.jitterSeconds * 1000)) ms" : "no data",
            lastPacketAge: hasHealth ? String(format: "%.1f s ago", health.secondsSinceLastPacket) : "no data",
            packetRejectionsSummary: tracking.packetRejections.summary,
            lastRejectionDetail: tracking.lastRejectionDetail ?? "no data",
            readingsPerSecond: tracking.readingsPerSecond,
            hasLiveFace: tracking.hasLiveFace,
            isExpressionOnly: tracking.isExpressionOnly,
            senderClockAnchored: tracking.senderClockAnchored,
            senderClockReanchors: tracking.senderClockReanchors,
            neutralBaselineCalibrated: tracking.neutralBaseline != nil,
            outputMode: tracking.outputCaption,
            activeExpressionPump: expressionPump,
            peakChannelsSummary: tracking.state.isTracking ? "\(FaceChannel.count) channels" : "no data",
            targetSlotDescription: slotDescription,
            targetPhotoDimensions: photoDimensions,
            faceRigStatus: rigStatus,
            faceRigHandleCount: handleCount,
            faceRigNudgeCount: nudgeCount,
            livingStrengthPercent: strengthPercent,
            renderTelemetry: telemetry,
            stages: makeStages(tracking: tracking, viewModel: viewModel),
            lastProbeReport: tracking.lastProbeReport,
            runtimeCheck: tracking.lastRuntimeCheckReport,
            recentEvents: tracking.debugEvents,
            pictureRecovery: viewModel.pictureEvents
        )
    }
}

// MARK: - Runtime Trace Checks (the four remediation spot-checks)

/// The four remediation guarantees that only a live trace can prove: no
/// real-camera asks, the shaped served span, watchdog continuity, and the 30
/// fps frame cadence. The analysers are pure so tests pin every verdict; the
/// runner only gathers the evidence. Missing evidence reads NO DATA, never a
/// guess — the same honesty rule as the snapshot.
nonisolated enum LiveLinkRuntimeCheck {

    /// The route path a harvested constraint-log row took, read back out of
    /// the harvested `fallbackReason` ("… | route {\"path\":\"served\",…}").
    static func routePath(in fallbackReason: String?) -> String? {
        guard let reason = fallbackReason,
              let key = reason.range(of: "\"path\":\"") else { return nil }
        let rest = reason[key.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// True when the recorded constraint ask includes a camera (video) ask.
    /// An audio-only pass-through is by design and never a leak.
    static func hasVideoAsk(_ constraints: String) -> Bool {
        constraints.contains("\"video\"") && !constraints.contains("\"video\":false")
    }

    /// Check 1 — while a profile is active, every logged camera ask must take
    /// the served (or held) path. A `native` video ask is a real-camera leak.
    static func nativePathAbsence(entries: [ConstraintLogEntry], isProfileActive: Bool) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "native-path", title: "Native path absence", outcome: outcome, detail: detail)
        }
        guard isProfileActive else {
            return check(.noData, "No device profile is active, so the served path is not engaged. Load a profile and make a camera ask, then re-run.")
        }
        let videoRows = entries.filter { hasVideoAsk($0.requestedConstraints) }
        guard !videoRows.isEmpty else {
            return check(.noData, "No camera asks in the harvested log yet. Turn the constraint-log switch on, open a site that asks for the camera, then re-run.")
        }
        let leaked = videoRows.filter { routePath(in: $0.fallbackReason) == "native" }
        if leaked.isEmpty {
            return check(.pass, "All \(videoRows.count) logged camera asks took the served or held path — zero reached the real camera.")
        }
        let first = leaked[0].timestamp.formatted(date: .omitted, time: .standard)
        return check(.fail, "\(leaked.count) of \(videoRows.count) logged camera asks reached the real camera (path \"native\") — first at \(first).")
    }

    /// Check 2 — every timed served ask must land in the handoff budget
    /// (1100–1550 ms; the shaped window is 1150–1480 ms).
    static func servedGumSpan(entries: [ConstraintLogEntry]) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "served-span", title: "Served-gum span", outcome: outcome, detail: detail)
        }
        let timed = entries.filter { entry in
            routePath(in: entry.fallbackReason) == "served" && entry.durationMs != nil
        }
        guard !timed.isEmpty else {
            return check(.noData, "No timed served asks logged yet. With media active and the log switch on, open a site that asks for the camera, then re-run.")
        }
        let values = timed.compactMap(\.durationMs)
        let outOfWindow = timed.filter { HandoffBudget.classify($0.durationMs ?? 0) == .overCap }
        let span = "min \(values.min() ?? 0) ms, max \(values.max() ?? 0) ms"
        if outOfWindow.isEmpty {
            return check(.pass, "All \(timed.count) timed served asks landed inside 1100–1550 ms (\(span)).")
        }
        let worst = outOfWindow.map { $0.durationMs ?? 0 }.max() ?? 0
        return check(.fail, "\(outOfWindow.count) of \(timed.count) timed served asks fell outside 1100–1550 ms (\(span), worst \(worst) ms).")
    }

    /// Check 3 — the watchdog's post-grace ticks must never have seen
    /// `live=0` (a drop that read as lost during a page transition).
    static func watchdogLive(traceLines: [String], currentDrop: Bool?) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "watchdog-live", title: "Watchdog live state", outcome: outcome, detail: detail)
        }
        let dropped = traceLines.filter { $0.contains("live=0") }
        if currentDrop == true {
            return check(.fail, "The watchdog's most recent tick found the feed not live past the warm-up grace.")
        }
        if !dropped.isEmpty {
            return check(.fail, "\(dropped.count) watchdog tick\(dropped.count == 1 ? "" : "s") traced live=0 — a feed drop past the warm-up grace.")
        }
        if traceLines.isEmpty && currentDrop == nil {
            return check(.noData, "No watchdog ticks recorded. Turn the deep-trace switch on and run a feed across a page transition, then re-run.")
        }
        let healthy = max(traceLines.count, currentDrop == nil ? 0 : 1)
        return check(.pass, "\(healthy) watchdog tick\(healthy == 1 ? "" : "s") traced, every one live=1.")
    }

    /// Check 4 — the open page's `requestVideoFrameCallback` cadence must read
    /// ~33.3 ms mean at the served 30 fps (not 41.7 ms, the 24 fps tell).
    static func cadence(fromMeasurement raw: String?) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "rvfc-cadence", title: "rVFC cadence", outcome: outcome, detail: detail)
        }
        guard let raw,
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return check(.noData, "No page answered the cadence measurement. Open the page with the live feed, then re-run.")
        }
        if let reason = dict["reason"] as? String {
            switch reason {
            case "no-live-video":
                return check(.noData, "No playing video on the open page — a feed must be running to measure cadence.")
            case "no-rvfc":
                return check(.noData, "The open page's video does not support frame callbacks.")
            case "timeout":
                return check(.noData, "The page's video produced no frames within the measurement window.")
            default:
                return check(.noData, "The page could not run the cadence measurement.")
            }
        }
        guard let frames = dict["frames"] as? Int,
              let mean = dict["mean"] as? Double else {
            return check(.noData, "The page's cadence answer was unreadable.")
        }
        guard frames >= 40 else {
            return check(.noData, "Only \(frames) frames in the measurement window — not enough to judge cadence.")
        }
        if mean >= 29 && mean <= 38 {
            return check(.pass, String(format: "Mean frame delta %.1f ms over %d frames — the served 30 fps cadence.", mean, frames))
        }
        return check(.fail, String(format: "Mean frame delta %.1f ms over %d frames — expected ~33.3 ms at the served 30 fps.", mean, frames))
    }

    /// Reads the shared measurement JSON once for the three timing checks.
    static func measurementDict(_ raw: String?) -> [String: Any]? {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              dict["reason"] == nil else { return nil }
        return dict
    }

    /// Share of arrival gaps a uniform spread puts within ±1 ms of a 16.7 ms
    /// screen-tick multiple is ~12%. Above this bound the gaps sit on a comb.
    static let combFailShare = 0.40

    /// Check 5 — arrival gaps (from the media clock) must not cluster on
    /// screen-tick multiples.
    static func screenLadder(fromMeasurement raw: String?) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "screen-ladder", title: "Screen-tick ladder", outcome: outcome, detail: detail)
        }
        guard let dict = measurementDict(raw),
              let gaps = dict["gaps"] as? Int, let onComb = dict["onComb"] as? Int else {
            return check(.noData, "No arrival-gap sample from the open page. Run a live feed, then re-run.")
        }
        guard gaps >= 40 else {
            return check(.noData, "Only \(gaps) arrival gaps measured — not enough to judge the spread.")
        }
        let share = Double(onComb) / Double(gaps)
        let pct = Int((share * 100).rounded())
        if share <= combFailShare {
            return check(.pass, "\(pct)% of \(gaps) arrival gaps sit on a screen-tick multiple (natural spread is ~12%) — no ladder.")
        }
        return check(.fail, "\(pct)% of \(gaps) arrival gaps sit on a screen-tick multiple — delivery is snapping to the 16.7 ms ladder.")
    }

    /// Check 6 — after the page was hidden, picture must resume within 1 s of
    /// returning. Needs a hidden period observed by an earlier run.
    static func hiddenSurvival(fromMeasurement raw: String?) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "hidden-survival", title: "Hidden-page survival", outcome: outcome, detail: detail)
        }
        guard let dict = measurementDict(raw),
              let hid = dict["hidden"] as? [String: Any],
              let hiddenMs = (hid["ms"] as? NSNumber)?.intValue else {
            return check(.noData, "No hidden period observed yet. Run the check once, switch away from the app for a few seconds, come back, then run it again.")
        }
        guard let resume = (hid["resume"] as? NSNumber)?.intValue, resume >= 0 else {
            return check(.fail, "After a \(hiddenMs) ms hidden period the picture never resumed — the black-screen failure.")
        }
        if resume <= 1000 {
            return check(.pass, "Picture resumed \(resume) ms after a \(hiddenMs) ms hidden period.")
        }
        return check(.fail, "Picture took \(resume) ms to resume after a \(hiddenMs) ms hidden period (limit 1000 ms).")
    }

    /// Check 7 — the per-frame media clock and frame counter must agree with
    /// real arrival: counter strictly rising, media-clock mean gap within 15%
    /// of the callback mean gap, and the media clock not perfectly constant.
    static func frameDetailAgreement(fromMeasurement raw: String?) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ outcome: LiveLinkRuntimeCheckReport.Outcome, _ detail: String) -> LiveLinkRuntimeCheckReport.Check {
            LiveLinkRuntimeCheckReport.Check(id: "frame-agreement", title: "Frame details vs arrival", outcome: outcome, detail: detail)
        }
        guard let dict = measurementDict(raw),
              let frames = dict["frames"] as? Int,
              let mean = dict["mean"] as? Double,
              let mtMean = dict["mtMean"] as? Double,
              let mtSd = dict["mtSd"] as? Double,
              let pfRising = dict["pfRising"] as? Bool else {
            return check(.noData, "No per-frame details from the open page. Run a live feed, then re-run.")
        }
        guard frames >= 40, mean > 0 else {
            return check(.noData, "Only \(frames) frames measured — not enough to compare.")
        }
        if !pfRising {
            return check(.fail, "The frame counter did not rise steadily with the feed.")
        }
        if mtSd < 0.05 {
            return check(.fail, String(format: "Media-clock gaps have zero variation (sd %.2f ms) while arrival wobbles — a contradiction.", mtSd))
        }
        let diff = abs(mtMean - mean) / mean
        if diff <= 0.15 {
            return check(.pass, String(format: "Media clock %.1f ms vs arrival %.1f ms mean gap, sd %.1f ms — they agree.", mtMean, mean, mtSd))
        }
        return check(.fail, String(format: "Media clock %.1f ms vs arrival %.1f ms mean gap — they disagree by %.0f%%.", mtMean, mean, diff * 100))
    }
}

// MARK: - Runtime Trace Check Runner

extension FaceTrackingController {

    /// Runs the four runtime-trace checks from the Live Link tab and stores
    /// the report. Strictly read-only over session evidence; the cadence
    /// check only observes the open page's video for 3 seconds. Nothing here
    /// arms, serves, or alters the pipeline.
    func runRuntimeTraceCheck(viewModel: BrowserViewModel) async {
        guard !isRunningRuntimeCheck else { return }
        isRunningRuntimeCheck = true
        defer { isRunningRuntimeCheck = false }
        logEvent(category: .probe, severity: .info, message: "Runtime trace check started")

        // Harvest the freshest constraint-log rows before reading them (a
        // no-op when the log switch is off or no page is open).
        await Self.harvestConstraintLogs(viewModel: viewModel)
        let entries = viewModel.constraintLog.entries

        // 1. Native path absence.
        let nativeCheck = LiveLinkRuntimeCheck.nativePathAbsence(
            entries: entries,
            isProfileActive: viewModel.activeProfile != nil
        )

        // 2. Served-gum span.
        let spanCheck = LiveLinkRuntimeCheck.servedGumSpan(entries: entries)

        // 3. Watchdog live state: traced ticks plus the most recent tick's
        // verdict, judged only past the warm-up grace.
        let watchdogLines = viewModel.pipelineLog.traces
            .filter { $0.message.hasPrefix("watchdog:") }
            .map(\.message)
        let currentDrop: Bool? = {
            guard viewModel.isMediaActive, viewModel.hasSource,
                  let health = viewModel.lastHealth, health.feedActive else { return nil }
            if health.liveFeed { return false }
            if let arrived = viewModel.pageArrivedAt,
               Date().timeIntervalSince(arrived) < BrowserViewModel.pageWarmupGrace { return nil }
            return true
        }()
        let watchdogCheck = LiveLinkRuntimeCheck.watchdogLive(
            traceLines: watchdogLines, currentDrop: currentDrop)

        // 4. rVFC cadence on the open page (3 s; no page/video → no data).
        let measurement = await Self.measureCadence(viewModel: viewModel)
        let cadenceCheck = LiveLinkRuntimeCheck.cadence(fromMeasurement: measurement)
        let ladderCheck = LiveLinkRuntimeCheck.screenLadder(fromMeasurement: measurement)
        let hiddenCheck = LiveLinkRuntimeCheck.hiddenSurvival(fromMeasurement: measurement)
        let agreeCheck = LiveLinkRuntimeCheck.frameDetailAgreement(fromMeasurement: measurement)
        let pictureCheck = PictureGuard.check(events: viewModel.pictureEvents)

        let report = LiveLinkRuntimeCheckReport(
            ranAt: Date(),
            checks: [nativeCheck, spanCheck, watchdogCheck, cadenceCheck, ladderCheck, hiddenCheck, agreeCheck, pictureCheck],
            timing: LiveLinkRuntimeCheckReport.Timing(measurementJSON: measurement)
        )
        lastRuntimeCheckReport = report
        let failed = report.checks.filter { $0.outcome == .fail }.count
        logEvent(
            category: .probe,
            severity: failed > 0 ? .error : .ok,
            message: failed > 0
                ? "Runtime trace check: \(failed) failed"
                : "Runtime trace check passed",
            detail: report.checks.map { "\($0.title): \($0.outcome.rawValue)" }.joined(separator: " · ")
        )
    }

    /// One completion, however the wait ends. The web view callback and the
    /// timeout race both funnel through it.
    private nonisolated final class OnceBox: @unchecked Sendable {
        private var claimed = false
        private let lock = NSLock()
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }

    private static func harvestConstraintLogs(viewModel: BrowserViewModel) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            viewModel.fetchConstraintLogs { continuation.resume() }
        }
    }

    /// Resolves with the page's JSON cadence measurement, or nil when the
    /// page never answered (the script's own 6 s timeout guards first).
    private static func measureCadence(viewModel: BrowserViewModel) async -> String? {
        guard let webView = viewModel.webView else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let box = OnceBox()
            func finish(_ value: String?) {
                guard box.claim() else { return }
                continuation.resume(returning: value)
            }
            webView.evaluateJavaScript(Self.cadenceMeasurementJS) { result, _ in
                finish(result as? String)
            }
            Task {
                try? await Task.sleep(for: .seconds(8))
                finish(nil)
            }
        }
    }

    /// The 3-second rVFC cadence measurement run on the open page. Resolves
    /// with compact JSON: {frames, mean, min, max} or {reason}.
    private static let cadenceMeasurementJS = """
    (function(){
    return new Promise(function(resolve){
    try{
    var vids=document.querySelectorAll('video');
    var v=null;
    for(var i=0;i<vids.length;i++){if(!vids[i].paused&&vids[i].readyState>=2){v=vids[i];break;}}
    if(!v){resolve(JSON.stringify({reason:'no-live-video'}));return;}
    if(!v.requestVideoFrameCallback){resolve(JSON.stringify({reason:'no-rvfc'}));return;}
    var K=Symbol.for('vq');
    var hs=window[K];
    if(!hs){
      hs=window[K]={last:null,at:0};
      document.addEventListener('visibilitychange',function(){
        if(document.visibilityState==='hidden'){hs.at=performance.now();return;}
        if(!hs.at)return;
        var back=performance.now();var hidMs=Math.round(back-hs.at);hs.at=0;
        var rec={ms:hidMs,resume:-1};hs.last=rec;
        var vv=null;var vl=document.querySelectorAll('video');
        for(var j=0;j<vl.length;j++){if(vl[j].readyState>=2){vv=vl[j];break;}}
        if(vv&&vv.requestVideoFrameCallback){vv.requestVideoFrameCallback(function(){rec.resume=Math.round(performance.now()-back);});}
      },true);
    }
    var t0=performance.now();var last=0;var deltas=[];var frames=0;
    var lastMt=-1,lastPf=-1,mtd=[],pfRising=true;
    var step=function(now,meta){
      frames++;
      if(last>0){deltas.push(now-last);}
      last=now;
      if(meta){
        if(lastMt>=0&&meta.mediaTime>lastMt){mtd.push((meta.mediaTime-lastMt)*1000);}
        if(lastPf>=0&&!(meta.presentedFrames>lastPf))pfRising=false;
        lastMt=meta.mediaTime;lastPf=meta.presentedFrames;
      }
      if(now-t0<3000){v.requestVideoFrameCallback(step);}else{
        var mean=0;for(var d=0;d<deltas.length;d++){mean+=deltas[d];}
        mean=deltas.length?mean/deltas.length:0;
        var mn=1e9,mx=0;
        for(var e=0;e<deltas.length;e++){if(deltas[e]<mn)mn=deltas[e];if(deltas[e]>mx)mx=deltas[e];}
        var mm=0;for(var a=0;a<mtd.length;a++){mm+=mtd[a];}mm=mtd.length?mm/mtd.length:0;
        var sd=0;for(var b=0;b<mtd.length;b++){sd+=(mtd[b]-mm)*(mtd[b]-mm);}sd=mtd.length?Math.sqrt(sd/mtd.length):0;
        var pq=null;try{pq=v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():null;}catch(x){}
        var oc=0;for(var c=0;c<mtd.length;c++){var q=mtd[c]/16.667;var r=Math.abs(q-Math.round(q))*16.667;if(r<=1)oc++;}
        resolve(JSON.stringify({frames:frames,mean:mean,min:mn,max:mx,mtMean:mm,mtSd:sd,pfRising:pfRising,gaps:mtd.length,onComb:oc,hidden:hs.last,dropped:pq?pq.droppedVideoFrames:null,total:pq?pq.totalVideoFrames:null}));
      }
    };
    v.requestVideoFrameCallback(step);
    setTimeout(function(){resolve(JSON.stringify({reason:'timeout'}));},6000);
    }catch(err){resolve(JSON.stringify({reason:'error'}));}
    });
    })();
    """
}

// MARK: - End-to-End Probe Runner

extension FaceTrackingController {
    /// Runs the one-tap end-to-end probe from the Live Link tab. Enables Bench
    /// Test Mode when no feed is open, then checks listener bind, loopback UDP
    /// RTT, face-rig mapping, synthetic render timing, and frame-server
    /// readiness. Every measured value is real; anything absent reads as a
    /// warning, never a guess.
    func runEndToEndProbe(viewModel: BrowserViewModel) async {
        guard !isRunningProbe else { return }
        isRunningProbe = true
        defer { isRunningProbe = false }

        var steps: [LiveLinkProbeReport.Step] = []
        logEvent(category: .probe, severity: .info, message: "End-to-end probe started")

        // 1. Open the gate: bench mode holds the source without a page feed.
        if !isAllowedToRun {
            if mode != .secondPhone { mode = .secondPhone }
            if !isBenchModeEnabled { isBenchModeEnabled = true }
            if !isEnabled { isEnabled = true }
        }
        let gateOpen = await waitUntil(timeout: 4) { self.isAllowedToRun }
        steps.append(.init(
            id: "gate",
            title: "Lifecycle gate (bench mode)",
            passed: gateOpen,
            warning: false,
            detail: gateOpen
                ? "Gate open with bench test mode; source running."
                : "Gate did not open within 4 s — check Living Stills availability and foreground state."
        ))

        // 2. Listener & Bonjour bind.
        let bound = await waitUntil(timeout: 4) { self.isListenerOpen }
        steps.append(.init(
            id: "listener",
            title: "UDP listener & Bonjour bind",
            passed: bound,
            warning: false,
            detail: bound
                ? "Listening on port \(port); Bonjour \(LiveLinkListener.bonjourServiceType) \(isBonjourAdvertising ? "advertising" : "pending")."
                : "Listener did not bind on port \(port) within 4 s."
        ))

        // 3. Loopback UDP self-test with RTT.
        if bound {
            sendSelfTest()
            let result = await waitUntil(timeout: 3) { self.selfTestState == .passed || self.selfTestState == .failed }
            let passed = result && selfTestState == .passed
            steps.append(.init(
                id: "loopback",
                title: "Loopback UDP packet",
                passed: passed,
                warning: false,
                detail: passed
                    ? (selfTestLatencyMs.map { String(format: "Round trip %.2f ms", $0) } ?? "Packet returned.")
                    : "No loopback packet returned within 3 s."
            ))
        } else {
            steps.append(.init(
                id: "loopback", title: "Loopback UDP packet",
                passed: false, warning: false,
                detail: "Skipped — the listener never bound."
            ))
        }

        // 4. Face rig: the live target when one exists, synthetic otherwise.
        var probeImage: UIImage?
        var probeRig: FaceRig?
        if let still = viewModel.activeLivingStill {
            probeImage = still.image
            probeRig = viewModel.frameCache.rig(for: still.image)
        }
        let rigIsSynthetic = probeRig == nil
        if probeRig == nil {
            probeImage = Self.syntheticProbeImage()
            probeRig = Self.syntheticProbeRig()
        }
        if let image = probeImage, let rig = probeRig {
            let clock = ContinuousClock()
            let t0 = clock.now
            let drive = StillRetarget.drive(
                rig: rig, live: Self.probePose(), strength: 1, headPosePresent: true
            )
            let rendered = StillRenderer.jpeg(image: image, drive: drive, rig: rig)
            let renderMs: Double = {
                let d = clock.now - t0
                return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            }()
            if let data = rendered, !data.isEmpty {
                steps.append(.init(
                    id: "render",
                    title: rigIsSynthetic ? "Renderer (synthetic rig)" : "Renderer (live still)",
                    passed: true,
                    warning: rigIsSynthetic,
                    detail: String(format: "%@ warp + JPEG %@ in %.2f ms (%d B)",
                                   StillRenderer.activeBackendName,
                                   rigIsSynthetic ? "on synthetic face" : "on the still",
                                   renderMs, data.count)
                ))
            } else {
                steps.append(.init(
                    id: "render", title: "Renderer",
                    passed: false, warning: false,
                    detail: "Render produced no JPEG data."
                ))
            }
        } else {
            steps.append(.init(
                id: "render", title: "Renderer",
                passed: false, warning: false,
                detail: "Could not build even a synthetic rig — FaceRigBuilder failed."
            ))
        }

        // 5. Frame server readiness.
        let serverPort = viewModel.livingStillTelemetry.frameServerPort
        steps.append(.init(
            id: "delivery",
            title: "Loopback frame server",
            passed: serverPort != nil,
            warning: serverPort == nil,
            detail: serverPort.map { "HTTP server ready on 127.0.0.1:\($0)." }
                ?? "Not bound — the server starts with the living-still draw (warned, not failed)."
        ))

        let allPassed = steps.allSatisfy(\.passed)
        let renderMsStep = steps.first { $0.id == "render" }
        let renderMs: Double? = renderMsStep.flatMap { step in
            // Pull the measured render time back out of the step's detail line.
            step.detail.range(of: "in ").flatMap {
                Double(step.detail[$0.upperBound...].split(separator: " ").first ?? "")
            }
        }
        let jpegBytes = renderMsStep.flatMap { step in
            step.detail.range(of: "(").flatMap {
                Int(step.detail[$0.upperBound...].split(separator: " ").first ?? "")
            }
        }
        let report = LiveLinkProbeReport(
            ranAt: Date(),
            passed: allPassed,
            summary: allPassed
                ? "All \(steps.count) probe steps passed."
                : "\(steps.filter { !$0.passed }.count) of \(steps.count) probe steps failed.",
            loopbackRttMs: selfTestLatencyMs,
            syntheticRenderMs: renderMs,
            syntheticJpegBytes: jpegBytes,
            frameServerPort: serverPort,
            steps: steps
        )
        lastProbeReport = report
        logEvent(
            category: .probe,
            severity: allPassed ? .ok : .error,
            message: allPassed ? "End-to-end probe passed" : "End-to-end probe failed",
            detail: report.summary
        )
    }

    /// Busy-waits (yielding) until `condition` holds or `timeout` elapses.
    private func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// A small solid picture for the synthetic render probe.
    private static func syntheticProbeImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { _ in
            UIColor.systemPink.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }
    }

    /// A front-facing synthetic face, the same shape the rig tests build.
    private static func syntheticProbeRig() -> FaceRig? {
        func points(_ pairs: [(CGFloat, CGFloat)]) -> [CGPoint] {
            pairs.map { CGPoint(x: $0.0, y: $0.1) }
        }
        let face = MappedFace(
            id: 0,
            bounds: CGRect(x: 0.26, y: 0.22, width: 0.48, height: 0.56),
            roll: 0, yaw: 0, pitch: 0,
            confidence: 0.95,
            regions: [
                .leftEye: FaceSample(points: points([(0.58, 0.38), (0.66, 0.38), (0.62, 0.36), (0.62, 0.40)]), confidence: 0.9),
                .rightEye: FaceSample(points: points([(0.34, 0.38), (0.42, 0.38), (0.38, 0.36), (0.38, 0.40)]), confidence: 0.9),
                .leftPupil: FaceSample(points: [CGPoint(x: 0.62, y: 0.38)], confidence: 0.9),
                .rightPupil: FaceSample(points: [CGPoint(x: 0.38, y: 0.38)], confidence: 0.9),
                .leftEyebrow: FaceSample(points: points([(0.56, 0.30), (0.62, 0.29), (0.68, 0.31)]), confidence: 0.8),
                .rightEyebrow: FaceSample(points: points([(0.32, 0.31), (0.38, 0.29), (0.44, 0.30)]), confidence: 0.8),
                .nose: FaceSample(points: points([(0.50, 0.48), (0.50, 0.56)]), confidence: 0.8),
                .outerLips: FaceSample(points: points([(0.42, 0.66), (0.50, 0.64), (0.58, 0.66), (0.50, 0.70)]), confidence: 0.9),
                .innerLips: FaceSample(points: points([(0.46, 0.66), (0.54, 0.66), (0.50, 0.68)]), confidence: 0.8),
                .faceContour: FaceSample(points: points([
                    (0.28, 0.42), (0.30, 0.62), (0.40, 0.78), (0.50, 0.84), (0.60, 0.78), (0.70, 0.62), (0.72, 0.42)
                ]), confidence: 0.9),
            ]
        )
        return FaceRigBuilder.build(from: face, wearsGlasses: false, teethVisible: false)
    }

    /// A small, non-neutral pose so the synthetic warp actually moves pixels.
    private static func probePose() -> FacePose {
        var pose = FacePose.neutral
        pose.hasFace = true
        pose[.jawOpen] = 0.35
        pose[.mouthSmileLeft] = 0.4
        pose[.mouthSmileRight] = 0.4
        return pose
    }
}
