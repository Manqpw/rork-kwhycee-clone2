import SwiftUI
import AVFoundation

/// Every diagnostics tool, grouped as Live pipeline / Camera & media /
/// Logs & export. Embedded in the Settings tab, which owns the scroll view
/// and navigation stack.
struct DiagnosticsView: View {
    @Environment(DeviceProfileManager.self) private var profileManager
    @Environment(FaceTrackingController.self) private var tracking
    let viewModel: BrowserViewModel
    private var diagnosticsService: DiagnosticsService { viewModel.diagnostics }
    @State private var fingerprintService = FingerprintService()
    @State private var exportService = ExportBundleService()
    @State private var selfTest = PipelineSelfTestService()
    @State private var mediaReport: MediaMetadataReport?
    @State private var conformanceScore: MediaConformanceScore?
    @State private var showFilePicker = false
    @State private var showWipeConfirm = false
    @State private var matchFacing: BrowserViewModel.CameraFacing = .back

    /// Which cards are open, remembered across launches.
    @AppStorage("settings.diagnostics.expanded") private var expandedRaw: String = "pipeline"

    /// The same live records the browser writes — never a second copy.
    private var constraintLog: ConstraintLogService { viewModel.constraintLog }
    private var siteHistory: SiteHistoryService { viewModel.siteHistory }

    private var expandedSections: Set<String> {
        Set(expandedRaw.split(separator: ",").map(String.init))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !viewModel.behavior.settings.diagnosticsRecording {
                recordingOffNote
            }
            group("Live pipeline") {
                pipelineSection
                selfTestSection
                motionMatchSection
                sessionDiagnosticsSection
                driftMonitorSection
            }
            group("Live Link & Living Still") {
                liveLinkSection
            }
            group("Camera & media") {
                cameraComparisonSection
                fingerprintSection
                metadataInspectorSection
                audioRouteSection
            }
            group("Logs & export") {
                hostTelemetrySection
                constraintLogSection
                siteHistorySection
                exportBundleSection
                wipeSection
            }
        }
    }

    private var recordingOffNote: some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording is off")
                    .font(.subheadline.weight(.semibold))
                Text("No logs, traces or history are being kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Turn On") {
                viewModel.behavior.settings.diagnosticsRecording = true
                viewModel.applyBehaviorSettings()
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .controlSize(.small)
        }
        .padding(14)
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)
            VStack(spacing: 10) {
                content()
            }
        }
    }

    private func toggleSection(_ id: String) {
        var set = expandedSections
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        expandedRaw = set.sorted().joined(separator: ",")
    }

    // MARK: - Pipeline

    private var pipelineSection: some View {
        sectionCard("Pipeline", icon: "waveform.path.ecg.rectangle", sectionID: "pipeline") {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        PipelineDot(state: viewModel.pipelineIndicator)
                        Text(viewModel.pipelineIndicator.label)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if let health = viewModel.lastHealth {
                            Text(health.hasDroppedHook ? "Hook check failed" : "Hooks intact")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("No heartbeat yet")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    injectionTimelineSection
                    Divider()
                    fpsReadoutRow
                    Divider()
                    Toggle(isOn: Binding(
                        get: { viewModel.behavior.settings.pipelineDeepTrace },
                        set: { on in
                            viewModel.behavior.settings.pipelineDeepTrace = on
                            viewModel.pipelineLog.deepTraceEnabled = viewModel.behavior.settings.isDeepTraceActive
                        }
                    )) {
                        Text("Overkill deep trace")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    .tint(.mint)
                    .frame(maxWidth: .infinity)
                    Text("Stage-by-stage: script rebuilds, heartbeat answers, Metal kernel passes, frame budgets, frame-server hand-offs. App-only — the page never sees any of it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Divider()
                    if viewModel.pipelineLog.events.isEmpty && viewModel.pipelineLog.traces.isEmpty {
                        Text("No pipeline events yet. Failures the injected pipeline swallows land here, newest first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(viewModel.pipelineLog.events.prefix(40)) { event in
                            pipelineEventRow(event)
                        }

                        if !viewModel.pipelineLog.traces.isEmpty {
                            Text("Deep trace (\(viewModel.pipelineLog.traces.count))")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            ForEach(viewModel.pipelineLog.traces.prefix(30)) { event in
                                pipelineEventRow(event)
                            }
                        }

                        Button {
                            viewModel.pipelineLog.clear()
                            viewModel.injectionTimeline.clear()
                        } label: {
                            Text("Clear")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
        }
    }

    /// The compact injection timeline: permission, camera selection, frames
    /// flowing, media swaps — oldest first, with the time each step took to
    /// arrive. A session that stalled shows exactly where it stopped.
    private var injectionTimelineSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Injection timeline")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(viewModel.injectionTimeline.events.count) steps")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if viewModel.injectionTimeline.events.isEmpty {
                Text("Each injection traces here: permission answered, camera selected, frames flowing, media swapped — with the time between steps. A session that stalled stops where it failed.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let timeline = Array(viewModel.injectionTimeline.events.suffix(12))
                ForEach(Array(timeline.enumerated()), id: \.element.id) { index, event in
                    injectionTimelineRow(
                        event,
                        delta: index > 0
                            ? event.date.timeIntervalSince(timeline[index - 1].date)
                            : nil
                    )
                }
            }
        }
    }

    private func injectionTimelineRow(_ event: InjectionStageEvent, delta: TimeInterval?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: event.stage.icon)
                .font(.caption2.weight(.bold))
                .foregroundStyle(injectionStageTint(event.stage))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(event.stage.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let delta {
                        Text(String(format: "+%.2f s", delta))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(event.date, style: .time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if !event.detail.isEmpty {
                    Text(event.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func injectionStageTint(_ stage: InjectionStageEvent.Stage) -> Color {
        switch stage {
        case .permission: .mint
        case .cameraSelected: .cyan
        case .framesFlowing: .green
        case .mediaSwapped: .orange
        }
    }

    private func pipelineEventRow(_ event: PipelineEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: pipelineEventIcon(event.kind))
                .font(.caption2.weight(.bold))
                .foregroundStyle(pipelineEventTint(event.kind))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.message)
                    .font(.caption)
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    if !event.site.isEmpty {
                        Text(event.site)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(event.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func pipelineEventIcon(_ kind: PipelineEvent.Kind) -> String {
        switch kind {
        case .error: "exclamationmark.triangle.fill"
        case .repair: "arrow.triangle.2.circlepath"
        case .info: "info.circle"
        case .trace: "terminal"
        }
    }

    private func pipelineEventTint(_ kind: PipelineEvent.Kind) -> Color {
        switch kind {
        case .error: .red
        case .repair: .orange
        case .info: .secondary
        case .trace: .mint
        }
    }

    /// The proven rates: what the draw really ran over the last two seconds,
    /// beside what the page says it is painting. "—" where a number does not
    /// exist yet, so an idle pipeline never shows a stale figure.
    private var fpsReadoutRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "gauge.with.needle")
                .font(.caption)
                .foregroundStyle(fpsReadoutTint)
            Text(fpsReadoutText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
            Spacer()
            Text("Target 30")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var fpsReadoutText: String {
        let draw = viewModel.drawFps > 0 ? String(format: "%.1f", viewModel.drawFps) : "—"
        let feed = viewModel.observedFeed?.frameRate
        let feedText = feed.map { String($0) } ?? "—"
        return "Draw \(draw) fps · Page feed \(feedText) fps"
    }

    private var fpsReadoutTint: Color {
        guard viewModel.drawFps > 0 else { return .secondary }
        return abs(viewModel.drawFps - FaceTrackingController.drawRate) <= 2 ? .green : .orange
    }

    // MARK: - Pipeline Self-Test

    /// The one-tap verdict: runs the whole injection pipeline against a quiet
    /// off-screen page and names the exact stage that breaks, so a device-only
    /// failure never needs an exported bundle to be understood.
    private var selfTestSection: some View {
        sectionCard("Pipeline Self-Test", icon: "stethoscope", sectionID: "selftest") {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: selfTestBadgeIcon)
                        .foregroundStyle(selfTestBadgeTint)
                    Text(selfTest.summaryLine)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }

                ForEach(selfTest.stages) { stage in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: stageIcon(stage.state))
                            .font(.caption)
                            .foregroundStyle(stageTint(stage.state))
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                            if !stage.detail.isEmpty {
                                Text(stage.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                }

                Button {
                    Haptics.tick()
                    Task { await selfTest.run(viewModel: viewModel) }
                } label: {
                    if selfTest.isRunning {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    } else {
                        Label("Run Self-Test", systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                            .foregroundStyle(.cyan)
                    }
                }
                .buttonStyle(.plain)
                .disabled(selfTest.isRunning)
            }
        }
    }

    // MARK: - Motion Match

    private var motionMatch: MotionMatchService { viewModel.motionMatch }

    private var motionMatchSection: some View {
        sectionCard("Motion Match", icon: "arrow.left.arrow.right.circle", sectionID: "motionmatch") {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: motionMatchBadgeIcon)
                        .foregroundStyle(motionMatchBadgeTint)
                    Text(motionMatchHeadline)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }

                if motionMatch.isRunning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(motionMatchStageText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }

                if let report = motionMatch.report {
                    ForEach(report.axes) { axis in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(axis.axis)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Image(systemName: axis.axisOK ? "checkmark.seal.fill" : "xmark.seal.fill")
                                    .font(.caption)
                                    .foregroundStyle(axis.axisOK ? Color.green : Color.red)
                            }
                            matchRow("Direction", axis.directionOK, axis.directionOK ? "Matches the real camera" : "Differs from the real camera")
                            matchRow("Distance per degree", axis.ratioOK, String(format: "real %.4f · feed %.4f · Δ %.1f%%", axis.refPxPerDeg, axis.injPxPerDeg, axis.ratioPct))
                            matchRow("Delay", axis.delayOK, String(format: "real %.0f ms · feed %.0f ms · Δ %.0f ms", axis.refDelayMs, axis.injDelayMs, axis.delayDeltaMs))
                            matchRow("Still while flat", axis.stillOK, String(format: "real %.2f px · feed %.2f px", axis.refStillMaxPx, axis.injStillMaxPx))
                            matchRow("Follows the sensor", axis.traceOK, String(format: "real %.3f · feed %.3f", axis.refTraceR, axis.injTraceR))
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                    }
                }

                if !motionMatch.isRunning {
                    if motionMatch.report == nil {
                        Text("About 25 seconds. Keep the phone flat on a table for the still parts, then wave it gently. A site with an injected still must be running for the second pass.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Camera", selection: $matchFacing) {
                        Text("Back").tag(BrowserViewModel.CameraFacing.back)
                        Text("Front").tag(BrowserViewModel.CameraFacing.front)
                    }
                    .pickerStyle(.segmented)

                    Button {
                        Haptics.tick()
                        motionMatch.webView = viewModel.webView
                        Task { await motionMatch.start(facing: matchFacing) }
                    } label: {
                        Label("Run Motion Match", systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                            .foregroundStyle(.cyan)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var motionMatchHeadline: String {
        if let report = motionMatch.report { return report.summary }
        if motionMatch.isRunning { return "Running…" }
        if case .failed(let why) = motionMatch.stage { return why }
        return "Not run yet"
    }

    private var motionMatchStageText: String {
        switch motionMatch.stage {
        case .refStill(let n): "Real camera · keep it flat on the table — \(n)s"
        case .refWave(let n): "Real camera · wave it gently — \(n)s"
        case .injStill(let n): "Injected feed · keep it flat — \(n)s"
        case .injWave(let n): "Injected feed · wave it gently — \(n)s"
        case .analyzing: "Comparing the traces…"
        default: "…"
        }
    }

    private var motionMatchBadgeIcon: String {
        if motionMatch.isRunning { return "hourglass" }
        guard let report = motionMatch.report else { return "arrow.left.arrow.right.circle" }
        return report.passed ? "checkmark.seal.fill" : "xmark.seal.fill"
    }

    private var motionMatchBadgeTint: Color {
        if motionMatch.isRunning { return .cyan }
        guard let report = motionMatch.report else { return .secondary }
        return report.passed ? .green : .red
    }

    private func matchRow(_ label: String, _ ok: Bool, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(ok ? Color.green : Color.red)
                .frame(width: 14)
            Text(label)
                .font(.caption.weight(.medium))
            Spacer()
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var selfTestBadgeIcon: String {
        let counted = selfTest.stages.filter { $0.state != .skipped }
        if selfTest.isRunning { return "hourglass" }
        if counted.contains(where: { $0.state == .fail }) { return "xmark.seal.fill" }
        if !counted.isEmpty && counted.allSatisfy({ $0.state == .pass }) { return "checkmark.seal.fill" }
        return "waveform.path.ecg.rectangle"
    }

    private var selfTestBadgeTint: Color {
        let counted = selfTest.stages.filter { $0.state != .skipped }
        if selfTest.isRunning { return .cyan }
        if counted.contains(where: { $0.state == .fail }) { return .red }
        if !counted.isEmpty && counted.allSatisfy({ $0.state == .pass }) { return .green }
        return .secondary
    }

    private func stageIcon(_ state: PipelineSelfTestService.Stage.State) -> String {
        switch state {
        case .pending, .running: "circle.dashed"
        case .pass: "checkmark.circle.fill"
        case .fail: "xmark.circle.fill"
        case .skipped: "minus.circle"
        }
    }

    private func stageTint(_ state: PipelineSelfTestService.Stage.State) -> Color {
        switch state {
        case .pending, .running: .gray
        case .pass: .green
        case .fail: .red
        case .skipped: .gray
        }
    }

    // MARK: - Session Diagnostics

    private var sessionDiagnosticsSection: some View {
        sectionCard("Session Diagnostics", icon: "waveform.badge.magnifyingglass", sectionID: "session") {
            if let diag = diagnosticsService.liveDiagnostics {
                VStack(spacing: 8) {
                    diagRow("Resolution", "\(diag.activeWidth)×\(diag.activeHeight)")
                    diagRow("Aspect Ratio", diag.aspectRatio)
                    diagRow("FPS", String(format: "%.1f", diag.fps))
                    diagRow("Color Space", diag.colorSpace)
                    diagRow("Orientation", diag.orientation)
                    diagRow("Mirrored", diag.isMirrored.map { $0 ? "Yes" : "No" } ?? "Not measured")
                    diagRow("HDR", diag.isHDR ? "Enabled" : "Disabled")
                    diagRow("Stabilization", diag.stabilizationMode)
                }
            } else {
                ContentUnavailableView {
                    Label("No Active Session", systemImage: "video.slash")
                        .font(.subheadline)
                } description: {
                    Text("Start a live feed on a site, then capture.")
                        .font(.caption)
                } actions: {
                    if let feed = viewModel.observedFeed {
                        Button("Capture Now") {
                            diagnosticsService.captureFeedDiagnostics(feed: feed, measuredFps: viewModel.drawFps, framesMirrored: false)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .frame(minHeight: 100)
            }
        }
    }

    // MARK: - Camera Comparison

    private var cameraComparisonSection: some View {
        sectionCard("Camera Comparison", icon: "camera.on.rectangle", sectionID: "camera") {
            if let profile = profileManager.activeProfile,
               let front = profile.frontCamera,
               let back = profile.backCamera {
                VStack(spacing: 0) {
                    comparisonHeader
                    Divider().padding(.vertical, 6)
                    comparisonRow("Resolution", "\(front.activeWidth)×\(front.activeHeight)", "\(back.activeWidth)×\(back.activeHeight)")
                    comparisonRow("Frame Rate", "\(Int(front.activeFrameRate)) fps", "\(Int(back.activeFrameRate)) fps")
                    comparisonRow("Codec", front.testClipCodec ?? "—", back.testClipCodec ?? "—")
                    comparisonRow("Bitrate", formatBitrate(front.testClipBitrate), formatBitrate(back.testClipBitrate))
                    comparisonRow("Color Space", front.activeColorSpace ?? "—", back.activeColorSpace ?? "—")
                    if let frontFOV = front.supportedFormats.first?.videoFieldOfView,
                       let backFOV = back.supportedFormats.first?.videoFieldOfView {
                        comparisonRow("FOV", String(format: "%.0f°", frontFOV), String(format: "%.0f°", backFOV))
                    }
                }
            } else {
                Text("Requires a profile with front and back cameras.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }
        }
    }

    private var comparisonHeader: some View {
        HStack {
            Text("")
                .frame(width: 80, alignment: .leading)
            Spacer()
            Text("Front")
                .font(.caption.weight(.bold))
                .foregroundStyle(.cyan)
            Spacer()
            Text("Back")
                .font(.caption.weight(.bold))
                .foregroundStyle(.green)
        }
    }

    private func comparisonRow(_ label: String, _ frontVal: String, _ backVal: String) -> some View {
        HStack {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            Spacer()
            Text(frontVal)
                .font(.caption)
                .foregroundStyle(.cyan)
                .frame(maxWidth: .infinity)
            Spacer()
            Text(backVal)
                .font(.caption)
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Fingerprint Consistency

    private var fingerprintSection: some View {
        sectionCard("Fingerprint Consistency", icon: "fingerprint", sectionID: "fingerprint") {
            VStack(spacing: 10) {
                if let passed = fingerprintService.testPassed {
                    HStack(spacing: 8) {
                        Image(systemName: passed ? "checkmark.seal.fill" : "xmark.seal.fill")
                            .foregroundStyle(passed ? .green : .red)
                        Text(passed ? "All Consistent" : "Inconsistencies Found")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(passed ? .green : .red)
                        Spacer()
                    }
                    .padding(10)
                    .background((passed ? Color.green : Color.red).opacity(0.1), in: .rect(cornerRadius: 8))
                }

                if !fingerprintService.consistencyResults.isEmpty {
                    ForEach(fingerprintService.consistencyResults) { result in
                        HStack(spacing: 8) {
                            Image(systemName: result.isConsistent ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.isConsistent ? .green : .red)
                                .font(.caption)
                            Text(result.field)
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text(result.values.prefix(3).joined(separator: ", "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                NavigationLink {
                    FingerprintConsistencyView(service: fingerprintService)
                } label: {
                    Label("Open Consistency Test", systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.cyan)
                }
            }
        }
    }

    // MARK: - Metadata Inspector

    private var metadataInspectorSection: some View {
        sectionCard("Metadata Inspector", icon: "doc.text.magnifyingglass", sectionID: "metadata") {
            VStack(spacing: 10) {
                Button {
                    showFilePicker = true
                } label: {
                    Label("Select Media File", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.purple.opacity(0.15), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.purple)
                }

                if let report = mediaReport {
                    VStack(spacing: 6) {
                        diagRow("Container", report.container)
                        diagRow("Video Codec", report.videoCodec)
                        diagRow("Resolution", "\(report.videoWidth)×\(report.videoHeight)")
                        diagRow("Bitrate", formatBitrate(report.videoBitrate))
                        diagRow("Frame Rate", String(format: "%.1f fps", report.videoFrameRate))
                        diagRow("Pixel Format", report.pixelFormat)
                        diagRow("Rotation", "\(report.rotationDegrees)°")
                        diagRow("HDR", report.isHDR ? "Yes" : "No")
                        diagRow("Color", "\(report.colorPrimaries) / \(report.transferFunction)")

                        if report.hasAudio {
                            Divider().padding(.vertical, 2)
                            diagRow("Audio Codec", report.audioCodec)
                            diagRow("Audio Bitrate", formatBitrate(report.audioBitrate))
                            diagRow("Sample Rate", "\(Int(report.audioSampleRate)) Hz")
                            diagRow("Channels", "\(report.audioChannels)")
                        }
                    }

                    if let score = conformanceScore {
                        VStack(spacing: 6) {
                            Divider().padding(.vertical, 2)
                            HStack {
                                Text("Conformance")
                                    .font(.caption.weight(.bold))
                                Spacer()
                                Text(String(format: "%.0f%%", score.overallScore))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(score.overallScore >= 80 ? .green : score.overallScore >= 50 ? .yellow : .red)
                            }
                            conformanceField("Resolution", score.resolutionMatch)
                            conformanceField("FPS", score.fpsMatch)
                            conformanceField("Codec", score.codecMatch)
                            conformanceField("Bitrate", score.bitrateMatch)
                            conformanceField("Orientation", score.orientationMatch)
                            conformanceField("Audio", score.audioMatch)
                        }
                    }
                }
            }
            .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.movie, .video, .quickTimeMovie]) { result in
                mediaReport = nil
                conformanceScore = nil
                if case .success(let url) = result {
                    Task {
                        mediaReport = await DiagnosticsService.inspectMediaFile(at: url)
                        if let report = mediaReport,
                           let camera = profileManager.activeProfile?.frontCamera {
                            conformanceScore = DiagnosticsService.scoreConformance(media: report, camera: camera)
                        }
                    }
                }
            }
        }
    }

    private func conformanceField(_ label: String, _ passed: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(passed ? .green : .red)
                .font(.caption2)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: - Audio Route

    private var audioRouteSection: some View {
        sectionCard("Audio Route", icon: "speaker.wave.2.fill", sectionID: "audio") {
            VStack(spacing: 10) {
                if let route = diagnosticsService.audioRouteProfile {
                    diagRow("Input", route.inputRoute)
                    diagRow("Sample Rate", "\(Int(route.sampleRate)) Hz")
                    diagRow("Channels", "\(route.channelCount)")
                    diagRow("Bit Depth", route.bitDepth.map { "\($0)" } ?? "Not measured")
                    diagRow("Echo Cancel", route.echoCancellation ? "On" : "Off")
                    diagRow("Mode", route.audioSessionMode)
                    diagRow("Buffer", String(format: "%.3f s", route.ioBufferDuration))
                }

                Button {
                    diagnosticsService.captureAudioRouteProfile()
                } label: {
                    Label("Capture Audio Route", systemImage: "mic.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.cyan)
                }
            }
        }
    }

    // MARK: - Drift Monitor

    private var driftMonitorSection: some View {
        sectionCard("Drift Monitor", icon: "chart.xyaxis.line", sectionID: "drift") {
            VStack(spacing: 10) {
                if let report = diagnosticsService.driftReport {
                    diagRow("Average FPS", String(format: "%.2f", report.averageFPS))
                    diagRow("Jitter Frames", "\(report.jitterCount)")
                    diagRow("Duplicates", "\(report.duplicateCount)")
                    diagRow("Total Frames", "\(report.totalFrames)")
                    diagRow("Min Delta", String(format: "%.4f s", report.minDelta))
                    diagRow("Max Delta", String(format: "%.4f s", report.maxDelta))
                } else if !viewModel.behavior.settings.diagnosticsRecording {
                    Text("Turn on Diagnostics recording, run a live feed, then analyze.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    diagnosticsService.generateDriftReport()
                } label: {
                    Label("Analyze Frame Timing", systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.cyan)
                }
            }
        }
    }

    // MARK: - Constraint Log

    private var constraintLogSection: some View {
        sectionCard("Constraint Log", icon: "list.clipboard", sectionID: "constraints") {
            VStack(spacing: 10) {
                if constraintLog.entries.isEmpty {
                    Text("No constraint entries logged yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                } else {
                    ForEach(constraintLog.entries.prefix(5)) { entry in
                        constraintEntryRow(entry)
                    }

                    NavigationLink {
                        ConstraintLogView(constraintLog: constraintLog)
                    } label: {
                        Text("View All (\(constraintLog.entries.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(maxWidth: .infinity)
                    }

                    Button(role: .destructive) {
                        constraintLog.clearLog()
                    } label: {
                        Label("Clear Log", systemImage: "trash")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func constraintEntryRow(_ entry: ConstraintLogEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.wasSuccessful ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(entry.wasSuccessful ? .green : .red)
                .font(.caption)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.siteURL)
                    .font(.caption)
                    .lineLimit(1)
                Text(entry.requestedConstraints.prefix(60))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(entry.timestamp, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Site History

    private var siteHistorySection: some View {
        sectionCard("Site History", icon: "clock.arrow.circlepath", sectionID: "sites") {
            VStack(spacing: 10) {
                let sites = siteHistory.uniqueSites()
                if sites.isEmpty {
                    Text("No site history recorded yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                } else {
                    ForEach(sites.prefix(5), id: \.self) { site in
                        HStack(spacing: 8) {
                            Image(systemName: "globe")
                                .foregroundStyle(.cyan)
                                .font(.caption)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site)
                                    .font(.caption)
                                    .lineLimit(1)
                                if let profile = siteHistory.lastSuccessfulProfile(for: site) {
                                    Text("Last: \(profile)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }

                    NavigationLink {
                        SiteHistoryView(siteHistory: siteHistory)
                    } label: {
                        Text("View All (\(sites.count) sites)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(maxWidth: .infinity)
                    }

                    Button(role: .destructive) {
                        siteHistory.clearHistory()
                    } label: {
                        Label("Clear History", systemImage: "trash")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    // MARK: - Live Link & Living Still

    private var liveLinkSection: some View {
        sectionCard("Live Link & Living Still", icon: "dot.radiowaves.left.and.right", sectionID: "liveLink") {
            VStack(alignment: .leading, spacing: 10) {
                let stages = LiveLinkDiagnosticsEvaluator.makeStages(tracking: tracking, viewModel: viewModel)
                ForEach(stages) { stage in
                    HStack(alignment: .top, spacing: 10) {
                        Text(stage.status.rawValue)
                            .font(.system(size: 9, weight: .heavy).monospaced())
                            .tracking(0.4)
                            .foregroundStyle(stage.status == .healthy ? .green : stage.status == .warning ? .orange : stage.status == .standby ? .secondary : .red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                (stage.status == .healthy ? Color.green : stage.status == .warning ? .orange : stage.status == .standby ? Color.secondary : .red).opacity(0.14),
                                in: .capsule
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Stage \(stage.number) · \(stage.title)")
                                .font(.caption.weight(.semibold))
                            Text(stage.headline)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let fix = stage.remediation {
                                Text("→ \(fix)")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Divider()

                Text("Wire telemetry")
                    .font(.caption.weight(.heavy))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                let telemetry = viewModel.livingStillTelemetry
                liveLinkRow("Listener", tracking.isListenerOpen ? "Open · port \(tracking.port)" : "Closed")
                liveLinkRow("Bonjour", tracking.isBonjourAdvertising ? "Advertising" : "Idle")
                liveLinkRow("Datagrams", "\(tracking.rawDatagramsReceived) raw / \(max(0, tracking.rawDatagramsReceived - tracking.packetRejections.total)) accepted")
                liveLinkRow("Sender", tracking.senderName ?? "no data")
                liveLinkRow("Clock", tracking.senderClockAnchored
                    ? "Anchored · \(tracking.senderClockReanchors) re-anchors" : "Not anchored")
                liveLinkRow("Renderer", "\(telemetry.renderBackend) · cap \(telemetry.longSideCap)px")
                liveLinkRow("Frame server", telemetry.frameServerPort.map { "127.0.0.1:\($0)" } ?? "not bound")
                liveLinkRow("Served frames", "\(telemetry.framesServedToPage)")

                Divider()

                Text("Event log")
                    .font(.caption.weight(.heavy))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                let events = Array(tracking.debugEvents.prefix(20))
                if events.isEmpty {
                    Text("No events yet.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: 1) {
                            Text("[\(event.timestamp.formatted(date: .omitted, time: .standard))] [\(event.severity.rawValue)] [\(event.category.rawValue)] \(event.message)")
                                .font(.system(size: 9).monospaced())
                            if let detail = event.detail {
                                Text(detail)
                                    .font(.system(size: 9).monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
    }

    private func liveLinkRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: - Host telemetry

    private var hostTelemetrySection: some View {
        sectionCard("Host telemetry", icon: "dot.radiowaves.left.and.right", sectionID: "host") {
            let events = HostTelemetryHub.shared.ring.suffix(12).reversed()
            VStack(alignment: .leading, spacing: 8) {
                Text("\(HostTelemetryHub.shared.ring.count) events in the ring. USB pull: Documents/kestrel-host/")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if events.isEmpty {
                    Text("No host events yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(events)) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(event.cat) · \(event.code)")
                                .font(.caption.weight(.semibold).monospaced())
                            Text(event.msg)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Export Bundle

    private var exportBundleSection: some View {
        sectionCard("Export Debug Bundle", icon: "square.and.arrow.up", sectionID: "export") {
            VStack(spacing: 10) {
                Button {
                    Task {
                        // Self-checks before every export: the bundle should
                        // describe the session as it stands right now, not as
                        // it stood when this view was last touched.
                        diagnosticsService.captureAudioRouteProfile()
                        diagnosticsService.generateDriftReport()
                        if mediaReport == nil,
                           let url = viewModel.videoURL(facing: .front, slot: 0)
                                ?? viewModel.videoURL(facing: .back, slot: 0) {
                            mediaReport = await DiagnosticsService.inspectMediaFile(at: url)
                        }
                        await withCheckedContinuation { continuation in
                            viewModel.fetchConstraintLogs { continuation.resume() }
                        }
                        let _ = await exportService.exportBundle(
                            profile: profileManager.activeProfile,
                            constraintLogs: constraintLog.entries,
                            siteHistory: siteHistory.entries,
                            sessionDiagnostics: exportJSON(diagnosticsService.liveDiagnostics),
                            mediaMetadata: exportJSON(mediaReport),
                            fingerprintResults: exportJSON(fingerprintService.consistencyResults),
                            pipelineEvents: viewModel.pipelineLog.events,
                            pipelineTraces: viewModel.pipelineLog.traces,
                            liveLinkSnapshot: LiveLinkDiagnosticsEvaluator
                                .snapshot(tracking: tracking, viewModel: viewModel),
                            injectionTimeline: viewModel.injectionTimeline.events,
                            hostTelemetry: HostTelemetryHub.shared.ring
                        )
                    }
                } label: {
                    if exportService.isExporting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    } else {
                        Label("Export Bundle", systemImage: "doc.zipper")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.cyan, in: .rect(cornerRadius: 10))
                            .foregroundStyle(.black)
                    }
                }
                .disabled(exportService.isExporting)

                if let url = exportService.lastExportURL {
                    ShareLink(item: url) {
                        Label("Share Last Bundle", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func sectionCard<Content: View>(
        _ title: String,
        icon: String,
        sectionID: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            Button {
                Haptics.tick()
                withAnimation(.spring(duration: 0.3)) {
                    toggleSection(sectionID)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.subheadline)
                        .foregroundStyle(.cyan)
                        .frame(width: 24)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expandedSections.contains(sectionID) ? 180 : 0))
                }
                .padding(14)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if expandedSections.contains(sectionID) {
                Divider().padding(.horizontal, 14)
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 12))
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
        }
    }

    private func formatBitrate(_ bitrate: Int?) -> String {
        guard let br = bitrate, br > 0 else { return "—" }
        if br >= 1_000_000 {
            return String(format: "%.1f Mbps", Double(br) / 1_000_000)
        }
        return "\(br / 1000) kbps"
    }

    private func formatBitrate(_ bitrate: Int) -> String {
        formatBitrate(Optional(bitrate))
    }

    /// Pretty-printed JSON for the debug bundle, so the exported sections carry
    /// whatever the screen is actually showing. An un-run tool says so plainly
    /// instead of shipping an empty string that reads as broken logging.
    private func exportJSON<T: Encodable>(_ value: T?) -> String {
        guard let value else { return "Not captured — run this tool in this session to fill this section." }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8) else { return "Not captured — run this tool in this session to fill this section." }
        return text
    }

    // MARK: - Wipe Everything

    /// One tap to a first-launch state: every log and history, saved media,
    /// per-site memory and the device profile erased, the browser's site data
    /// burned, and every setting back to its shipped default.
    private var wipeSection: some View {
        sectionCard("Wipe Everything", icon: "eraser.fill", sectionID: "wipe") {
            VStack(spacing: 10) {
                Text("Erases every log and history, saved media, per-site memory and the device profile, burns the browser's site data, and returns every setting to its shipped default. This cannot be undone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(role: .destructive) {
                    Haptics.tick()
                    showWipeConfirm = true
                } label: {
                    Label("Wipe Everything Clean", systemImage: "trash.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.red.opacity(0.15), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isBurning)

                if viewModel.isBurning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Wiping everything…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .confirmationDialog(
                "Wipe everything?",
                isPresented: $showWipeConfirm,
                titleVisibility: .visible
            ) {
                Button("Wipe Everything", role: .destructive) {
                    Task { await viewModel.wipeEverything(profileManager: profileManager) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every log, history, saved item and profile is erased and every setting returns to its shipped default. The app keeps running; this cannot be undone.")
            }
        }
    }
}
