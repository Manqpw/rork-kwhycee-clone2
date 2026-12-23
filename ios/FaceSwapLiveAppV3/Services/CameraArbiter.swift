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
    /// True only after the page confirms a native stream is running. A
    /// permission-time yield alone must not lock the camera forever: the
    /// next navigation may never come, and Preview would starve.
    private(set) var webStreamConfirmed = false
    private var stopHandlers: [Owner: [() -> Void]] = [:]

    func registerStop(_ owner: Owner, handler: @escaping () -> Void) {
        stopHandlers[owner, default: []].append(handler)
    }

    private func runStopHandlers(_ owner: Owner) {
        stopHandlers[owner]?.forEach { $0() }
    }

    /// Take the camera. Preempts a lower-priority owner by calling its stop
    /// handler. Returns false when a same-or-higher owner already holds it.
    @discardableResult
    func acquire(_ requester: Owner) -> Bool {
        if let current = owner, current != requester {
            let staleWebYield = current == .webPage && !webStreamConfirmed
            if current.priority >= requester.priority && !staleWebYield {
                return false
            }
            runStopHandlers(current)
            owner = nil
            webStreamConfirmed = false
        }
        owner = requester
        return true
    }

    func release(_ requester: Owner) {
        guard owner == requester else { return }
        owner = nil
        if requester == .webPage { webStreamConfirmed = false }
    }

    /// Drop every in-app session so WKWebView can open the device.
    func yieldToWebPage() {
        if owner == .webPage { return }
        if let current = owner {
            runStopHandlers(current)
            owner = nil
        }
        owner = .webPage
        webStreamConfirmed = false
    }

    /// The page reports a native stream is actually running: now the web
    /// page really owns the device until it reports the stream stopped.
    func noteWebStreamActive() {
        guard owner == .webPage else { return }
        webStreamConfirmed = true
    }

    func noteWebStreamStopped() {
        guard owner == .webPage else { return }
        webStreamConfirmed = false
        owner = nil
    }

    func releaseWebPage() {
        release(.webPage)
    }

    /// Setup scans and clip tests share the lowest priority.
    func acquireSetup() -> Bool { acquire(.testClip) }

    func releaseSetup() { release(.testClip) }
}
