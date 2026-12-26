import Foundation
import WebKit

/// Host-side QA control and status. Uses the same native navigation and
/// existing health scripts the UI already runs — no extra page-world surface.
extension BrowserViewModel {
    func registerHostHarnessBridges() {
        HostTelemetryHub.shared.registerStatusProvider { [weak self] in
            self?.hostStatusFields() ?? [:]
        }
        HostTelemetryHub.shared.registerControlHandler { [weak self] op, args in
            guard let self else { return ["ok": "0", "error": "gone"] }
            return await self.runHostControl(op, args: args)
        }
    }

    func hostStatusFields() -> [String: String] {
        var fields: [String: String] = [
            "url": currentURL?.absoluteString ?? "",
            "host": currentURL?.host() ?? "",
            "loading": isLoading ? "1" : "0",
            "media": isMediaActive ? "1" : "0",
            "source": hasSource ? "1" : "0",
            "inspectable": webView?.isInspectable == true ? "1" : "0",
            "pipeline": pipelineIndicator.label,
        ]
        if let health = lastHealth {
            fields["feed"] = health.feedActive ? "1" : "0"
            fields["gum"] = health.getUserMediaHooked ? "1" : "0"
            fields["enu"] = health.enumerateDevicesHooked ? "1" : "0"
            fields["clk"] = health.clickHooked ? "1" : "0"
            fields["live"] = health.liveFeed ? "1" : "0"
            fields["frozen"] = health.frozen ? "1" : "0"
            fields["dropped"] = health.hasDroppedHook ? "1" : "0"
        }
        return fields
    }

    func runHostControl(_ op: HostHTTPControlOp, args: [String: String]) async -> [String: String] {
        switch op {
        case .reload:
            reload()
            return ["ok": "1", "op": op.rawValue]
        case .back:
            goBack()
            return ["ok": "1", "op": op.rawValue]
        case .forward:
            goForward()
            return ["ok": "1", "op": op.rawValue]
        case .navigate:
            let url = args["url"] ?? ""
            guard !url.isEmpty else { return ["ok": "0", "error": "missing_url"] }
            navigateTo(url)
            return ["ok": "1", "op": op.rawValue, "url": url]
        case .health:
            guard let webView else { return ["ok": "0", "error": "no_webview"] }
            switch await SafeScriptBridge.evaluateJSON(webView, script: StyleSheetProvider.pipelineHealthScript) {
            case .success(let text):
                return ["ok": "1", "op": op.rawValue, "health": text ?? "none"]
            case .failure(let error):
                return ["ok": "0", "error": "\(error)"]
            }
        case .status:
            return hostStatusFields().merging(["ok": "1", "op": op.rawValue]) { _, new in new }
        }
    }

    /// Re-installs the isolated client-world probe after a page-script rebuild.
    func reinstallHostClientProbeIfNeeded() {
        guard let webView else { return }
        HostHarnessAttachment.syncProbeScript(
            on: webView.configuration.userContentController,
            enabled: behavior.settings.hostLinuxHarnessEnabled
        )
        webView.isInspectable = behavior.settings.hostLinuxHarnessEnabled
    }
}
