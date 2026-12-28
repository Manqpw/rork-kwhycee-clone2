import AVFoundation
import Foundation
import UIKit
import WebKit

/// Messages from the page: status pings, camera and motion prompts and
/// the answers handed back.
extension BrowserViewModel {

    // MARK: - Page messages

    /// Status ping from the page: which camera is being pulled, and where the
    /// queues currently sit. Only sent while the pill is switched on.
    func handleStatusMessage(_ payload: [String: Any], isMainFrame: Bool = true) {
        // Native camera, media off. This ping is only the arbiter signal:
        // the page is not on an injected feed, so the live-stream UI stays
        // out of it.
        if payload["native"] as? Bool == true {
            let doc = payload["doc"] as? String ?? ""
            if payload["hello"] as? Bool == true {
                // Iframes also run the document-start patch. Only the main
                // document owns the camera token.
                if isMainFrame, !doc.isEmpty {
                    nativeDocumentToken = doc
                    nativeFrameTokens = pendingNativeFrameTokens
                    pendingNativeFrameTokens.removeAll()
                } else if !doc.isEmpty {
                    if nativeDocumentToken != nil {
                        nativeFrameTokens.insert(doc)
                    } else {
                        pendingNativeFrameTokens.insert(doc)
                    }
                }
                HostTelemetryHub.shared.record(
                    .native,
                    code: "doc_hello",
                    message: "Native document hello",
                    fields: ["doc": doc]
                )
                return
            }
            // A ping from the document that just navigated away must not
            // move the next page's camera claim. Iframe getUserMedia uses its
            // own `_doc`; those lifecycle pings still own the camera.
            if isMainFrame {
                guard !doc.isEmpty, doc == nativeDocumentToken else { return }
            } else {
                // An iframe ping is only current while the main document that
                // owns this navigation still holds its token. After commit the
                // token is cleared, so a late iframe stop cannot release the
                // next page's claim.
                guard !doc.isEmpty, nativeFrameTokens.contains(doc) else { return }
            }
            if payload["active"] as? Bool == true {
                CameraArbiter.shared.noteNativeStreamActive()
                HostTelemetryHub.shared.record(.native, code: "stream_active", message: "Native stream active", fields: ["doc": doc])
            } else if payload["failed"] as? Bool == true {
                CameraArbiter.shared.noteNativeStreamFailed()
                HostTelemetryHub.shared.record(.native, code: "stream_failed", message: "Native stream failed", fields: ["doc": doc])
            } else {
                CameraArbiter.shared.noteNativeStreamStopped()
                HostTelemetryHub.shared.record(.native, code: "stream_stop", message: "Native stream stopped", fields: ["doc": doc])
            }
            return
        }
        // Pipeline error capture: a swallowed page-side failure, posted over
        // the private channel. Nothing else in this payload is meaningful.
        if payload["err"] as? Bool == true {
            let whereTag = payload["w"] as? String ?? "page"
            let message = payload["m"] as? String ?? "unknown"
            pipelineLog.addError(site: currentURL?.host() ?? "", "\(whereTag): \(message)")
            return
        }
        // The Motion Match probe's numbers, posted once when it finishes.
        if let probe = payload["probe"] as? [[Double]] {
            motionMatch.ingestProbe(
                probe,
                canvasWidth: (payload["w"] as? NSNumber)?.doubleValue ?? 0
            )
            return
        }
        ensurePipelineWatchdog()
        // Any other message proves the patch is alive on this page.
        lastStatusAt = Date()
        if let refused = payload["refused"] as? String {
            let name = payload["name"] as? String ?? "OverconstrainedError"
            let message = payload["message"] as? String ?? "Invalid constraint"
            lastRefusalSummary = "\(refused) — \(name): \(message)"
            logRefusal(constraint: refused, name: name, message: message,
                       url: payload["url"] as? String ?? currentURL?.absoluteString ?? "")
            return
        }

        // The page eased motion off to keep the feed smooth.
        if let eased = payload["eased"] as? Int {
            motionEasedLevel = max(motionEasedLevel, eased)
            return
        }

        if payload["served"] as? Bool == true {
            handleServedPayload(payload)
        }
        if payload["pass"] as? Bool == true {
            if payload["done"] as? Bool == true {
                checkOnePassComplete()
            }
        }

        // Media swaps: only when the page confirms a different item, so one
        // swap is one timeline step no matter who moved the queue — the Next
        // button, the slot picker or the page itself.
        if let index = payload["fi"] as? Int, index != frontQueueIndex {
            frontQueueIndex = index
            injectionTimeline.record(.mediaSwapped, "Front · Media \(index + 1)")
        }
        if let index = payload["bi"] as? Int, index != backQueueIndex {
            backQueueIndex = index
            injectionTimeline.record(.mediaSwapped, "Back · Media \(index + 1)")
        }
        let isQueueOnly = payload["queue"] as? Bool ?? false
        if !isQueueOnly {
            let active = payload["active"] as? Bool ?? false
            let wasActive = isLiveStreamActive
            // Camera selection, before anything else in the payload: which
            // side the page actually pulled. A front↔back switch lands here
            // as its own step in the timeline.
            if active, let facing = payload["facing"] as? String, !facing.isEmpty {
                let newFacing: CameraFacing = facing == "environment" ? .back : .front
                if activeStreamFacing != newFacing {
                    activeStreamFacing = newFacing
                    mediaGeneration += 1
                    injectionTimeline.record(
                        .cameraSelected,
                        newFacing == .back ? "Back camera" : "Front camera"
                    )
                }
            }
            if let width = (payload["w"] as? NSNumber)?.intValue, width > 0 { negotiatedWidth = width }
            if let height = (payload["h"] as? NSNumber)?.intValue, height > 0 { negotiatedHeight = height }
            if active, !wasActive {
                mediaGeneration += 1
            }
            // A second open on the same camera replaces the layer the still
            // bridge was attached to. Reattach once that new open is live.
            if active, let open = (payload["open"] as? NSNumber)?.intValue, open > 0, open != lastPageOpenGeneration {
                if lastPageOpenGeneration > 0, wasActive {
                    mediaGeneration += 1
                }
                lastPageOpenGeneration = open
            }
            if !active {
                lastPageOpenGeneration = 0
            }
            isLiveStreamActive = active
            // Injected status must not move a native camera claim. With media
            // off, WebKit owns the device and never posts this ping; a delayed
            // injected stop would otherwise release the page while it still
            // holds the camera.
            if isMediaActive {
                if active {
                    CameraArbiter.shared.noteWebStreamActive()
                } else if wasActive {
                    CameraArbiter.shared.noteWebStreamStopped()
                }
            }
            // A live stream keeps the motion bridge running — its picture only
            // moves while real readings flow. A quiet page does not need it
            // unless the site itself was granted the sensors.
            if active {
                startMotionFeed()
            } else if behavior.motionGrant(host: currentURL?.host()) != "granted" {
                stopMotionFeed()
            }
            if active {
                if !hasRequestedCamera { hasRequestedCamera = true }
                // A site that has opened a feed has been granted a camera, and a
                // real phone remembers that per site: on the next visit the full
                // named device list is there from the first moment.
                behavior.markCameraGranted(host: currentURL?.host())
                // Sound is its own grant. Only a request that asked for audio
                // records one.
                if payload["audio"] as? Bool == true {
                    behavior.markMicrophoneGranted(host: currentURL?.host())
                }
                noteSessionStartedIfNeeded()
                injectSession.lastActiveAt = Date()
                updateObservedFeed(from: payload, active: true)
                // First status with a live stream on: frames are flowing. The
                // side and media come from the same payload — facing if the
                // page named one, and the queue pointer already parsed above.
                if !wasActive {
                    let side: String
                    if let facing = payload["facing"] as? String, !facing.isEmpty {
                        side = facing == "environment" ? "Back" : "Front"
                    } else {
                        side = "Camera"
                    }
                    let slot = activeStreamFacing == .back ? backQueueIndex : frontQueueIndex
                    injectionTimeline.record(.framesFlowing, "\(side) · Media \(slot + 1)")
                }
            }
            if !active {
                activeStreamFacing = nil
                livingFeed = nil
                motionEasedLevel = 0
                if livingPreview == nil {
                    drawFps = 0
                }
                // The live zoom belongs to the feed that was running.
                resetLiveZoom(facing: .front)
                resetLiveZoom(facing: .back)
                if wasActive {
                    injectSession.lastInactiveAt = Date()
                }
                if var snap = observedFeed {
                    snap.isActive = false
                    snap.pageHoldsFeed = false
                    observedFeed = snap
                }
                checkOnePassComplete()
            }
        }

    }

    /// A site is asking for media and the prompt is switched on for that path.
    func handlePromptMessage(_ payload: [String: Any]) {
        guard let id = payload["id"] as? Int else { return }
        let kindRaw = payload["kind"] as? String ?? "live"
        if kindRaw == "motion" {
            let pageURL = payload["url"] as? String ?? currentURL?.absoluteString ?? ""
            let host = URL(string: pageURL)?.host() ?? currentURL?.host() ?? ""
            handleMotionPromptMessage(id: id, host: host, pageURL: pageURL)
            return
        }
        let kind: MediaRequestKind = kindRaw == "file" ? .file : .live
        let pageURL = payload["url"] as? String ?? currentURL?.absoluteString ?? ""
        let host = URL(string: pageURL)?.host() ?? currentURL?.host() ?? ""

        // A live request reaching this far proves the page called the gum
        // hook, whatever the prompt decision turns out to be.
        if kind == .live { hasRequestedCamera = true }

        let enabled = kind == .live
            ? behavior.settings.promptLiveRequests
            : behavior.settings.promptFileRequests

        let wantsCard = enabled && behavior.shouldPrompt(host: host)
        let info = payload["info"] as? [String: Any] ?? [:]
        let requestedFacing = info["facing"] as? String
        let resolvedFacing: CameraFacing
        if requestedFacing == "environment" {
            resolvedFacing = .back
        } else if requestedFacing == "user" {
            resolvedFacing = .front
        } else {
            resolvedFacing = defaultFacingWhenUnspecified
        }

        let built = MediaRequestPrompt(
            id: id,
            kind: kind,
            host: host,
            pageURL: pageURL,
            requestedFacing: requestedFacing,
            facingExplicit: (info["facingExplicit"] as? Bool)
                ?? ((info["facingExplicit"] as? NSNumber)?.boolValue ?? false),
            requestedWidth: (info["width"] as? NSNumber)?.intValue,
            requestedHeight: (info["height"] as? NSNumber)?.intValue,
            requestedFrameRate: (info["frameRate"] as? NSNumber)?.doubleValue,
            requestedDeviceId: {
                let raw = info["deviceId"] as? String ?? ""
                return raw.isEmpty ? nil : raw
            }(),
            requestedCameraLabel: {
                let raw = info["label"] as? String ?? ""
                return raw.isEmpty ? nil : raw
            }(),
            sizePinned: info["pinned"] as? Bool ?? false,
            wantsAudio: info["audio"] as? Bool ?? false,
            accept: info["accept"] as? String,
            resolvedFacing: resolvedFacing
        )

        // Live camera: if a permission alert or prompt card is already on
        // screen, queue this request behind it rather than rejecting with
        // NotAllowedError.
        if kind == .live {
            if pendingCameraPermission != nil || pendingPrompt != nil {
                queuedLivePrompts.append(built)
                return
            }
            switch behavior.cameraGrant(host: host) {
            case "denied":
                resolvePrompt(id: id, decision: MediaRequestDecision(facing: nil, slot: nil, cancelled: true))
                return
            case "granted":
                break
            default:
                // When the operator prompt card is enabled for this site, show
                // the card directly as the single prompt rather than chaining
                // a Safari alert followed by a second modal on the same call.
                if wantsCard {
                    cameraPermissionWantsCard = false
                    pendingPrompt = built
                } else {
                    cameraPermissionWantsCard = false
                    pendingCameraPermission = built
                }
                return
            }

            // A site that fires an un-faced probe `getUserMedia` and then 47 ms
            // later opens the rear camera should not stall on a second modal
            // right after the operator just approved the first one.
            if wantsCard, isWithinRapidFollowUpWindow(host: host) {
                resolvePrompt(id: id, decision: .proceed)
                return
            }
        }

        guard wantsCard, pendingPrompt == nil else {
            resolvePrompt(id: id, decision: .proceed)
            return
        }
        pendingPrompt = built
    }

    /// True when the operator approved a live camera prompt on this site
    /// within the last 4 seconds (e.g. an initial probe stream immediately
    /// replaced by the real facingMode stream).
    func isWithinRapidFollowUpWindow(host: String, now: Date = Date()) -> Bool {
        guard let approvedAt = lastLivePromptApprovedAt,
              let approvedSite = lastLivePromptApprovedSite,
              !host.isEmpty else {
            return false
        }
        let site = MediaBehaviorStore.siteRoot(host)
        guard site == approvedSite else { return false }
        return now.timeIntervalSince(approvedAt) < 4.0
    }

    func noteLivePromptApproved(host: String, now: Date = Date()) {
        guard !host.isEmpty else { return }
        lastLivePromptApprovedAt = now
        lastLivePromptApprovedSite = MediaBehaviorStore.siteRoot(host)
    }

    private func drainQueuedLivePrompts(cancelled: Bool) {
        guard !queuedLivePrompts.isEmpty else { return }
        let waiting = queuedLivePrompts
        queuedLivePrompts.removeAll()
        for item in waiting {
            let decision = cancelled
                ? MediaRequestDecision(facing: nil, slot: nil, cancelled: true)
                : .proceed
            webView?.evaluateJavaScript(
                StyleSheetProvider.resolvePromptScript(id: item.id, decision: decision),
                completionHandler: nil
            )
            recordPromptDecision(item, decision)
        }
    }

    /// Answers Safari's camera question and remembers it for this session.
    func resolveCameraPermission(granted: Bool) {
        guard let prompt = pendingCameraPermission else { return }
        pendingCameraPermission = nil
        cameraPermissionWantsCard = false
        behavior.setCameraGrant(granted ? "granted" : "denied", host: prompt.host)
        injectionTimeline.record(.permission, granted ? "Granted · \(prompt.host)" : "Denied · \(prompt.host)")
        guard granted else {
            resolvePrompt(id: prompt.id, decision: MediaRequestDecision(facing: nil, slot: nil, cancelled: true))
            drainQueuedLivePrompts(cancelled: true)
            return
        }
        noteLivePromptApproved(host: prompt.host)
        resolvePrompt(id: prompt.id, decision: .proceed)
        drainQueuedLivePrompts(cancelled: false)
    }

    /// A site asked for motion. An answer already held for this session comes
    /// back at once; otherwise Safari's question goes up to the user.
    func handleMotionPromptMessage(id: Int, host: String, pageURL: String) {
        if let stored = behavior.motionGrant(host: host) {
            webView?.evaluateJavaScript(
                StyleSheetProvider.resolveMotionPromptScript(id: id, granted: stored == "granted"),
                completionHandler: nil
            )
            return
        }
        pendingMotionPrompt = MotionPermissionPrompt(id: id, host: host, pageURL: pageURL)
    }

    /// Hands the motion answer back and remembers it for this session.
    func resolveMotionPrompt(id: Int, granted: Bool) {
        guard let prompt = pendingMotionPrompt, prompt.id == id else { return }
        pendingMotionPrompt = nil
        behavior.setMotionGrant(granted ? "granted" : "denied", host: prompt.host)
        webView?.evaluateJavaScript(
            StyleSheetProvider.resolveMotionPromptScript(id: id, granted: granted),
            completionHandler: nil
        )
        if granted { startMotionFeed() }
    }

    /// Drops a waiting motion question whose page is going away. Safari leaves
    /// its own prompt hanging on navigation, and a stale answer is a no-op.
    func discardPendingMotionPrompt() {
        pendingMotionPrompt = nil
    }

    /// Drops a waiting card whose page is going away.
    ///
    /// The waiting request is answered `.proceed` rather than left hanging. A
    /// silent drop turned every camera request that fired while its page was
    /// still loading into a 22-second hold — the card was wiped by the same
    /// page load that created it, so nothing could ever answer it and sites
    /// gave up long before the feed arrived. A decision that lands after the
    /// page is really gone resolves against nothing and is a harmless no-op.
    func discardPendingPrompt(notifyPage: Bool = true) {
        if let cameraPrompt = pendingCameraPermission {
            pendingCameraPermission = nil
            cameraPermissionWantsCard = false
            if notifyPage {
                webView?.evaluateJavaScript(
                    StyleSheetProvider.resolvePromptScript(id: cameraPrompt.id, decision: .proceed),
                    completionHandler: nil
                )
            }
        }
        if let prompt = pendingPrompt {
            pendingPrompt = nil
            if notifyPage {
                webView?.evaluateJavaScript(
                    StyleSheetProvider.resolvePromptScript(id: prompt.id, decision: .proceed),
                    completionHandler: nil
                )
            }
        }
        if notifyPage {
            drainQueuedLivePrompts(cancelled: false)
        } else {
            queuedLivePrompts.removeAll()
        }
    }

    /// Hands the decision back to the waiting page and clears the card.
    func resolvePrompt(id: Int, decision: MediaRequestDecision) {
        let prompt = pendingPrompt?.id == id ? pendingPrompt : nil
        if pendingPrompt?.id == id { pendingPrompt = nil }
        if let prompt, prompt.kind == .live {
            if !decision.cancelled {
                behavior.setCameraGrant("granted", host: prompt.host)
                noteLivePromptApproved(host: prompt.host)
                injectionTimeline.record(.permission, "Granted · \(prompt.host)")
                drainQueuedLivePrompts(cancelled: false)
            } else {
                injectionTimeline.record(.permission, "Cancelled · \(prompt.host)")
                drainQueuedLivePrompts(cancelled: true)
            }
        }
        webView?.evaluateJavaScript(
            StyleSheetProvider.resolvePromptScript(id: id, decision: decision),
            completionHandler: nil
        )
        if let prompt {
            recordPromptDecision(prompt, decision)
        }
    }

    private func logRefusal(constraint: String, name: String, message: String, url: String) {
        guard behavior.settings.isConstraintHistoryActive else { return }
        constraintLog.addEntry(
            ConstraintLogEntry(
                timestamp: Date(),
                siteURL: url,
                requestedConstraints: "hard \(constraint) outside audited limits",
                negotiatedResult: "\(name): \(message)",
                fallbackReason: "Refused exactly as the audited hardware refused it",
                wasSuccessful: false
            )
        )
    }
}
