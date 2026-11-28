import Foundation
import UIKit

/// Per-still face facts the living-still work learns once and reuses: the
/// face rig, its mapping note and the faces that were found.
///
/// Entries are keyed by the still's object identity and hold it weakly, so a
/// still that is replaced or cleared simply stops matching — no slot
/// bookkeeping, and Swap or Promote can never point a face at the wrong photo.
@Observable
@MainActor
final class StillFaceCache {
    final class Entry {
        weak var image: UIImage?
        var rig: FaceRig?
        var mapNote: String?
        var mappedFaces: [MappedFace] = []
        var mapSearched = false
        var mapSearching = false

        init(image: UIImage) {
            self.image = image
        }
    }

    private(set) var entries: [ObjectIdentifier: Entry] = [:]

    func entry(for image: UIImage) -> Entry {
        let key = ObjectIdentifier(image)
        if let existing = entries[key], existing.image === image {
            return existing
        }
        prune()
        let fresh = Entry(image: image)
        entries[key] = fresh
        return fresh
    }

    func lookup(_ image: UIImage) -> Entry? {
        guard let existing = entries[ObjectIdentifier(image)], existing.image === image else { return nil }
        return existing
    }

    private func prune() {
        entries = entries.filter { $0.value.image != nil }
    }

    /// Bumps observation so views re-read after a background result lands.
    func touch() {
        entries = entries
    }

    func rig(for image: UIImage) -> FaceRig? {
        lookup(image)?.rig
    }

    func mapNote(for image: UIImage) -> String? {
        lookup(image)?.mapNote
    }

    func hasSearchedMap(for image: UIImage) -> Bool {
        lookup(image)?.mapSearched ?? false
    }

    func mappedFaces(for image: UIImage) -> [MappedFace] {
        lookup(image)?.mappedFaces ?? []
    }

    func markMapSearching(_ image: UIImage) {
        let item = entry(for: image)
        item.mapSearching = true
        touch()
    }

    func setMap(_ rig: FaceRig?, note: String?, faces: [MappedFace], for image: UIImage) {
        let item = entry(for: image)
        item.rig = rig
        item.mapNote = note
        item.mappedFaces = faces
        item.mapSearched = true
        item.mapSearching = false
        touch()
    }
}
