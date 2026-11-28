import UIKit

extension BrowserViewModel {
    /// The still the living-still draw would use right now: the page's feed
    /// first, then the active stream. The Face Tracking sheet's photo
    /// controls act on whatever this answers.
    var activeLivingStill: (image: UIImage, facing: CameraFacing, slot: Int)? {
        if let feed = livingFeed,
           isStill(facing: feed.facing, slot: feed.slot),
           let image = previewImage(facing: feed.facing, slot: feed.slot) {
            return (image, feed.facing, feed.slot)
        }
        if isLiveStreamActive, let facing = activeStreamFacing {
            let slot = facing == .back ? backQueueIndex : frontQueueIndex
            if isStill(facing: facing, slot: slot),
               let image = previewImage(facing: facing, slot: slot) {
                return (image, facing, slot)
            }
        }
        return nil
    }

    /// True when the active photo has a face rig, so the sheet's photo
    /// controls have something to steer.
    var activeStillHasFace: Bool {
        guard let still = activeLivingStill else { return false }
        return frameCache.rig(for: still.image) != nil
    }

    // MARK: - Strength

    /// The strength stored for a photo, or the shipped default.
    func livingStrength(for image: UIImage) -> Double {
        guard let fingerprint = PhotoFingerprint.make(from: image) else {
            return PhotoMemory.defaultStrength
        }
        return photoMemory.match(fingerprint)?.strength ?? PhotoMemory.defaultStrength
    }

    /// Writes strength for a photo, keeping every other memory field. No-op
    /// when nothing changed, so a slider resting at its stored value never
    /// churns the store.
    func setLivingStrength(_ value: Double, for image: UIImage) {
        let clamped = min(max(value, 0), 1)
        guard let fingerprint = PhotoFingerprint.make(from: image) else { return }
        if let existing = photoMemory.match(fingerprint) {
            guard existing.strength != clamped else { return }
            photoMemory.save(PhotoMemory(
                fingerprint: existing.fingerprint,
                strength: clamped,
                calibration: existing.calibration,
                rig: existing.rig,
                savedAt: existing.savedAt
            ))
        } else if let rig = frameCache.rig(for: image) {
            photoMemory.save(PhotoMemory(
                fingerprint: fingerprint,
                strength: clamped,
                calibration: nil,
                rig: rig,
                savedAt: Date()
            ))
        }
    }

    // MARK: - Face expression pump

    /// Presses a preset expression or head gesture into the living still. Only
    /// a front live feed with a mapped face can carry it — the pump moves the
    /// photo's own face points, and there is nothing to move without them.
    func pumpFaceExpression(_ kind: FacePumpKind) {
        let facingIsFront = livingFeed?.facing == .front
            || (isLiveStreamActive && activeStreamFacing == .front)
        guard facingIsFront, activeStillHasFace else { return }
        let now = FaceClock.now()
        let priorPose = facePump?.pose(at: now)
        facePump = FacePumpState(
            kind: kind,
            startedAt: now,
            mode: .preset,
            transitionStartPose: priorPose,
            transitionStartedAt: priorPose != nil ? now : nil
        )
    }

    /// Drives the shared expression engine from the 2D thumb joystick (`x` =
    /// left/right head turn, `y` = up/down nod, distance from centre =
    /// expression strength). Holds for as long as the thumb stays down.
    func updateExpressionJoystick(x: Double, y: Double) {
        let facingIsFront = livingFeed?.facing == .front
            || (isLiveStreamActive && activeStreamFacing == .front)
        guard facingIsFront, activeStillHasFace else { return }
        let now = FaceClock.now()
        facePump = FacePumpState.joystick(x: x, y: y, at: now, previous: facePump)
    }

    /// Releases the 2D thumb joystick so the face eases back to neutral within
    /// half a second.
    func releaseExpressionJoystick() {
        guard let current = facePump else { return }
        facePump = current.releasingJoystick(at: FaceClock.now())
    }

    /// What the draw should mix into the live pose this frame. The finished
    /// pump clears itself here, where the driver is already asking.
    func facePumpPose(at now: TimeInterval) -> FacePose? {
        guard let pump = facePump else { return nil }
        if pump.isFinished(at: now) {
            facePump = nil
            return nil
        }
        return pump.pose(at: now)
    }

    // MARK: - Per-photo calibration

    /// The rest pose remembered for a photo, if one is.
    func livingCalibration(for image: UIImage) -> FacePose? {
        guard let fingerprint = PhotoFingerprint.make(from: image) else { return nil }
        return FacePose.decodeCalibration(photoMemory.match(fingerprint)?.calibration)
    }

    /// Saves or clears the rest pose for a photo.
    func setLivingCalibration(_ baseline: FacePose?, for image: UIImage) {
        let stored = baseline?.encodeCalibration()
        guard let fingerprint = PhotoFingerprint.make(from: image) else { return }
        if let existing = photoMemory.match(fingerprint) {
            guard existing.calibration != stored else { return }
            photoMemory.save(PhotoMemory(
                fingerprint: existing.fingerprint,
                strength: existing.strength,
                calibration: stored,
                rig: existing.rig,
                savedAt: existing.savedAt
            ))
        } else if stored != nil, let rig = frameCache.rig(for: image) {
            photoMemory.save(PhotoMemory(
                fingerprint: fingerprint,
                strength: PhotoMemory.defaultStrength,
                calibration: stored,
                rig: rig,
                savedAt: Date()
            ))
        }
    }
}
