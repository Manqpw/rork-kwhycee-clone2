import Foundation
import WebKit

enum SafeScriptBridge {
    enum Failure: Error, Sendable {
        case timedOut
        case webViewDeallocated
        case javaScriptError(String)
    }

    /// Evaluates JavaScript without waiting forever when WebKit is throttled.
    /// Returns immediately on timeout even if WebKit never calls the completion handler.
    @MainActor
    static func evaluateJSON(
        _ webView: WKWebView,
        script: String,
        timeout: Duration = .milliseconds(2_500)
    ) async -> Result<String?, Failure> {
        let id = HostTelemetryHub.shared.makeSignpostID()
        HostTelemetryHub.shared.beginInterval("js_eval", id: id)
        defer { HostTelemetryHub.shared.endInterval("js_eval", id: id) }

        return await withCheckedContinuation { continuation in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func resumeOnce(_ body: () -> Void) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    body()
                }
            }
            let gate = Gate()

            let timer = Task { @MainActor in
                try? await Task.sleep(for: timeout)
                gate.resumeOnce {
                    HostTelemetryHub.shared.record(
                        .bridge,
                        code: "js_timeout",
                        message: "evaluateJavaScript timed out",
                        fields: ["ms": "2500"]
                    )
                    continuation.resume(returning: .failure(.timedOut))
                }
            }

            webView.evaluateJavaScript(script) { value, error in
                Task { @MainActor in
                    gate.resumeOnce {
                        timer.cancel()
                        if let error {
                            continuation.resume(returning: .failure(.javaScriptError(error.localizedDescription)))
                            return
                        }
                        if let value {
                            if JSONSerialization.isValidJSONObject(value),
                               let data = try? JSONSerialization.data(withJSONObject: value),
                               let text = String(data: data, encoding: .utf8) {
                                continuation.resume(returning: .success(text))
                            } else if let text = value as? String {
                                continuation.resume(returning: .success(text))
                            } else {
                                continuation.resume(returning: .success("\(value)"))
                            }
                        } else {
                            continuation.resume(returning: .success(nil))
                        }
                    }
                }
            }
        }
    }
}