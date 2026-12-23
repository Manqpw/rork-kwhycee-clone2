import AVFoundation
import Testing
import WebKit
@testable import FaceSwapLiveAppV3

struct MediaCapturePermissionBrokerTests {
    @Test func authorizedCameraGrantsWithoutPrompt() {
        let answer = MediaCapturePermissionBroker.answer(
            type: .camera,
            camera: .authorized,
            microphone: .notDetermined
        )
        #expect(answer.decision == .grant)
        #expect(!answer.requestCamera)
    }

    @Test func deniedCameraDeniesImmediately() {
        let answer = MediaCapturePermissionBroker.answer(
            type: .camera,
            camera: .denied,
            microphone: .authorized
        )
        #expect(answer.decision == .deny)
    }

    @Test func undeterminedCameraPromptsAndRequestsAccess() {
        let answer = MediaCapturePermissionBroker.answer(
            type: .camera,
            camera: .notDetermined,
            microphone: .authorized
        )
        #expect(answer.decision == .prompt)
        #expect(answer.requestCamera)
        #expect(!answer.requestMicrophone)
    }

    @Test func cameraAndMicNeedsBothAuthorized() {
        let answer = MediaCapturePermissionBroker.answer(
            type: .cameraAndMicrophone,
            camera: .authorized,
            microphone: .notDetermined
        )
        #expect(answer.decision == .prompt)
        #expect(answer.requestMicrophone)
    }
}

@MainActor
struct CameraArbiterTests {
    @Test func higherPriorityPreemptsPreview() {
        let arbiter = CameraArbiter()
        var previewStopped = false
        arbiter.registerStop(.preview) { previewStopped = true }
        #expect(arbiter.acquire(.preview))
        #expect(arbiter.acquire(.faceTracking))
        #expect(previewStopped)
        #expect(arbiter.owner == .faceTracking)
    }

    @Test func previewCannotStealFaceTracking() {
        let arbiter = CameraArbiter()
        #expect(arbiter.acquire(.faceTracking))
        #expect(!arbiter.acquire(.preview))
        #expect(arbiter.owner == .faceTracking)
    }

    @Test func yieldToWebPageStopsTheHolder() {
        let arbiter = CameraArbiter()
        var stopped = false
        arbiter.registerStop(.preview) { stopped = true }
        #expect(arbiter.acquire(.preview))
        arbiter.yieldToWebPage()
        #expect(stopped)
        #expect(arbiter.owner == .webPage)
    }

    @Test func unconfirmedWebYieldDoesNotStarvePreview() {
        let arbiter = CameraArbiter()
        arbiter.yieldToWebPage()
        #expect(arbiter.acquire(.preview))
        #expect(arbiter.owner == .preview)
    }

    @Test func confirmedWebStreamBlocksPreview() {
        let arbiter = CameraArbiter()
        arbiter.yieldToWebPage()
        arbiter.noteWebStreamActive()
        #expect(!arbiter.acquire(.preview))
        #expect(arbiter.owner == .webPage)
        arbiter.noteWebStreamStopped()
        #expect(arbiter.owner == nil)
    }

    @Test func secondTestClipClientIsRefused() {
        let arbiter = CameraArbiter()
        #expect(arbiter.acquire(.testClip))
        #expect(!arbiter.acquire(.testClip))
        #expect(arbiter.owner == .testClip)
    }

    @Test func setupCannotStealPreview() {
        let arbiter = CameraArbiter()
        #expect(arbiter.acquire(.preview))
        #expect(!arbiter.acquireSetup())
        #expect(arbiter.owner == .preview)
    }

    @Test func secondYieldDoesNotDemoteAConfirmedStream() {
        let arbiter = CameraArbiter()
        arbiter.yieldToWebPage()
        arbiter.noteWebStreamActive()
        arbiter.yieldToWebPage()
        #expect(arbiter.owner == .webPage)
        #expect(arbiter.webStreamConfirmed)
        #expect(!arbiter.acquire(.preview))
    }

    @Test func releasingTheWebClaimRunsFreeHandlers() {
        let arbiter = CameraArbiter()
        var freed = false
        arbiter.registerFree { freed = true }
        arbiter.yieldToWebPage()
        arbiter.noteWebStreamActive()
        #expect(!freed)
        arbiter.releaseWebPage()
        #expect(freed)
        #expect(arbiter.owner == nil)
    }

    @Test func lateNativeFailureDoesNotDropANewerRequest() {
        let arbiter = CameraArbiter()
        arbiter.yieldToWebPage()
        arbiter.noteNativeCameraRequest()
        arbiter.noteNativeCameraRequest()
        arbiter.noteNativeStreamFailed()
        #expect(arbiter.owner == .webPage)
        #expect(arbiter.webStreamConfirmed)
        arbiter.noteNativeStreamActive()
        arbiter.noteNativeStreamStopped()
        #expect(arbiter.owner == nil)
    }

    @Test func confirmingANativeYieldBlocksPreview() {
        let arbiter = CameraArbiter()
        arbiter.yieldToWebPage()
        arbiter.noteWebStreamActive()
        #expect(arbiter.webStreamConfirmed)
        #expect(!arbiter.acquire(.preview))
        #expect(arbiter.owner == .webPage)
    }

    @Test func everyStopHandlerForAnOwnerRuns() {
        let arbiter = CameraArbiter()
        var first = false
        var second = false
        arbiter.registerStop(.testClip) { first = true }
        arbiter.registerStop(.testClip) { second = true }
        #expect(arbiter.acquire(.testClip))
        #expect(arbiter.acquire(.preview))
        #expect(first)
        #expect(second)
        #expect(arbiter.owner == .preview)
    }
}

struct LivingStillsAvailabilityTests {
    @Test func livingStillsAreAvailableAfterTheIPhone17Baseline() {
        #expect(LivingStills.isAvailable)
    }
}
