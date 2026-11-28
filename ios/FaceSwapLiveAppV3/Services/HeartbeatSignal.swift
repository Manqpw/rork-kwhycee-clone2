import Foundation

/// The skin's natural colour rhythm: a wandering heart rate with a dicrotic
/// notch, breathing that drifts and speeds the heart on the inhale. Nothing
/// here touches the page — the values ride the rendered frame as a subtle,
/// red-biased tint.
///
/// One sampler, three regions: the pulse wave reaches the cheeks a touch
/// before the brow and the nose, and the cheeks carry the strongest
/// perfusion — the way real blood flow arrives.
nonisolated struct HeartbeatSignal {
    private var phase: Double = 0
    private var breathPhase: Double = 0
    private var lastT: TimeInterval?

    /// One sample of the colour rhythm, per face region. Values are roughly
    /// 0…1.25, the same range the single pulse had.
    mutating func sample(at t: TimeInterval) -> PulseSample {
        var dt: Double = 0
        if let lastT {
            dt = min(0.2, max(0, t - lastT))
            phase += dt * 2 * Double.pi * beatsPerMinute(t) / 60
        }
        lastT = t
        breathPhase += dt * 2 * Double.pi * breathHz(t)

        // Kept under 0.2 so the tint never dips far below neutral skin.
        let breath = Float(0.18 * sin(breathPhase))
        // Cheeks lead slightly and perfuse strongest; brow and nose trail.
        let cheeks = Float(1.1 * Self.shape(phase - 0.35)) + breath
        let forehead = Float(0.8 * Self.shape(phase - 1.05)) + breath
        let core = Float(0.85 * Self.shape(phase)) + breath
        return PulseSample(core: core, cheeks: cheeks, forehead: forehead)
    }

    /// The pulse shape: a sharp systole plus the smaller dicrotic bump that
    /// trails it, with a real notch between — the double peak a cheek shows.
    private static func shape(_ phase: Double) -> Double {
        let beat = 0.5 + 0.5 * sin(phase)
        let systole = pow(beat, 4)
        let dicrotic = pow(max(0, sin(phase - 2.4)), 2) * 0.3
        return systole + dicrotic
    }

    /// Resting rate with a slow wander (HRV) plus respiration-sinus
    /// arrhythmia: the heart runs a touch faster on the inhale.
    private func beatsPerMinute(_ t: TimeInterval) -> Double {
        72 + 5 * sin(t * 0.00021) + 3 * sin(t * 0.00047 + 2.0) + 2.5 * sin(breathPhase)
    }

    /// Breathing drifts a little around 0.22 Hz over tens of minutes, the way
    /// a resting person's does.
    private func breathHz(_ t: TimeInterval) -> Double {
        0.22 + 0.015 * sin(t * 0.004)
    }
}

/// The colour rhythm split by face region for the warp shader.
nonisolated struct PulseSample: Sendable, Equatable {
    /// The base tint every skin pixel carries.
    var core: Float
    /// The cheek patch — strongest and slightly ahead of the brow.
    var cheeks: Float
    /// Brow and nose — slightly delayed, softer.
    var forehead: Float
}
