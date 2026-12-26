import Foundation
import WebKit

/// Installs the Linux-harness probe in the isolated client world only.
///
/// Page-world `currentUserScripts()` stay untouched, so a site never sees
/// `__kestrelHostProbe`, `hostTelemetry`, or an extra document-start script.
@MainActor
enum HostHarnessAttachment {
    static let probeMarker = "__kestrelHostProbe"

    static func sync(
        on webView: WKWebView,
        enabled: Bool,
        handler: WKScriptMessageHandler
    ) {
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(
            forName: HostTelemetryClientScript.handlerName,
            contentWorld: .defaultClient
        )
        if enabled {
            controller.add(
                handler,
                contentWorld: .defaultClient,
                name: HostTelemetryClientScript.handlerName
            )
        }
        syncProbeScript(on: controller, enabled: enabled)
        webView.isInspectable = enabled
    }

    /// Re-adds the client-world probe after `removeAllUserScripts()`.
    static func syncProbeScript(on controller: WKUserContentController, enabled: Bool) {
        let hasProbe = controller.userScripts.contains { $0.source.contains(probeMarker) }
        guard enabled, !hasProbe else { return }
        controller.addUserScript(HostTelemetryClientScript.documentStart)
    }
}
