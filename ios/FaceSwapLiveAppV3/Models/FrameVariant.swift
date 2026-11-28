import CoreGraphics
import Foundation

/// One of the six frames every import is prepared for ahead of time.
///
/// A site can ask a camera for any size, but in practice the asks cluster on
/// three landscape frames and their upright twins. Every photo and clip is cut
/// to each of them on the way in — a centred cover crop, nothing invented — so
/// when a site asks, a copy already the right shape and size is handed over
/// and the live canvas draws it one pixel to one. Anything in between is
/// served from the nearest-shaped copy with a plain centred cover-fit.
///
/// The page script carries the same six sizes and the same choice rule
/// (`pickVariant` in `StyleSheetProvider.swift`); a change here must land
/// there as well.
nonisolated struct FrameVariant: Hashable, Sendable, Codable, Identifiable {
    let width: Int
    let height: Int

    /// `"1920x1080"` — the key the page and the file store share.
    var key: String { "\(width)x\(height)" }
    var id: String { key }

    var size: CGSize { CGSize(width: width, height: height) }
    var aspect: Double { Double(width) / Double(max(1, height)) }
    var isPortrait: Bool { height > width }
    var pixelCount: Int { width * height }

    /// Written tall-first for a portrait frame, as the app labels every size.
    var sizeText: String { "\(width)×\(height)" }

    static let landscape1080 = FrameVariant(width: 1920, height: 1080)
    static let landscape720 = FrameVariant(width: 1280, height: 720)
    static let landscape480 = FrameVariant(width: 640, height: 480)
    static let portrait480 = FrameVariant(width: 480, height: 640)
    static let portrait720 = FrameVariant(width: 720, height: 1280)
    static let portrait1080 = FrameVariant(width: 1080, height: 1920)

    /// Every frame an import is prepared for, largest landscape first.
    static let all: [FrameVariant] = [
        .landscape1080, .landscape720, .landscape480,
        .portrait480, .portrait720, .portrait1080
    ]

    /// The widest frame, which is what an import is sized to fill.
    static let widest = landscape1080

    /// The prepared frame for a `"WxH"` key, or nil when it is not one of `all`.
    static func named(_ key: String) -> FrameVariant? {
        all.first { $0.key == key }
    }

    /// True when a copy at exactly this size is one of the six prepared frames.
    static func isPrepared(width: Int, height: Int) -> Bool {
        all.contains { $0.width == width && $0.height == height }
    }

    /// The order the copies are made in: the frames that match the source's
    /// own orientation first, since that is the shape a site is most likely
    /// to be handed, then the rest. Within each group, largest first so the
    /// biggest ask is covered soonest.
    static func renderOrder(for source: CGSize) -> [FrameVariant] {
        let sourcePortrait = source.height > source.width
        let matching = all.filter { $0.isPortrait == sourcePortrait }.sorted { $0.pixelCount > $1.pixelCount }
        let others = all.filter { $0.isPortrait != sourcePortrait }.sorted { $0.pixelCount > $1.pixelCount }
        return matching + others
    }

    /// The size a real iPhone answers this ask with.
    ///
    /// A phone's sensor frames are landscape, and what the engine delivers is
    /// that frame turned the way the phone is held — but only when the engine
    /// is free to shape the answer. Held upright, a loose ask (a plain number,
    /// an ideal, or nothing at all) for 1920×1080 comes back 1080×1920 — the
    /// settings and the picture together. An ask the page pinned with a hard
    /// constraint (`exact` / `min`) is answered verbatim: the engine delivers
    /// what was demanded, it does not reshape it. An ask that already resolves
    /// upright is left alone either way. The page script applies the same
    /// rule in its own `resolveMode`; a change here must land there as well.
    static func servedSize(
        width: Int,
        height: Int,
        portraitInterface: Bool,
        sizePinned: Bool = false
    ) -> (Int, Int) {
        (sizePinned || !portraitInterface || width <= height) ? (width, height) : (height, width)
    }

    /// The copy a frame of `width`×`height` is served from.
    ///
    /// An exact match wins. Otherwise the nearest shape is chosen — the one
    /// whose centred cover-fit cuts away the least — and among copies of that
    /// shape the smallest one that still covers the frame without being blown
    /// up, falling back to the largest when none is big enough. Mirrors the
    /// page's `pickVariant` exactly.
    static func best(forWidth width: Int, height: Int, available: [FrameVariant] = all) -> FrameVariant? {
        guard width > 0, height > 0, !available.isEmpty else { return available.first }
        if let exact = available.first(where: { $0.width == width && $0.height == height }) {
            return exact
        }
        let aspect = Double(width) / Double(height)
        func loss(_ v: FrameVariant) -> Double {
            // Share of the copy a cover-fit into this frame throws away.
            let ratio = v.aspect / aspect
            return 1 - min(ratio, 1 / ratio)
        }
        func covers(_ v: FrameVariant) -> Bool { v.width >= width && v.height >= height }

        let sorted = available.sorted { a, b in
            let la = loss(a)
            let lb = loss(b)
            if abs(la - lb) > 0.005 { return la < lb }
            let ca = covers(a)
            let cb = covers(b)
            if ca != cb { return ca }
            // Both cover: the smaller is the sharper one-to-one draw.
            // Neither covers: the larger loses the least on the way up.
            return ca ? a.pixelCount < b.pixelCount : a.pixelCount > b.pixelCount
        }
        return sorted.first
    }
}
