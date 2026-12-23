import SwiftUI

/// The engineer's view of face tracking, collapsed by default: raw gate and
/// output state plus neutral calibration. Lives at the bottom of the Live Link
/// tab; the connection controls above it are the only place the port changes.
struct FaceTrackingEngineerCard: View {
    var viewModel: BrowserViewModel?

    @Environment(FaceTrackingController.self) private var tracking
    @AppStorage("liveLink.engineerExpanded") private var isExpanded: Bool = false
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.tick()
                withAnimation(.spring(duration: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack {
                    Label("Engineer details", systemImage: "wrench.and.screwdriver")
                        .font(.caption.weight(.heavy))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(spacing: 6) {
                    row("State", tracking.statusLabel)
                    row("This iPhone", tracking.capability.title)
                    row("Readings/s", "\(tracking.readingsPerSecond)")
                    row("Output", tracking.outputCaption)
                    row("Baseline", tracking.neutralBaseline == nil ? "Not calibrated" : "Calibrated")
                    row("Gate", gateSummary)
                    if tracking.mode == .secondPhone {
                        row("Head", tracking.isExpressionOnly ? "Expression only" : "Included when sent")
                        row("Rejected", tracking.packetRejections.summary)
                        row("Bench", tracking.isBenchModeEnabled ? "On (no feed needed)" : "Off")
                        row("Clock", tracking.senderClockAnchored
                            ? "Anchored · \(tracking.senderClockReanchors) re-anchors"
                            : "Not anchored")
                    }
                }
                .transition(.opacity)

                benchToggle
                calibrationControls
                copyReportButton
            }
        }
        .padding(14)
        .faceGlass(cornerRadius: 14)
    }

    private var gateSummary: String {
        var parts: [String] = []
        parts.append(tracking.isEnabled ? "switched on" : "switched off")
        parts.append(tracking.stillOnActiveFeed ? "still on feed" : "no still on feed")
        if !tracking.isForeground { parts.append("background") }
        if tracking.isCameraNeededElsewhere { parts.append("Preview tab") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var benchToggle: some View {
        Toggle(isOn: Binding(
            get: { tracking.isBenchModeEnabled },
            set: { isOn in
                Haptics.tick()
                tracking.isBenchModeEnabled = isOn
            }
        )) {
            Text("Bench Test Mode")
                .font(.caption.weight(.semibold))
        }
        .tint(.cyan)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var copyReportButton: some View {
        if let viewModel {
            Button {
                Haptics.tick()
                UIPasteboard.general.string = LiveLinkDiagnosticsEvaluator
                    .snapshot(tracking: tracking, viewModel: viewModel)
                    .formattedReport()
                copied = true
                copyResetTask?.cancel()
                copyResetTask = Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            } label: {
                Label(copied ? "Report copied" : "Copy Full Live Link Report",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(copied ? .green : .cyan)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .onDisappear { copyResetTask?.cancel() }
        }
    }

    private var calibrationControls: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tick()
                if tracking.calibrationProgress == nil {
                    tracking.calibrateNeutral()
                } else {
                    tracking.cancelCalibration()
                }
            } label: {
                Label(
                    tracking.calibrationProgress == nil
                        ? "Calibrate Neutral"
                        : String(format: "Hold still… %d%%", Int((tracking.calibrationProgress ?? 0) * 100)),
                    systemImage: "face.dashed"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.cyan.opacity(0.15), in: .rect(cornerRadius: 10))
                .foregroundStyle(.cyan)
            }
            .buttonStyle(.plain)
            .disabled(!tracking.state.isTracking && tracking.calibrationProgress == nil)

            if tracking.neutralBaseline != nil {
                Button {
                    Haptics.tick()
                    tracking.clearNeutralBaseline()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear calibration")
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.caption)
            Spacer()
        }
    }
}
