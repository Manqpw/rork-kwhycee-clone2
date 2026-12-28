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
        var kind: String
    }

    private var rings: [Key: [UIImage]] = [:]

    func store(_ image: UIImage, facing: String, slot: Int, kind: String = "still") {
        let key = Key(facing: facing, slot: slot, kind: kind)
        var ring = rings[key] ?? []
        if ring.last !== image {
            ring.append(image)
        }
        if ring.count > 3 {
            ring.removeFirst(ring.count - 3)
        }
        rings[key] = ring
    }

    func image(facing: String, slot: Int, kind: String = "still") -> UIImage? {
        rings[Key(facing: facing, slot: slot, kind: kind)]?.last
    }

    /// A copy already scaled to the size the current camera request negotiated.
    func prepared(facing: String, slot: Int, width: Int, height: Int, kind: String = "still") -> UIImage? {
        guard let image = image(facing: facing, slot: slot, kind: kind) else { return nil }
        guard width > 0, height > 0 else { return image }
        let size = CGSize(width: width, height: height)
        if image.size == size { return image }
        let key = Key(facing: facing, slot: slot, kind: kind)
        if let cached = preparedFrames[key], cached.size == size, cached.source === image {
            return cached.image
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        let scaled = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        preparedFrames[key] = Prepared(source: image, image: scaled, size: size)
        return scaled
    }

    private struct Prepared {
        var source: UIImage
        var image: UIImage
        var size: CGSize
    }

    private var preparedFrames: [Key: Prepared] = [:]

    func invalidate(facing: String, slot: Int, kind: String = "still") {
        rings[Key(facing: facing, slot: slot, kind: kind)] = nil
        preparedFrames[Key(facing: facing, slot: slot, kind: kind)] = nil
    }
}
