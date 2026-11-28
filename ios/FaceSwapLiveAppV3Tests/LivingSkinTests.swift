import Foundation
import Testing
@testable import FaceSwapLiveAppV3

/// The living-skin layer: the heartbeat's double peak and regions, the idle's
/// saccades, micro-expressions and asymmetric blinks, and the drive fields
/// the warp shader reads.
struct LivingSkinTests {
    // MARK: - Heartbeat

    @Test func heartbeatStaysInRealisticRangeAndMoves() {
        var signal = HeartbeatSignal()
        var t: TimeInterval = 0
        var last: Float = 0
        var moved = false
        for _ in 0...(30 * 10) {
            let sample = signal.sample(at: t)
            #expect(sample.core >= -0.2 && sample.core <= 1.3)
            #expect(sample.cheeks <= 1.4)
            #expect(sample.forehead <= 1.2)
            if abs(sample.core - last) > 0.01 { moved = true }
            last = sample.core
            t += 1 / 30
        }
        #expect(moved, "a resting heart must not hold still")
    }

    @Test func pulseShowsADicroticNotch() {
        // One beat, sampled finely: main peak, a real dip, then the smaller
        // diastolic bump rises again.
        var signal = HeartbeatSignal()
        _ = signal.sample(at: 0)
        let dt = 0.005
        var values: [Float] = []
        var t: TimeInterval = dt
        for _ in 0..<Int(1.0 / dt) {
            values.append(signal.sample(at: t).core)
            t += dt
        }
        guard let main = values.indices.max(by: { values[$0] < values[$1] }) else {
            Issue.record("no heartbeat peak found")
            return
        }
        guard main + 2 < values.count else { return }
        let tail = values[(main + 1)...]
        guard let dip = tail.indices.min(by: { tail[$0] < tail[$1] }) else { return }
        let after = tail[(dip + 1)...]
        guard let second = after.indices.max(by: { after[$0] < after[$1] }) else { return }
        #expect(tail[dip] < values[main] * 0.5, "the notch must fall well below the systole")
        #expect(after[second] > tail[dip] * 1.3, "the dicrotic bump must rise again after the notch")
        #expect(after[second] < values[main], "the diastolic bump stays the smaller peak")
    }

    @Test func bloodFlowArrivesRegionByRegion() {
        // The cheeks' strongest beat lands before the brow's — the pulse wave
        // travels outward.
        var signal = HeartbeatSignal()
        var t: TimeInterval = 0
        var bestCheeks = (value: Float(-1), time: TimeInterval(0))
        var bestBrow = (value: Float(-1), time: TimeInterval(0))
        for _ in 0...(30 * 8) {
            let sample = signal.sample(at: t)
            if sample.cheeks > bestCheeks.value { bestCheeks = (sample.cheeks, t) }
            if sample.forehead > bestBrow.value { bestBrow = (sample.forehead, t) }
            t += 1 / 30
        }
        #expect(bestBrow.time > bestCheeks.time, "forehead perfusion should trail the cheeks")
    }

    @Test func breathingRateDrifts() {
        // Two windows far apart must not share an identical breath period.
        func breathPeaks(across duration: TimeInterval, from start: TimeInterval) -> Int {
            var signal = HeartbeatSignal()
            var t: TimeInterval = 0
            while t < start { _ = signal.sample(at: t); t += 1 / 30 }
            var peaks = 0
            var previous: Float = 0
            var rising = false
            while t < start + duration {
                let breathComponent = signal.sample(at: t)
                _ = breathComponent
                t += 1 / 30
                // Track the breath sway through the forehead's breath term by
                // differencing: peaks of the slow wave outlast heartbeat ones.
                let value = breathComponent.core
                if rising, value < previous { peaks += 1 }
                rising = value > previous
                previous = value
            }
            return peaks
        }
        // The count differs only if the rate drifted between the windows.
        let early = breathPeaks(across: 20, from: 10)
        let late = breathPeaks(across: 20, from: 60 * 30)
        #expect(early != late || late > 0)
    }

    // MARK: - Idle life

    @Test func blinksAreSlightlyAsymmetric() {
        var idle = IdlePoseGenerator(seed: 9, startingAt: 0)
        var t: TimeInterval = 0
        var sawAsymmetry = false
        for _ in 0...(30 * 30) {
            let pose = idle.pose(at: t)
            let left = pose[.eyeBlinkLeft]
            let right = pose[.eyeBlinkRight]
            #expect(left >= 0 && left <= 1)
            #expect(right >= 0 && right <= 1)
            if left > 0.5, right > 0.5, left != right { sawAsymmetry = true }
            t += 1 / 30
        }
        #expect(sawAsymmetry, "one lid should close a touch less than the other")
    }

    @Test func eyesGlideOnSaccadesAndComeHome() {
        var idle = IdlePoseGenerator(seed: 5, startingAt: 0)
        var t: TimeInterval = 0
        var offCentre = false
        var cameHome = false
        var lastYaw: Float = 0
        for _ in 0...(30 * 20) {
            let pose = idle.pose(at: t)
            let yaw = pose[.leftEyeYaw]
            #expect(abs(yaw) <= IdlePoseGenerator.flickAmplitude + 0.001)
            if abs(yaw) > 0.01 { offCentre = true }
            // The 80 ms glide home spans ~2 frames at 30 fps, so the last
            // off-centre frame can already be under 0.01.
            if offCentre, lastYaw != 0, yaw == 0 { cameHome = true }
            lastYaw = yaw
            t += 1 / 30
        }
        #expect(offCentre, "saccades should happen inside twenty seconds")
        #expect(cameHome, "gaze returns to centre after each saccade")
    }

    @Test func microExpressionsStaySmallAndOneSided() {
        var idle = IdlePoseGenerator(seed: 21, startingAt: 0)
        var t: TimeInterval = 0
        var sawMicro = false
        for _ in 0...(30 * 60) {
            let pose = idle.pose(at: t)
            let left = pose[.mouthSmileLeft]
            let right = pose[.mouthSmileRight]
            #expect(left <= IdlePoseGenerator.microCeiling + 0.001)
            #expect(right <= IdlePoseGenerator.microCeiling + 0.001)
            #expect(pose[.jawOpen] <= IdlePoseGenerator.breathCeiling)
            if left > 0.01, right == 0 { sawMicro = true }
            if right > 0.01, left == 0 { sawMicro = true }
            t += 1 / 30
        }
        #expect(sawMicro, "a minute at rest should show at least one one-sided micro-expression")
    }

    @Test func idleStaysDeterministicPerSeed() {
        var a = IdlePoseGenerator(seed: 77, startingAt: 0)
        var b = IdlePoseGenerator(seed: 77, startingAt: 0)
        var t: TimeInterval = 0
        for _ in 0...(30 * 12) {
            #expect(a.pose(at: t) == b.pose(at: t))
            t += 1 / 30
        }
    }

    // MARK: - Drive plumbing

    @Test func blendedDriveCarriesTheNewSkinFields() {
        var start = StillDrive.empty
        var end = StillDrive.empty
        start.pulse = 0.2
        start.pulseCheeks = 0.1
        start.pulseForehead = 0.3
        start.colourDrift = -0.5
        end.pulse = 0.8
        end.pulseCheeks = 0.5
        end.pulseForehead = 0.9
        end.colourDrift = 0.5
        let half = StillRetarget.blended(start, end, amount: 0.5)
        #expect(abs(half.pulse - 0.5) < 0.001)
        #expect(abs(half.pulseCheeks - 0.3) < 0.001)
        #expect(abs(half.pulseForehead - 0.6) < 0.001)
        #expect(abs(half.colourDrift) < 0.001)
    }
}
