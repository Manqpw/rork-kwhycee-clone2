import Foundation

/// Optional front-still smirk/smile clips prepared ahead of time. Live feed only.
nonisolated struct FacePrep: Equatable, Sendable {
    var smirkURL: URL?
    var smileURL: URL?

    static let empty = FacePrep(smirkURL: nil, smileURL: nil)

    var isReady: Bool { smirkURL != nil && smileURL != nil }
}
