import SwiftUI

/// The pill's zoom cluster: minus, the current zoom, plus. Only while a site
/// is really being sent a feed — there is nothing to zoom otherwise.
///
/// Live feed only: files, the photo chooser and the native camera never see
/// any of this.
struct PillLiveZoom: View {
    let viewModel: BrowserViewModel

    /// Runs while a zoom button is held down, so a press ramps smoothly
    /// instead of needing one tap per step.
    @State private var zoomRepeat: Task<Void, Never>?

    var body: some View {
        let zoom = viewModel.liveZoom
        let empties = zoom < 0.999

        HStack(spacing: 3) {
            zoomButton(systemImage: "minus", delta: -LiveZoom.step, enabled: zoom > LiveZoom.min + 0.001)

            // Tapping the reading goes straight back to the untouched fit, so
            // the one value worth reaching never has to be counted out.
            Button {
                guard zoom != 1 else { return }
                viewModel.setLiveZoom(1)
                Haptics.snap()
            } label: {
                VStack(spacing: 0) {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .contentTransition(.numericText())
                    // Below the fit the picture no longer fills the frame, so
                    // the reading says so rather than only changing colour.
                    if empties {
                        Text("EDGES")
                            .font(.system(size: 6, weight: .heavy, design: .rounded))
                            .tracking(0.4)
                    }
                }
                .foregroundStyle(zoomTint(zoom))
                .frame(width: 36, height: 30)
                .contentShape(.rect)
            }
            .buttonStyle(PillPress())
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: zoom)
            .accessibilityLabel("Zoom \(Int((zoom * 100).rounded())) percent")
            .accessibilityHint(empties
                ? "Below the fit — the site sees empty edges. Tap to return to the fit."
                : "Tap to return to the fit")

            zoomButton(systemImage: "plus", delta: LiveZoom.step, enabled: zoom < LiveZoom.max - 0.001)
        }
        .padding(.horizontal, 5)
        .frame(height: 38)
        .background(
            Capsule().fill(empties ? Color.orange.opacity(0.16) : Color.white.opacity(0.06))
        )
        .overlay(
            Capsule().strokeBorder(
                empties ? Color.orange.opacity(0.5) : Color.white.opacity(0.10),
                lineWidth: 0.8
            )
        )
        .transition(.scale(scale: 0.7).combined(with: .opacity))
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: empties)
        .onDisappear { stopZoomRepeat() }
    }

    private func zoomTint(_ zoom: Double) -> Color {
        if zoom < 0.999 { return .orange }
        return zoom > 1.001 ? .cyan : .white.opacity(0.7)
    }

    /// A tap moves one step; holding ramps. A long press returns to the
    /// untouched fit, which is the one value worth reaching without counting.
    private func zoomButton(systemImage: String, delta: Double, enabled: Bool) -> some View {
        Button {
            applyZoomStep(delta)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(.white.opacity(enabled ? 0.9 : 0.28))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(enabled ? 0.10 : 0.04), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(PillPress())
        .disabled(!enabled)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.32)
                .onEnded { _ in startZoomRepeat(delta) }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onEnded { _ in stopZoomRepeat() }
        )
        .accessibilityLabel(delta > 0 ? "Zoom in" : "Zoom out")
        .accessibilityHint("Hold to keep zooming")
    }

    private func applyZoomStep(_ delta: Double) {
        let before = viewModel.liveZoom
        let after = viewModel.stepLiveZoom(by: delta)
        guard after != before else { return }
        // The untouched fit is the one value worth feeling on the way past.
        if after == 1 { Haptics.snap() } else { Haptics.tick() }
    }

    private func startZoomRepeat(_ delta: Double) {
        stopZoomRepeat()
        zoomRepeat = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                if Task.isCancelled { return }
                let before = viewModel.liveZoom
                let after = viewModel.stepLiveZoom(by: delta)
                if after == before { return }
                if after == 1 { Haptics.snap() }
            }
        }
    }

    private func stopZoomRepeat() {
        zoomRepeat?.cancel()
        zoomRepeat = nil
    }
}
