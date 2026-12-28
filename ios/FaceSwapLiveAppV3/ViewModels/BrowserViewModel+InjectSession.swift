import Foundation
import UIKit
import WebKit

extension BrowserViewModel {

    /// The camera the prompt opens on. The side the site actually asked for
    /// leads whenever that queue holds media — a facial-verification page that
    /// asked for the rear camera must never open its card showing the front
    /// queue just because both hold media. Only an empty requested side falls
    /// back to the other one, so the card always has something to show.
    func preferredPromptFacing(for prompt: MediaRequestPrompt?) -> CameraFacing {
        if let prompt {
            if hasMedia(facing: prompt.resolvedFacing) { return prompt.resolvedFacing }
            let other: CameraFacing = prompt.resolvedFacing == .back ? .front : .back
            if hasMedia(facing: other) { return other }
            return prompt.resolvedFacing
        }
        if hasBackSource { return .back }
        if hasFrontSource { return .front }
        return .back
    }

    func hasMedia(facing: CameraFacing) -> Bool {
        facing == .front ? hasFrontSource : hasBackSource
    }

    func slotCount(facing: CameraFacing) -> Int {
        facing == .front ? frontSlotCount : backSlotCount
    }

    func queueIndex(facing: CameraFacing) -> Int {
        facing == .front ? frontQueueIndex : backQueueIndex
    }

    func previewImage(facing: CameraFacing, slot: Int) -> UIImage? {
        let stored: UIImage?
        switch (facing, slot) {
        case (.front, 0): stored = frontImage
        case (.front, _): stored = frontImage2
        case (.back, 0): stored = backImage
        case (.back, _): stored = backImage2
        }
        let key = facing == .back ? "back" : "front"
        guard let stored else {
            CaptureBank.shared.invalidate(facing: key, slot: slot)
            return nil
        }
        CaptureBank.shared.store(stored, facing: key, slot: slot)
        return stored
    }

    func sourceType(facing: CameraFacing, slot: Int) -> SourceMediaType? {
        switch (facing, slot) {
        case (.front, 0): frontSourceType
        case (.front, _): frontSourceType2
        case (.back, 0): backSourceType
        case (.back, _): backSourceType2
        }
    }

    func isStill(facing: CameraFacing, slot: Int) -> Bool {
        sourceType(facing: facing, slot: slot) == .image
    }

    // `videoURL(facing:slot:)` lives in +Variants beside the variant builders.

    /// True when anything (still or clip) is loaded in that slot.
    func hasSource(facing: CameraFacing, slot: Int) -> Bool {
        sourceType(facing: facing, slot: slot) != nil
    }

    /// The live zoom the running feed applies for that camera; 1 is untouched.
    func liveZoom(facing: CameraFacing) -> Double {
        facing == .front ? frontLiveZoom : backLiveZoom
    }

    /// Moves this camera's queue so Next and the pill agree with the card.
    func setQueueIndex(_ index: Int, facing: CameraFacing) {
        let count = slotCount(facing: facing)
        guard count > 0 else { return }
        let clamped = min(max(0, index), count - 1)
        if facing == .front {
            frontQueueIndex = clamped
            webView?.evaluateJavaScript(
                StyleSheetProvider.setQueueIndexScript(front: clamped, back: nil),
                completionHandler: nil
            )
        } else {
            backQueueIndex = clamped
            webView?.evaluateJavaScript(
                StyleSheetProvider.setQueueIndexScript(front: nil, back: clamped),
                completionHandler: nil
            )
        }
    }

    // MARK: - Live zoom

    /// Camera the zoom buttons act on: whichever one a site is pulling from.
    var liveZoomFacing: CameraFacing? {
        guard isLiveStreamActive, let facing = activeStreamFacing else { return nil }
        guard slotCount(facing: facing) > 0 else { return nil }
        return facing
    }

    /// True while the floating tools should offer zoom at all.
    var canZoomLiveFeed: Bool { liveZoomFacing != nil }

    /// The zoom the running feed is drawing at right now.
    var liveZoom: Double {
        guard let facing = liveZoomFacing else { return 1 }
        return facing == .front ? frontLiveZoom : backLiveZoom
    }

    /// Moves the running feed's zoom by one step, or straight to a value.
    ///
    /// Still or clip, the page reads it on the very next frame over the
    /// centred cover-fit. Returns the zoom actually landed on, already
    /// clamped and snapped.
    @discardableResult
    func setLiveZoom(_ zoom: Double) -> Double {
        guard let facing = liveZoomFacing else { return 1 }
        var next = LiveZoom.clamp(zoom)
        // 100% is the untouched fit, so the step ladder always lands on it
        // exactly rather than passing within a hair of it.
        if abs(next - 1) < LiveZoom.step * 0.5 { next = 1 }
        if facing == .front { frontLiveZoom = next } else { backLiveZoom = next }
        pushLiveZoom()
        return next
    }

    @discardableResult
    func stepLiveZoom(by delta: Double) -> Double {
        setLiveZoom(liveZoom + delta)
    }

    func pushLiveZoom() {
        webView?.evaluateJavaScript(
            StyleSheetProvider.liveZoomPushScript(front: frontLiveZoom, back: backLiveZoom),
            completionHandler: nil
        )
    }

    /// How the phone is being held. The window scene is the one source of
    /// truth for the turn (device orientation can disagree — face up, rotation
    /// lock); the web view's own shape stands in when the scene is unknown,
    /// so the app and the page can never tell two different stories.
    var interfaceIsPortrait: Bool {
        guard let webView else { return true }
        if let interface = webView.window?.windowScene?.interfaceOrientation {
            return interface.isPortrait
        }
        return webView.bounds.height >= webView.bounds.width
    }

    /// The camera row the page will serve for this prompt.
    func servedCamera(prompt: MediaRequestPrompt, facing: CameraFacing) -> AuditCamera? {
        if let label = prompt.requestedCameraLabel,
           let pinned = behavior.audit.cameras.first(where: { $0.label == label }) {
            return pinned
        }
        if let id = prompt.requestedDeviceId,
           let pinned = behavior.audit.cameras.first(where: { $0.deviceId == id }) {
            return pinned
        }
        return facing == .front ? behavior.audit.defaultUserCamera : behavior.audit.defaultEnvironmentCamera
    }

    /// Size the live feed will actually report for this ask.
    func previewCanvasSize(prompt: MediaRequestPrompt, facing: CameraFacing) -> (Int, Int) {
        let camera = servedCamera(prompt: prompt, facing: facing)
        if prompt.requestedWidth != nil || prompt.requestedHeight != nil {
            if let camera {
                let mode = camera.resolveMode(
                    width: prompt.requestedWidth,
                    height: prompt.requestedHeight,
                    aspect: nil
                )
                return (mode.width, mode.height)
            }
            if let width = prompt.requestedWidth, let height = prompt.requestedHeight {
                return (width, height)
            }
        }
        // A pinned id answers 640×480. A user facingMode ask is 480×640.
        // Every other unsized ask, including `{video:true}`, is 640×480.
        if prompt.requestedDeviceId == nil,
           facing == .front,
           prompt.facingExplicit,
           prompt.requestedFacing == "user" {
            return (480, 640)
        }
        return (640, 480)
    }

    func sendingSizeText(prompt: MediaRequestPrompt, facing: CameraFacing) -> String {
        let size = previewCanvasSize(prompt: prompt, facing: facing)
        return "\(size.0)×\(size.1)"
    }

    func sendingFrameRateText(prompt: MediaRequestPrompt, facing: CameraFacing) -> String {
        let audit = behavior.audit
        let camera = servedCamera(prompt: prompt, facing: facing)
        if let fps = prompt.requestedFrameRate, fps > 0 {
            if behavior.settings.useAuditProfile {
                if let camera {
                    return "\(Int(camera.resolveFrameRate(fps))) fps"
                }
                return "\(Int(audit.clampFrameRate(fps))) fps"
            }
            return "\(Int(fps)) fps"
        }
        if let camera {
            return "\(Int(camera.grantedFrameRate)) fps"
        }
        return "30 fps"
    }

    /// True when capability checking would refuse this ask exactly as hardware did.
    func wouldRefuseAsk(_ prompt: MediaRequestPrompt, facing: CameraFacing) -> Bool {
        guard behavior.settings.capabilityValidation, behavior.settings.useAuditProfile else { return false }
        let camera = servedCamera(prompt: prompt, facing: facing)
        guard let camera else { return false }
        if let width = prompt.requestedWidth, width > camera.maxWidth { return true }
        if let height = prompt.requestedHeight, height > camera.maxHeight { return true }
        if let fps = prompt.requestedFrameRate, fps > camera.maxFrameRate || fps == 0 { return true }
        return false
    }

    func cameraPermissionText(host: String) -> String {
        behavior.isCameraGranted(host: host) ? "Granted" : "Prompt"
    }

    func microphonePermissionText(host: String) -> String {
        behavior.isMicrophoneGranted(host: host) ? "Granted" : "Prompt"
    }

    /// What `enumerateDevices` is allowed to show this site right now.
    func learnedDevicesText(host: String) -> String {
        if !behavior.settings.useAuditProfile {
            return "Device list follows the live page."
        }
        if !behavior.isCameraGranted(host: host) {
            return "Nameless camera and microphone (before grant)."
        }
        let cameras = behavior.audit.cameras.sorted { $0.order < $1.order }
        let names = cameras.map { "\($0.label) \($0.resolutionSummary)" }
        return names.joined(separator: " · ")
    }

    func resetInjectSessionForNewDocument() {
        if pendingRecap != nil { return }
        injectSession.reset()
        observedFeed = nil
        lastPromptAsk = nil
        expectLiveServeFromPrompt = false
    }

    func noteSessionStartedIfNeeded() {
        guard behavior.settings.autoOffAfterOnePass || behavior.settings.showSequenceRecap else { return }
        guard !injectSession.hasStarted else { return }
        injectSession.host = currentURL?.host() ?? ""
        injectSession.startedAt = Date()
    }

    func updateObservedFeed(from payload: [String: Any], active: Bool) {
        let facing = payload["facing"] as? String ?? observedFeed?.facing ?? ""
        let width = payload["w"] as? Int ?? observedFeed?.width ?? 0
        let height = payload["h"] as? Int ?? observedFeed?.height ?? 0
        let fps = payload["fps"] as? Int ?? observedFeed?.frameRate ?? 0
        let label = payload["label"] as? String ?? observedFeed?.cameraLabel ?? ""
        let format = payload["format"] as? String ?? observedFeed?.format ?? "I420"
        observedFeed = ObservedFeedSnapshot(
            width: width,
            height: height,
            frameRate: fps,
            format: format,
            cameraLabel: label,
            facing: facing,
            isActive: active,
            pageHoldsFeed: active
        )
    }

    func handleServedPayload(_ payload: [String: Any]) {
        let facingRaw = payload["facing"] as? String ?? ""
        let isBack = facingRaw == "environment"
        let servedFacing: CameraFacing = isBack ? .back : .front
        let slot = payload["slot"] as? Int ?? (isBack ? backQueueIndex : frontQueueIndex)
        if isStill(facing: servedFacing, slot: slot) {
            livingFeed = LivingFeedSignal(facing: servedFacing, slot: slot)
        } else {
            livingFeed = nil
        }
        guard behavior.settings.autoOffAfterOnePass || behavior.settings.showSequenceRecap else { return }
        markSlotServed(facing: servedFacing, slot: slot)

        if expectLiveServeFromPrompt {
            expectLiveServeFromPrompt = false
            checkOnePassComplete()
            return
        }

        if lastPromptAsk == nil {
            noteSessionStartedIfNeeded()
            let facingLabel = isBack ? "Back" : "Front"
            let size = observedFeed.map { "\($0.width)×\($0.height)" } ?? "Device default"
            let fps = observedFeed.map { "\($0.frameRate) fps" } ?? "—"
            appendRecapEvent(
                RecapEvent(
                    kind: .live,
                    host: currentURL?.host() ?? injectSession.host,
                    askedFacing: "Unspecified",
                    sentFacing: facingLabel,
                    askedSize: "Any size",
                    sentSize: size,
                    askedFrameRate: "Any rate",
                    sentFrameRate: fps,
                    wantsAudio: payload["audio"] as? Bool ?? false,
                    cropPercent: cropPercentIfNeeded(facing: isBack ? .back : .front, slot: slot),
                    note: "Unprompted inject"
                )
            )
        }
        checkOnePassComplete()
    }

    func recordPromptDecision(_ prompt: MediaRequestPrompt, _ decision: MediaRequestDecision) {
        if decision.cancelled {
            lastPromptAsk = nil
            expectLiveServeFromPrompt = false
            return
        }

        lastPromptAsk = prompt
        let userChose = decision.facing != nil
        if !userChose {
            // Timeout / stacked / silenced fallthrough: site defaults, not the preview.
            appendRecapEvent(
                RecapEvent(
                    kind: prompt.kind,
                    host: prompt.host,
                    askedFacing: prompt.requestedFacingText,
                    sentFacing: prompt.resolvedFacing == .back ? "Back" : "Front",
                    askedSize: prompt.requestedSizeText,
                    sentSize: sendingSizeText(prompt: prompt, facing: prompt.resolvedFacing),
                    askedFrameRate: prompt.requestedFrameRateText,
                    sentFrameRate: sendingFrameRateText(prompt: prompt, facing: prompt.resolvedFacing),
                    wantsAudio: prompt.wantsAudio,
                    cropPercent: nil,
                    note: "Timed out — site defaults"
                )
            )
            expectLiveServeFromPrompt = prompt.kind == .live
            return
        }

        let sentFacing = decision.facing ?? prompt.resolvedFacing
        let slot = decision.slot ?? queueIndex(facing: sentFacing)
        noteSessionStartedIfNeeded()
        markSlotServed(facing: sentFacing, slot: slot)

        let crop = cropPercentIfNeeded(facing: sentFacing, slot: slot)
        appendRecapEvent(
            RecapEvent(
                kind: prompt.kind,
                host: prompt.host,
                askedFacing: prompt.requestedFacingText,
                sentFacing: sentFacing == .back ? "Back" : "Front",
                askedSize: prompt.kind == .live ? prompt.requestedSizeText : (prompt.accept?.isEmpty == false ? prompt.accept! : "Any file"),
                sentSize: prompt.kind == .live
                    ? sendingSizeText(prompt: prompt, facing: sentFacing)
                    : sendingItemLabel(facing: sentFacing, slot: slot),
                askedFrameRate: prompt.kind == .live ? prompt.requestedFrameRateText : "—",
                sentFrameRate: prompt.kind == .live ? sendingFrameRateText(prompt: prompt, facing: sentFacing) : "—",
                wantsAudio: prompt.wantsAudio,
                cropPercent: prompt.kind == .live ? crop : nil,
                note: askedVsSentNote(prompt: prompt, sentFacing: sentFacing)
            )
        )

        if prompt.kind == .live {
            expectLiveServeFromPrompt = true
        } else {
            checkOnePassComplete()
        }
    }

    func sendingItemLabel(facing: CameraFacing, slot: Int) -> String {
        guard let type = sourceType(facing: facing, slot: slot) else { return "Nothing loaded" }
        return type == .video ? "Media \(slot + 1) · video" : "Media \(slot + 1) · photo"
    }

    func askedVsSentNote(prompt: MediaRequestPrompt, sentFacing: CameraFacing) -> String {
        var bits: [String] = []
        let asked = prompt.requestedFacingText
        let sent = sentFacing == .back ? "Back" : "Front"
        if asked != "Unspecified", asked != sent {
            bits.append("asked \(asked), you sent \(sent)")
        }
        if prompt.kind == .live {
            let askedSize = prompt.requestedSizeText
            let sentSize = sendingSizeText(prompt: prompt, facing: sentFacing)
            bits.append("asked \(askedSize), sent \(sentSize)")
        }
        return bits.isEmpty ? "Sent as chosen" : bits.joined(separator: "; ")
    }

    func cropPercentIfNeeded(facing: CameraFacing, slot: Int) -> Int? {
        let zoom = facing == .front ? frontLiveZoom : backLiveZoom
        guard zoom != 1 else { return nil }
        return Int((zoom * 100).rounded())
    }

    func markSlotServed(facing: CameraFacing, slot: Int) {
        guard behavior.settings.autoOffAfterOnePass || behavior.settings.showSequenceRecap else { return }
        noteSessionStartedIfNeeded()
        switch facing {
        case .front:
            injectSession.usedFront = true
            injectSession.servedFront.insert(slot)
        case .back:
            injectSession.usedBack = true
            injectSession.servedBack.insert(slot)
        }
    }

    func appendRecapEvent(_ event: RecapEvent) {
        guard behavior.settings.showSequenceRecap || behavior.settings.autoOffAfterOnePass else { return }
        noteSessionStartedIfNeeded()
        injectSession.events.append(event)
    }

    func onePassComplete() -> Bool {
        guard injectSession.hasStarted else { return false }
        if !injectSession.usedFront && !injectSession.usedBack { return false }
        if injectSession.usedFront {
            guard frontSlotCount > 0 else { return false }
            for index in 0..<frontSlotCount where !injectSession.servedFront.contains(index) {
                return false
            }
        }
        if injectSession.usedBack {
            guard backSlotCount > 0 else { return false }
            for index in 0..<backSlotCount where !injectSession.servedBack.contains(index) {
                return false
            }
        }
        return true
    }

    func checkOnePassComplete() {
        guard behavior.settings.autoOffAfterOnePass else { return }
        guard injectSession.hasStarted, isMediaActive else { return }
        guard onePassComplete() else { return }
        if isLiveStreamActive { return }
        finishInjectSession(reason: "One full pass", autoOff: true)
    }

    func finishInjectSession(reason: String, autoOff: Bool) {
        guard injectSession.hasStarted, !injectSession.recapShown else { return }
        guard behavior.settings.showSequenceRecap || autoOff else {
            injectSession.reset()
            return
        }
        injectSession.recapShown = true

        if autoOff, isMediaActive {
            isMediaActive = false
            updateUserScripts()
            syncMediaToPage()
        }

        guard behavior.settings.showSequenceRecap else {
            injectSession.reset()
            return
        }

        let ended = Date()
        var held: Double?
        if let inactive = injectSession.lastInactiveAt, let active = injectSession.lastActiveAt, inactive > active {
            held = inactive.timeIntervalSince(active)
        }
        var events = injectSession.events
        if isLiveStreamActive {
            events.append(
                RecapEvent(
                    kind: .live,
                    host: injectSession.host,
                    askedFacing: "—",
                    sentFacing: activeStreamFacing == .back ? "Back" : (activeStreamFacing == .front ? "Front" : "—"),
                    askedSize: "—",
                    sentSize: observedFeed.map { "\($0.width)×\($0.height)" } ?? "—",
                    askedFrameRate: "—",
                    sentFrameRate: observedFeed.map { "\($0.frameRate) fps" } ?? "—",
                    wantsAudio: false,
                    cropPercent: nil,
                    note: "Page may still be holding the feed"
                )
            )
        } else if let held, held > 0.5 {
            events.append(
                RecapEvent(
                    kind: .live,
                    host: injectSession.host,
                    askedFacing: "—",
                    sentFacing: "—",
                    askedSize: "—",
                    sentSize: "—",
                    askedFrameRate: "—",
                    sentFrameRate: "—",
                    wantsAudio: false,
                    cropPercent: nil,
                    note: String(format: "Page still held the feed for %.1f seconds after the last frame", held)
                )
            )
        }

        pendingRecap = SequenceRecap(
            host: injectSession.host,
            startedAt: injectSession.startedAt ?? ended,
            endedAt: ended,
            events: events,
            heldFeedAfterSeconds: held,
            endedBecause: reason
        )
    }

    /// Investigation result: clips are not generated at request time.
    /// Renders the front still with a smirk and with a smile and stores both
    /// as the prepared clips. The face points must be mapped first — they are
    /// the things that move; without them there is nothing to render.
    func prepareFaceClips(facing: CameraFacing, slot: SequenceSlot) {
        guard facing == .front, behavior.settings.frontFaceButtons else { return }
        guard isStill(facing: facing, slot: slot.rawValue),
              let image = previewImage(facing: facing, slot: slot.rawValue) else {
            facePrepError = "Only a front still can be prepared."
            facePrep = .empty
            return
        }
        guard let rig = frameCache.rig(for: image) else {
            if frameCache.hasSearchedMap(for: image), frameCache.mapNote(for: image) != nil {
                facePrepError = "Read the face first — open Adjust Face Points, then prepare."
                facePrep = .empty
                return
            }
            facePrepError = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await FaceMapper.map(image)
                var mappedRig = result.rig
                if let fingerprint = result.fingerprint, let stored = self.photoMemory.match(fingerprint) {
                    mappedRig = stored.rig.version == FaceRig.currentVersion
                        ? stored.rig
                        : stored.rig.rebuilt(version: FaceRig.currentVersion)
                } else if let mappedRig, let fingerprint = result.fingerprint {
                    self.photoMemory.save(PhotoMemory(
                        fingerprint: fingerprint,
                        strength: PhotoMemory.defaultStrength,
                        calibration: nil,
                        rig: mappedRig,
                        savedAt: Date()
                    ))
                }
                self.frameCache.setMap(mappedRig, note: result.note, faces: result.faces, for: image)
                if mappedRig != nil {
                    self.prepareFaceClips(facing: facing, slot: slot)
                } else {
                    self.facePrepError = "Read the face first — open Adjust Face Points, then prepare."
                    self.facePrep = .empty
                }
            }
            return
        }
        let strength = livingStrength(for: image)
        func clip(_ kind: FacePumpKind) -> URL? {
            let held = FacePumpState(kind: kind, startedAt: 0)
            guard let pumped = held.pose(at: FacePumpState.attackDuration + 0.05) else { return nil }
            let drive = StillRetarget.drive(
                rig: rig,
                live: pumped,
                rest: .neutral,
                strength: strength,
                headPosePresent: false
            )
            guard let picture = StillRenderer.picture(image: image, drive: drive, rig: rig),
                  let jpeg = picture.jpegData(compressionQuality: 0.82)
            else { return nil }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("face-prep-\(kind.rawValue)-\(UUID().uuidString).jpg")
            do { try jpeg.write(to: url) } catch { return nil }
            return url
        }
        guard let smirk = clip(.smirk), let smile = clip(.smile) else {
            facePrepError = "Clips couldn’t be prepared. Stills work as they do today."
            facePrep = .empty
            return
        }
        facePrepError = nil
        facePrep = FacePrep(smirkURL: smirk, smileURL: smile)
    }
}
