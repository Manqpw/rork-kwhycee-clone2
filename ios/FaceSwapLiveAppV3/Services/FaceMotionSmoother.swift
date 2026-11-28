import Foundation

/// Glides the live face reading so the still moves like a face, not a pager.
///
/// The raw tracker reading carries exactly the wrong frequencies: sub-percent
/// noise that reads as twitch, and the occasional corrupted frame that reads
/// as a snap. Three rules fix both without adding the lag that over-smoothing
/// brings:
///
/// - **Asymmetric response.** The pose starts moving quickly (a real muscle
///   fires in tens of milliseconds) and settles back gently. The asymmetry is
///   what keeps a blink reading as a blink instead of a fade.
/// - **A deadband.** Readings inside the tracker's noise floor are held, not
///   followed — noise is never amplified into motion.
/// - **A velocity ceiling.** The most one tick may close of a larger gap is
///   capped, so one corrupted reading can never teleport the mesh.
///
/// The smoother is time-corrected: the same pose played back at 30 fps and at
/// a throttled 12 fps glides by the same amount per second.
struct FaceMotionSmoother {
    private var smoothed: FacePose?
    private var lastAt: TimeInterval?

    /// Time constants in seconds — the gap closes about 63% per tau.
    private static let attackTau: Double = 0.055
    private static let releaseTau: Double = 0.085
    /// Tracker noise floor per channel. Below this, the reading is held.
    private static let deadband: Float = 0.006
    /// The most one 1/30 s tick may close of a larger gap.
    private static let maxStepPerTick: Float = 0.5

    /// Smooths one reading. The first reading after a reset passes through —
    /// motion begins where the face actually is.
    mutating func smooth(_ pose: FacePose, at now: TimeInterval) -> FacePose {
        guard let prev = smoothed, let last = lastAt else {
            smoothed = pose
            lastAt = now
            return pose
        }
        let dt = min(0.25, max(0.001, now - last))
        lastAt = now
        var out = pose
        for channel in FaceChannel.allCases {
            let target = pose[channel]
            let current = prev[channel]
            let gap = target - current
            if abs(gap) < Self.deadband {
                out[channel] = current
                continue
            }
            // Away from rest answers quickly; settling back is gentler.
            let attacking = abs(target) > abs(current)
            let tau = attacking ? Self.attackTau : Self.releaseTau
            var amount = Float(1 - exp(-dt / tau))
            // Velocity ceiling on the raw gap, so a spike is followed at the
            // ceiling speed instead of landing in one frame.
            let limit = Self.maxStepPerTick * Float(dt * StillRetarget.drawRate)
            if abs(gap) > limit, limit > 0 {
                amount = min(amount, limit / abs(gap))
            }
            out[channel] = current + gap * amount
        }
        out.timestamp = pose.timestamp
        out.hasFace = pose.hasFace
        smoothed = out
        return out
    }

    /// Drops the glide. A new photo, a restarted tracker or a gap in the feed
    /// starts clean — never glides across a cut.
    mutating func reset() {
        smoothed = nil
        lastAt = nil
    }
}
