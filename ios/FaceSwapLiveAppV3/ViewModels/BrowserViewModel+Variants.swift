import AVFoundation
import Foundation
import UIKit
import WebKit

/// The six prepared copies of every slot: made on import, served by frame.
///
/// Each copy is a centred cover crop of the slot's media at one of the frames
/// sites really ask for. The page picks the copy that fits its canvas and
/// draws it one pixel to one; until a copy lands it draws the original with
/// the same centred cover-fit, so nothing ever waits on the encoder.
extension BrowserViewModel {

    nonisolated static func variantSlotKey(facing: CameraFacing, slot: Int) -> String {
        "\(facing.rawValue)\(slot)"
    }

    func variants(facing: CameraFacing, slot: Int) -> SlotVariants {
        slotVariants[Self.variantSlotKey(facing: facing, slot: slot)] ?? .empty
    }

    /// One line for My Media: how many of the six copies are ready.
    func variantSummary(facing: CameraFacing, slot: Int) -> String {
        let v = variants(facing: facing, slot: slot)
        if v.isComplete { return "6 frames ready" }
        if v.isBuilding { return "Preparing frames \(v.readyCount)/\(v.total)…" }
        if v.hasFailures {
            let n = v.failedCount
            return "\(v.readyCount)/\(v.total) ready · \(n) \(n == 1 ? "frame" : "frames") failed"
        }
        if v.readyCount == 0 { return "Frames not prepared" }
        return "\(v.readyCount)/\(v.total) frames ready"
    }

    // MARK: - Photos

    /// Cuts a still to all six frames in the background.
    func startPhotoVariants(_ image: UIImage, facing: CameraFacing, slot: Int) {
        let key = Self.variantSlotKey(facing: facing, slot: slot)
        variantTasks[key]?.cancel()
        let generation = (slotVariants[key]?.generation ?? 0) + 1
        slotVariants[key] = SlotVariants(generation: generation, ready: [:], progress: [:], failed: [], isBuilding: true)
        variantService.prune(slotKey: key, keeping: generation)
        publishVariants(facing: facing, slot: slot)
        runPhotoBuild(image, key: key, generation: generation, only: nil, facing: facing, slot: slot)
    }

    /// Renders the given frames (all six when `only` is nil) for a slot whose
    /// record is already set up, and finishes the build when they are done.
    private func runPhotoBuild(_ image: UIImage, key: String, generation: Int, only: [FrameVariant]?, facing: CameraFacing, slot: Int) {
        let service = variantService
        let landed: @Sendable (FrameVariant, URL?) -> Void = { [weak self] variant, url in
            Task { @MainActor in
                self?.noteVariantResult(variant, url: url, key: key, generation: generation, facing: facing, slot: slot)
            }
        }
        variantTasks[key] = Task { [weak self] in
            await service.renderPhotoVariants(image, slotKey: key, generation: generation, only: only, onVariant: landed)
            guard let self, !Task.isCancelled else { return }
            self.finishVariantBuild(key: key, generation: generation, facing: facing, slot: slot)
        }
    }

    // MARK: - Clips

    /// Encodes a clip to all six frames, one after another, in the background.
    ///
    /// `spec` carries the frame rate, codec and colour the camera conversion
    /// used, so every copy matches the original in everything but size.
    func startClipVariants(source: URL, sourceSize: CGSize?, spec: MediaConversionSpec?, facing: CameraFacing, slot: Int) {
        let key = Self.variantSlotKey(facing: facing, slot: slot)
        variantTasks[key]?.cancel()
        let generation = (slotVariants[key]?.generation ?? 0) + 1
        slotVariants[key] = SlotVariants(generation: generation, ready: [:], progress: [:], failed: [], isBuilding: true)
        variantService.prune(slotKey: key, keeping: generation)
        publishVariants(facing: facing, slot: slot)
        runClipBuild(source: source, sourceSize: sourceSize, spec: spec, key: key, generation: generation, only: nil, facing: facing, slot: slot)
    }

    /// Encodes the given frames (all six when `only` is nil) for a slot whose
    /// record is already set up, and finishes the build when they are done.
    private func runClipBuild(
        source: URL,
        sourceSize: CGSize?,
        spec: MediaConversionSpec?,
        key: String,
        generation: Int,
        only: [FrameVariant]?,
        facing: CameraFacing,
        slot: Int
    ) {
        let base = spec ?? Self.fallbackClipSpec
        let service = variantService
        let converter = mediaConverter
        let progressed: @Sendable (FrameVariant, Double) -> Void = { [weak self] variant, progress in
            Task { @MainActor in
                guard let self, self.slotVariants[key]?.generation == generation else { return }
                self.slotVariants[key]?.progress[variant.key] = progress
            }
        }
        let landed: @Sendable (FrameVariant, URL?) -> Void = { [weak self] variant, url in
            Task { @MainActor in
                self?.noteVariantResult(variant, url: url, key: key, generation: generation, facing: facing, slot: slot)
            }
        }
        variantTasks[key] = Task { [weak self] in
            var size = sourceSize
            if size == nil {
                size = await Self.displaySize(ofVideoAt: source)
            }
            await service.renderClipVariants(
                source: source,
                sourceSize: size ?? CGSize(width: 1920, height: 1080),
                baseSpec: base,
                slotKey: key,
                generation: generation,
                only: only,
                converter: converter,
                onProgress: progressed,
                onVariant: landed
            )
            guard let self, !Task.isCancelled else { return }
            self.finishVariantBuild(key: key, generation: generation, facing: facing, slot: slot)
        }
    }

    // MARK: - Retrying failed frames

    /// Re-runs only the frames that failed for a slot, keeping every copy that
    /// already landed and the same generation, so the page's URLs stay valid.
    func retryFailedVariants(facing: CameraFacing, slot: Int) {
        let key = Self.variantSlotKey(facing: facing, slot: slot)
        guard var record = slotVariants[key], !record.isBuilding else { return }
        let todo = record.failedVariants
        guard !todo.isEmpty else { return }
        record.failed = []
        record.progress = [:]
        record.isBuilding = true
        slotVariants[key] = record
        Haptics.tick()

        switch sourceType(facing: facing, slot: slot) {
        case .image:
            guard let image = previewImage(facing: facing, slot: slot) else {
                slotVariants[key]?.isBuilding = false
                return
            }
            runPhotoBuild(image, key: key, generation: record.generation, only: todo, facing: facing, slot: slot)
        case .video:
            guard let url = videoURL(facing: facing, slot: slot) else {
                slotVariants[key]?.isBuilding = false
                return
            }
            runClipBuild(
                source: url,
                sourceSize: nil,
                spec: clipSpec(facing: facing),
                key: key,
                generation: record.generation,
                only: todo,
                facing: facing,
                slot: slot
            )
        case nil:
            slotVariants[key]?.isBuilding = false
        }
    }

    /// What a clip with no camera spec is encoded with: plain H.264 at a
    /// phone's everyday rate and budget, with the full Rec.709 tags the
    /// reference pipeline always writes.
    nonisolated static var fallbackClipSpec: MediaConversionSpec {
        MediaConversionSpec(
            targetWidth: 1920,
            targetHeight: 1080,
            targetFrameRate: 30,
            targetBitrate: 10_000_000,
            targetCodec: "h264",
            targetColorPrimaries: "ITU_R_709_2",
            targetTransferFunction: "ITU_R_709_2",
            targetColorMatrix: "ITU_R_709_2",
            targetProfileLevel: nil
        )
    }

    // MARK: - Bookkeeping

    /// Records one copy landing (`url`) or giving up (`nil`), for the
    /// generation it was made for; anything from an older import is ignored.
    private func noteVariantResult(_ variant: FrameVariant, url: URL?, key: String, generation: Int, facing: CameraFacing, slot: Int) {
        guard slotVariants[key]?.generation == generation else { return }
        slotVariants[key]?.progress[variant.key] = nil
        if let url {
            slotVariants[key]?.ready[variant.key] = url
            slotVariants[key]?.failed.remove(variant.key)
            publishVariants(facing: facing, slot: slot)
        } else {
            slotVariants[key]?.failed.insert(variant.key)
        }
    }

    private func finishVariantBuild(key: String, generation: Int, facing: CameraFacing, slot: Int) {
        guard slotVariants[key]?.generation == generation else { return }
        slotVariants[key]?.isBuilding = false
        slotVariants[key]?.progress = [:]
        variantTasks[key] = nil
        publishVariants(facing: facing, slot: slot)
        if slotVariants[key]?.hasFailures == true {
            Haptics.firm()
        }
    }

    /// Stops any build for a slot and forgets its copies.
    func clearVariants(facing: CameraFacing, slot: Int) {
        let key = Self.variantSlotKey(facing: facing, slot: slot)
        variantTasks[key]?.cancel()
        variantTasks[key] = nil
        let generation = (slotVariants[key]?.generation ?? 0) + 1
        slotVariants[key] = SlotVariants(generation: generation)
        variantService.clear(slotKey: key)
        publishVariants(facing: facing, slot: slot)
    }

    /// Slot 2's copies become slot 1's, with the files moved so their URLs
    /// keep working; slot 2 is left empty.
    func promoteVariants(facing: CameraFacing) {
        let keyOne = Self.variantSlotKey(facing: facing, slot: 0)
        let keyTwo = Self.variantSlotKey(facing: facing, slot: 1)
        variantTasks[keyOne]?.cancel()
        variantTasks[keyOne] = nil
        // A build still running for slot 2 keeps writing under slot 2's key,
        // so it is cancelled rather than left to land in the wrong place.
        variantTasks[keyTwo]?.cancel()
        variantTasks[keyTwo] = nil
        let moved = slotVariants[keyTwo] ?? .empty
        let generation = (slotVariants[keyOne]?.generation ?? 0) + 1
        var promoted = SlotVariants(generation: generation)
        promoted.ready = variantService.relocate(moved.ready, toSlotKey: keyOne, generation: generation)
        slotVariants[keyOne] = promoted
        slotVariants[keyTwo] = SlotVariants(generation: moved.generation + 1)
        variantService.prune(slotKey: keyOne, keeping: generation)
        variantService.clear(slotKey: keyTwo)
        publishVariants(facing: facing, slot: 0)
        publishVariants(facing: facing, slot: 1)
        // A build that was cut short is finished for the promoted slot.
        rebuildVariantsIfIncomplete(facing: facing, slot: 0)
    }

    func swapVariants(facing: CameraFacing) {
        let keyOne = Self.variantSlotKey(facing: facing, slot: 0)
        let keyTwo = Self.variantSlotKey(facing: facing, slot: 1)
        variantTasks[keyOne]?.cancel()
        variantTasks[keyTwo]?.cancel()
        variantTasks[keyOne] = nil
        variantTasks[keyTwo] = nil
        let one = slotVariants[keyOne] ?? .empty
        let two = slotVariants[keyTwo] ?? .empty
        var newOne = SlotVariants(generation: one.generation + 1)
        var newTwo = SlotVariants(generation: two.generation + 1)
        newOne.ready = variantService.relocate(two.ready, toSlotKey: keyOne, generation: newOne.generation)
        newTwo.ready = variantService.relocate(one.ready, toSlotKey: keyTwo, generation: newTwo.generation)
        slotVariants[keyOne] = newOne
        slotVariants[keyTwo] = newTwo
        variantService.prune(slotKey: keyOne, keeping: newOne.generation)
        variantService.prune(slotKey: keyTwo, keeping: newTwo.generation)
        publishVariants(facing: facing, slot: 0)
        publishVariants(facing: facing, slot: 1)
        rebuildVariantsIfIncomplete(facing: facing, slot: 0)
        rebuildVariantsIfIncomplete(facing: facing, slot: 1)
    }

    /// Starts the copies again for a slot whose set is missing any frame —
    /// after a swap or promote cut a build short.
    private func rebuildVariantsIfIncomplete(facing: CameraFacing, slot: Int) {
        guard !variants(facing: facing, slot: slot).isComplete else { return }
        switch sourceType(facing: facing, slot: slot) {
        case .image:
            if let image = previewImage(facing: facing, slot: slot) {
                startPhotoVariants(image, facing: facing, slot: slot)
            }
        case .video:
            if let url = videoURL(facing: facing, slot: slot) {
                startClipVariants(source: url, sourceSize: nil, spec: clipSpec(facing: facing), facing: facing, slot: slot)
            }
        case nil:
            break
        }
    }

    func videoURL(facing: CameraFacing, slot: Int) -> URL? {
        switch (facing, slot) {
        case (.front, 0): frontVideoURL
        case (.front, _): frontVideoURL2
        case (.back, 0): backVideoURL
        case (.back, _): backVideoURL2
        }
    }

    /// The camera conversion spec for a facing, when a profile provides one.
    func clipSpec(facing: CameraFacing) -> MediaConversionSpec? {
        guard let profile = activeProfile else { return nil }
        let camera = facing == .front ? profile.frontCamera : profile.backCamera
        guard let camera else { return nil }
        return profile.conversionSpec(for: camera)
    }

    // MARK: - Handing the copies to the page

    /// The page's map of frame key to URL for one slot, as a JS literal.
    func variantMapJS(facing: CameraFacing, slot: Int) -> String {
        let v = variants(facing: facing, slot: slot)
        let isVideo = sourceType(facing: facing, slot: slot) == .video
        let host = facing == .front ? (slot == 0 ? "front" : "front2") : (slot == 0 ? "back" : "back2")
        let pairs = FrameVariant.all.compactMap { variant -> String? in
            guard v.ready[variant.key] != nil else { return nil }
            let url = isVideo
                ? "fslvideo://\(host)?v=\(variant.key)&g=\(v.generation)"
                : "fslimage://\(facing.rawValue)?i=\(slot)&v=\(variant.key)&g=\(v.generation)"
            return "'\(variant.key)':'\(url)'"
        }
        return "{\(pairs.joined(separator: ","))}"
    }

    private func publishVariants(facing: CameraFacing, slot: Int) {
        let key = Self.variantSlotKey(facing: facing, slot: slot)
        let ready = slotVariants[key]?.ready ?? [:]
        imageSchemeHandler.variantFiles[key] = ready
        schemeHandler.variantFiles[key] = ready
        guard isMediaActive, let webView, sourceType(facing: facing, slot: slot) != nil else { return }
        webView.evaluateJavaScript(
            StyleSheetProvider.variantPushScript(
                isBack: facing == .back,
                slot: slot,
                mapJS: variantMapJS(facing: facing, slot: slot)
            ),
            completionHandler: nil
        )
    }
}
