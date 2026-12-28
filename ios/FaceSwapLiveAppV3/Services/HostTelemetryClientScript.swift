import Foundation
import WebKit

/// Page-invisible client-world probe for injection timing (not visible to `.page` scripts).
enum HostTelemetryClientScript {
    static let handlerName = "hostTelemetry"

    static var documentStart: WKUserScript {
        WKUserScript(
            source: """
            (function(){
            try{
            if(window.__kestrelHostProbe)return;
            window.__kestrelHostProbe=1;
            var h=window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.\(handlerName);
            if(h){h.postMessage({code:'doc_probe',href:String(location.href||''),ts:Date.now()});}
            }catch(e){}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }
}