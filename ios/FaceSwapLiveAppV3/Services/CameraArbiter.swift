import Foundation

/// Single owner of in-app camera sessions.
///
/// WebKit opens the real camera itself when a page asks and media injection is
/// off. Preview, face tracking and motion-match must release first or the page
/// sees `NotReadableError`. Higher priority preempts lower; equal priority
/// refuses a second owner.
@MainActor
final class CameraArbiter {
    static let shared = CameraArbiter()

    enum Owner: String, Sendable, CaseIterable {
        case testClip
        case preview
        case faceTracking
        case webPage

        var priority: Int {
            switch self {
            case .testClip: 1
            case .preview: 2
            case .faceTracking: 3
            case .webPage: 4
            }
        }
    }

    private(set) var owner: Owner?
    private var stopHandlers: [Owner: () -> Void] = [:]

    func registerStop(_ owner: Owner, handler: @escaping () -> Void) {
        stopHandlers[owner] = handler
    }

    /// Take the camera. Preempts a lower-priority owner by calling its stop
    /// handler. Returns false when a same-or-higher owner already holds it.
    @discardableResult
    func acquire(_ requester: Owner) -> Bool {
        if let current = owner, current != requester {
            if current.priority >= requester.priority {
                return false
            }
            stopHandlers[current]?()
            owner = nil
        }
        owner = requester
        return true
    }

    func release(_ requester: Owner) {
        guard owner == requester else { return }
        owner = nil
    }

    /// Drop every in-app session so WKWebView can open the device.
    func yieldToWebPage() {
        if let current = owner, current != .webPage {
            stopHandlers[current]?()
            owner = nil
        }
        owner = .webPage
    }

    func releaseWebPage() {
        release(.webPage)
    }

    /// Setup scans and clip tests share the lowest priority.
    func acquireSetup() -> Bool { acquire(.testClip) }

    func releaseSetup() { release(.testClip) }
}
