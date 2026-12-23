import SwiftUI
import UIKit

/// The Live Link tab's card for the still tracking draws: the image chosen for
/// the front (or the slot the page is pulling), its face-map status, its
/// strength, and a direct path into the Face Points editor — every handle of
/// which is draggable.
struct LiveLinkStillCard: View {
    let viewModel: BrowserViewModel

    @State private var showFacePoints = false

    var body: some View {
        Group {
            if let still = target {
                card(for: still)
                    // A Replace or queue turn swaps the image under the same
                    // card, so identity — not a captured value — drives it.
                    .id(ObjectIdentifier(still.image))
            } else {
                emptyCard
            }
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Front still", systemImage: "photo.fill")
                .font(.caption.weight(.heavy))
                .foregroundStyle(.secondary)
            Text("Load a front still in My Media, then come back here to map the face.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .faceGlass(cornerRadius: 14)
        .accessibilityIdentifier("live-link-still-empty")
    }

    /// The still tracking would draw right now: the page's feed slot first,
    /// then the chosen front still — the same order the draw loop uses, so an
    /// edit here always lands on the picture the link animates.
    private var target: (image: UIImage, facing: BrowserViewModel.CameraFacing, slot: Int)? {
        if let still = viewModel.activeLivingStill { return still }
        let slot = viewModel.frontQueueIndex
        if viewModel.isStill(facing: .front, slot: slot),
           let image = viewModel.previewImage(facing: .front, slot: slot) {
            return (image, .front, slot)
        }
        return nil
    }

    // MARK: - Card

    private func card(
        for still: (image: UIImage, facing: BrowserViewModel.CameraFacing, slot: Int)
    ) -> some View {
        let rig = viewModel.frameCache.rig(for: still.image)
        let isOnFeed = viewModel.activeLivingStill?.image === still.image
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Front still", systemImage: "photo.fill")
                    .font(.caption.weight(.heavy))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(isOnFeed ? "On the feed" : "Slot \(still.slot + 1)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isOnFeed ? .green : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        (isOnFeed ? Color.green : Color.white).opacity(isOnFeed ? 0.14 : 0.06),
                        in: Capsule()
                    )
            }

            HStack(alignment: .top, spacing: 12) {
                Image(uiImage: still.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 84, height: 84)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                    )
                    .accessibilityHidden(true)

                Text(statusText(rig: rig, for: still.image))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let rig {
                strengthBinding(for: still.image)
                adjustButton(still, rig: rig)
            } else {
                mapStatusRow(for: still.image)
            }

            Text("Every point is draggable. Edits save with the photo and steer the mesh this feed draws.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .faceGlass(cornerRadius: 14)
        .onAppear { viewModel.ensureFaceMap(for: still.image) }
        .fullScreenCover(isPresented: $showFacePoints) {
            if let rig = viewModel.frameCache.rig(for: still.image) {
                FacePointsEditorView(
                    image: still.image,
                    rig: rig,
                    faces: viewModel.frameCache.mappedFaces(for: still.image),
                    canCopy: viewModel.canCopyFaceCorrections(from: still.facing, slot: still.slot),
                    copyTitle: still.facing == .front ? "Copy to Back" : "Copy to Front",
                    onSave: { viewModel.saveFaceRig($0, for: still.image) },
                    onCopy: { viewModel.copyFaceCorrections($0, from: still.facing, slot: still.slot) }
                )
            }
        }
    }

    private func statusText(rig: FaceRig?, for image: UIImage) -> String {
        if let rig {
            return rig.nudges.isEmpty
                ? "Face points mapped — all \(FaceHandle.allCases.count) steerable by hand."
                : "Face points mapped · \(rig.nudges.count) nudged by hand."
        }
        let entry = viewModel.frameCache.lookup(image)
        if entry?.mapSearching == true { return "Reading the face…" }
        if entry?.mapSearched == true {
            return viewModel.frameCache.mapNote(for: image) ?? "No face found in this photo."
        }
        return "Reading the face…"
    }

    // MARK: - Controls

    /// Reads the stored strength through the binding so a queue turn or a
    /// Replace never shows a stale number.
    private func strengthBinding(for image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Strength")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((viewModel.livingStrength(for: image) * 100).rounded()))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.cyan)
                    .contentTransition(.numericText())
            }
            Slider(
                value: Binding(
                    get: { viewModel.livingStrength(for: image) },
                    set: { viewModel.setLivingStrength($0, for: image) }
                ),
                in: 0...1
            )
            .tint(.cyan)
            .frame(minHeight: 44)
        }
    }

    private func adjustButton(
        _ still: (image: UIImage, facing: BrowserViewModel.CameraFacing, slot: Int),
        rig: FaceRig
    ) -> some View {
        Button {
            Haptics.tick()
            showFacePoints = true
        } label: {
            Label("Adjust Face Points", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the full-screen face points editor")
    }

    /// What the face read is doing when the rig is not ready yet. The kick
    /// itself is one-shot: the cache's own flags keep it from repeating.
    private func mapStatusRow(for image: UIImage) -> some View {
        let entry = viewModel.frameCache.lookup(image)
        let isSearching = entry?.mapSearching == true || !(entry?.mapSearched ?? false)
        return HStack(alignment: .top, spacing: 10) {
            if isSearching {
                ProgressView()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "face.dashed")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(width: 18)
            }
            Text(isSearching
                 ? "Reading the face…"
                 : viewModel.frameCache.mapNote(for: image) ?? "No face found in this photo.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 10))
        .onAppear { viewModel.ensureFaceMap(for: image) }
    }
}
