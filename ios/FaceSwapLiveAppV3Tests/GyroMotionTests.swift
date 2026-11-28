import Foundation
import CoreGraphics
import Testing
@testable import FaceSwapLiveAppV3

/// The real-motion maths the page mirrors constant for constant: angle to
/// distance across saved lenses and sizes, the front/back direction split,
/// the back camera's anti-shake filter, the delay buffer, and the Motion
/// Match comparison primitives.
@MainActor
struct GyroMotionTests {

    // MARK: - Helpers

    /// A synthetic reading at `t` milliseconds with turn rates in rad/s.
    private static func reading(
        _ t: Double,
        wx: Double = 0,
        wy: Double = 0,
        wz: Double = 0
    ) -> MotionReading {
        MotionReading(t: t, wx: wx, wy: wy, wz: wz, gx: 0, gy: -1, gz: 0, ax: 0, ay: 0, az: 0)
    }

    /// A steady turn about the long edge, one reading every 1/60 s.
    private static func yawRun(rate: Double, count: Int, start: Double = 1_000) -> [MotionReading] {
        (0..<count).map { reading(start + Double($0) * 1_000 / 60, wy: rate) }
    }

    // MARK: - Angle to distance

    @Test func pixelDistancesSpanTheFrameExactlyOnEveryAxis() {
        let sizes: [CGSize] = [
            CGSize(width: 480, height: 640),
            CGSize(width: 720, height: 1280),
            CGSize(width: 1280, height: 720),
            CGSize(width: 640, height: 480),
            CGSize(width: 1080, height: 1920)
        ]
        let fovs: [Double] = [69.38, 112.62, 60, 80]
        for size in sizes {
            for fov in fovs {
                let ppr = FrameRigMath.pixelsPerRadian(longSideFov: fov, canvas: size)
                let fovX = FrameRigMath.fovXDeg(longSideFov: fov, canvas: size)
                #expect(abs(ppr.x * fovX * .pi / 180 - size.width) < 1e-6)
                let fovY = 2 * atan(tan(fovX * .pi / 360) * size.height / size.width) * 180 / .pi
                #expect(abs(ppr.y * fovY * .pi / 180 - size.height) < 1e-6)
            }
        }
    }

    @Test func landscapeFramesKeepTheFullLensFigure() {
        #expect(FrameRigMath.fovXDeg(longSideFov: 69.38, canvas: CGSize(width: 1280, height: 720)) == 69.38)
        let portrait = FrameRigMath.fovXDeg(longSideFov: 69.38, canvas: CGSize(width: 720, height: 1280))
        #expect(portrait < 69.38)
        // A square frame falls back to the lens figure.
        #expect(FrameRigMath.fovXDeg(longSideFov: 69.38, canvas: CGSize(width: 480, height: 480)) == 69.38)
    }

    @Test func narrowLensAgreesWithTheFocalLength() {
        // At small angles, pixels per radian is the focal length in pixels:
        // f = width / (2·tan(fov/2)).
        let ppr = FrameRigMath.pixelsPerRadian(longSideFov: 10, canvas: CGSize(width: 640, height: 480))
        let focal = 640.0 / (2 * tan(5 * .pi / 180))
        #expect(abs(ppr.x / focal - 1) < 0.005)
    }

    @Test func doublingTheFrameDoublesThePixelDistance() {
        let half = FrameRigMath.pixelsPerRadian(longSideFov: 69.38, canvas: CGSize(width: 240, height: 320))
        let full = FrameRigMath.pixelsPerRadian(longSideFov: 69.38, canvas: CGSize(width: 480, height: 640))
        #expect(abs(full.x / half.x - 2) < 1e-9)
        #expect(abs(full.y / half.y - 2) < 1e-9)
    }

    // MARK: - Direction

    @Test func frontCameraShowsTheRawAngle() {
        var track = FrameRigMath.GyroTrack()
        for r in Self.yawRun(rate: 0.5, count: 60) {
            track.feed(r, keep: 1)
        }
        let last = track.samples.last!
        #expect(last.yaw > 0)
        // keep = 1 passes everything: the filtered angle is the raw angle.
        #expect(abs(last.fyaw - last.yaw) < 1e-12)
    }

    @Test func backCameraDampsTremorButKeepsTheSwing() {
        // Fast tremor: alternating rates, the kind anti-shake exists to eat.
        var tremor = FrameRigMath.GyroTrack()
        for index in 0..<240 {
            let w: Double = index % 2 == 0 ? 0.02 : -0.02
            tremor.feed(Self.reading(1_000 + Double(index) * 1_000 / 60, wy: w), keep: FrameRigMath.oisTremorKeep)
        }
        let tail = tremor.samples.suffix(60)
        let rawSpread = tail.map(\.yaw).max()! - tail.map(\.yaw).min()!
        let filteredSpread = tail.map(\.fyaw).max()! - tail.map(\.fyaw).min()!
        #expect(filteredSpread < rawSpread * 0.5)

        // A slow steady swing passes nearly one to one.
        var swing = FrameRigMath.GyroTrack()
        for r in Self.yawRun(rate: 0.1, count: 240) {
            swing.feed(r, keep: FrameRigMath.oisTremorKeep)
        }
        let gap = swing.samples.suffix(30).map { abs($0.fyaw - $0.yaw) }.max()!
        #expect(gap < 0.02)
    }

    @Test func changingFacingResetsTheAntiShakeFilter() {
        var track = FrameRigMath.GyroTrack()
        for r in Self.yawRun(rate: 0.5, count: 120) {
            track.feed(r, keep: FrameRigMath.oisTremorKeep)
        }
        let before = track.samples.last!
        #expect(before.fyaw < before.yaw)
        // Hand the phone to the front camera: the next reading is passed whole.
        track.feed(Self.reading(before.t + 1_000 / 60, wy: 0.5), keep: 1)
        let after = track.samples.last!
        #expect(abs(after.fyaw - after.yaw) < 1e-12)
    }

    @Test func pageSignsMatchTheSwiftMirror() {
        // The page draws dx = yaw·ppr.x, dy = pitch·ppr.y, rot = −roll, with
        // the same integrator. Positive rates must integrate positive.
        var track = FrameRigMath.GyroTrack()
        for index in 0..<120 {
            track.feed(Self.reading(1_000 + Double(index) * 1_000 / 60, wx: 0.2, wy: 0.4, wz: 0.1), keep: 1)
        }
        let s = track.sample(atMs: track.samples.last!.t)!
        #expect(s.yaw > 0 && s.pitch > 0 && s.roll > 0)
        let ppr = FrameRigMath.pixelsPerRadian(longSideFov: 69.38, canvas: CGSize(width: 480, height: 640))
        #expect(s.yaw * ppr.x > 0)
        #expect(s.pitch * ppr.y > 0)
        // Lean and blur keep the direction of travel and respect their caps.
        #expect(FrameRigMath.leanShear(speedRadPerS: s.vy) > 0)
        #expect(FrameRigMath.leanShear(speedRadPerS: 1_000) == FrameRigMath.leanMax)
        #expect(FrameRigMath.leanShear(speedRadPerS: -1_000) == -FrameRigMath.leanMax)
        #expect(FrameRigMath.blurPixels(speedRadPerS: 2, ppr: ppr.x, exposureSeconds: 1.0 / 60, cap: 1_000) > 0)
        #expect(FrameRigMath.blurPixels(speedRadPerS: 2, ppr: ppr.x, exposureSeconds: 1.0 / 60, cap: 10) == 10)
    }

    @Test func aLongGapStartsTheIntegratorOver() {
        var track = FrameRigMath.GyroTrack()
        for r in Self.yawRun(rate: 0.5, count: 60) {
            track.feed(r, keep: 1)
        }
        let t = track.samples.last!.t
        track.feed(Self.reading(t + 2_000), keep: 1)
        #expect(abs(track.samples.last!.yaw) < 0.05)
    }

    // MARK: - Delay buffer

    @Test func bufferHoldsStillUntilItCoversTheDelay() {
        var track = FrameRigMath.GyroTrack()
        #expect(!track.isReady)
        let perStep = 1_000.0 / 60.0
        let needed = Int(FrameRigMath.sampleDelayMs / perStep) + 2
        for index in 0..<(needed - 1) {
            track.feed(Self.reading(1_000 + Double(index) * perStep), keep: 1)
        }
        #expect(!track.isReady)
        track.feed(Self.reading(1_000 + Double(needed - 1) * perStep), keep: 1)
        #expect(track.isReady)
    }

    @Test func samplesInterpolateBetweenReadings() {
        var track = FrameRigMath.GyroTrack()
        for r in Self.yawRun(rate: 0.5, count: 240) {
            track.feed(r, keep: 1)
        }
        let first = track.samples.first!.t
        let full = track.sample(atMs: first + 1_000)!
        #expect(abs(full.yaw - 0.5) < 0.01)
        let half = track.sample(atMs: first + 500)!
        #expect(abs(half.yaw - 0.25) < 0.01)
        // Outside the buffer there is no answer — the frame holds still.
        #expect(track.sample(atMs: first - 1) == nil)
        #expect(track.sample(atMs: track.samples.last!.t + 1) == nil)
    }

    // MARK: - Bake, grain, blur

    @Test func bakeZoomCoversOneFullSwing() {
        let canvas = CGSize(width: 480, height: 640)
        let ppr = FrameRigMath.pixelsPerRadian(longSideFov: 69.38, canvas: canvas)
        let bz = FrameRigMath.bakeZoom(ppr: ppr, canvas: canvas)
        #expect(bz >= 1)
        #expect(bz * canvas.width >= canvas.width + 2 * FrameRigMath.swingRad * ppr.x - 1e-9)
        #expect(bz * canvas.height >= canvas.height + 2 * FrameRigMath.swingRad * ppr.y - 1e-9)
    }

    @Test func grainGrowsAsScenesDarken() {
        // The sensor model: shot noise over a read floor, so grain is
        // loudest in the shadows, quiet in highlights, never silent in blacks.
        #expect(abs(FrameRigMath.grainAlphaForLuminance(0) - 0.0079) < 1e-4)
        #expect(abs(FrameRigMath.grainAlphaForLuminance(1) - 0.0203) < 1e-4)
        #expect(FrameRigMath.grainAlphaForLuminance(0.05) > FrameRigMath.grainAlphaForLuminance(0.5))
        #expect(FrameRigMath.grainAlphaForLuminance(0.5) > FrameRigMath.grainAlphaForLuminance(0.75))
        #expect(FrameRigMath.grainAlphaForLuminance(0.75) > FrameRigMath.grainAlphaForLuminance(1))
        #expect(FrameRigMath.grainAlphaForLuminance(-5) == FrameRigMath.grainAlphaForLuminance(0))
        #expect(FrameRigMath.grainAlphaForLuminance(5) == FrameRigMath.grainAlphaForLuminance(1))
    }

    @Test func vignetteDarkensOnlyTowardTheCorner() {
        let canvas = CGSize(width: 480, height: 640)
        // Zero light is lost at the optical centre; the loss only grows with
        // radius, and the corner of a wide front lens loses more than a
        // narrower back lens. Everything is halved from the physical figure.
        let stops = FrameRigMath.vignetteStops(longSideFov: 69.38, canvas: canvas, radii: [0, 0.25, 0.5, 0.75, 1])
        #expect(stops.count == 5)
        #expect(stops[0] < 1e-9)
        for index in 1..<stops.count {
            #expect(stops[index] > stops[index - 1], "falloff must be monotonic in radius")
        }
        let backCorner = FrameRigMath.vignetteMissing(longSideFov: 69.38, canvas: canvas)
        let frontCorner = FrameRigMath.vignetteMissing(longSideFov: 112.62, canvas: canvas)
        #expect(frontCorner > backCorner)
        #expect(backCorner > 0)
        #expect(frontCorner < 0.5, "the overlay stays under the physical cos⁴ amount")
        // Degenerate inputs answer nothing to darken.
        #expect(FrameRigMath.vignetteMissing(longSideFov: 0, canvas: canvas) == 0)
        #expect(FrameRigMath.vignetteMissing(longSideFov: 200, canvas: canvas) == 0)
        #expect(FrameRigMath.vignetteMissing(longSideFov: 69.38, canvas: .zero) == 0)
    }

    @Test func lensFringeLeavesCentreUntouchedAndGrowsInOuterTwentyPercent() {
        let canvas = CGSize(width: 480, height: 640)
        // Inside r <= 0.8 (inner 80%) the fringe is strictly zero.
        for r in [0.0, 0.2, 0.5, 0.79, 0.8] {
            #expect(FrameRigMath.fringeShift(radius: r, longSideFov: 69.38) == 0)
            #expect(FrameRigMath.fringeShift(radius: r, longSideFov: 112.62) == 0)
        }
        // In the outer 20% (0.8 < r <= 1.0) it grows quadratically with (r - 0.8)².
        let midEdge = FrameRigMath.fringeShift(radius: 0.9, longSideFov: 69.38)
        let fullEdge = FrameRigMath.fringeShift(radius: 1.0, longSideFov: 69.38)
        #expect(midEdge > 0)
        #expect(abs(fullEdge / midEdge - 4.0) < 1e-6)

        // Wider lenses produce stronger corner fringing.
        let backCorner = FrameRigMath.fringeCornerAlpha(longSideFov: 69.38, canvas: canvas)
        let frontCorner = FrameRigMath.fringeCornerAlpha(longSideFov: 112.62, canvas: canvas)
        #expect(backCorner > 0.002)
        #expect(frontCorner > backCorner)
        #expect(frontCorner <= 0.085)
    }

    // MARK: - Motion Match maths

    @Test func delaySlopeAndCorrelationOnASyntheticPair() {
        // The sensor's degrees, a smooth wave on a 10 ms grid.
        let grid = (0..<200).map { Double($0) * 10 }
        let deg = grid.map { 10 * sin($0 / 500) }
        // The picture follows the same shape, scaled, and 60 ms behind.
        let px = grid.map { t in 3.2 * (10 * sin((t - 60) / 500)) + 1 }
        let match = MotionMatchService.bestDelay(trace: px, against: deg)
        #expect(abs(match.delayMs - 60) <= 10)
        #expect(match.r > 0.99)
        // Slope is measured on the delay-aligned pair; on the raw pair the
        // 60 ms lag skews a least-squares fit over this partial wave.
        let lag = Int(match.delayMs / 10)
        let alignedDeg = Array(deg.prefix(deg.count - lag))
        let alignedPx = Array(px.suffix(px.count - lag))
        let slope = MotionMatchService.slope(independent: alignedDeg, dependent: alignedPx)
        #expect(abs(slope.value - 3.2) < 0.06)
        #expect(slope.sign == 1)
        #expect(MotionMatchService.correlation(alignedDeg, alignedPx) > 0.99)
    }

    @Test func cumulativeRemovesBiasAndTracksMotion() {
        // A constant sensor bias must wash out, not read as movement.
        let biased = (0..<100).map { index in
            MotionMatchService.ShiftSample(tMs: Double(index) * 33, dx: 2, dy: 1)
        }
        let flat = MotionMatchService.cumulative(biased)
        #expect(abs(flat.x.last! - flat.x.first!) < 0.5)

        // Real movement must survive.
        // Long enough (6.6 s) to reach past the 5 s still window into the wave.
        let moving = (0..<200).map { index in
            MotionMatchService.ShiftSample(tMs: Double(index) * 33, dx: index < 25 ? 0.1 : 3, dy: 0)
        }
        let curve = MotionMatchService.cumulative(moving)
        #expect(curve.x.last! - curve.x.first! > 100)

        let series = MotionMatchService.makeSeries(curve: curve, axisY: false, width: 640) { _ in 0 }
        #expect(series.values.count > 50)
        #expect(series.waveRange.lowerBound == Int((Double(MotionMatchService.stillMs) + 200) / 10))
    }

    @Test func stillnessBarSplitsQuietFromMoving() {
        let quiet = (0..<60).map { index in
            MotionMatchService.ShiftSample(tMs: Double(index) * 33, dx: 0.02, dy: -0.01)
        }
        let quietSeries = MotionMatchService.makeSeries(
            curve: MotionMatchService.cumulative(quiet),
            axisY: false,
            width: 640
        ) { _ in 0 }
        #expect(MotionMatchService.stillMax(quietSeries, before: quietSeries.stillRange.upperBound) < MotionMatchService.stillBarPx)

        let jittery = (0..<60).map { index in
            MotionMatchService.ShiftSample(tMs: Double(index) * 33, dx: index % 2 == 0 ? 1.5 : -1.5, dy: 0)
        }
        let jitterSeries = MotionMatchService.makeSeries(
            curve: MotionMatchService.cumulative(jittery),
            axisY: false,
            width: 640
        ) { _ in 0 }
        #expect(MotionMatchService.stillMax(jitterSeries, before: jitterSeries.stillRange.upperBound) >= MotionMatchService.stillBarPx)
    }
}
