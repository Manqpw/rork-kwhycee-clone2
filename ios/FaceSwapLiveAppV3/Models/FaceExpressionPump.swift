import CoreGraphics
import Foundation

/// A timed facial expression or head-movement macro the pill injects into the
/// living still, plus the shared engine for the 2D thumb joystick.
///
/// The channels are the ones a real expression moves, and each kind is shaped
/// from FACS readings and natural head kinematics: a smile is symmetric and
/// carries its Duchenne marks (cheek raise, eye squint, inner brow lift), a
/// smirk is deliberately one-sided, a double blink is fast and crisp, and a
/// nod or head turn moves at the slower pace of a real neck turn.
nonisolated enum FacePumpKind: String, Sendable, CaseIterable, Identifiable {
    case smirk
    case smile
    case blinkDouble
    case nodYes
    case turnLeft
    case turnRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smirk: "Smirk"
        case .smile: "Smile"
        case .blinkDouble: "2× Blink"
        case .nodYes: "Nod"
        case .turnLeft: "Left"
        case .turnRight: "Right"
        }
    }

    var systemImage: String {
        switch self {
        case .smirk: "face.smiling"
        case .smile: "mouth"
        case .blinkDouble: "eye"
        case .nodYes: "arrow.up.and.down"
        case .turnLeft: "arrow.turn.up.left"
        case .turnRight: "arrow.turn.up.right"
        }
    }

    /// Attack duration in seconds for this preset.
    var attackDuration: TimeInterval {
        switch self {
        case .smile, .smirk:
            return FacePumpState.attackDuration
        case .blinkDouble:
            return 0.06
        case .nodYes:
            return 0.20
        case .turnLeft, .turnRight:
            return 0.28
        }
    }

    /// Hold duration in seconds before release begins.
    var holdDuration: TimeInterval {
        switch self {
        case .smile, .smirk:
            return FacePumpState.holdDuration
        case .blinkDouble:
            return 0.32
        case .nodYes:
            return 0.76
        case .turnLeft, .turnRight:
            return 1.05
        }
    }

    /// Release duration in seconds back to rest.
    var releaseDuration: TimeInterval {
        switch self {
        case .smile, .smirk:
            return FacePumpState.releaseDuration
        case .blinkDouble:
            return 0.08
        case .nodYes:
            return 0.34
        case .turnLeft, .turnRight:
            return 0.42
        }
    }

    /// Total duration of this preset from start to full release.
    var totalDuration: TimeInterval {
        attackDuration + holdDuration + releaseDuration
    }

    /// Channel targets at full envelope. Absent channels stay at whatever
    /// the live face is doing — the pump only ever adds its own values.
    func targets() -> [FaceChannel: Float] {
        switch self {
        case .smile:
            return [
                .mouthSmileLeft: 0.88, .mouthSmileRight: 0.88,
                .cheekSquintLeft: 0.34, .cheekSquintRight: 0.34,
                .eyeSquintLeft: 0.22, .eyeSquintRight: 0.22,
                .browInnerUp: 0.24,
                .mouthShrugLower: 0.06,
            ]
        case .smirk:
            return [
                .mouthSmileLeft: 0.72, .mouthSmileRight: 0.10,
                .mouthStretchLeft: 0.16, .mouthStretchRight: 0.03,
                .mouthDimpleLeft: 0.22,
                .browOuterUpLeft: 0.20, .browDownRight: 0.08,
                .eyeSquintLeft: 0.18,
            ]
        case .blinkDouble:
            return [
                .eyeBlinkLeft: 0.96, .eyeBlinkRight: 0.96,
                .eyeSquintLeft: 0.14, .eyeSquintRight: 0.14,
            ]
        case .nodYes:
            return [
                .headPitch: 0.18,
                .leftEyePitch: -0.05, .rightEyePitch: -0.05,
                .browInnerUp: 0.12,
                .mouthSmileLeft: 0.18, .mouthSmileRight: 0.18,
            ]
        case .turnLeft:
            return [
                .headYaw: -0.22,
                .leftEyeYaw: -0.06, .rightEyeYaw: -0.06,
                .eyeLookOutLeft: 0.22, .eyeLookInRight: 0.22,
            ]
        case .turnRight:
            return [
                .headYaw: 0.22,
                .leftEyeYaw: 0.06, .rightEyeYaw: 0.06,
                .eyeLookInLeft: 0.22, .eyeLookOutRight: 0.22,
            ]
        }
    }

    /// Channels this pump may raise. The driver takes the max of the live
    /// reading and the pump value on each expression channel, so a genuine
    /// expression on the operator's face is never pulled down.
    var channels: [FaceChannel] {
        Array(targets().keys)
    }
}

/// Shared expression engine state driven by either a discrete preset button or
/// the continuous 2D thumb joystick.
///
/// The envelope is ease-in, hold, ease-out — no step anywhere, because a step
/// is exactly what a still photo can never do. When switching between presets
/// and the joystick, `transitionStartPose` cross-fades over a short window so
/// last-writer-wins never jumps.
nonisolated struct FacePumpState: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case preset
        case joystick(x: Double, y: Double, releasedAt: TimeInterval?)
    }

    var kind: FacePumpKind
    var startedAt: TimeInterval
    var mode: Mode = .preset
    var transitionStartPose: FacePose? = nil
    var transitionStartedAt: TimeInterval? = nil

    /// Default smile/smirk hold duration before release begins.
    static let holdDuration: TimeInterval = 2.2
    static let attackDuration: TimeInterval = 0.16
    static let releaseDuration: TimeInterval = 0.48

    /// Joystick attack and spring-back durations (returns to neutral < 0.5 s).
    static let joystickAttackDuration: TimeInterval = 0.12
    static let joystickReleaseDuration: TimeInterval = 0.36
    /// Cross-fade window when switching between active expressions.
    static let transitionDuration: TimeInterval = 0.12

    init(
        kind: FacePumpKind,
        startedAt: TimeInterval,
        mode: Mode = .preset,
        transitionStartPose: FacePose? = nil,
        transitionStartedAt: TimeInterval? = nil
    ) {
        self.kind = kind
        self.startedAt = startedAt
        self.mode = mode
        self.transitionStartPose = transitionStartPose
        self.transitionStartedAt = transitionStartedAt
    }

    /// Creates or updates a continuous joystick state, preserving smooth
    /// continuity from `previous` if one was active.
    static func joystick(
        x: Double,
        y: Double,
        at now: TimeInterval,
        previous: FacePumpState? = nil
    ) -> FacePumpState {
        let clampedX = min(1, max(-1, x))
        let clampedY = min(1, max(-1, y))
        if var existing = previous, case .joystick(_, _, let releasedAt) = existing.mode, releasedAt == nil {
            existing.mode = .joystick(x: clampedX, y: clampedY, releasedAt: nil)
            return existing
        }
        let priorPose = previous?.pose(at: now)
        return FacePumpState(
            kind: .smile,
            startedAt: now,
            mode: .joystick(x: clampedX, y: clampedY, releasedAt: nil),
            transitionStartPose: priorPose,
            transitionStartedAt: priorPose != nil ? now : nil
        )
    }

    /// Marks a held joystick state as released at `now` so it springs back to
    /// neutral within `joystickReleaseDuration` (< 0.5 s).
    func releasingJoystick(at now: TimeInterval) -> FacePumpState {
        guard case .joystick(let x, let y, nil) = mode else { return self }
        var copy = self
        copy.mode = .joystick(x: x, y: y, releasedAt: now)
        return copy
    }

    /// 0…1 through the press at `now`.
    func envelope(at now: TimeInterval) -> Double {
        let elapsed = now - startedAt
        guard elapsed >= 0 else { return 0 }

        switch mode {
        case .joystick(_, _, let releasedAt):
            let attack: Double
            if elapsed < Self.joystickAttackDuration {
                let p = elapsed / Self.joystickAttackDuration
                attack = Self.smoothstep(p)
            } else {
                attack = 1
            }
            guard let releasedAt else { return attack }
            let sinceRelease = max(0, now - releasedAt)
            guard sinceRelease < Self.joystickReleaseDuration else { return 0 }
            let p = sinceRelease / Self.joystickReleaseDuration
            return attack * (1 - Self.smoothstep(p))

        case .preset:
            let attack = kind.attackDuration
            let hold = kind.holdDuration
            let release = kind.releaseDuration
            if elapsed < attack {
                let p = elapsed / attack
                return Self.smoothstep(p)
            }
            let releaseStart = attack + hold
            if elapsed < releaseStart {
                if kind == .blinkDouble {
                    return Self.doubleBlinkHoldModulation(
                        holdElapsed: elapsed - attack,
                        holdDuration: hold
                    )
                }
                if kind == .nodYes {
                    return Self.nodHoldModulation(
                        holdElapsed: elapsed - attack,
                        holdDuration: hold
                    )
                }
                return 1
            }
            let p = (elapsed - releaseStart) / release
            guard p < 1 else { return 0 }
            return 1 - Self.smoothstep(p)
        }
    }

    /// Normalized 0…1 progress for the operator HUD ring (`nil` once finished).
    func progress(at now: TimeInterval) -> Double? {
        guard !isFinished(at: now) else { return nil }
        let elapsed = max(0, now - startedAt)
        switch mode {
        case .preset:
            let total = max(0.01, kind.totalDuration)
            return min(1, max(0, elapsed / total))
        case .joystick(let x, let y, let releasedAt):
            if let releasedAt {
                let p = min(1, max(0, (now - releasedAt) / Self.joystickReleaseDuration))
                return 1 - p
            }
            return min(1, max(0.15, hypot(x, y)))
        }
    }

    /// The press is done once its release has fully played out.
    func isFinished(at now: TimeInterval) -> Bool {
        switch mode {
        case .preset:
            return now - startedAt >= kind.totalDuration
        case .joystick(_, _, let releasedAt):
            guard let releasedAt else { return false }
            return now - releasedAt >= Self.joystickReleaseDuration
        }
    }

    /// The partial pose this pump contributes at `now` — values only on its
    /// own channels, everything else left neutral.
    func pose(at now: TimeInterval) -> FacePose? {
        let amount = envelope(at: now)
        guard amount > 0.001 else { return nil }
        var partial = FacePose.neutral

        switch mode {
        case .preset:
            for (channel, target) in kind.targets() {
                if channel.isExpression {
                    let current = partial[channel]
                    partial[channel] = max(current, target * Float(amount))
                } else {
                    partial[channel] = target * Float(amount)
                }
            }
            applyEdgeMicroMovements(&partial, at: now)

        case .joystick(let x, let y, _):
            let clampedX = min(1, max(-1, x))
            let clampedY = min(1, max(-1, y))
            let radius = min(1, hypot(clampedX, clampedY))
            let scale = Float(amount)
            let strength = Float(radius) * scale

            // Horizontal thumb position drives head turn + gaze lead.
            let yaw = Float(clampedX) * 0.24 * scale
            partial[.headYaw] = yaw
            partial[.leftEyeYaw] = yaw * 0.28
            partial[.rightEyeYaw] = yaw * 0.28
            if clampedX > 0.02 {
                let look = Float(clampedX) * 0.24 * scale
                partial[.eyeLookInLeft] = look
                partial[.eyeLookOutRight] = look
            } else if clampedX < -0.02 {
                let look = Float(-clampedX) * 0.24 * scale
                partial[.eyeLookOutLeft] = look
                partial[.eyeLookInRight] = look
            }

            // Vertical thumb position drives head nod + vertical gaze.
            let pitch = Float(clampedY) * 0.18 * scale
            partial[.headPitch] = pitch
            partial[.leftEyePitch] = pitch * 0.25
            partial[.rightEyePitch] = pitch * 0.25

            // Distance from centre drives warm expression intensity.
            partial[.mouthSmileLeft] = 0.68 * strength
            partial[.mouthSmileRight] = 0.68 * strength
            partial[.cheekSquintLeft] = 0.26 * strength
            partial[.cheekSquintRight] = 0.26 * strength
            partial[.eyeSquintLeft] = 0.16 * strength
            partial[.eyeSquintRight] = 0.16 * strength
            partial[.browInnerUp] = 0.16 * strength
        }

        if let fromPose = transitionStartPose,
           let fromTime = transitionStartedAt,
           now >= fromTime,
           now - fromTime < Self.transitionDuration {
            let t = Float(Self.smoothstep((now - fromTime) / Self.transitionDuration))
            for channel in FaceChannel.allCases {
                let startVal = fromPose[channel]
                let endVal = partial[channel]
                partial[channel] = startVal + (endVal - startVal) * t
            }
        }

        return partial
    }

    /// Merges a pump partial pose onto a live `FacePose`. Expression channels
    /// take `max(live, pump)` so a real expression on the operator's face is
    /// never pulled down; rotation angles add and clamp within natural limits.
    static func merge(pump: FacePose, into live: inout FacePose) {
        for channel in FaceChannel.allCases {
            if channel.isExpression {
                live[channel] = max(live[channel], pump[channel])
            } else if pump[channel] != 0 {
                live[channel] = min(0.6, max(-0.6, live[channel] + pump[channel]))
            }
        }
    }

    // MARK: - Helpers

    private static func smoothstep(_ x: Double) -> Double {
        let p = min(1, max(0, x))
        return p * p * (3 - 2 * p)
    }

    /// Produces two distinct blink closures across the hold window of `.blinkDouble`.
    private static func doubleBlinkHoldModulation(holdElapsed: TimeInterval, holdDuration: TimeInterval) -> Double {
        guard holdDuration > 0 else { return 1 }
        let u = min(1, max(0, holdElapsed / holdDuration))
        // At u = 0 and u = 1 the lids are closed (1.0); at u = 0.5 they open
        // briefly to 0.12 before the second blink closes them again.
        let dip = sin(u * .pi)
        return 1.0 - 0.88 * (dip * dip)
    }

    /// Produces two gentle nod cycles across the hold window of `.nodYes`.
    private static func nodHoldModulation(holdElapsed: TimeInterval, holdDuration: TimeInterval) -> Double {
        guard holdDuration > 0 else { return 1 }
        let u = min(1, max(0, holdElapsed / holdDuration))
        let dip = sin(u * .pi)
        return 1.0 - 0.55 * (dip * dip)
    }

    /// Micro-saccade glance and subtle lid flutter on the attack and release
    /// edges of a preset. Zero throughout the hold window and at the ends, and
    /// never stacks a blink onto `.blinkDouble`.
    private func applyEdgeMicroMovements(_ pose: inout FacePose, at now: TimeInterval) {
        let elapsed = now - startedAt
        let attack = kind.attackDuration
        let releaseStart = attack + kind.holdDuration
        let total = kind.totalDuration

        let edgePulse: Float
        let glanceSign: Float
        if elapsed > 0, elapsed < attack {
            let phase = elapsed / attack
            edgePulse = Float(sin(phase * .pi))
            glanceSign = kind == .turnLeft ? -1 : 1
        } else if elapsed > releaseStart, elapsed < total {
            let phase = (elapsed - releaseStart) / kind.releaseDuration
            edgePulse = Float(sin(phase * .pi))
            glanceSign = kind == .turnLeft ? 1 : -1
        } else {
            return
        }

        guard edgePulse > 0.001 else { return }

        // Tiny saccadic glance on expression onset/offset.
        pose[.leftEyeYaw] += 0.032 * edgePulse * glanceSign
        pose[.rightEyeYaw] += 0.032 * edgePulse * glanceSign
        pose[.leftEyePitch] -= 0.018 * edgePulse
        pose[.rightEyePitch] -= 0.018 * edgePulse

        // Soft lid coupling on onset/offset; never stacks with blinkDouble.
        if kind != .blinkDouble {
            let microBlink = 0.22 * edgePulse
            pose[.eyeBlinkLeft] = min(1, max(pose[.eyeBlinkLeft], microBlink))
            pose[.eyeBlinkRight] = min(1, max(pose[.eyeBlinkRight], microBlink))
        }
    }
}
