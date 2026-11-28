import Foundation

/// The live feed's zoom over the centred cover-fit, shared by stills and
/// clips. 1.0 is the untouched fit; above it is tighter, below it leaves
/// empty edges the site can see.
///
/// File, photo-chooser and native-camera paths never read this.
nonisolated enum LiveZoom {
    /// Far enough out to show what a frame is cutting, far enough in to pick a
    /// face out of a wide shot. One range, used by every zoom surface.
    static let min = 0.70
    static let max = 1.80
    /// One tap of the live zoom buttons.
    static let step = 0.05

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return Swift.min(max, Swift.max(min, value))
    }
}
