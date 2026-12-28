import SwiftUI
import PhotosUI

/// Shared Enable Media switch used at the top of Media Controls and in My Media.
///
/// All three surfaces (this card, the floating pill, and the other copy of this
/// card) read and write `viewModel.isMediaActive` through `setMediaActive`, so
/// they can never drift apart.
struct EnableMediaCard: View {
    @Bindable var viewModel: BrowserViewModel
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(viewModel.isMediaActive
                              ? MediaTheme.backTint.opacity(0.22)
                              : MediaTheme.well)
                        .frame(width: compact ? 34 : 40, height: compact ? 34 : 40)
                    Image(systemName: "power")
                        .font(.system(size: compact ? 14 : 16, weight: .bold))
                        .foregroundStyle(viewModel.isMediaActive ? MediaTheme.backTint : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable Media")
                        .font(compact ? .subheadline.weight(.semibold) : .headline)
                    Text(statusLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: Binding(
                    get: { viewModel.isMediaActive },
                    set: { viewModel.setMediaActive($0) }
                ))
                .labelsHidden()
                .tint(MediaTheme.backTint)
                .disabled(!viewModel.hasSource)
            }

            if viewModel.isMediaActive {
                Picker("Mode", selection: Binding(
                    get: { viewModel.mediaMode },
                    set: { newValue in
                        viewModel.mediaMode = newValue
                        viewModel.updateUserScripts()
                        viewModel.syncMediaToPage()
                    }
                )) {
                    ForEach(BrowserViewModel.MediaMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    if viewModel.hasFrontSource {
                        SourceBadge(text: "Front \(viewModel.frontSlotCount)", tint: MediaTheme.frontTint)
                    }
                    if viewModel.hasBackSource {
                        SourceBadge(text: "Back \(viewModel.backSlotCount)", tint: MediaTheme.backTint)
                    }
                    if !viewModel.hasFrontSource && !viewModel.hasBackSource {
                        Text("No sources loaded")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(compact ? 12 : 16)
        .background(MediaTheme.card, in: .rect(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    viewModel.isMediaActive ? MediaTheme.backTint.opacity(0.35) : MediaTheme.stroke,
                    lineWidth: 1
                )
        )
        .opacity(viewModel.hasSource ? 1 : 0.72)
    }

    private var statusLine: String {
        if !viewModel.hasSource {
            return "Load a photo or video to turn this on."
        }
        if viewModel.isMediaActive {
            if viewModel.hasFrontSource && viewModel.hasBackSource {
                return "Front and back each receive their own sequence."
            }
            return "Only one camera is loaded. The other falls back to it."
        }
        return "Off. Sites see the real camera until you switch this on."
    }
}

/// Square icon action used beside Replace on a slot card: same height as the
/// Replace button, its own tinted well, so the row reads as one set of buttons.
private struct DeckIconButtonLabel: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: SourceDeckView.actionHeight, height: SourceDeckView.actionHeight)
            .background(tint.opacity(0.14), in: .rect(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(tint.opacity(0.26), lineWidth: 0.8)
            )
            .contentShape(.rect(cornerRadius: 9))
    }
}

/// Gentle press-down for the deck's small buttons.
private struct DeckPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Bottom-half source tray for My Media: enable switch plus Front / Back columns.
///
/// Combination of a parked tray (rounded top, grabber) and a two-column layout
/// so both cameras stay on screen at once. Photo picks live here; videos still
/// assign from the library above.
struct SourceDeckView: View {
    @Bindable var viewModel: BrowserViewModel

    @State private var frontImagePicker1: PhotosPickerItem?
    @State private var frontImagePicker2: PhotosPickerItem?
    @State private var backImagePicker1: PhotosPickerItem?
    @State private var backImagePicker2: PhotosPickerItem?
    @State private var isSaving: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.22))
                .frame(width: 36, height: 4)
                .padding(.top, 8)
                .padding(.bottom, 10)

            ScrollView {
                VStack(spacing: 12) {
                    EnableMediaCard(viewModel: viewModel, compact: true)

                    if viewModel.isConverting {
                        conversionBanner
                    }

                    if let status = viewModel.photoSaveStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(alignment: .top, spacing: 10) {
                        sourceColumn(
                            facing: .front,
                            title: "Front",
                            tint: MediaTheme.frontTint,
                            picker1: $frontImagePicker1,
                            picker2: $frontImagePicker2
                        )
                        sourceColumn(
                            facing: .back,
                            title: "Back",
                            tint: MediaTheme.backTint,
                            picker1: $backImagePicker1,
                            picker2: $backImagePicker2
                        )
                    }
                    // Both columns take the taller one's height.
                    .fixedSize(horizontal: false, vertical: true)

                    if viewModel.behavior.settings.frontFaceButtons {
                        facePrepCard
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled(false)
            // The floating tab bar sits over the bottom of the tray, so the last
            // slot's buttons need room to scroll clear of it.
            .contentMargins(.bottom, 72, for: .scrollContent)
            // Cards slide softly under the floating tab bar instead of
            // showing half-cut buttons through it.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(
                        colors: [.black, .black.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 64)
                }
            }
        }
        .background {
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: 22, topTrailing: 22))
                .fill(MediaTheme.card)
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 22, topTrailing: 22))
                        .strokeBorder(MediaTheme.strokeStrong, lineWidth: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .onChange(of: frontImagePicker1) { _, item in
            loadPhoto(item, facing: .front, slot: .one) { frontImagePicker1 = nil }
        }
        .onChange(of: frontImagePicker2) { _, item in
            loadPhoto(item, facing: .front, slot: .two) { frontImagePicker2 = nil }
        }
        .onChange(of: backImagePicker1) { _, item in
            loadPhoto(item, facing: .back, slot: .one) { backImagePicker1 = nil }
        }
        .onChange(of: backImagePicker2) { _, item in
            loadPhoto(item, facing: .back, slot: .two) { backImagePicker2 = nil }
        }
    }

    private var conversionBanner: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(viewModel.conversionProgress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Text("\(Int(viewModel.conversionPercent * 100))%")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(MediaTheme.accent)
            }
            ProgressView(value: viewModel.conversionPercent)
                .tint(MediaTheme.accent)
        }
        .padding(10)
        .background(MediaTheme.well, in: .rect(cornerRadius: 12))
    }

    private func sourceColumn(
        facing: BrowserViewModel.CameraFacing,
        title: String,
        tint: Color,
        picker1: Binding<PhotosPickerItem?>,
        picker2: Binding<PhotosPickerItem?>
    ) -> some View {
        let hasOne = viewModel.hasSource(facing: facing, slot: 0)
        let hasTwo = viewModel.hasSource(facing: facing, slot: 1)
        let slotCount = viewModel.slotCount(facing: facing)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(hasOne ? tint : Color.white.opacity(0.16))
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if slotCount > 0 {
                    SourceBadge(text: "\(slotCount)", tint: tint)
                }
            }

            slotCard(
                title: "Media 1",
                image: viewModel.previewImage(facing: facing, slot: 0),
                isVideo: viewModel.sourceType(facing: facing, slot: 0) == .video,
                hasSource: hasOne,
                picker: picker1,
                canPick: true,
                tint: tint,
                variants: viewModel.variants(facing: facing, slot: 0),
                variantSummary: viewModel.variantSummary(facing: facing, slot: 0),
                onSave: { save(facing: facing, slot: .one) },
                onRemove: {
                    viewModel.clearSource(facing: facing, slot: .one)
                    picker1.wrappedValue = nil
                    picker2.wrappedValue = nil
                }
            )

            slotCard(
                title: "Media 2",
                image: viewModel.previewImage(facing: facing, slot: 1),
                isVideo: viewModel.sourceType(facing: facing, slot: 1) == .video,
                hasSource: hasTwo,
                picker: picker2,
                canPick: hasOne,
                tint: tint,
                variants: viewModel.variants(facing: facing, slot: 1),
                variantSummary: viewModel.variantSummary(facing: facing, slot: 1),
                onSave: { save(facing: facing, slot: .two) },
                onRemove: {
                    viewModel.clearSource(facing: facing, slot: .two)
                    picker2.wrappedValue = nil
                }
            )
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(MediaTheme.well, in: .rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(MediaTheme.stroke, lineWidth: 1)
        )
    }

    private func slotCard(
        title: String,
        image: UIImage?,
        isVideo: Bool,
        hasSource: Bool,
        picker: Binding<PhotosPickerItem?>,
        canPick: Bool,
        tint: Color,
        variants: SlotVariants = .empty,
        variantSummary: String = "",
        onSave: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                // How many of the six prepared frames are in, kept live as
                // each copy lands.
                if hasSource {
                    PreparedCountBadge(variants: variants, tint: tint)
                }
            }

            HStack(spacing: 8) {
                thumbnail(image: image, isVideo: isVideo, hasSource: hasSource)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if !hasSource && !canPick {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text(hasSource ? (isVideo ? "Video" : "Photo") : (canPick ? "Empty" : "Locked"))
                            .font(.caption.weight(.semibold))
                    }
                    Text(slotDetail(hasSource: hasSource, canPick: canPick, summary: variantSummary))
                        .font(.caption2)
                        .foregroundStyle(detailTone(hasSource: hasSource, variants: variants, tint: tint))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // The six prepared frames, at full slot width so the pills sit in
            // one row instead of squeezed beside the thumbnail.
            if hasSource {
                PreparedFramesStrip(variants: variants, tint: tint)
            }

            HStack(spacing: 6) {
                if canPick {
                    PhotosPicker(selection: picker, matching: .images) {
                        HStack(spacing: 5) {
                            Image(systemName: hasSource ? "arrow.triangle.2.circlepath" : "photo.badge.plus")
                                .font(.system(size: 11, weight: .semibold))
                            Text(hasSource ? "Replace" : "Photo")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(tint)
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.actionHeight)
                        .background(tint.opacity(0.16), in: .rect(cornerRadius: 9))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(tint.opacity(0.28), lineWidth: 0.8)
                        )
                        .contentShape(.rect(cornerRadius: 9))
                    }
                    .buttonStyle(DeckPressStyle())
                    .accessibilityLabel(hasSource ? "Replace \(title) photo" : "Choose a photo for \(title)")
                }

                if hasSource {
                    if viewModel.nativePickerMode {
                        Button(action: onSave) {
                            DeckIconButtonLabel(
                                systemImage: isSaving ? "hourglass" : "square.and.arrow.down",
                                tint: MediaTheme.accent
                            )
                        }
                        .buttonStyle(DeckPressStyle())
                        .disabled(isSaving)
                        .opacity(isSaving ? 0.5 : 1)
                        .accessibilityLabel("Save \(title) to Photos")
                    }

                    Button(action: onRemove) {
                        DeckIconButtonLabel(systemImage: "trash", tint: .red)
                    }
                    .buttonStyle(DeckPressStyle())
                    .accessibilityLabel("Remove \(title)")
                }
            }
        }
        .padding(8)
        .background(MediaTheme.card.opacity(0.65), in: .rect(cornerRadius: 10))
    }

    fileprivate static let actionHeight: CGFloat = 40

    private func detailTone(hasSource: Bool, variants: SlotVariants, tint: Color) -> Color {
        guard hasSource else { return .secondary }
        if variants.isBuilding { return tint }
        if variants.hasFailures { return .orange }
        return .secondary
    }

    private func slotDetail(hasSource: Bool, canPick: Bool, summary: String) -> String {
        guard hasSource else { return canPick ? "Photo here · video from library" : "Set Media 1 first" }
        // "Set Media 1 first" reads on its own line under the lock.
        return summary
    }

    private func thumbnail(image: UIImage?, isVideo: Bool, hasSource: Bool) -> some View {
        Color(white: 0.12)
            .frame(width: 48, height: 36)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .allowsHitTesting(false)
                } else {
                    Image(systemName: hasSource && isVideo ? "video.fill" : "photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(MediaTheme.stroke, lineWidth: 1)
            )
    }

    private var facePrepCard: some View {
        FacePrepCard(
            prep: viewModel.facePrep,
            error: viewModel.facePrepError,
            canPrepare: viewModel.isStill(facing: .front, slot: 0) || viewModel.isStill(facing: .front, slot: 1),
            style: .deck
        ) {
            let slot: BrowserViewModel.SequenceSlot = viewModel.isStill(facing: .front, slot: 0) ? .one : .two
            viewModel.prepareFaceClips(facing: .front, slot: slot)
        }
    }

    private func save(facing: BrowserViewModel.CameraFacing, slot: BrowserViewModel.SequenceSlot) {
        guard !isSaving else { return }
        isSaving = true
        viewModel.photoSaveStatus = nil
        Task {
            await viewModel.saveSlotToPhotos(facing: facing, slot: slot)
            isSaving = false
        }
    }

    private func loadPhoto(
        _ item: PhotosPickerItem?,
        facing: BrowserViewModel.CameraFacing,
        slot: BrowserViewModel.SequenceSlot,
        clear: @escaping () -> Void
    ) {
        guard let item else { return }
        if slot == .two {
            guard viewModel.hasSource(facing: facing, slot: 0) else {
                viewModel.photoSaveStatus = "Media 2 unlocks after Media 1 is set for that camera."
                clear()
                return
            }
        }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                viewModel.loadSource(image: image, facing: facing, slot: slot)
            }
            clear()
        }
    }
}
