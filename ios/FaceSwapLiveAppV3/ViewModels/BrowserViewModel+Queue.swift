import AVFoundation
import Foundation
import UIKit
import WebKit

/// Freeze, sequence advance, re-inject and slot swapping.
extension BrowserViewModel {

    // MARK: - Freeze

    /// True when this site's live picture is being held still.
    var isMotionFrozen: Bool {
        behavior.isFrozen(host: currentURL?.host())
    }

    /// Holds the live picture still for this site, or lets it move again.
    ///
    /// Only ever affects the live feed. Files, the photo chooser and the native
    /// camera never see this.
    func toggleMotionFreeze() {
        guard let host = currentURL?.host(), !host.isEmpty else { return }
        let frozen = !behavior.isFrozen(host: host)
        behavior.setFrozen(frozen, host: host)
        webView?.evaluateJavaScript(
            StyleSheetProvider.freezeScript(frozen: frozen),
            completionHandler: nil
        )
        if !frozen { motionEasedLevel = 0 }
    }

    /// The pill's Next button.
    ///
    /// A camera that is already live fades itself over to the next item in its
    /// own queue, which is the only way a call reads the change as movement
    /// rather than a cut. With nothing live this is the plain queue step it has
    /// always been. Never touches files, the photo chooser or the real camera.
    func nextMedia(retriesLeft: Int = 12) {
        guard let webView else {
            advanceBothQueues()
            return
        }
        webView.evaluateJavaScript(StyleSheetProvider.fadeNextScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                let outcome = (result as? String) ?? "none"
                if outcome == "busy" {
                    // A camera open holds the handoff for about a second.
                    // Dropping Next here would lose the press.
                    guard retriesLeft > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    self.nextMedia(retriesLeft: retriesLeft - 1)
                    return
                }
                guard outcome.hasPrefix("fade") else {
                    self.advanceBothQueues()
                    return
                }
                let parts = outcome.split(separator: ":")
                if parts.count == 3 {
                    self.frontQueueIndex = Int(parts[1]) ?? self.frontQueueIndex
                    self.backQueueIndex = Int(parts[2]) ?? self.backQueueIndex
                }
                // The fade replaces the layer after this callback. Reattach the
                // bridge only once the incoming layer is the live one.
                await self.waitForFadeSettled()
                self.mediaGeneration += 1
                self.markMediaFading()
            }
        }
    }

    /// Clears what the page is holding and sends the current media in again.
    ///
    /// Three things go wrong that look identical from the outside: a running
    /// feed keeps painting the previous item because a handover never finished,
    /// the draw loop stopped booking frames so the picture is frozen, or media
    /// was loaded while nothing was live and the page never picked it up. This
    /// answers all three from one button, always repeating the item that should
    /// be showing rather than skipping to the next one.
    ///
    /// Live feed only — files, the photo chooser and the native camera are never
    /// touched, and the site's own stream is never renegotiated.
    func forceReinject(retriesLeft: Int = 12) {
        guard hasSource else {
            markReinjected("Nothing loaded to send")
            return
        }
        guard let webView else {
            markReinjected("No page open")
            return
        }

        // Media switched off is itself a reason nothing is arriving, so the
        // button turns it back on rather than reporting a failure.
        if !isMediaActive {
            setMediaActive(true)
            markReinjected("Media switched back on")
            return
        }

        webView.evaluateJavaScript(StyleSheetProvider.forceReinjectScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                switch (result as? String) ?? "idle" {
                case "busy":
                    // The camera open is still handing the new layer over.
                    // Retry so a slot swap is not dropped as an idle page.
                    guard retriesLeft > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    self.forceReinject(retriesLeft: retriesLeft - 1)
                case "live":
                    // `live` means the rebuild started. The new layer lands
                    // later, and the living-still bridge must attach after that.
                    await self.waitForLiveLayerMatch()
                    self.mediaGeneration += 1
                    self.markReinjected("Feed re-sent")
                case "cleared":
                    self.mediaGeneration += 1
                    self.markReinjected("Cleared a stuck change")
                default:
                    // Nothing was live to repair, so the media state itself is
                    // sent again — which is what an idle page needs to pick up
                    // media that was loaded after it last asked.
                    self.updateUserScripts()
                    self.syncMediaToPage()
                    self.markReinjected("Media re-sent to the page")
                }
            }
        }
    }

    /// Keeps the re-inject button lit and shows what it did, briefly.
    private func markReinjected(_ notice: String) {
        reinjectToken &+= 1
        let token = reinjectToken
        isReinjecting = true
        reinjectNotice = notice
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(620))
            guard let self, self.reinjectToken == token else { return }
            self.isReinjecting = false
            try? await Task.sleep(for: .milliseconds(1800))
            guard self.reinjectToken == token else { return }
            self.reinjectNotice = nil
        }
    }

    /// Keeps the pill's Next button lit for as long as the change is running.
    private func markMediaFading() {
        mediaFadeToken &+= 1
        let token = mediaFadeToken
        isFadingMedia = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(820))
            guard let self, self.mediaFadeToken == token else { return }
            self.isFadingMedia = false
        }
    }

    /// Advances both camera queues, mirroring the pill's Next button.
    func advanceBothQueues() {
        guard let webView else {
            frontQueueIndex = nextIndex(frontQueueIndex, count: frontSlotCount)
            backQueueIndex = nextIndex(backQueueIndex, count: backSlotCount)
            return
        }
        webView.evaluateJavaScript(StyleSheetProvider.advanceBothQueuesScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                if let text = result as? String {
                    let parts = text.split(separator: ":")
                    if parts.count == 2 {
                        self.frontQueueIndex = Int(parts[0]) ?? self.frontQueueIndex
                        self.backQueueIndex = Int(parts[1]) ?? self.backQueueIndex
                    }
                } else {
                    self.frontQueueIndex = self.nextIndex(self.frontQueueIndex, count: self.frontSlotCount)
                    self.backQueueIndex = self.nextIndex(self.backQueueIndex, count: self.backSlotCount)
                }
                self.mediaGeneration += 1
                self.webView?.evaluateJavaScript(
                    "(function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(s&&s._refit){try{return s._refit();}catch(e){return 'idle';}}return 'idle';})()",
                    completionHandler: nil
                )
            }
        }
    }

    private func nextIndex(_ current: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return (current + 1) % count
    }

    /// Swaps media 1 and media 2 for a camera without re-converting either item.
    func swapSlots(facing: CameraFacing) {
        switch facing {
        case .front:
            guard frontSourceType != nil, frontSourceType2 != nil else { return }
            swap(&frontImage, &frontImage2)
            swap(&frontVideoURL, &frontVideoURL2)
            swap(&frontSourceType, &frontSourceType2)
            swap(&convertedFrontVideoURL, &convertedFrontVideoURL2)
            swapVariants(facing: .front)
            let handlerOne = schemeHandler.frontVideoFileURL
            schemeHandler.frontVideoFileURL = schemeHandler.frontVideoFileURL2
            schemeHandler.frontVideoFileURL2 = handlerOne
            imageSchemeHandler.setFrontSourceImage(frontImage, slot: 0)
            imageSchemeHandler.setFrontSourceImage(frontImage2, slot: 1)
            imageSchemeHandler.frontImageData = nil
        case .back:
            guard backSourceType != nil, backSourceType2 != nil else { return }
            swap(&backImage, &backImage2)
            swap(&backVideoURL, &backVideoURL2)
            swap(&backSourceType, &backSourceType2)
            swap(&convertedBackVideoURL, &convertedBackVideoURL2)
            swapVariants(facing: .back)
            let handlerOne = schemeHandler.backVideoFileURL
            schemeHandler.backVideoFileURL = schemeHandler.backVideoFileURL2
            schemeHandler.backVideoFileURL2 = handlerOne
            imageSchemeHandler.setBackSourceImage(backImage, slot: 0)
            imageSchemeHandler.setBackSourceImage(backImage2, slot: 1)
            imageSchemeHandler.backImageData = nil
            imageSchemeHandler.stampBackOnDemand = true
        }
        rememberKeptSlot(facing: facing, slot: 0)
        rememberKeptSlot(facing: facing, slot: 1)
        injectionTimeline.record(
            .mediaSwapped,
            "\(facing == .back ? "Back" : "Front") · slots swapped"
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateUserScripts()
            await self.syncMediaToPageAndWait()
            if self.isLiveStreamActive {
                self.forceReinject()
            } else {
                self.mediaGeneration += 1
            }
        }
    }

    /// Waits until the live layer is showing the current queue item, or gives up
    /// after about a second so a stuck load cannot pin the bridge forever.
    func waitForLiveLayerMatch() async {
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(50))
            guard let webView else { return }
            let evaluated = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.liveLayerMatchesQueueScript
            )
            if case .success(let text) = evaluated, text == "1" || text == "true" {
                return
            }
        }
    }

    func waitForFadeSettled() async {
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(50))
            guard let webView else { return }
            let evaluated = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.fadeSettledScript
            )
            if case .success(let text) = evaluated, text == "1" || text == "true" {
                return
            }
        }
    }

    func syncMediaToPageAndWait() async {
        guard let webView else { return }
        let js: String
        if !isMediaActive || !hasSource {
            js = "(function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(s){s.a=false;}})()"
        } else {
            js = buildStateJS()
        }
        _ = await SafeScriptBridge.evaluateJSON(webView, script: js)
    }
}
