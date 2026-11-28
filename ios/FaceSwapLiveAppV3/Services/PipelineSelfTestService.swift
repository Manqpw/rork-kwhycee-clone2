import SwiftUI
import WebKit

/// One tap in Diagnostics proves the whole injection pipeline on this device.
///
/// The service builds an off-screen web view with exactly the browser's setup —
/// the same document-start script set, the same scheme handlers, the same user
/// agent, the same permission answers — loads a quiet local test page, and asks
/// that page what it really received: whether the injected wrappers installed,
/// the media state landed, the device list is faked, a camera request is served
/// injected media, and frames actually flow. It exists so a device-only failure
/// can be named from inside the app, without exporting or sharing any bundle.
@Observable
final class PipelineSelfTestService {
    struct Stage: Identifiable {
        enum State { case pending, running, pass, fail, skipped }

        let id: String
        let title: String
        var state: State
        var detail: String
    }

    private(set) var stages: [Stage] = []
    private(set) var isRunning = false
    private(set) var finishedAt: Date?

    private var webView: WKWebView?
    private var coordinator: Coordinator?

    /// Fresh stage list. With media off only the checks that never touch a
    /// feed run — the rest is answered by design, not by the test.
    private static func freshStages(mediaOn: Bool) -> [Stage] {
        let base: [(id: String, title: String)] = [
            ("patch", "Injected wrappers"),
            ("emoji", "Text metrics"),
            ("state", "Media state"),
            ("enumerate", "Device list"),
            ("gum", "Camera request"),
            ("frames", "Feed frames")
        ]
        return base.map { item in
            var stage = Stage(id: item.id, title: item.title, state: .pending, detail: "")
            if !mediaOn && item.id != "patch" && item.id != "emoji" {
                stage.state = .skipped
                stage.detail = "Media is off — turn a source on and run again."
            } else {
                stage.state = .running
            }
            return stage
        }
    }

    var summaryLine: String {
        if isRunning { return "Testing…" }
        let counted = stages.filter { $0.state != .skipped }
        guard !counted.isEmpty else { return "Not run yet." }
        let failures = counted.filter { $0.state == .fail }.count
        if failures == 0, counted.allSatisfy({ $0.state == .pass }) {
            return "All \(counted.count) stages passed."
        }
        return "\(failures) of \(counted.count) stages failed."
    }

    /// Runs the probe. A run already in progress is left alone.
    func run(viewModel: BrowserViewModel) async {
        guard !isRunning else { return }
        isRunning = true
        finishedAt = nil

        let mediaOn = viewModel.isMediaActive && viewModel.hasSource
        stages = Self.freshStages(mediaOn: mediaOn)

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.setURLSchemeHandler(viewModel.schemeHandler, forURLScheme: "fslvideo")
        config.setURLSchemeHandler(viewModel.imageSchemeHandler, forURLScheme: "fslimage")

        let (settled, settledContinuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let coord = Coordinator(viewModel: viewModel, onSettled: settledContinuation)
        config.userContentController.add(coord, name: "fslPrompt")
        for script in viewModel.currentUserScripts() {
            config.userContentController.addUserScript(script)
        }

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = StyleSheetProvider.safariUserAgent(for: viewModel.behavior.audit)
        wv.navigationDelegate = coord
        wv.uiDelegate = coord
        webView = wv
        coordinator = coord

        wv.loadHTMLString(Self.testPageHTML, baseURL: URL(string: "https://fsl-selftest.local/"))

        let didLoad = await withTimeout(.seconds(15)) {
            for await _ in settled { return true }
            return false
        } ?? false

        guard didLoad else {
            finish(failRemaining: "Test page never finished loading.")
            teardown()
            return
        }

        // The document-start set, the profile write and any queued state land
        // within a beat of the load; give them that beat before asking.
        try? await Task.sleep(for: .seconds(1))

        await runEmojiComparison(injected: wv)

        let json = await probe(wv, body: Self.probeJS, seconds: 30)
        if let json {
            applyResults(json)
        } else {
            finish(failRemaining: "The probe did not come back in time.")
        }
        teardown()
    }

    /// Runs the probe with its own wall-clock race inside the page: whichever
    /// finishes first, the probe answer or the timer, the promise settles and
    /// the caller never waits unbounded. The probe body itself also bounds
    /// every await, so this is a backstop, not the primary guard.
    private func probe(_ wv: WKWebView, body: String, seconds: Int) async -> String? {
        let js = """
        Promise.race([
          (async function(){ \(body) })(),
          new Promise(function(r){ setTimeout(function(){ r(''); }, \(seconds * 1000)); })
        ]);
        """
        let raw = try? await wv.evaluateJavaScript(js)
        guard let text = raw as? String, !text.isEmpty else { return nil }
        return text
    }

    private func applyResults(_ json: String) {
        guard let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            finish(failRemaining: "Probe results were unreadable.")
            return
        }
        var updated = stages
        for row in rows {
            guard let id = row["id"] as? String,
                  let index = updated.firstIndex(where: { $0.id == id }),
                  updated[index].state != .skipped else { continue }
            let ok = (row["ok"] as? NSNumber)?.boolValue ?? false
            updated[index].state = ok ? .pass : .fail
            updated[index].detail = (row["detail"] as? String) ?? ""
        }
        stages = updated
        finishedAt = Date()
    }

    private func finish(failRemaining message: String) {
        var updated = stages
        for index in updated.indices
        where updated[index].state == .pending || updated[index].state == .running {
            updated[index].state = .fail
            updated[index].detail = message
        }
        stages = updated
        finishedAt = Date()
    }

    private func teardown() {
        if let wv = webView {
            wv.stopLoading()
            let controller = wv.configuration.userContentController
            controller.removeAllUserScripts()
            controller.removeScriptMessageHandler(forName: "fslPrompt")
        }
        webView = nil
        coordinator = nil
        isRunning = false
    }

    // MARK: - Emoji measurement

    /// Measures an emoji's on-page size the way identity checkers do, once with
    /// the injected environment and once without it, and compares. A real
    /// environment never changes what a page measures: a stretched span here
    /// would itself be a tell, so the two readings have to match.
    private func runEmojiComparison(injected: WKWebView) async {
        let injectedMetrics = await emojiMetrics(in: injected, seconds: 5)
        let cleanMetrics = await Self.emojiMetricsOnCleanPage()

        guard let injectedMetrics, let cleanMetrics else {
            setStage("emoji", .fail, "The measurement did not come back in time.")
            return
        }

        let widthGap = abs(injectedMetrics.width - cleanMetrics.width)
        let heightGap = abs(injectedMetrics.height - cleanMetrics.height)
        let agrees = widthGap <= 1 && heightGap <= 1
        let reading = String(
            format: "injected %.0f×%.0f px · clean %.0f×%.0f px",
            injectedMetrics.width, injectedMetrics.height,
            cleanMetrics.width, cleanMetrics.height
        )
        setStage(
            "emoji",
            agrees ? .pass : .fail,
            agrees ? "\(reading) — the environment leaves text alone."
                   : "\(reading) — the environment is touching text metrics."
        )
    }

    private func setStage(_ id: String, _ state: Stage.State, _ detail: String) {
        guard let index = stages.firstIndex(where: { $0.id == id }) else { return }
        stages[index].state = state
        stages[index].detail = detail
    }

    private func emojiMetrics(in webView: WKWebView, seconds: Int) async -> (width: Double, height: Double)? {
        let raw = await probe(webView, body: Self.emojiProbeJS, seconds: seconds)
        return Self.parseEmojiMetrics(raw)
    }

    private static func emojiMetricsOnCleanPage() async -> (width: Double, height: Double)? {
        let webView = WKWebView(frame: .zero)
        defer { webView.stopLoading() }
        webView.loadHTMLString(testPageHTML, baseURL: nil)
        try? await Task.sleep(for: .milliseconds(600))
        let raw = try? await webView.evaluateJavaScript(emojiProbeJS)
        return parseEmojiMetrics(raw)
    }

    /// The same shape of measurement identity checkers use: one emoji in a
    /// plain span at the page's default font, sized from its own rect.
    private static let emojiProbeJS = """
    (function(){
      var span = document.createElement('span');
      span.textContent = '\u{1F9A3}';
      span.style.cssText = 'position:absolute;left:8px;top:8px;white-space:nowrap;'
        + 'font-family:-webkit-standard;font-size:16px;visibility:hidden;';
      document.body.appendChild(span);
      var rect = span.getBoundingClientRect();
      var out = { width: rect.width, height: rect.height };
      document.body.removeChild(span);
      return JSON.stringify(out);
    })()
    """

    private static func parseEmojiMetrics(_ raw: Any?) -> (width: Double, height: Double)? {
        guard let text = raw as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let width = (object["width"] as? NSNumber)?.doubleValue,
              let height = (object["height"] as? NSNumber)?.doubleValue else { return nil }
        return (width, height)
    }

    // MARK: - Probe

    /// The question the page answers, as the body of an async function. Every
    /// await inside is bounded, so the probe always returns on its own.
    private static var probeJS: String {
        """
        const out = [];
        function mark(id, ok, detail){ out.push({id:id, ok:!!ok, detail:String(detail==null?'':detail)}); }
        let hasAcc = false;
        try { hasAcc = (typeof window[Symbol.for('fsl\(StyleSheetProvider.fslStateKeySuffix)')] === 'function'); } catch(e) { hasAcc = false; }
        let s = null;
        try { s = \(StyleSheetProvider.fslStateAccessorJS); } catch(e) { s = null; }
        mark('patch', hasAcc, hasAcc ? 'Injected wrapper set is installed.' : 'No injected wrappers on this page.');
        const mediaOn = !!(s && s.a === true);
        let srcCount = 0;
        if (mediaOn) { try { srcCount = (s.fseq||[]).length + (s.bseq||[]).length; } catch(e) { srcCount = 0; } }
        mark('state', mediaOn && srcCount > 0, mediaOn ? ('Media armed with ' + srcCount + ' source' + (srcCount === 1 ? '' : 's') + '.') : (s ? 'State object present but media is off.' : 'No state object — the state script never landed.'));
        let cams = [];
        try {
          const devs = await navigator.mediaDevices.enumerateDevices();
          cams = devs.filter(function(d){ return d.kind === 'videoinput'; });
          const faked = cams.some(function(d){ return /avfoundation/i.test(String(d.deviceId||'')) || d.label === 'Front Camera'; });
          mark('enumerate', faked, cams.length ? cams.map(function(d){ return (d.label||'camera') + ' (' + String(d.deviceId||'').slice(0,16) + ')'; }).join('; ') : 'No cameras listed.');
        } catch(e) {
          mark('enumerate', false, 'Device listing failed: ' + (e && e.name));
        }
        let stream = null;
        try {
          stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user' } });
          const t = stream.getVideoTracks()[0];
          let st = {};
          try { st = t.getSettings() || {}; } catch(e) { st = {}; }
          const did = String(st.deviceId || '');
          const injected = /avfoundation/i.test(did) || t.label === 'Front Camera';
          mark('gum', injected, (injected ? 'Injected feed served — ' : 'REAL CAMERA reached — ') + 'label "' + t.label + '", id ' + (did ? did.slice(0,22) : 'none') + ', ' + (st.width || '?') + 'x' + (st.height || '?') + ' @ ' + Math.round(st.frameRate || 0) + 'fps');
        } catch(e) {
          mark('gum', false, 'Camera request rejected: ' + (e && e.name) + (mediaOn ? '' : ' (media off)'));
        }
        if (stream) {
          try {
            const v = document.createElement('video');
            v.srcObject = stream;
            v.muted = true;
            v.playsInline = true;
            v.setAttribute('playsinline', '');
            await Promise.race([v.play(), new Promise(function(r){ setTimeout(r, 1500); })]);
            let got = 0;
            const hasRVFC = ('requestVideoFrameCallback' in HTMLVideoElement.prototype);
            if (hasRVFC) {
              await new Promise(function(res){
                let done = false;
                const fin = function(){ if(!done){ done = true; res(); } };
                const step = function(){ got += 1; if (got >= 4) fin(); else { try { v.requestVideoFrameCallback(step); } catch(e) { fin(); } } };
                try { v.requestVideoFrameCallback(step); } catch(e) { fin(); }
                setTimeout(fin, 2200);
              });
            } else {
              await new Promise(function(r){ setTimeout(r, 900); });
            }
            const c = document.createElement('canvas');
            c.width = 64; c.height = 48;
            const cx = c.getContext('2d');
            cx.drawImage(v, 0, 0, 64, 48);
            const px = cx.getImageData(0, 0, 64, 48).data;
            let sum = 0;
            for (let i = 0; i < px.length; i += 4) { sum += 0.2126*px[i] + 0.7152*px[i+1] + 0.0722*px[i+2]; }
            const luma = sum / (px.length / 4);
            const alive = luma > 6;
            mark('frames', alive, alive ? ('Feed alive — ' + got + ' frames seen, brightness ' + luma.toFixed(1) + '.') : 'Feed is black — the source is not rendering.');
          } catch(e) {
            mark('frames', false, 'Frame probe failed: ' + (e && e.name));
          } finally {
            try { stream.getTracks().forEach(function(t){ t.stop(); }); } catch(e) {}
          }
        } else {
          mark('frames', false, 'Skipped — no camera stream to probe.');
        }
        return JSON.stringify(out);
        """
    }

    /// The quiet page the probe runs on. Local, dark, no network, no content.
    private static let testPageHTML = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><style>html,body{margin:0;background:#05070a;color:#8fa3b8;font:13px -apple-system,sans-serif}</style></head><body>Prepared.</body></html>
    """
}

/// Mirrors the browser's answers so the probe page is treated like a real
/// site: navigation allowed, media permissions granted, and a prompt the
/// injected patch raises is answered by the same app logic the browser uses.
private final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private weak var viewModel: BrowserViewModel?
    private let onSettled: AsyncStream<Void>.Continuation

    init(viewModel: BrowserViewModel, onSettled: AsyncStream<Void>.Continuation) {
        self.viewModel = viewModel
        self.onSettled = onSettled
        super.init()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(.allow)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "fslPrompt",
              let payload = message.body as? [String: Any],
              let viewModel else { return }
        Task { @MainActor in
            viewModel.handlePromptMessage(payload)
        }
    }
}
