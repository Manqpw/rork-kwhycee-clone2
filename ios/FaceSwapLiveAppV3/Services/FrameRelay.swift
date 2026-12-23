import Foundation

/// Latest warped frame for the page bridge.
///
/// The page pulls; native never pushes into JavaScript. Loopback HTTP stays
/// as the bench fallback when the message handler is missing.
@MainActor
final class FrameRelay {
    static let shared = FrameRelay()
    static let handlerName = "kestrelFrame"

    private(set) var seq: Int = 0
    private(set) var jpeg: Data?
    private(set) var framesServed: Int = 0

    func publish(_ data: Data) {
        jpeg = data
        seq += 1
    }

    func clear() {
        jpeg = nil
        seq = 0
        framesServed = 0
    }

    /// Reply body for `WKScriptMessageHandlerWithReply`.
    func reply(after requested: Int) -> [String: Any]? {
        guard let jpeg, seq > 0 else { return nil }
        if requested > 0, seq <= requested { return nil }
        framesServed += 1
        return [
            "seq": seq,
            "b64": jpeg.base64EncodedString(),
        ]
    }
}
