import AVFoundation
import Foundation
import UIKit
import WebKit

/// Writing a slot into the photo library for the native picker.
extension BrowserViewModel {

    /// Writes the prepared media for a slot into the photo library so the real iOS
    /// picker can hand it to the page. Back photos keep the native sensor template.
    func saveSlotToPhotos(facing: CameraFacing, slot: SequenceSlot) async {
        let image: UIImage?
        let videoURL: URL?
        let type: SourceMediaType?

        switch (facing, slot) {
        case (.front, .one):
            image = frontImage; videoURL = frontVideoURL; type = frontSourceType
        case (.front, .two):
            image = frontImage2; videoURL = frontVideoURL2; type = frontSourceType2
        case (.back, .one):
            image = backImage; videoURL = backVideoURL; type = backSourceType
        case (.back, .two):
            image = backImage2; videoURL = backVideoURL2; type = backSourceType2
        }

        guard let type else {
            photoSaveStatus = "Nothing loaded in that slot."
            return
        }

        do {
            switch type {
            case .video:
                guard let videoURL else {
                    photoSaveStatus = "Video file is missing."
                    return
                }
                try await photoLibrary.saveVideo(at: videoURL)
            case .image:
                guard let image else {
                    photoSaveStatus = "Photo is missing."
                    return
                }
                let data = buildPhotoDataForLibrary(image: image, facing: facing)
                guard let data else {
                    photoSaveStatus = "Could not prepare the photo."
                    return
                }
                try await photoLibrary.saveJPEG(data)
            }
            photoSaveStatus = "Saved to Photos. Pick it from the site's button."
        } catch {
            photoSaveStatus = error.localizedDescription
        }
    }

    private func buildPhotoDataForLibrary(image: UIImage, facing: CameraFacing) -> Data? {
        if facing == .back {
            return exifService.nativeBackCameraJPEG(from: image, capturedAt: Date())
        }
        let camera = activeProfile?.frontCamera
        return exifService.jpegDataWithEXIF(
            image: resizeForWeb(image, facing: .front),
            camera: camera,
            hardware: nil,
            capturedAt: Date()
        )
    }
}
