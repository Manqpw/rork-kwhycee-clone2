import UIKit

/// Correlates the neutral rest pose with the photo it belongs to.
///
/// The baseline is per photo, not per session: swapping the chosen front image
/// swaps the rest pose with it — loading the new photo's stored calibration,
/// or clearing when it has none — so one photo's rest face can never steer
/// another's motion. A calibration finished outside the Face Tracking sheet
/// (the Live Link tab's engineer card) still lands in the photo's memory, and
/// a clear from there clears it.
///
/// Pure bookkeeping: the owner supplies the storage and the tracking
/// controller, so a test can drive it with recording closures.
@MainActor
struct PhotoBaselineCorrelation {
    private var correlatedImageID: ObjectIdentifier?
    private var saved: FacePose?

    mutating func reconcile(
        for image: UIImage,
        tracking: FaceTrackingController,
        storedCalibration: (UIImage) -> FacePose?,
        saveCalibration: (FacePose?, UIImage) -> Void
    ) {
        let id = ObjectIdentifier(image)
        if correlatedImageID != id {
            correlatedImageID = id
            saved = storedCalibration(image)
            tracking.cancelCalibration()
            tracking.setNeutralBaseline(saved)
            return
        }
        let current = tracking.neutralBaseline
        guard current != saved else { return }
        saved = current
        saveCalibration(current, image)
    }

    /// Forgets the correlation so the next reconcile re-reads the photo.
    mutating func reset() {
        correlatedImageID = nil
        saved = nil
    }
}
