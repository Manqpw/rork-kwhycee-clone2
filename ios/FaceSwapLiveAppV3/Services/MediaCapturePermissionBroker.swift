import AVFoundation
import WebKit

/// Answers WKWebView camera/mic permission on the calling turn.
///
/// WebKit synthesises `NotAllowedError` if `decisionHandler` is not invoked
/// before the delegate method returns. Status is read synchronously; an OS
/// prompt may be started, but the handler is never held for it.
nonisolated enum MediaCapturePermissionBroker {
    struct Answer: Equatable, Sendable {
        var decision: Decision
        /// Kick the OS prompt without waiting. WebKit still gets `.prompt`.
        var requestCamera: Bool
        var requestMicrophone: Bool
    }

    enum Decision: Equatable, Sendable {
        case grant
        case deny
        case prompt
    }

    static func answer(
        type: WKMediaCaptureType,
        camera: AVAuthorizationStatus,
        microphone: AVAuthorizationStatus
    ) -> Answer {
        let needsCamera = type == .camera || type == .cameraAndMicrophone
        let needsMic = type == .microphone || type == .cameraAndMicrophone

        if needsCamera, isDenied(camera) { return Answer(decision: .deny, requestCamera: false, requestMicrophone: false) }
        if needsMic, isDenied(microphone) { return Answer(decision: .deny, requestCamera: false, requestMicrophone: false) }

        let cameraReady = !needsCamera || camera == .authorized
        let micReady = !needsMic || microphone == .authorized
        if cameraReady && micReady {
            return Answer(decision: .grant, requestCamera: false, requestMicrophone: false)
        }

        return Answer(
            decision: .prompt,
            requestCamera: needsCamera && camera == .notDetermined,
            requestMicrophone: needsMic && microphone == .notDetermined
        )
    }

    static func wkDecision(_ decision: Decision) -> WKPermissionDecision {
        switch decision {
        case .grant: .grant
        case .deny: .deny
        case .prompt: .prompt
        }
    }

    private static func isDenied(_ status: AVAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }
}
