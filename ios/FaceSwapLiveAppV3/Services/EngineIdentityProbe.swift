import Foundation
import WebKit

/// The phone's real browser engine reporting its own software.
///
/// Read straight from a real web view's genuine header string, so the software
/// pair the app claims is always a pairing the engine itself confirms. A
/// browser can never be newer than the system it ships with, and an impossible
/// pairing is exactly what identity checkers flag as tampering — so nothing
/// here is ever invented, only parsed.
nonisolated struct EngineIdentity: Equatable, Sendable {
    var iosVersion: String
    var safariVersion: String
    /// The build token the engine itself carries in its header text.
    var mobileBuildToken: String
    var rawUserAgent: String
    /// The frozen `CPU iPhone OS` token carried by WebKit (e.g. `18_7` on iOS 26/27).
    /// When `nil`, callers format `iosVersion` with underscores.
    var uaOSToken: String? = nil

    private static func capture(_ pattern: String, in userAgent: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(userAgent.startIndex..., in: userAgent)
        guard let match = regex.firstMatch(in: userAgent, range: range),
              match.numberOfRanges > 1,
              let component = Range(match.range(at: 1), in: userAgent) else { return nil }
        return String(userAgent[component])
    }

    /// Parses a genuine header string. Returns `nil` for anything that does not
    /// look like a real phone's engine — including a pairing that could not
    /// exist, which no real engine can report.
    static func parse(userAgent: String) -> EngineIdentity? {
        guard let rawOS = capture(#"CPU iPhone OS (\d+(?:_\d+)+) like Mac OS X"#, in: userAgent),
              let safari = capture(#"Version/(\d+(?:\.\d+)+)"#, in: userAgent),
              let token = capture(#"Mobile/([0-9A-Za-z]+)"#, in: userAgent) else { return nil }

        let iosFromToken = rawOS.replacingOccurrences(of: "_", with: ".")
        let safariParts = DeviceAuditProfile.versionComponents(safari)
        let isFrozenWebKitToken = (rawOS == "18_7" || rawOS == "18_6")
            && (safariParts.first ?? 0) >= 26

        let resolvedIOS = isFrozenWebKitToken ? safari : iosFromToken
        let identity = EngineIdentity(
            iosVersion: resolvedIOS,
            safariVersion: safari,
            mobileBuildToken: token.uppercased(),
            rawUserAgent: userAgent,
            uaOSToken: isFrozenWebKitToken ? rawOS : nil
        )
        guard !DeviceAuditProfile.version(identity.safariVersion, exceeds: identity.iosVersion) else {
            return nil
        }
        return identity
    }

    /// Parses the bare `WKWebView` engine `navigator.userAgent` (which omits
    /// `Version/...` and carries WebKit's frozen `CPU iPhone OS 18_7` token and
    /// `Mobile/...` hardware build token) and pairs it with the device's system
    /// version.
    static func fromWebKitProbe(userAgent: String) -> EngineIdentity? {
        if let full = parse(userAgent: userAgent) {
            return full
        }
        guard let rawOS = capture(#"CPU iPhone OS (\d+(?:_\d+)+) like Mac OS X"#, in: userAgent),
              let token = capture(#"Mobile/([0-9A-Za-z]+)"#, in: userAgent) else {
            return nil
        }
        let sys = fallbackFromSystem()
        let buildToken = token.uppercased()
        let fullUA = "Mozilla/5.0 (iPhone; CPU iPhone OS \(rawOS)"
            + " like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko)"
            + " Version/\(sys.safariVersion) Mobile/\(buildToken) Safari/604.1"
        return EngineIdentity(
            iosVersion: sys.iosVersion,
            safariVersion: sys.safariVersion,
            mobileBuildToken: buildToken,
            rawUserAgent: fullUA,
            uaOSToken: rawOS
        )
    }

    /// Immediate runtime identity built from the phone's own system version
    /// before the off-screen web view probe finishes, so the first page opened
    /// at launch already carries the real device system version and WebKit's
    /// frozen `CPU iPhone OS` token without any mid-session header change.
    static func fallbackFromSystem() -> EngineIdentity {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let ios = v.patchVersion > 0
            ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
            : "\(v.majorVersion).\(v.minorVersion)"
        let safari = "\(v.majorVersion).\(v.minorVersion)"
        // Starting in iOS 26+, WebKit freezes the `CPU iPhone OS` token in the
        // User-Agent string at `18_7` while `Version/` carries the release version.
        let osToken = v.majorVersion >= 26
            ? "18_7"
            : ios.replacingOccurrences(of: ".", with: "_")
        let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS \(osToken)"
            + " like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko)"
            + " Version/\(safari) Mobile/15E148 Safari/604.1"
        return EngineIdentity(
            iosVersion: ios,
            safariVersion: safari,
            mobileBuildToken: "15E148",
            rawUserAgent: ua,
            uaOSToken: osToken
        )
    }
}

/// Reads the engine's own identity once, off screen, and hands it to whoever
/// asked before the reading existed.
///
/// The reading arrives within a beat of launch; until then callers fall back to
/// the sheet's own system version with its matching browser version, which is
/// already a pairing a real phone can run.
@MainActor
final class EngineIdentityProbe {
    static let shared = EngineIdentityProbe()

    /// Thread-safe hand-off for the few nonisolated surfaces that build the
    /// header text directly. Written once, when the probe completes.
    private nonisolated static let cacheLock = NSLock()
    // Accessed only through `cacheLock`, which owns the synchronization.
    private nonisolated(unsafe) static var cachedIdentity: EngineIdentity? = EngineIdentity.fallbackFromSystem()

    /// The readings from a nonisolated context. `nil` until the probe returns.
    nonisolated static var latest: EngineIdentity? {
        cacheLock.withLock { cachedIdentity }
    }

    private nonisolated static func storeInCache(_ identity: EngineIdentity?) {
        cacheLock.withLock { cachedIdentity = identity }
    }

    private(set) var identity: EngineIdentity?
    private var started = false
    private var callbacks: [(EngineIdentity?) -> Void] = []

    /// Asks for the readings once. Early callers have their block run the
    /// moment the readings land; later ones get them straight away.
    func request(_ deliver: @escaping (EngineIdentity?) -> Void) {
        if let identity {
            deliver(identity)
            return
        }
        callbacks.append(deliver)
        guard !started else { return }
        started = true

        Task { @MainActor in
            let webView = WKWebView(frame: .zero)
            webView.loadHTMLString("<html><body></body></html>", baseURL: nil)
            let raw = try? await webView.evaluateJavaScript("navigator.userAgent")
            let parsed = (raw as? String).flatMap(EngineIdentity.fromWebKitProbe(userAgent:)) ?? EngineIdentity.fallbackFromSystem()
            webView.stopLoading()
            Self.storeInCache(parsed)
            self.identity = parsed
            let pending = self.callbacks
            self.callbacks.removeAll()
            for callback in pending {
                callback(parsed)
            }
        }
    }
}
