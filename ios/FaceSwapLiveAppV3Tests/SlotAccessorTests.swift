import Foundation
import Testing
import UIKit
@testable import FaceSwapLiveAppV3

/// The views read the four media slots only through the facing/slot
/// accessors, so each accessor must hand back exactly the raw property that
/// slot owns and nothing from its neighbours.
@MainActor
struct SlotAccessorTests {
    private static func flatImage(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { _ in
            color.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: 4, height: 4)).fill()
        }
    }

    private static let frontOne = flatImage(.red)
    private static let frontTwo = flatImage(.orange)
    private static let backOne = flatImage(.blue)
    private static let backTwo = flatImage(.green)

    private static let frontOneClip = URL(fileURLWithPath: "/tmp/front-1.mov")
    private static let frontTwoClip = URL(fileURLWithPath: "/tmp/front-2.mov")
    private static let backOneClip = URL(fileURLWithPath: "/tmp/back-1.mov")
    private static let backTwoClip = URL(fileURLWithPath: "/tmp/back-2.mov")

    /// Every slot filled with something distinct, so a mix-up shows.
    private static func populated() -> BrowserViewModel {
        let viewModel = BrowserViewModel()
        viewModel.frontImage = frontOne
        viewModel.frontSourceType = .image
        viewModel.frontVideoURL = frontOneClip
        viewModel.frontImage2 = frontTwo
        viewModel.frontSourceType2 = .video
        viewModel.frontVideoURL2 = frontTwoClip
        viewModel.backImage = backOne
        viewModel.backSourceType = .video
        viewModel.backVideoURL = backOneClip
        viewModel.backImage2 = backTwo
        viewModel.backSourceType2 = .image
        viewModel.backVideoURL2 = backTwoClip
        viewModel.frontLiveZoom = 1.5
        viewModel.backLiveZoom = 2.25
        return viewModel
    }

    @Test func previewImageReturnsEachSlotsOwnPhoto() {
        let viewModel = Self.populated()
        #expect(viewModel.previewImage(facing: .front, slot: 0) === Self.frontOne)
        #expect(viewModel.previewImage(facing: .front, slot: 1) === Self.frontTwo)
        #expect(viewModel.previewImage(facing: .back, slot: 0) === Self.backOne)
        #expect(viewModel.previewImage(facing: .back, slot: 1) === Self.backTwo)
    }

    @Test func sourceTypeAndIsStillFollowTheSlot() {
        let viewModel = Self.populated()
        #expect(viewModel.sourceType(facing: .front, slot: 0) == .image)
        #expect(viewModel.sourceType(facing: .front, slot: 1) == .video)
        #expect(viewModel.sourceType(facing: .back, slot: 0) == .video)
        #expect(viewModel.sourceType(facing: .back, slot: 1) == .image)

        #expect(viewModel.isStill(facing: .front, slot: 0))
        #expect(!viewModel.isStill(facing: .front, slot: 1))
        #expect(!viewModel.isStill(facing: .back, slot: 0))
        #expect(viewModel.isStill(facing: .back, slot: 1))
    }

    @Test func videoURLReturnsEachSlotsOwnClip() {
        let viewModel = Self.populated()
        #expect(viewModel.videoURL(facing: .front, slot: 0) == Self.frontOneClip)
        #expect(viewModel.videoURL(facing: .front, slot: 1) == Self.frontTwoClip)
        #expect(viewModel.videoURL(facing: .back, slot: 0) == Self.backOneClip)
        #expect(viewModel.videoURL(facing: .back, slot: 1) == Self.backTwoClip)
    }

    @Test func hasSourceIsTrueOnlyForLoadedSlots() {
        let empty = BrowserViewModel()
        for facing in BrowserViewModel.CameraFacing.allCases {
            #expect(!empty.hasSource(facing: facing, slot: 0))
            #expect(!empty.hasSource(facing: facing, slot: 1))
        }

        let viewModel = Self.populated()
        for facing in BrowserViewModel.CameraFacing.allCases {
            #expect(viewModel.hasSource(facing: facing, slot: 0))
            #expect(viewModel.hasSource(facing: facing, slot: 1))
        }

        viewModel.backSourceType2 = nil
        #expect(!viewModel.hasSource(facing: .back, slot: 1))
        #expect(viewModel.hasSource(facing: .back, slot: 0))
    }

    @Test func liveZoomReadsTheMatchingCamera() {
        let viewModel = Self.populated()
        #expect(viewModel.liveZoom(facing: .front) == 1.5)
        #expect(viewModel.liveZoom(facing: .back) == 2.25)
    }
}
