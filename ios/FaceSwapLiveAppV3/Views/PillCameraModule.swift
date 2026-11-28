import SwiftUI

/// One camera's module on the pill: its label, stacked slot thumbnails, the
/// live dot and the preparing / zoom marks, with the slot menu on a long press.
struct PillCameraModule: View {
    let viewModel: BrowserViewModel
    let facing: BrowserViewModel.CameraFacing
    /// Front/Back thumbnails jump here now that sources live in My Media.
    var onOpenSources: (() -> Void)? = nil
    var onOpenControls: (BrowserViewModel.CameraFacing) -> Void

    var body: some View {
        let slotCount = viewModel.slotCount(facing: facing)
        let queueIndex = viewModel.queueIndex(facing: facing)
        let isActive = viewModel.activeStreamFacing == facing
        let tint: Color = facing == .front ? MediaTheme.frontTint : MediaTheme.backTint

        Button {
            Haptics.tick()
            if let onOpenSources {
                onOpenSources()
            } else {
                onOpenControls(facing)
            }
        } label: {
            moduleLabel(slotCount: slotCount, queueIndex: queueIndex, isActive: isActive, tint: tint)
        }
        .buttonStyle(PillPress())
        .accessibilityLabel(facing == .front ? "Front camera controls" : "Back camera controls")
        .contextMenu {
            moduleMenu(slotCount: slotCount)
        }
    }

    private func moduleLabel(
        slotCount: Int,
        queueIndex: Int,
        isActive: Bool,
        tint: Color
    ) -> some View {
        VStack(spacing: 3) {
            Text(facing == .front ? "FRONT" : "BACK")
                .font(.system(size: 7, weight: .heavy, design: .rounded))
                .tracking(0.9)
                .foregroundStyle(isActive ? tint : .white.opacity(0.42))

            ZStack {
                if slotCount == 0 {
                    emptyPlaceholder
                } else {
                    ForEach(0..<max(slotCount, 1), id: \.self) { slot in
                        let primary = isPrimary(slot: slot, queueIndex: queueIndex, count: slotCount)
                        thumbnail(slot: slot)
                            .frame(width: primary ? 34 : 15, height: primary ? 34 : 15)
                            .clipShape(.rect(cornerRadius: primary ? 9 : 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: primary ? 9 : 4)
                                    .strokeBorder(
                                        primary && isActive ? tint.opacity(0.9) : .white.opacity(0.16),
                                        lineWidth: primary && isActive ? 1.6 : 0.8
                                    )
                            )
                            .offset(x: primary ? 0 : 13, y: primary ? 0 : -13)
                            .zIndex(primary ? 0 : 1)
                    }
                }

                // Frames still being prepared wear a small ring; a live zoom
                // away from the fit wears the zoom mark.
                if showsPreparingMark(queueIndex: queueIndex) {
                    PreparingRing(progress: viewModel.variants(facing: facing, slot: queueIndex).overallProgress)
                        .offset(x: 14, y: 13)
                        .zIndex(2)
                } else if viewModel.liveZoom(facing: facing) != 1 {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Color.black.opacity(0.55), in: .circle)
                        .offset(x: 14, y: 13)
                        .zIndex(2)
                }

                if isActive {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(.black.opacity(0.5), lineWidth: 0.8))
                        .offset(x: -14, y: 13)
                        .zIndex(2)
                }
            }
            .frame(width: 34, height: 34)
            .background(
                Circle()
                    .fill(tint.opacity(isActive ? 0.30 : 0))
                    .frame(width: 52, height: 52)
                    .blur(radius: 10)
            )
            .animation(.spring(response: 0.45, dampingFraction: 0.7), value: queueIndex)
            .animation(.easeOut(duration: 0.25), value: isActive)
        }
        .contentShape(.rect)
    }

    private func isPrimary(slot: Int, queueIndex: Int, count: Int) -> Bool {
        guard count > 1 else { return true }
        return slot == (queueIndex % count)
    }

    private func showsPreparingMark(queueIndex: Int) -> Bool {
        guard viewModel.hasSource(facing: facing, slot: queueIndex) else { return false }
        return viewModel.variants(facing: facing, slot: queueIndex).isBuilding
    }

    @ViewBuilder
    private func moduleMenu(slotCount: Int) -> some View {
        if slotCount > 1 {
            Button {
                Haptics.firm()
                viewModel.swapSlots(facing: facing)
            } label: {
                Label("Swap 1 and 2", systemImage: "arrow.left.arrow.right")
            }
        }

        if slotCount > 0 {
            Button {
                Haptics.tick()
                Task { await viewModel.saveSlotToPhotos(facing: facing, slot: .one) }
            } label: {
                Label("Save media 1 to Photos", systemImage: "square.and.arrow.down")
            }

            Button(role: .destructive) {
                Haptics.warning()
                viewModel.clearSource(facing: facing)
            } label: {
                Label("Clear \(facing == .front ? "front" : "back")", systemImage: "trash")
            }
        }

        Button {
            Haptics.tick()
            onOpenControls(facing)
        } label: {
            Label("Open controls", systemImage: "slider.horizontal.3")
        }
    }

    private var emptyPlaceholder: some View {
        RoundedRectangle(cornerRadius: 9)
            .strokeBorder(
                style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])
            )
            .foregroundStyle(.white.opacity(0.28))
            .frame(width: 34, height: 34)
            .overlay {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.32))
            }
    }

    @ViewBuilder
    private func thumbnail(slot: Int) -> some View {
        if let image = viewModel.previewImage(facing: facing, slot: slot) {
            Color.black
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .allowsHitTesting(false)
                }
        } else {
            let type = viewModel.sourceType(facing: facing, slot: slot)
            Color.white.opacity(0.1)
                .overlay {
                    Image(systemName: type == .video ? "video.fill" : "photo.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.6))
                }
        }
    }
}
