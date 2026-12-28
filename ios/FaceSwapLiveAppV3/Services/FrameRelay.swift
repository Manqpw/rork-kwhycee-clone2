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
    /// Bumped with the live media generation. A reply from an older open is dropped.
    private(set) var generation: Int = 0

    func publish(_ data: Data, generation: Int = 0) {
        if generation > 0, generation < self.generation { return }
        if generation > 0 { self.generation = generation }
        jpeg = data
        seq += 1
    }

    func clear() {
        jpeg = nil
        seq = 0
        framesServed = 0
    }

    /// Reply body for `WKScriptMessageHandlerWithReply`.
    ///
    /// WebKit only serializes numbers, strings, dates, arrays, and dictionaries.
    /// Raw `Data` makes the page promise reject, so the JPEG travels as base64
    /// and the page turns it back into a blob.
    func reply(after requested: Int, generation: Int = 0) -> [String: Any]? {
        guard let jpeg, seq > 0 else { return nil }
        // Page open generation and native media generation are different
        // clocks. Stale pulls are dropped by sequence, not by comparing them.
        if requested > 0, seq <= requested { return nil }
        framesServed += 1
        return [
            "seq": seq,
            "b64": jpeg.base64EncodedString(),
        ]
    }
}
