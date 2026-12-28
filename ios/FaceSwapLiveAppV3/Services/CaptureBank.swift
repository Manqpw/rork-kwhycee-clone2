import UIKit

/// Decoded stills for each camera slot, ready before the page asks again.
///
/// A slot swap reads the already-decoded image instead of waiting on the
/// source store. Three slots of history are kept so a rapid swap can fall
/// back to the frame that was just on screen.
@MainActor
final class CaptureBank {
    static let shared = CaptureBank()

    private struct Key: Hashable {
        var facing: String
        var slot: Int
    }

    private var rings: [Key: [UIImage]] = [:]

    func store(_ image: UIImage, facing: String, slot: Int) {
        let key = Key(facing: facing, slot: slot)
        var ring = rings[key] ?? []
        if ring.last !== image {
            ring.append(image)
        }
        if ring.count > 3 {
            ring.removeFirst(ring.count - 3)
        }
        rings[key] = ring
    }

    func image(facing: String, slot: Int) -> UIImage? {
        rings[Key(facing: facing, slot: slot)]?.last
    }

    func invalidate(facing: String, slot: Int) {
        rings[Key(facing: facing, slot: slot)] = nil
    }
}
