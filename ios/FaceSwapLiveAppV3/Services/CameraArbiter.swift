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
    /// Native camera requests that have been allowed but have not yet opened
    /// or failed. A late failure must not drop a newer request's claim.
    private var nativeRequests = 0
    private var nativeLive = 0
    private var stopHandlers: [Owner: [() -> Void]] = [:]
    /// Called when the camera becomes free, so a yielded owner can start again.
    private var freeHandlers: [() -> Void] = []
    /// True while a preemption is stopping the current owner. The stop path
    /// releases the old claim, and that release must not look like a free
    /// camera or the yielded owner would start again underneath the new one.
    private var handingOff = false

    private func log(_ code: String, _ message: String, fields: [String: String]? = nil) {
        HostTelemetryHub.shared.record(.camera, code: code, message: message, fields: fields)
    }

    func registerStop(_ owner: Owner, handler: @escaping () -> Void) {
        stopHandlers[owner, default: []].append(handler)
    }

    func registerFree(_ handler: @escaping () -> Void) {
        freeHandlers.append(handler)
    }

    private func noteIfFree() {
        guard owner == nil else { return }
        freeHandlers.forEach { $0() }
    }

    private func runStopHandlers(_ owner: Owner) {
        stopHandlers[owner]?.forEach { $0() }
    }

    /// Take the camera. Preempts a lower-priority owner by calling its stop
    /// handler. Returns false when a same-or-higher owner already holds it.
    @discardableResult
    func acquire(_ requester: Owner) -> Bool {
        if let current = owner, current == requester, requester == .testClip {
            // Setup and Motion Match share this owner. A second client must
            // not open the camera while the first still holds it.
            log("acquire_refuse", "Camera acquire refused", fields: ["owner": requester.rawValue, "held": current.rawValue])
            return false
        }
        if let current = owner, current != requester {
            let staleWebYield = current == .webPage && !webStreamConfirmed
            if current.priority >= requester.priority && !staleWebYield {
                log("acquire_refuse", "Camera acquire refused", fields: ["owner": requester.rawValue, "held": current.rawValue])
                return false
            }
            handingOff = true
            runStopHandlers(current)
            handingOff = false
            owner = nil
            webStreamConfirmed = false
            nativeRequests = 0
            nativeLive = 0
        }
        owner = requester
        log("acquire", "Camera acquired", fields: ["owner": requester.rawValue])
        return true
    }

    func release(_ requester: Owner) {
        guard owner == requester else { return }
        owner = nil
        log("release", "Camera released", fields: ["owner": requester.rawValue])
        if requester == .webPage {
            webStreamConfirmed = false
            nativeRequests = 0
            nativeLive = 0
        }
        if !handingOff { noteIfFree() }
    }

    /// Drop every in-app session so WKWebView can open the device.
    func yieldToWebPage() {
        if owner == .webPage { return }
        if let current = owner {
            handingOff = true
            runStopHandlers(current)
            handingOff = false
            owner = nil
        }
        owner = .webPage
        webStreamConfirmed = false
        nativeRequests = 0
        nativeLive = 0
        log("yield_web", "Yielded to web page")
    }

    /// The page reports a native stream is actually running: now the web
    /// page really owns the device until it reports the stream stopped.
    func noteWebStreamActive() {
        guard owner == .webPage else { return }
        webStreamConfirmed = true
        log("web_stream", "Web stream confirmed")
    }

    /// A media-off camera permission was granted or prompted. The matching
    /// getUserMedia call will later report success or failure.
    func noteNativeCameraRequest() {
        guard owner == .webPage else { return }
        nativeRequests += 1
        webStreamConfirmed = true
        log("native_request", "Native camera request noted", fields: ["pending": "\(nativeRequests)"])
    }

    func noteNativeStreamActive() {
        guard owner == .webPage else { return }
        nativeRequests = max(0, nativeRequests - 1)
        nativeLive += 1
        webStreamConfirmed = true
        log("native_live", "Native stream live", fields: ["live": "\(nativeLive)"])
    }

    func noteNativeStreamFailed() {
        guard owner == .webPage else { return }
        nativeRequests = max(0, nativeRequests - 1)
        log("native_fail", "Native stream failed", fields: ["pending": "\(nativeRequests)"])
        releaseNativeIfIdle()
    }

    func noteWebStreamStopped() {
        guard owner == .webPage else { return }
        webStreamConfirmed = false
        owner = nil
        nativeRequests = 0
        nativeLive = 0
        log("web_stop", "Web stream stopped")
        noteIfFree()
    }

    func noteNativeStreamStopped() {
        guard owner == .webPage else { return }
        if nativeLive > 0 {
            nativeLive -= 1
        } else {
            // Stop arrived without a matching active ping. Drop the pending
            // request so the claim cannot stick after the page released.
            nativeRequests = max(0, nativeRequests - 1)
        }
        log("native_stop", "Native stream stopped", fields: ["live": "\(nativeLive)"])
        releaseNativeIfIdle()
    }

    private func releaseNativeIfIdle() {
        guard owner == .webPage, nativeLive == 0, nativeRequests == 0 else { return }
        webStreamConfirmed = false
        owner = nil
        noteIfFree()
    }

    func releaseWebPage() {
        release(.webPage)
    }

    /// Setup scans and clip tests share the lowest priority.
    func acquireSetup() -> Bool { acquire(.testClip) }

    func releaseSetup() { release(.testClip) }

    /// Read-only snapshot for host-side Linux harness HTTP export.
    func telemetrySnapshot() -> [String: String] {
        [
            "owner": owner?.rawValue ?? "nil",
            "webStreamConfirmed": webStreamConfirmed ? "1" : "0",
            "nativeRequests": "\(nativeRequests)",
            "nativeLive": "\(nativeLive)",
            "handingOff": handingOff ? "1" : "0",
        ]
    }
}
