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
        switch await evaluateValue(webView, script: script, timeout: timeout) {
        case .failure(let error):
            return .failure(error)
        case .success(let value):
            guard let value else { return .success(nil) }
            if JSONSerialization.isValidJSONObject(value),
               let data = try? JSONSerialization.data(withJSONObject: value),
               let text = String(data: data, encoding: .utf8) {
                return .success(text)
            }
            if let text = value as? String {
                return .success(text)
            }
            return .success("\(value)")
        }
    }

    /// Same timeout gate as `evaluateJSON`, keeping the raw WebKit value.
    @MainActor
    static func evaluateValue(
        _ webView: WKWebView,
        script: String,
        timeout: Duration = .milliseconds(2_500)
    ) async -> Result<Any?, Failure> {
        let id = HostTelemetryHub.shared.makeSignpostID()
        HostTelemetryHub.shared.beginInterval("js_eval", id: id)
        defer { HostTelemetryHub.shared.endInterval("js_eval", id: id) }

        let timeoutMs = timeoutMilliseconds(timeout)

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
                        fields: ["ms": "\(timeoutMs)"]
                    )
                    continuation.resume(returning: .failure(.timedOut))
                }
            }

            webView.evaluateJavaScript(script) { value, error in
                Task { @MainActor in
                    gate.resumeOnce {
                        timer.cancel()
                        if let error {
                            HostTelemetryHub.shared.record(
                                .bridge,
                                code: "js_error",
                                message: "evaluateJavaScript failed",
                                fields: ["error": error.localizedDescription]
                            )
                            continuation.resume(returning: .failure(.javaScriptError(error.localizedDescription)))
                            return
                        }
                        continuation.resume(returning: .success(value))
                    }
                }
            }
        }
    }

    private static func timeoutMilliseconds(_ timeout: Duration) -> Int {
        let components = timeout.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
