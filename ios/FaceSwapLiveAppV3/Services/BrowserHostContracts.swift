import Foundation

/// Immutable host-side diagnostics policy. Kept free of `@MainActor` so values
/// cross Swift 6 isolation boundaries as plain `Sendable` data.
nonisolated struct BrowserDiagnosticPolicy: Sendable, Equatable {
    /// Structured `os.Logger` events always go to unified log (TestFlight-safe).
    var emitUnifiedLog: Bool

    /// Mirror high-signal events into the in-memory JSONL ring for HTTP export.
    var retainRingBuffer: Bool

    /// Enables `WKWebView.isInspectable` for pymobiledevice3 CDP / Playwright.
    var allowWebInspection: Bool

    /// Serves read-only HTTP endpoints on the LAN for Linux harness scripts.
    var serveHostDiagnosticsHTTP: Bool

    /// TCP port for `/health` and `/v1/*` when `serveHostDiagnosticsHTTP` is on.
    var hostDiagnosticsPort: UInt16

    static let production = BrowserDiagnosticPolicy(
        emitUnifiedLog: true,
        retainRingBuffer: true,
        allowWebInspection: false,
        serveHostDiagnosticsHTTP: false,
        hostDiagnosticsPort: 8765
    )

    static let linuxHarness = BrowserDiagnosticPolicy(
        emitUnifiedLog: true,
        retainRingBuffer: true,
        allowWebInspection: true,
        serveHostDiagnosticsHTTP: true,
        hostDiagnosticsPort: 8765
    )

    static func resolved(linuxHarnessEnabled: Bool, port: UInt16) -> BrowserDiagnosticPolicy {
        guard linuxHarnessEnabled else { return .production }
        var policy = BrowserDiagnosticPolicy.linuxHarness
        if port != 0 { policy.hostDiagnosticsPort = port }
        return policy
    }
}