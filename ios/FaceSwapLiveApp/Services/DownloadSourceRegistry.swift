import Foundation

/// Maps a `WKDownload` object identity to the URL it came from.
///
/// Download delegate callbacks arrive off the main actor before the service's
/// MainActor state can record anything, so this mapping has to be readable
/// from any isolation. A small lock makes that safe without an actor hop.
final class DownloadSourceRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var sources: [ObjectIdentifier: URL] = [:]

    func setSource(_ id: ObjectIdentifier, url: URL?) {
        lock.lock()
        defer { lock.unlock() }
        sources[id] = url
    }

    func source(_ id: ObjectIdentifier) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return sources[id]
    }
}
