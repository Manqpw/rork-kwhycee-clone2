import AVFoundation
import Foundation
import UIKit
import WebKit

/// Loading, converting and clearing the four media slots.
extension BrowserViewModel {

    // MARK: - Source loading (sequence-aware)

    func loadSource(image: UIImage, facing: CameraFacing, slot: SequenceSlot = .one) {
        // Media 2 requires Media 1 to already be filled.
        if slot == .two {
            let hasOne = facing == .front ? frontSourceType != nil : backSourceType != nil
            guard hasOne else { return }
        }

        switch (facing, slot) {
        case (.front, .one):
            frontImage = image
            frontVideoURL = nil
            frontSourceType = .image
            schemeHandler.frontVideoFileURL = nil
            if let old = convertedFrontVideoURL { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL = nil }
        case (.front, .two):
            frontImage2 = image
            frontVideoURL2 = nil
            frontSourceType2 = .image
            if let old = convertedFrontVideoURL2 { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL2 = nil }
        case (.back, .one):
            backImage = image
            backVideoURL = nil
            backSourceType = .image
            schemeHandler.backVideoFileURL = nil
            if let old = convertedBackVideoURL { try? FileManager.default.removeItem(at: old); convertedBackVideoURL = nil }
        case (.back, .two):
            backImage2 = image
            backVideoURL2 = nil
            backSourceType2 = .image
            if let old = convertedBackVideoURL2 { try? FileManager.default.removeItem(at: old); convertedBackVideoURL2 = nil }
        }

        resetSlotPresentation(facing: facing, slot: slot)
        dropKeptSlot(facing: facing, slot: slot.rawValue)

        // Fresh media means the user intends to use it — enable delivery now
        // that a source exists. Manual switch-off stays sticky until the next
        // import.
        setMediaActive(true)

        let cam: CameraDeviceSpec? = facing == .front ? activeProfile?.frontCamera : activeProfile?.backCamera
        if activeProfile != nil, let cam, facing == .front {
            // The photo keeps its own shape and enough resolution to fill the
            // largest frame sites ask for. Squeezing it into one fixed camera
            // size on the way in was what left a widescreen ask upscaling from
            // a portrait box.
            let converter = mediaConverter
            let exif = exifService
            let hw = activeProfile?.deviceHardware
            let slotIndex = slot.rawValue
            isConverting = true
            conversionProgress = "Preparing front media \(slot.label)…"
            conversionPercent = 0.5
            frontStillTasks[slotIndex]?.cancel()
            frontStillTasks[slotIndex] = Task { [weak self] in
                let prepared = await Self.prepareFrontStill(
                    image,
                    converter: converter,
                    exif: exif,
                    camera: cam,
                    hardware: hw
                )
                guard let self, !Task.isCancelled else { return }
                if slotIndex == 0 {
                    self.frontImage = prepared.converted
                    self.imageSchemeHandler.frontImageData = prepared.exifData
                    self.imageSchemeHandler.setFrontSourceImage(prepared.converted, slot: 0)
                } else {
                    self.frontImage2 = prepared.converted
                    self.imageSchemeHandler.setFrontSourceImage(prepared.converted, slot: 1)
                }
                self.isConverting = false
                self.conversionProgress = ""
                self.conversionPercent = 0
                self.rememberKeptSlot(facing: .front, slot: slotIndex)
                self.ensureFaceMap(for: prepared.converted)
                if self.isMediaActive { self.syncMediaToPage() }
                self.startPhotoVariants(prepared.converted, facing: .front, slot: slotIndex)
            }
        } else if facing == .back {
            // Back Take Photo path stamps the native template on demand, so there is
            // no conversion work here — store the source and show it straight away.
            if slot.rawValue == 0 {
                backImage = image
                imageSchemeHandler.setBackSourceImage(image, slot: 0)
                imageSchemeHandler.backImageData = nil
            } else {
                backImage2 = image
                imageSchemeHandler.setBackSourceImage(image, slot: 1)
            }
            imageSchemeHandler.stampBackOnDemand = true
            rememberKeptSlot(facing: .back, slot: slot.rawValue)
            ensureFaceMap(for: image)
            if isMediaActive { syncMediaToPage() }
            startPhotoVariants(image, facing: .back, slot: slot.rawValue)
        } else {
            generateEXIFForImage(image, facing: facing, slot: slot)
            rememberKeptSlot(facing: facing, slot: slot.rawValue)
            ensureFaceMap(for: image)
            if isMediaActive { syncMediaToPage() }
            startPhotoVariants(image, facing: facing, slot: slot.rawValue)
        }
    }

    private func generateEXIFForImage(_ image: UIImage, facing: CameraFacing, slot: SequenceSlot) {
        let slotIndex = slot.rawValue
        if facing == .back {
            // Back stills are stamped on demand, so there is nothing to compute.
            imageSchemeHandler.setBackSourceImage(image, slot: slotIndex)
            imageSchemeHandler.stampBackOnDemand = true
            if slotIndex == 0 { imageSchemeHandler.backImageData = nil }
            return
        }

        let cam = activeProfile?.frontCamera
        let hw = activeProfile?.deviceHardware
        let exif = exifService
        frontStillTasks[slotIndex]?.cancel()
        frontStillTasks[slotIndex] = Task { [weak self] in
            let data = await Self.stampEXIF(image, exif: exif, camera: cam, hardware: hw)
            guard let self, !Task.isCancelled else { return }
            if slotIndex == 0 {
                self.imageSchemeHandler.frontImageData = data
                self.imageSchemeHandler.setFrontSourceImage(image, slot: 0)
            } else {
                self.imageSchemeHandler.setFrontSourceImage(image, slot: 1)
            }
        }
    }

    /// A front still made ready for injection, off the main actor.
    nonisolated private struct PreparedFrontStill: Sendable {
        let converted: UIImage
        let exifData: Data?
    }

    /// Resizing and EXIF stamping are heavy; they run on the concurrent pool
    /// and only plain values come back.
    @concurrent
    nonisolated private static func prepareFrontStill(
        _ image: UIImage,
        converter: MediaConverterService,
        exif: EXIFMetadataService,
        camera: CameraDeviceSpec?,
        hardware: DeviceHardwareSpec?
    ) async -> PreparedFrontStill {
        let converted = converter.prepareStillForInjection(image)
        let exifData = exif.jpegDataWithEXIF(image: converted, camera: camera, hardware: hardware)
        return PreparedFrontStill(converted: converted, exifData: exifData)
    }

    @concurrent
    nonisolated private static func stampEXIF(
        _ image: UIImage,
        exif: EXIFMetadataService,
        camera: CameraDeviceSpec?,
        hardware: DeviceHardwareSpec?
    ) async -> Data? {
        exif.jpegDataWithEXIF(image: image, camera: camera, hardware: hardware)
    }

    /// - Parameter isPrepared: the clip already carries this camera's exact
    ///   spec, so re-encoding would only cost time and stack a second
    ///   generation of compression on top.
    func loadSource(videoURL: URL, facing: CameraFacing, slot: SequenceSlot = .one, isPrepared: Bool = false) {
        // Media 2 requires Media 1 to already be filled.
        if slot == .two {
            let hasOne = facing == .front ? frontSourceType != nil : backSourceType != nil
            guard hasOne else { return }
        }

        dropKeptSlot(facing: facing, slot: slot.rawValue)

        switch (facing, slot) {
        case (.front, .one):
            frontVideoURL = videoURL
            frontImage = nil
            frontSourceType = .video
            if let old = convertedFrontVideoURL { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL = nil }
        case (.front, .two):
            frontVideoURL2 = videoURL
            frontImage2 = nil
            frontSourceType2 = .video
            if let old = convertedFrontVideoURL2 { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL2 = nil }
        case (.back, .one):
            backVideoURL = videoURL
            backImage = nil
            backSourceType = .video
            if let old = convertedBackVideoURL { try? FileManager.default.removeItem(at: old); convertedBackVideoURL = nil }
        case (.back, .two):
            backVideoURL2 = videoURL
            backImage2 = nil
            backSourceType2 = .video
            if let old = convertedBackVideoURL2 { try? FileManager.default.removeItem(at: old); convertedBackVideoURL2 = nil }
        }

        resetSlotPresentation(facing: facing, slot: slot)

        // Same intent as the photo path: import ⇒ enable.
        setMediaActive(true)

        let cam: CameraDeviceSpec? = facing == .front ? activeProfile?.frontCamera : activeProfile?.backCamera
        if let profile = activeProfile, let cam, !isPrepared {
            let converter = mediaConverter
            let label = "\(facing == .front ? "front" : "back") \(slot.label)"
            let slotIndex = slot.rawValue
            isConverting = true
            conversionPercent = 0
            conversionProgress = "Preparing \(label)…"

            Task {
                // The clip is encoded in the orientation it was shot in: a
                // portrait clip forced into a landscape box arrived letterboxed
                // with bars a site could see.
                let sourceSize = await Self.displaySize(ofVideoAt: videoURL)
                let spec = profile.conversionSpec(for: cam, sourceSize: sourceSize)
                self.conversionProgress = "Transcoding \(label) \(spec.targetWidth)×\(spec.targetHeight) @\(spec.targetFrameRate)fps…"

                let outputURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("converted_\(facing == .front ? "f" : "b")\(slotIndex)_\(UUID().uuidString).mov")

                let success = await converter.convertVideoWithProgress(videoURL, spec: spec, outputURL: outputURL) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.conversionPercent = progress
                        self?.conversionProgress = "\(label.capitalized): \(Int(progress * 100))%"
                    }
                }

                let finalURL = success ? outputURL : videoURL
                switch (facing, slot) {
                case (.front, .one):
                    if success { self.convertedFrontVideoURL = outputURL }
                    self.frontVideoURL = finalURL
                    self.schemeHandler.frontVideoFileURL = finalURL
                case (.front, .two):
                    if success { self.convertedFrontVideoURL2 = outputURL }
                    self.frontVideoURL2 = finalURL
                    self.schemeHandler.frontVideoFileURL2 = finalURL
                case (.back, .one):
                    if success { self.convertedBackVideoURL = outputURL }
                    self.backVideoURL = finalURL
                    self.schemeHandler.backVideoFileURL = finalURL
                case (.back, .two):
                    if success { self.convertedBackVideoURL2 = outputURL }
                    self.backVideoURL2 = finalURL
                    self.schemeHandler.backVideoFileURL2 = finalURL
                }
                self.isConverting = false
                self.conversionProgress = ""
                self.conversionPercent = 0
                if self.isMediaActive { self.syncMediaToPage() }
                // The six frame copies come off the converted clip, so they
                // carry its rate, codec and colour and differ only in size.
                self.startClipVariants(
                    source: finalURL,
                    sourceSize: success ? CGSize(width: spec.targetWidth, height: spec.targetHeight) : sourceSize,
                    spec: spec,
                    facing: facing,
                    slot: slotIndex
                )
            }
        } else {
            switch (facing, slot) {
            case (.front, .one): schemeHandler.frontVideoFileURL = videoURL
            case (.front, .two): schemeHandler.frontVideoFileURL2 = videoURL
            case (.back, .one): schemeHandler.backVideoFileURL = videoURL
            case (.back, .two): schemeHandler.backVideoFileURL2 = videoURL
            }
            if isMediaActive { syncMediaToPage() }
            startClipVariants(source: videoURL, sourceSize: nil, spec: clipSpec(facing: facing), facing: facing, slot: slot.rawValue)
        }
    }

    /// A clip's size as it is meant to be seen, with any rotation applied.
    ///
    /// A portrait clip is very often stored landscape with a quarter turn in
    /// its transform, so the stored size alone would read the wrong way round.
    nonisolated static func displaySize(ofVideoAt url: URL) async -> CGSize? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        guard let natural = try? await track.load(.naturalSize) else { return nil }
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let applied = natural.applying(transform)
        let size = CGSize(width: abs(applied.width), height: abs(applied.height))
        guard size.width > 0, size.height > 0 else { return nil }
        return size
    }

    /// Assigns a library clip to the one camera it was prepared for.
    func loadSavedVideo(_ video: SavedVideo) {
        if let frontURL = videoLibrary.frontVideoURL(for: video) {
            loadSource(videoURL: frontURL, facing: .front, slot: .one, isPrepared: true)
        }
        if let backURL = videoLibrary.backVideoURL(for: video) {
            loadSource(videoURL: backURL, facing: .back, slot: .one, isPrepared: true)
        }
    }

    func loadSavedVideo(_ video: SavedVideo, facing: CameraFacing, slot: SequenceSlot) {
        let exactMatch = facing == .front
            ? videoLibrary.frontVideoURL(for: video)
            : videoLibrary.backVideoURL(for: video)

        // Already encoded to this camera's spec on import, so hand it straight
        // over rather than doing the same work a second time.
        if let exactMatch {
            loadSource(videoURL: exactMatch, facing: facing, slot: slot, isPrepared: true)
            return
        }

        // Assigned to the camera it was not prepared for — re-encode so the
        // output still matches the spec the page is told about.
        guard let fallback = videoLibrary.preparedVideoURL(for: video)
            ?? videoLibrary.originalVideoURL(for: video) else { return }
        loadSource(videoURL: fallback, facing: facing, slot: slot)
    }

    func clearSource(facing: CameraFacing, slot: SequenceSlot? = nil) {
        if let slot {
            if slot == .one {
                // Removing Media 1 while Media 2 is filled → shift 2 → 1, free 2.
                promoteSlotTwoIfNeeded(facing: facing)
            } else {
                clearSlot(facing: facing, slot: .two)
            }
        } else {
            clearSlot(facing: facing, slot: .one)
            clearSlot(facing: facing, slot: .two)
        }
        if !hasSource {
            isMediaActive = false
            isOverlayActive = false
            // The document-start state script has to follow the sources out:
            // a stale one would inject the cleared media into the next page
            // this session loads.
            updateUserScripts()
        }
        clampQueueIndices()
        syncMediaToPage()
    }

    /// When Media 1 is removed and Media 2 exists, move Media 2 into Media 1 and free Media 2.
    private func promoteSlotTwoIfNeeded(facing: CameraFacing) {
        switch facing {
        case .front:
            guard frontSourceType2 != nil else {
                clearSlot(facing: .front, slot: .one)
                return
            }
            // Drop old slot-1 converted file if present and different from slot 2.
            if let old = convertedFrontVideoURL, old != convertedFrontVideoURL2 {
                try? FileManager.default.removeItem(at: old)
            }
            // Move slot 2 → slot 1
            frontImage = frontImage2
            frontVideoURL = frontVideoURL2
            frontSourceType = frontSourceType2
            convertedFrontVideoURL = convertedFrontVideoURL2
            convertedFrontVideoURL2 = nil
            frontLiveZoom = 1
            promoteVariants(facing: .front)
            facePrep = .empty
            facePrepError = nil
            schemeHandler.frontVideoFileURL = schemeHandler.frontVideoFileURL2 ?? frontVideoURL
            schemeHandler.frontVideoFileURL2 = nil
            if let img = frontImage {
                imageSchemeHandler.setFrontSourceImage(img, slot: 0)
            } else {
                imageSchemeHandler.setFrontSourceImage(nil, slot: 0)
            }
            // Prefer on-demand/fallback rebuild after promote.
            imageSchemeHandler.frontImageData = nil
            // Clear slot 2
            frontImage2 = nil
            frontVideoURL2 = nil
            frontSourceType2 = nil
            imageSchemeHandler.setFrontSourceImage(nil, slot: 1)
            rememberKeptSlot(facing: .front, slot: 0)
            dropKeptSlot(facing: .front, slot: 1)
        case .back:
            guard backSourceType2 != nil else {
                clearSlot(facing: .back, slot: .one)
                return
            }
            if let old = convertedBackVideoURL, old != convertedBackVideoURL2 {
                try? FileManager.default.removeItem(at: old)
            }
            backImage = backImage2
            backVideoURL = backVideoURL2
            backSourceType = backSourceType2
            convertedBackVideoURL = convertedBackVideoURL2
            convertedBackVideoURL2 = nil
            backLiveZoom = 1
            promoteVariants(facing: .back)
            schemeHandler.backVideoFileURL = schemeHandler.backVideoFileURL2 ?? backVideoURL
            schemeHandler.backVideoFileURL2 = nil
            if let img = backImage {
                imageSchemeHandler.setBackSourceImage(img, slot: 0)
            } else {
                imageSchemeHandler.setBackSourceImage(nil, slot: 0)
            }
            imageSchemeHandler.backImageData = nil
            imageSchemeHandler.stampBackOnDemand = true
            // Clear slot 2
            backImage2 = nil
            backVideoURL2 = nil
            backSourceType2 = nil
            imageSchemeHandler.setBackSourceImage(nil, slot: 1)
            rememberKeptSlot(facing: .back, slot: 0)
            dropKeptSlot(facing: .back, slot: 1)
        }
    }

    private func clearSlot(facing: CameraFacing, slot: SequenceSlot) {
        switch (facing, slot) {
        case (.front, .one):
            frontImage = nil
            frontVideoURL = nil
            frontSourceType = nil
            schemeHandler.frontVideoFileURL = nil
            imageSchemeHandler.frontImageData = nil
            imageSchemeHandler.setFrontSourceImage(nil, slot: 0)
            if let old = convertedFrontVideoURL { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL = nil }
            facePrep = .empty
            facePrepError = nil
        case (.front, .two):
            frontImage2 = nil
            frontVideoURL2 = nil
            frontSourceType2 = nil
            schemeHandler.frontVideoFileURL2 = nil
            imageSchemeHandler.setFrontSourceImage(nil, slot: 1)
            if let old = convertedFrontVideoURL2 { try? FileManager.default.removeItem(at: old); convertedFrontVideoURL2 = nil }
            facePrep = .empty
            facePrepError = nil
        case (.back, .one):
            backImage = nil
            backVideoURL = nil
            backSourceType = nil
            schemeHandler.backVideoFileURL = nil
            imageSchemeHandler.backImageData = nil
            imageSchemeHandler.setBackSourceImage(nil, slot: 0)
            if let old = convertedBackVideoURL { try? FileManager.default.removeItem(at: old); convertedBackVideoURL = nil }
        case (.back, .two):
            backImage2 = nil
            backVideoURL2 = nil
            backSourceType2 = nil
            schemeHandler.backVideoFileURL2 = nil
            imageSchemeHandler.setBackSourceImage(nil, slot: 1)
            if let old = convertedBackVideoURL2 { try? FileManager.default.removeItem(at: old); convertedBackVideoURL2 = nil }
        }
        dropKeptSlot(facing: facing, slot: slot.rawValue)
        clearVariants(facing: facing, slot: slot.rawValue)
    }

    func clearAllSources() {
        clearSource(facing: .front)
        clearSource(facing: .back)
        isMediaActive = false
        isOverlayActive = false
        syncMediaToPage()
    }

    func clearAllSequences() {
        keptStills.clearAll()
        clearAllSources()
        imageSchemeHandler.clearAllSourceImages()
        frontQueueIndex = 0
        backQueueIndex = 0
        // Reset JS sequence counters
        webView?.evaluateJavaScript(
            "(function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(s){s.fi=0;s.bi=0;s.fseq=[];s.bseq=[];s.a=false;}})()",
            completionHandler: nil
        )
    }

    /// New media in a slot starts at the plain cover-fit. Front still prep is
    /// tied to the still it was made from, so it is dropped when that changes.
    private func resetSlotPresentation(facing: CameraFacing, slot: SequenceSlot) {
        if facing == .front {
            facePrep = .empty
            facePrepError = nil
        }
        // The live zoom belongs to the media that was playing, so fresh media
        // starts back at the untouched fit.
        resetLiveZoom(facing: facing)
    }

    /// Drops one camera's live zoom back to the untouched fit.
    func resetLiveZoom(facing: CameraFacing) {
        let current = facing == .front ? frontLiveZoom : backLiveZoom
        guard current != 1 else { return }
        if facing == .front { frontLiveZoom = 1 } else { backLiveZoom = 1 }
        pushLiveZoom()
    }

    /// Keeps the mirrored queue positions inside the slots that still exist.
    private func clampQueueIndices() {
        if frontQueueIndex >= frontSlotCount { frontQueueIndex = 0 }
        if backQueueIndex >= backSlotCount { backQueueIndex = 0 }
    }

    func setMediaActive(_ active: Bool) {
        guard hasSource || !active else { return }
        let wasActive = isMediaActive
        isMediaActive = active
        updateUserScripts()
        syncMediaToPage()
        if wasActive && !active {
            finishInjectSession(reason: "Enable Media turned off", autoOff: false)
        }
    }
}
