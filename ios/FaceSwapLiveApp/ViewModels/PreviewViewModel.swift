import SwiftUI
import AVFoundation

@Observable
@MainActor
final class PreviewViewModel {
    var overlayImage: UIImage?
    var selectedSourceImage: UIImage?
    var detectedRect: CGRect = .zero
    var roll: CGFloat = 0
    var sourceAspectRatio: CGFloat = 1.0
    var isActive: Bool = false
    var isProcessingSource: Bool = false
    var showImageSelection: Bool = false
    var showGallery: Bool = false
    var showNoResultAlert: Bool = false
    var showCaptureFlash: Bool = false
    var capturedImages: [CapturedImage] = []
    var viewSize: CGSize = .zero
    var isFrontPosition: Bool = false
    var showDebugOverlay: Bool = false
    var debugLandmarkScreenPoints: [CGPoint] = []

    nonisolated(unsafe) let captureService = CaptureService()
    nonisolated(unsafe) private let processor = ImageProcessor()
    /// Guards the flags shared between the capture callback queue and the main
    /// actor: `_frameProcessing`, `_bufferSize` and `_pendingCapture`.
    nonisolated(unsafe) private let frameLock = NSLock()
    nonisolated(unsafe) private var _frameProcessing = false
    nonisolated(unsafe) private var _bufferSize: CGSize = .zero
    nonisolated(unsafe) private var _pendingCapture: CaptureContext?

    func startCapture() {
        let processor = self.processor

        captureService.onFrame = { [weak self] buffer in
            guard let self else { return }
            self.frameLock.lock()
            guard !self._frameProcessing else {
                self.frameLock.unlock()
                return
            }
            self._frameProcessing = true
            self.frameLock.unlock()

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(buffer) else {
                self.frameLock.lock()
                self._frameProcessing = false
                self.frameLock.unlock()
                return
            }

            let isFront = self.captureService.currentPosition == .front
            let result = processor.detectFeatures(in: pixelBuffer, isFrontPosition: isFront)

            var pendingContext: CaptureContext?
            self.frameLock.lock()
            if let result {
                self._bufferSize = CGSize(
                    width: CGFloat(result.bufferWidth),
                    height: CGFloat(result.bufferHeight)
                )
            }
            if let ctx = self._pendingCapture {
                self._pendingCapture = nil
                pendingContext = ctx
            }
            self.frameLock.unlock()

            var capturedImage: UIImage?
            if let ctx = pendingContext {
                capturedImage = processor.compositeCapture(pixelBuffer: pixelBuffer, context: ctx)
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.detectedRect = self.convertToScreen(
                        result.boundingBox,
                        bufferWidth: result.bufferWidth,
                        bufferHeight: result.bufferHeight
                    )
                    self.roll = result.roll
                    self.debugLandmarkScreenPoints = result.landmarkPoints.map { point in
                        self.convertPointToScreen(point, bufferWidth: result.bufferWidth, bufferHeight: result.bufferHeight)
                    }
                } else {
                    self.detectedRect = .zero
                    self.roll = 0
                    self.debugLandmarkScreenPoints = []
                }
                if let captured = capturedImage {
                    self.capturedImages.insert(CapturedImage(image: captured), at: 0)
                }
                self.frameLock.lock()
                self._frameProcessing = false
                self.frameLock.unlock()
            }
        }

        captureService.start()
    }

    func stopCapture() {
        captureService.stop()
    }

    func selectSourceImage(_ image: UIImage) {
        selectedSourceImage = image
        isProcessingSource = true
        let proc = self.processor

        Task.detached {
            let result = proc.processSourceImage(image)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isProcessingSource = false
                if let result {
                    self.overlayImage = result.overlay
                    self.sourceAspectRatio = result.aspectRatio
                    self.isActive = true
                } else {
                    self.showNoResultAlert = true
                    self.isActive = false
                }
                self.showImageSelection = false
            }
        }
    }

    func clearSelection() {
        overlayImage = nil
        selectedSourceImage = nil
        isActive = false
        detectedRect = .zero
    }

    func capture() {
        guard let overlay = overlayImage else { return }
        frameLock.lock()
        let bufferSize = _bufferSize
        _pendingCapture = CaptureContext(
            overlayImage: overlay,
            overlayRect: detectedRect,
            viewSize: viewSize,
            bufferSize: bufferSize,
            isFrontPosition: isFrontPosition,
            sourceAspectRatio: sourceAspectRatio
        )
        frameLock.unlock()

        showCaptureFlash = true
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            showCaptureFlash = false
        }
    }

    func switchPosition() {
        isFrontPosition.toggle()
        captureService.switchPosition()
    }

    /// One shared mapping from pixel-buffer coordinates to screen points, so
    /// the rect and landmark paths can never drift apart.
    private struct BufferTransform {
        let bufferWidth: CGFloat
        let bufferHeight: CGFloat
        let scale: CGFloat
        let offsetX: CGFloat
        let offsetY: CGFloat

        func toScreen(x: CGFloat, y: CGFloat) -> CGPoint {
            CGPoint(
                x: x * bufferWidth * scale - offsetX,
                y: y * bufferHeight * scale - offsetY
            )
        }
    }

    private func bufferTransform(bufferWidth: Int, bufferHeight: Int) -> BufferTransform? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }

        let bw = CGFloat(bufferWidth)
        let bh = CGFloat(bufferHeight)
        guard bw > 0, bh > 0 else { return nil }

        let videoAspect = bw / bh
        let viewAspect = viewSize.width / viewSize.height

        let scale: CGFloat
        let offsetX: CGFloat
        let offsetY: CGFloat

        if videoAspect > viewAspect {
            scale = viewSize.height / bh
            offsetX = (bw * scale - viewSize.width) / 2
            offsetY = 0
        } else {
            scale = viewSize.width / bw
            offsetX = 0
            offsetY = (bh * scale - viewSize.height) / 2
        }

        return BufferTransform(
            bufferWidth: bw,
            bufferHeight: bh,
            scale: scale,
            offsetX: offsetX,
            offsetY: offsetY
        )
    }

    private func convertToScreen(_ visionRect: CGRect, bufferWidth: Int, bufferHeight: Int) -> CGRect {
        guard let transform = bufferTransform(bufferWidth: bufferWidth, bufferHeight: bufferHeight) else {
            return .zero
        }

        let topLeft = transform.toScreen(
            x: visionRect.origin.x,
            y: 1 - visionRect.origin.y - visionRect.height
        )
        let size = CGSize(
            width: visionRect.width * transform.bufferWidth * transform.scale,
            height: visionRect.height * transform.bufferHeight * transform.scale
        )
        return CGRect(origin: topLeft, size: size)
    }

    private func convertPointToScreen(_ point: CGPoint, bufferWidth: Int, bufferHeight: Int) -> CGPoint {
        guard let transform = bufferTransform(bufferWidth: bufferWidth, bufferHeight: bufferHeight) else {
            return .zero
        }
        return transform.toScreen(x: point.x, y: 1 - point.y)
    }
}
