import Foundation
import UIKit

// MARK: - Local Network Permission State

/// What the Bonjour permission probe (`_facelive-listen._udp`) and UDP listener
/// know about iOS Local Network authorization for this app.
nonisolated enum LiveLinkLocalNetworkPermissionState: String, Codable, Sendable, Equatable {
    case unknown = "Not probed yet"
    case prompting = "Waiting for iOS Local Network permission…"
    case granted = "Allowed (Bonjour browse ready)"
    case denied = "Denied in iOS Settings (PolicyDenied -65570)"
    case failed = "Bonjour browse failed"

    var isHealthy: Bool { self == .granted }
    var isDenied: Bool { self == .denied }
}

// MARK: - Wire-Level Packet Metadata

/// Wire-level facts extracted from the most recent valid `LiveLinkFacePacket`
/// datagram before pose conversion.
nonisolated struct LiveLinkPacketWireMetadata: Codable, Sendable, Equatable {
    var layout: String
    var byteCount: Int
    var version: UInt8
    var deviceID: String
    var subjectName: String
    var frameNumber: Int32
    var subFrame: Float
    var frameRateNumerator: Int32
    var frameRateDenominator: Int32
    var nominalFps: Double?
    var describesFace: Bool
    var includesHeadPose: Bool
    var remoteEndpoint: String?

    init(
        layout: String,
        byteCount: Int,
        version: UInt8,
        deviceID: String,
        subjectName: String,
        frameNumber: Int32,
        subFrame: Float,
        frameRateNumerator: Int32,
        frameRateDenominator: Int32,
        nominalFps: Double?,
        describesFace: Bool,
        includesHeadPose: Bool,
        remoteEndpoint: String? = nil
    ) {
        self.layout = layout
        self.byteCount = byteCount
        self.version = version
        self.deviceID = deviceID
        self.subjectName = subjectName
        self.frameNumber = frameNumber
        self.subFrame = subFrame
        self.frameRateNumerator = frameRateNumerator
        self.frameRateDenominator = frameRateDenominator
        self.nominalFps = nominalFps
        self.describesFace = describesFace
        self.includesHeadPose = includesHeadPose
        self.remoteEndpoint = remoteEndpoint
    }
}

// MARK: - Living Still Render & Server Telemetry

/// Real-time telemetry from `LivingStillDriver`, `StillRenderer`,
/// `StillFrameServer`, and `StillDelivery`.
nonisolated struct LivingStillRenderTelemetry: Codable, Sendable, Equatable {
    var isDriverRunning: Bool
    var isFeedingPage: Bool
    var gateReason: String
    var renderBackend: String
    var longSideCap: Int
    var renderedFrames: Int
    var drawFps: Double
    var lastRenderMs: Double?
    var avgRenderMs: Double?
    var maxRenderMs: Double?
    var lastJpegBytes: Int?
    var frameServerPort: UInt16?
    var frameServerHasClient: Bool
    var frameServerClientCount: Int
    var framesServedToPage: Int
    var isWebViewAttached: Bool
    var lastAttachResult: String?
    var lastFeedPollAnswer: String?
    var feedPollMisses: Int

    init(
        isDriverRunning: Bool = false,
        isFeedingPage: Bool = false,
        gateReason: String = "not timed",
        renderBackend: String = "not timed",
        longSideCap: Int = StillRetarget.maxLongSide,
        renderedFrames: Int = 0,
        drawFps: Double = 0,
        lastRenderMs: Double? = nil,
        avgRenderMs: Double? = nil,
        maxRenderMs: Double? = nil,
        lastJpegBytes: Int? = nil,
        frameServerPort: UInt16? = nil,
        frameServerHasClient: Bool = false,
        frameServerClientCount: Int = 0,
        framesServedToPage: Int = 0,
        isWebViewAttached: Bool = false,
        lastAttachResult: String? = nil,
        lastFeedPollAnswer: String? = nil,
        feedPollMisses: Int = 0
    ) {
        self.isDriverRunning = isDriverRunning
        self.isFeedingPage = isFeedingPage
        self.gateReason = gateReason
        self.renderBackend = renderBackend
        self.longSideCap = longSideCap
        self.renderedFrames = renderedFrames
        self.drawFps = drawFps
        self.lastRenderMs = lastRenderMs
        self.avgRenderMs = avgRenderMs
        self.maxRenderMs = maxRenderMs
        self.lastJpegBytes = lastJpegBytes
        self.frameServerPort = frameServerPort
        self.frameServerHasClient = frameServerHasClient
        self.frameServerClientCount = frameServerClientCount
        self.framesServedToPage = framesServedToPage
        self.isWebViewAttached = isWebViewAttached
        self.lastAttachResult = lastAttachResult
        self.lastFeedPollAnswer = lastFeedPollAnswer
        self.feedPollMisses = feedPollMisses
    }

    static let empty = LivingStillRenderTelemetry()
}

// MARK: - Timestamped Live Link Debug Event

/// One timestamped event in the Live Link & Living Still ring buffer.
nonisolated struct LiveLinkDebugEvent: Identifiable, Codable, Sendable, Equatable {
    nonisolated enum Category: String, Codable, Sendable, CaseIterable {
        case lifecycle = "Gate"
        case network = "Network"
        case packet = "Packet"
        case pose = "Pose"
        case rig = "Rig"
        case renderer = "Render"
        case probe = "Probe"
    }

    nonisolated enum Severity: String, Codable, Sendable, CaseIterable {
        case info = "INFO"
        case ok = "OK"
        case warning = "WARN"
        case error = "ERR"
    }

    var id: UUID
    var timestamp: Date
    var category: Category
    var severity: Severity
    var message: String
    var detail: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: Category,
        severity: Severity,
        message: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.severity = severity
        self.message = message
        self.detail = detail
    }
}

// MARK: - 7-Stage Pipeline Inspector

/// One of the 7 end-to-end stages in the Live Link + Living Still troubleshooting
/// inspector.
nonisolated struct LiveLinkTroubleshootingStage: Identifiable, Codable, Sendable, Equatable {
    nonisolated enum StageID: String, Codable, Sendable, CaseIterable {
        case gate
        case network
        case decoder
        case pose
        case rig
        case renderer
        case delivery
    }

    nonisolated enum Status: String, Codable, Sendable, Equatable {
        case healthy = "PASS"
        case warning = "WARN"
        case blocked = "BLOCKED"
        case failed = "FAIL"
        case standby = "STANDBY"
    }

    nonisolated struct Metric: Codable, Sendable, Equatable {
        var label: String
        var value: String
    }

    var id: StageID
    var number: Int
    var title: String
    var status: Status
    var headline: String
    var metrics: [Metric]
    var remediation: String?
}

// MARK: - Interactive Probe Report

/// Result of running the one-tap end-to-end Live Link & Living Still probe.
nonisolated struct LiveLinkProbeReport: Codable, Sendable, Equatable {
    nonisolated struct Step: Identifiable, Codable, Sendable, Equatable {
        var id: String
        var title: String
        var passed: Bool
        var warning: Bool
        var detail: String

        init(id: String, title: String, passed: Bool, warning: Bool = false, detail: String) {
            self.id = id
            self.title = title
            self.passed = passed
            self.warning = warning
            self.detail = detail
        }
    }

    var ranAt: Date
    var passed: Bool
    var summary: String
    var loopbackRttMs: Double?
    var syntheticRenderMs: Double?
    var syntheticJpegBytes: Int?
    var frameServerPort: UInt16?
    var steps: [Step]
}

// MARK: - Runtime Trace Check Report

/// Result of the four runtime-trace spot-checks — the remediation guarantees
/// only a live trace can prove. Every check reports PASS, FAIL, or NO DATA;
/// nothing is ever judged from missing evidence (the honesty rule).
nonisolated struct LiveLinkRuntimeCheckReport: Codable, Sendable, Equatable {
    nonisolated enum Outcome: String, Codable, Sendable {
        case pass = "PASS"
        case fail = "FAIL"
        case noData = "NO DATA"
    }

    nonisolated struct Check: Identifiable, Codable, Sendable, Equatable {
        var id: String
        var title: String
        var outcome: Outcome
        var detail: String

        init(id: String, title: String, outcome: Outcome, detail: String) {
            self.id = id
            self.title = title
            self.outcome = outcome
            self.detail = detail
        }
    }

    /// Measured delivery timing from the open page, for the export. Every
    /// field is nil when the page did not measure it.
    nonisolated struct Timing: Codable, Sendable, Equatable {
        var meanGapMs: Double?
        var minGapMs: Double?
        var maxGapMs: Double?
        var mediaClockSdMs: Double?
        var gaps: Int?
        var onScreenTick: Int?
        var droppedFrames: Int?
        var totalFrames: Int?
        var hiddenMs: Int?
        var hiddenResumeMs: Int?

        init(measurementJSON raw: String?) {
            guard let raw, let data = raw.data(using: .utf8),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            func num(_ k: String) -> NSNumber? { d[k] as? NSNumber }
            meanGapMs = num("mean")?.doubleValue
            minGapMs = num("min")?.doubleValue
            maxGapMs = num("max")?.doubleValue
            mediaClockSdMs = num("mtSd")?.doubleValue
            gaps = num("gaps")?.intValue
            onScreenTick = num("onComb")?.intValue
            droppedFrames = num("dropped")?.intValue
            totalFrames = num("total")?.intValue
            if let h = d["hidden"] as? [String: Any] {
                hiddenMs = (h["ms"] as? NSNumber)?.intValue
                hiddenResumeMs = (h["resume"] as? NSNumber)?.intValue
            }
        }

        var lines: [String] {
            func ms(_ v: Double?) -> String { v.map { String(format: "%.1f ms", $0) } ?? "not timed" }
            func int(_ v: Int?) -> String { v.map(String.init) ?? "no data" }
            let spread: String = {
                guard let g = gaps, let o = onScreenTick, g > 0 else { return "no data" }
                return "\(o)/\(g) (\(Int((Double(o) / Double(g) * 100).rounded()))%)"
            }()
            let hidden: String = {
                guard let h = hiddenMs else { return "no data" }
                guard let r = hiddenResumeMs, r >= 0 else { return "hidden \(h) ms, never resumed" }
                return "hidden \(h) ms, resumed in \(r) ms"
            }()
            return [
                "  Delivery gap: mean \(ms(meanGapMs)), min \(ms(minGapMs)), max \(ms(maxGapMs))",
                "  Media-clock spread (sd): \(ms(mediaClockSdMs))",
                "  Gaps on a screen tick: \(spread)",
                "  Dropped frames: \(int(droppedFrames)) of \(int(totalFrames))",
                "  Hidden-page survival: \(hidden)"
            ]
        }
    }

    var ranAt: Date
    var checks: [Check]
    var timing: Timing? = nil

    /// True when nothing failed. A NO DATA check is unproven, not broken, so
    /// it does not fail the run — its detail line says what is missing.
    var passed: Bool { checks.allSatisfy { $0.outcome != .fail } }

    var summary: String {
        let failed = checks.filter { $0.outcome == .fail }.count
        let unproven = checks.filter { $0.outcome == .noData }.count
        if failed == 0 && unproven == 0 { return "All \(checks.count) runtime checks passed." }
        var parts: [String] = []
        if failed > 0 { parts.append("\(failed) failed") }
        if unproven > 0 { parts.append("\(unproven) without data") }
        return "\(checks.count - failed - unproven)/\(checks.count) checks pass — \(parts.joined(separator: ", "))."
    }
}

// MARK: - Unified Snapshot for UI & Debug Bundle

/// Complete end-to-end diagnostic snapshot of the Live Link & Living Still
/// system at a point in time.
nonisolated struct LiveLinkDiagnosticsSnapshot: Codable, Sendable, Equatable {
    var capturedAt: Date
    var mode: String
    var trackingState: String
    var statusLabel: String
    var isEnabled: Bool
    var isBenchModeEnabled: Bool
    var stillOnActiveFeed: Bool
    var isForeground: Bool
    var isCameraNeededElsewhere: Bool
    var isAllowedToRun: Bool

    // Network & Listener
    var port: UInt16
    var isListenerOpen: Bool
    var isBonjourAdvertising: Bool
    var localNetworkPermission: String
    var localAddresses: [String]
    var activeFlowCount: Int
    var lastSenderEndpoint: String
    var selfTestState: String
    var selfTestLatencyMs: String

    // Wire & Decoder
    var rawDatagramsReceived: Int
    var acceptedPacketCount: Int
    var lockedSenderName: String
    var lastRejectedSenderName: String
    var lastPacketLayout: String
    var lastDatagramBytes: String
    var lastSenderDeviceID: String
    var lastSenderNominalFps: String
    var lastFrameNumber: String
    var packetRateHz: String
    var packetLossPercent: String
    var packetJitterMs: String
    var lastPacketAge: String
    var packetRejectionsSummary: String
    var lastRejectionDetail: String

    // Pose & Expression Engine
    var readingsPerSecond: Int
    var hasLiveFace: Bool
    var isExpressionOnly: Bool
    var senderClockAnchored: Bool
    var senderClockReanchors: Int
    var neutralBaselineCalibrated: Bool
    var outputMode: String
    var activeExpressionPump: String
    var peakChannelsSummary: String

    // Photo Rig & Memory
    var targetSlotDescription: String
    var targetPhotoDimensions: String
    var faceRigStatus: String
    var faceRigHandleCount: Int
    var faceRigNudgeCount: Int
    var livingStrengthPercent: String

    // Renderer & Loopback Server
    var renderTelemetry: LivingStillRenderTelemetry
    var stages: [LiveLinkTroubleshootingStage]
    var lastProbeReport: LiveLinkProbeReport?
    /// Most recent runtime-trace check (the four remediation spot-checks).
    /// Optional with a default so bundles from older builds still decode.
    var runtimeCheck: LiveLinkRuntimeCheckReport? = nil
    var recentEvents: [LiveLinkDebugEvent]
    /// Picture guard recoveries this session (detected black/stalled boxes).
    var pictureRecovery: [PictureGuard.Event] = []

    /// Plain-text report for clipboard copy and human inspection.
    func formattedReport() -> String {
        var lines: [String] = []
        let iso = ISO8601DateFormatter()
        lines.append("=== KWHYCEE LIVE LINK & LIVING STILL DIAGNOSTICS ===")
        lines.append("Captured: \(iso.string(from: capturedAt))")
        lines.append("Mode: \(mode) | State: \(trackingState) (\(statusLabel))")
        lines.append("Gate: isAllowedToRun=\(isAllowedToRun) (enabled=\(isEnabled), stillOnFeed=\(stillOnActiveFeed), benchMode=\(isBenchModeEnabled), foreground=\(isForeground), cameraHeldElsewhere=\(isCameraNeededElsewhere))")
        lines.append("")
        lines.append("--- 7-STAGE PIPELINE CHECKLIST ---")
        for stage in stages {
            lines.append("[\(stage.status.rawValue)] Stage \(stage.number) · \(stage.title): \(stage.headline)")
            let metricText = stage.metrics.map { "\($0.label)=\($0.value)" }.joined(separator: " | ")
            if !metricText.isEmpty {
                lines.append("    \(metricText)")
            }
            if let fix = stage.remediation {
                lines.append("    -> Action: \(fix)")
            }
        }
        lines.append("")
        lines.append("--- NETWORK & WIRE TELEMETRY ---")
        lines.append("UDP Port: \(port) | Listener Open: \(isListenerOpen) | Bonjour (_kwlink._udp): \(isBonjourAdvertising)")
        lines.append("Local Network Permission: \(localNetworkPermission)")
        lines.append("Reachable IPv4: \(localAddresses.isEmpty ? "none" : localAddresses.joined(separator: ", "))")
        lines.append("UDP Flows: \(activeFlowCount) | Last Remote Endpoint: \(lastSenderEndpoint)")
        lines.append("Self-Test: \(selfTestState) (RTT: \(selfTestLatencyMs))")
        lines.append("Datagrams: \(rawDatagramsReceived) raw / \(acceptedPacketCount) accepted | Rejections: \(packetRejectionsSummary)")
        if lastRejectionDetail != "no data" {
            lines.append("Last Rejection: \(lastRejectionDetail)")
        }
        lines.append("Wire Format: \(lastPacketLayout) | Size: \(lastDatagramBytes) | Sender FPS: \(lastSenderNominalFps) | Frame #: \(lastFrameNumber)")
        lines.append("Sender Lock: \(lockedSenderName) | Last Rejected Sender: \(lastRejectedSenderName) | Device ID: \(lastSenderDeviceID)")
        lines.append("Health: rate=\(packetRateHz), loss=\(packetLossPercent), jitter=\(packetJitterMs), lastSeen=\(lastPacketAge)")
        lines.append("")
        lines.append("--- POSE, RIG & RENDERER ---")
        lines.append("Pose Rate: \(readingsPerSecond)/s | Live Face: \(hasLiveFace) | Expression Only: \(isExpressionOnly) | Output: \(outputMode)")
        lines.append("Sender Clock: anchored=\(senderClockAnchored), reanchors=\(senderClockReanchors) | Neutral Baseline: \(neutralBaselineCalibrated ? "calibrated" : "not calibrated")")
        lines.append("Expression Pump: \(activeExpressionPump) | Peak Channels: \(peakChannelsSummary)")
        lines.append("Target Photo: \(targetSlotDescription) (\(targetPhotoDimensions)) | Rig: \(faceRigStatus) (nudges=\(faceRigNudgeCount)) | Strength: \(livingStrengthPercent)")
        lines.append("Renderer: \(renderTelemetry.renderBackend) | Cap: \(renderTelemetry.longSideCap)px | Gate: \(renderTelemetry.gateReason)")
        let avgMs = renderTelemetry.avgRenderMs.map { String(format: "%.2f ms", $0) } ?? "not timed"
        let maxMs = renderTelemetry.maxRenderMs.map { String(format: "%.2f ms", $0) } ?? "not timed"
        let jpegB = renderTelemetry.lastJpegBytes.map { "\($0) B" } ?? "not timed"
        lines.append("Render Stats: frames=\(renderTelemetry.renderedFrames), drawFps=\(String(format: "%.1f", renderTelemetry.drawFps)), avg=\(avgMs), max=\(maxMs), lastJpeg=\(jpegB)")
        let srvPort = renderTelemetry.frameServerPort.map { String($0) } ?? "not bound"
        lines.append("Frame Server: 127.0.0.1:\(srvPort) | Clients: \(renderTelemetry.frameServerClientCount) | Served Frames: \(renderTelemetry.framesServedToPage) | WebView Attached: \(renderTelemetry.isWebViewAttached) (poll=\(renderTelemetry.lastFeedPollAnswer ?? "no data"), misses=\(renderTelemetry.feedPollMisses))")
        if let probe = lastProbeReport {
            lines.append("")
            lines.append("--- LAST END-TO-END PROBE (\(probe.passed ? "PASS" : "FAIL")) ---")
            lines.append("Summary: \(probe.summary)")
            for step in probe.steps {
                lines.append("  [\(step.passed ? (step.warning ? "WARN" : "PASS") : "FAIL")] \(step.title): \(step.detail)")
            }
        }
        if let check = runtimeCheck {
            lines.append("")
            lines.append("--- LAST RUNTIME TRACE CHECK (\(check.passed ? "NO FAILURES" : "FAILURES PRESENT")) ---")
            lines.append("Summary: \(check.summary)")
            for item in check.checks {
                lines.append("  [\(item.outcome.rawValue)] \(item.title): \(item.detail)")
            }
            lines.append("")
            lines.append("--- DELIVERY TIMING ---")
            lines.append(contentsOf: (check.timing ?? .init(measurementJSON: nil)).lines)
        }
        lines.append("")
        lines.append("--- BLACK-FRAME RECOVERY (\(pictureRecovery.count)) ---")
        if pictureRecovery.isEmpty {
            lines.append("  no data (no black or stalled picture detected)")
        } else {
            for event in pictureRecovery.suffix(20) { lines.append("  " + event.line) }
        }
        if !recentEvents.isEmpty {
            lines.append("")
            lines.append("--- RECENT LIVE LINK EVENTS (\(recentEvents.count)) ---")
            for event in recentEvents.prefix(40) {
                let detailSuffix = event.detail.map { " (\($0))" } ?? ""
                lines.append("[\(iso.string(from: event.timestamp))] [\(event.severity.rawValue)] [\(event.category.rawValue)] \(event.message)\(detailSuffix)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
