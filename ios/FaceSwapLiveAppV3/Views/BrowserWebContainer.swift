import AVFoundation
import SwiftUI
import WebKit

struct BrowserWebContainer: UIViewRepresentable {
    let viewModel: BrowserViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Logged-in sites must survive relaunches. This configuration is left
        // on the default persistent website data store — never swap in a
        // nonPersistent/ephemeral store here, and never set a separate
        // WKProcessPool: the burn path (wipeEverything) targets
        // WKWebsiteDataStore.default() too, so cookies, storage and the
        // per-site grants all live in and leave the one store.
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        config.limitsNavigationsToAppBoundDomains = false
        config.preferences.isElementFullscreenEnabled = true

        config.setURLSchemeHandler(viewModel.schemeHandler, forURLScheme: "fslvideo")
        config.setURLSchemeHandler(viewModel.imageSchemeHandler, forURLScheme: "fslimage")

        // Device-matched media bridge. The page resolves with defaults on its own
        // if either handler is missing, so nothing depends on them being present.
        config.userContentController.add(context.coordinator, name: "fslPrompt")
        config.userContentController.add(context.coordinator, name: "fslStatus")
        config.userContentController.addScriptMessageHandler(
            context.coordinator,
            contentWorld: .page,
            name: FrameRelay.handlerName
        )
        if viewModel.behavior.settings.hostLinuxHarnessEnabled {
            config.userContentController.add(
                context.coordinator,
                contentWorld: .defaultClient,
                name: HostTelemetryClientScript.handlerName
            )
            config.userContentController.addUserScript(HostTelemetryClientScript.documentStart)
        }

        // The same document-start set updateUserScripts installs, built before
        // the web view exists, so the very first page load already carries the
        // media state and a load-time camera request can never reach the real
        // camera while media is on.
        for script in viewModel.currentUserScripts() {
            config.userContentController.addUserScript(script)
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isInspectable = BrowserDiagnosticPolicy.resolved(
            linuxHarnessEnabled: viewModel.behavior.settings.hostLinuxHarnessEnabled,
            port: viewModel.behavior.settings.hostDiagnosticsPort
        ).allowWebInspection
        webView.customUserAgent = StyleSheetProvider.safariUserAgent(for: viewModel.behavior.audit)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = true
        context.coordinator.webView = webView
        context.coordinator.hostHarnessAttached = viewModel.behavior.settings.hostLinuxHarnessEnabled
        viewModel.webView = webView

        // Each observation captures the coordinator weakly and rebinds it to a
        // strong `let` before hopping, so no mutable capture crosses into the task.
        let coordinator = context.coordinator
        coordinator.progressObservation = webView.observe(\.estimatedProgress) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                coordinator.viewModel?.estimatedProgress = view.estimatedProgress
            }
        }
        coordinator.titleObservation = webView.observe(\.title) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                coordinator.viewModel?.pageTitle = view.title ?? ""
            }
        }
        coordinator.urlObservation = webView.observe(\.url) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                if let url = view.url, let vm = coordinator.viewModel {
                    vm.urlText = url.absoluteString
                    vm.currentURL = url
                }
            }
        }
        coordinator.loadingObservation = webView.observe(\.isLoading) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                coordinator.viewModel?.isLoading = view.isLoading
            }
        }
        coordinator.canGoBackObservation = webView.observe(\.canGoBack) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                coordinator.viewModel?.canGoBack = view.canGoBack
            }
        }
        coordinator.canGoForwardObservation = webView.observe(\.canGoForward) { [weak coordinator] view, _ in
            guard let coordinator else { return }
            Task { @MainActor in
                coordinator.viewModel?.canGoForward = view.canGoForward
            }
        }

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let enabled = viewModel.behavior.settings.hostLinuxHarnessEnabled
        if context.coordinator.hostHarnessAttached != enabled {
            HostHarnessAttachment.sync(
                on: webView,
                enabled: enabled,
                handler: context.coordinator
            )
            context.coordinator.hostHarnessAttached = enabled
        }
        if let url = viewModel.pendingNavigationURL {
            viewModel.pendingNavigationURL = nil
            webView.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        // Break the bridge's hold on the browser: the message handlers are the
        // web view's only strong route back to the coordinator, so they are
        // removed explicitly and the observations released.
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "fslPrompt")
        controller.removeScriptMessageHandler(forName: "fslStatus")
        controller.removeScriptMessageHandler(forName: FrameRelay.handlerName, contentWorld: .page)
        controller.removeScriptMessageHandler(
            forName: HostTelemetryClientScript.handlerName,
            contentWorld: .defaultClient
        )
        coordinator.progressObservation = nil
        coordinator.titleObservation = nil
        coordinator.urlObservation = nil
        coordinator.loadingObservation = nil
        coordinator.canGoBackObservation = nil
        coordinator.canGoForwardObservation = nil
        coordinator.webView = nil
        // The web view is gone: its camera claim goes with it.
        CameraArbiter.shared.releaseWebPage()
    }

    /// Every WebKit delegate protocol here is main-actor bound, so the delegate
    /// methods stay on the main actor and touch the view model directly. The
    /// navigation lifecycle hooks still defer their view-model work by one turn,
    /// which is the ordering the rest of the browser was built against.
    class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, WKDownloadDelegate {
        /// Held weakly so the bridge and the browser never keep each other alive
        /// in a loop. The view model is owned by the screen that hosts this web
        /// view; the bridge is owned by the web view's configuration.
        weak var viewModel: BrowserViewModel?
        weak var webView: WKWebView?
        let downloadSources = DownloadSourceRegistry()
        var progressObservation: NSKeyValueObservation?
        var titleObservation: NSKeyValueObservation?
        var urlObservation: NSKeyValueObservation?
        var loadingObservation: NSKeyValueObservation?
        var canGoBackObservation: NSKeyValueObservation?
        var canGoForwardObservation: NSKeyValueObservation?
        var hostHarnessAttached = false

        init(viewModel: BrowserViewModel) {
            self.viewModel = viewModel
        }

        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
        ) {
            // Media off: WebKit will open the real camera, so in-app sessions
            // must release first. Media on: the shim answers and face tracking
            // keeps the device. A microphone-only request never takes the
            // camera. Either way the handler is invoked on this turn.
            let answer = MediaCapturePermissionBroker.answer(
                type: type,
                camera: AVCaptureDevice.authorizationStatus(for: .video),
                microphone: AVCaptureDevice.authorizationStatus(for: .audio)
            )
            let needsCamera = type == .camera || type == .cameraAndMicrophone
            if viewModel?.isMediaActive != true, needsCamera, answer.decision != .deny {
                CameraArbiter.shared.yieldToWebPage()
                // Confirm on grant and on prompt. Native pages never post the
                // injected status ping, and a prompt the user allows still
                // opens the camera. A denial is released when the app returns
                // to the foreground and the camera authorization is denied.
                CameraArbiter.shared.noteNativeCameraRequest()
            }
            if answer.requestCamera {
                AVCaptureDevice.requestAccess(for: .video) { _ in }
            }
            if answer.requestMicrophone {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            HostTelemetryHub.shared.record(
                .web,
                code: "media_permission",
                message: "Media capture permission broker",
                fields: [
                    "type": "\(type.rawValue)",
                    "decision": String(describing: answer.decision),
                    "host": origin.host ?? "",
                ]
            )
            decisionHandler(MediaCapturePermissionBroker.wkDecision(answer.decision))
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
        ) {
            // Anything the web view cannot render (a ZIP, a document) becomes a
            // real download instead of a silently dead tap.
            if navigationResponse.canShowMIMEType == false {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            download.delegate = self
            downloadSources.setSource(ObjectIdentifier(download), url: navigationAction.request.url)
        }

        func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            download.delegate = self
            downloadSources.setSource(ObjectIdentifier(download), url: navigationResponse.response.url)
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping @MainActor (URL?) -> Void
        ) {
            let source = downloadSources.source(ObjectIdentifier(download))
            guard let vm = viewModel else {
                completionHandler(nil)
                return
            }
            let destination = vm.downloadService.makeDestination(
                download: download,
                response: response,
                suggestedFilename: suggestedFilename,
                sourceURL: source
            )
            completionHandler(destination)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            viewModel?.downloadService.handleFailure(download, error: error, resumeData: resumeData)
        }

        func downloadDidFinish(_ download: WKDownload) {
            viewModel?.downloadService.handleFinish(download)
        }

        func webView(
            _ webView: WKWebView,
            didStartProvisionalNavigation navigation: WKNavigation!
        ) {
            // Keep the current document token and the live camera until commit.
            // A provisional load can fail and leave this page on screen, still
            // sending camera pings. Clearing the feed here would strand that
            // page with a camera the app no longer believes is open.
            viewModel?.bumpPipelineDocumentGeneration()
            HostTelemetryHub.shared.record(
                .web,
                code: "nav_provisional",
                message: "Provisional navigation",
                fields: ["url": webView.url?.absoluteString ?? ""]
            )
        }

        func webViewDidClose(_ webView: WKWebView) {
            CameraArbiter.shared.releaseWebPage()
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            // The previous document is gone, so its camera claim goes with it.
            // Release on this turn, before the new page can ask again.
            CameraArbiter.shared.releaseWebPage()
            viewModel?.nativeDocumentToken = nil
            viewModel?.nativeFrameTokens.removeAll()
            viewModel?.pendingNativeFrameTokens.removeAll()
            HostTelemetryHub.shared.record(
                .web,
                code: "nav_commit",
                message: "Navigation committed",
                fields: ["url": webView.url?.absoluteString ?? ""]
            )
            // Run on this turn. A deferred task can land after the new document
            // has already asked for the camera, and discarding that prompt would
            // approve the new page by accident.
            // The old document is already gone. Resolving its prompt id now
            // can land in the new document, whose prompt ids start over at 1.
            viewModel?.discardPendingPrompt(notifyPage: false)
            viewModel?.discardPendingMotionPrompt()
            viewModel?.activeStreamFacing = nil
            viewModel?.isLiveStreamActive = false
            viewModel?.lastPageOpenGeneration = 0
            viewModel?.motionEasedLevel = 0
            viewModel?.stopMotionFeed()
            viewModel?.resetInjectSessionForNewDocument()
            viewModel?.notePipelinePageChange()
            let vm = viewModel
            Task { @MainActor in
                // Earliest point the new document really exists. Anything that
                // belongs to one site has to land here rather than in the shared
                // document-start script, which is built before the app knows
                // where it is going.
                vm?.applySiteState()
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == false {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            HostTelemetryHub.shared.record(
                .web,
                code: "nav_fail",
                message: "Navigation failed",
                fields: [
                    "url": webView.url?.absoluteString ?? "",
                    "error": error.localizedDescription,
                ]
            )
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            HostTelemetryHub.shared.record(
                .web,
                code: "nav_fail_provisional",
                message: "Provisional navigation failed",
                fields: [
                    "url": webView.url?.absoluteString ?? "",
                    "error": error.localizedDescription,
                ]
            )
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            HostTelemetryHub.shared.record(
                .web,
                code: "web_process_terminate",
                message: "Web content process terminated",
                fields: ["url": webView.url?.absoluteString ?? ""]
            )
            webView.reload()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            HostTelemetryHub.shared.record(
                .web,
                code: "nav_finish",
                message: "Navigation finished",
                fields: ["url": webView.url?.absoluteString ?? ""]
            )
            let vm = viewModel
            Task { @MainActor in
                // A rebuild deferred out of the loading window installs now,
                // before the state push — the new document starts on the
                // freshest set.
                vm?.flushPendingScriptRebuild()
                vm?.syncMediaToPage()
                vm?.fetchConstraintLogs()
                // A camera request can land while the document is still
                // loading. If that stream is already confirmed, this finish
                // must not wipe it or hand the camera away. An unconfirmed
                // yield stays until the next navigation, because the page may
                // still be about to open the device.
                let streamLive = vm?.isLiveStreamActive == true
                    || CameraArbiter.shared.webStreamConfirmed
                if !streamLive {
                    vm?.activeStreamFacing = nil
                    vm?.isLiveStreamActive = false
                    vm?.motionEasedLevel = 0
                    vm?.resetInjectSessionForNewDocument()
                }
            }
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage,
            replyHandler: @escaping @MainActor (Any?, String?) -> Void
        ) {
            guard message.name == FrameRelay.handlerName else {
                replyHandler(nil, "unknown handler")
                return
            }
            // WebKit delivers JS numbers as NSNumber; a plain `as? Int`
            // can fail and pin every pull to seq 0, resending one frame.
            let requested = ((message.body as? [String: Any])?["seq"] as? NSNumber)?.intValue ?? 0
            let generation = ((message.body as? [String: Any])?["gen"] as? NSNumber)?.intValue ?? 0
            if let reply = FrameRelay.shared.reply(after: requested, generation: generation) {
                replyHandler(reply, nil)
            } else {
                replyHandler(nil, "no frame")
            }
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard let payload = message.body as? [String: Any] else { return }
            let name = message.name
            let vm = viewModel
            let isMainFrame = message.frameInfo.isMainFrame
            // Handle camera status on this turn. A deferred task can land after
            // `didCommit` and either drop the new document hello or revive the
            // previous document's token.
            if name == "fslStatus" {
                vm?.handleStatusMessage(payload, isMainFrame: isMainFrame)
                return
            }
            // A prompt handled later can arrive after navigation discarded the
            // previous document and be shown as the next page's request.
            if name == "fslPrompt" {
                vm?.handlePromptMessage(payload)
                return
            }
            Task { @MainActor in
                switch name {
                case "fslPrompt":
                    vm?.handlePromptMessage(payload)
                case HostTelemetryClientScript.handlerName:
                    let code = payload["code"] as? String ?? "client"
                    HostTelemetryHub.shared.record(
                        .harness,
                        code: code,
                        message: "Client-world telemetry",
                        fields: [
                            "href": payload["href"] as? String ?? "",
                            "ts": "\(payload["ts"] ?? "")",
                        ]
                    )
                default:
                    break
                }
            }
        }
    }
}
