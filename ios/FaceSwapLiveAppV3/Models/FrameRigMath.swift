import CoreGraphics
import Foundation

/// The injected page's still-feed draw maths, constant for constant.
///
/// Every function here mirrors a function in the page script
/// (`StyleSheetProvider.swift`: `motionCoverZoom`, `makeMotionRig`,
/// `drawMotionFrame`, `exposureAt`, `coverSize`). The Motion Match check and
/// the tests are only honest while the two agree, so a change on either side
/// must land on both.
nonisolated enum FrameRigMath {

    // MARK: - Constants shared with the page

    /// `motionTravel(k)`: furthest the drift can carry the picture, as a
    /// fraction of the frame dimension.
    static func travel(k: Double) -> Double { 0.0160 * k }

    /// `motionCoverZoom(k)`: the bake zoom that keeps the frame covered through
    /// travel on both sides, the shrink half of the breath and a tilt allowance.
    static func coverZoom(k: Double) -> Double { 1 + (2 * 0.0160 + 0.008 + 0.004) * k }

    /// Band inside the frame edge whose content comes and goes as the picture
    /// moves. Half the cover margin: exactly what the bake was sized for.
    static func edgeInset(k: Double, dimension: Double) -> Double {
        (coverZoom(k: k) - 1) * 0.5 * dimension
    }

    /// `0.05+0.035*k`: the grain overlay's alpha.
    static func grainAlpha(k: Double) -> Double { 0.05 + 0.035 * k }

    // MARK: - Steady placement

    /// Where the page lands a still with motion off.
    ///
    /// `coverSize`: `scale=max(cw/iw,ch/ih)*zoom`, drawn centred at
    /// `((cw-dw)/2,(ch-dh)/2)`.
    static func steadyRect(canvas: CGSize, image: CGSize, zoom: Double = 1) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = max(canvas.width / image.width, canvas.height / image.height) * max(zoom, 0.01)
        let dw = image.width * scale
        let dh = image.height * scale
        return CGRect(
            x: (canvas.width - dw) * 0.5,
            y: (canvas.height - dh) * 0.5,
            width: dw,
            height: dh
        )
    }

    /// The bake bitmap and where the still sits inside it, with motion on.
    ///
    /// `makeMotionRig`: `bw=round(cw*zoom)`, `sc=max(bw/iw,bh/ih)*z`,
    /// `dw=iw*sc`, centred. The bitmap is then blitted centred on the frame,
    /// so in frame coordinates the still sits at `x+(cw-bw)/2`.
    struct Rig: Equatable {
        var bitmapSize: CGSize
        /// The still's rect inside the bitmap.
        var imageInBitmap: CGRect
        /// The still's rect in frame coordinates when the drift is at rest.
        var steadyImageRect: CGRect
    }

    static func rig(canvas: CGSize, image: CGSize, zoom: Double = 1, k: Double) -> Rig {
        let bake = coverZoom(k: k)
        let bw = max(2, (canvas.width * bake).rounded())
        let bh = max(2, (canvas.height * bake).rounded())
        guard image.width > 0, image.height > 0 else {
            return Rig(bitmapSize: CGSize(width: bw, height: bh), imageInBitmap: .zero, steadyImageRect: .zero)
        }
        let sc = max(bw / image.width, bh / image.height) * max(zoom, 0.01)
        let dw = image.width * sc
        let dh = image.height * sc
        let inBitmap = CGRect(x: (bw - dw) * 0.5, y: (bh - dh) * 0.5, width: dw, height: dh)
        let steady = inBitmap.offsetBy(dx: (canvas.width - bw) * 0.5, dy: (canvas.height - bh) * 0.5)
        return Rig(bitmapSize: CGSize(width: bw, height: bh), imageInBitmap: inBitmap, steadyImageRect: steady)
    }

    // MARK: - Per-frame movement

    /// One frame of the hand-held rig, `drawMotionFrame` step for step.
    struct Motion: Equatable {
        /// Drift plus re-grip, frame pixels.
        var dx: Double
        var dy: Double
        /// Even scale applied about the frame centre.
        var breathe: Double
        /// Radians.
        var tilt: Double
    }

    /// `t` is milliseconds since the rig was made.
    ///
    /// The page draws its re-grips from `Math.random()`; the preview replays a
    /// seeded sequence with the same spacing so a redraw never jumps.
    static func motion(t: Double, canvas: CGSize, k: Double, seed: UInt64) -> Motion {
        guard k > 0 else { return Motion(dx: 0, dy: 0, breathe: 1, tilt: 0) }
        let cw = canvas.width
        let ch = canvas.height
        let sd = noiseSeed(seed)
        let dx = layered(sd, t, 0.00031, 0.00083, 0.0021) * cw * 0.010 * k
        let dy = layered(sd + 17, t, 0.00027, 0.00097, 0.0019) * ch * 0.010 * k
        let breathe = 1 + 0.008 * k * vnoise(sd + 41, t * 0.00042)
        let tilt = 0.0016 * k * vnoise(sd + 59, t * 0.00049)

        // `jNext=2400+rnd*3600` at make time, then `jNext=t+2200+rnd*4200` on
        // every re-grip; each one settles over 540 ms with the same smoothstep.
        var generator = SeededGenerator(seed: seed)
        var next = 2400 + generator.unit() * 3600
        var jx = 0.0
        var jy = 0.0
        var jAt = -99_999.0
        while t > next {
            jx = (generator.unit() * 2 - 1) * cw * 0.0060 * k
            jy = (generator.unit() * 2 - 1) * ch * 0.0060 * k
            jAt = next
            next = next + 2200 + generator.unit() * 4200
        }
        let jp = (t - jAt) / 900
        let je: Double = (jp >= 0 && jp < 1) ? pow(sin(jp * Double.pi), 2) : 0

        return Motion(dx: dx + jx * je, dy: dy + jy * je, breathe: breathe, tilt: tilt)
    }

    /// `exposureAt(t,rig)` with the rig fresh (`reAt=0`), so the settle runs
    /// once at the start exactly as it does when a feed opens.
    struct Exposure: Equatable {
        /// Signed brightness amount; the blit's opacity becomes `1-|lift|`.
        var lift: Double
        /// The wipe colour, 0...1 components as the page's `rgb(r|0,g|0,b|0)`.
        var red: Double
        var green: Double
        var blue: Double
    }

    static func exposure(t: Double, seed: UInt64 = 0) -> Exposure {
        let sd = noiseSeed(seed)
        let b = vnoise(sd + 83, t * 0.000181) * 0.6 + vnoise(sd + 89, t * 0.000437) * 0.4
        let w = vnoise(sd + 97, t * 0.000149) * 0.6 + vnoise(sd + 101, t * 0.000353) * 0.4
        var hunt = 0.0
        let p = max(0, t / 900)
        if p < 1 {
            hunt = sin(p * Double.pi * 1.5) * (1 - p) * (1 - p)
        }
        let lift = b * 0.018 + hunt * 0.05
        let warm = w * 0.013
        var r: Double
        let g: Double
        var bl: Double
        if lift >= 0 {
            r = 255; g = 249; bl = 240
        } else {
            r = 9; g = 11; bl = 17
        }
        r = min(255, max(0, r + warm * 90))
        bl = min(255, max(0, bl - warm * 90))
        return Exposure(
            lift: lift,
            red: Double(Int(r)) / 255,
            green: Double(Int(g)) / 255,
            blue: Double(Int(bl)) / 255
        )
    }

    // MARK: - Real-motion maths (`kwMotion` in the page)

    // Every constant here is the page's constant. The page samples the phone's
    // real motion sensor and turns angles into picture movement with exactly
    // these figures, so the preview and the site always agree.

    /// Half of the gentle swing (±4°) the bake margin covers before the
    /// cover-zoom guard has to step in.
    static let swingRad: Double = 0.07

    /// How far behind the draw the sensor is sampled, in milliseconds — the
    /// pipeline delay a real iPhone carries between capture and delivery.
    static let sampleDelayMs: Double = 110

    /// Back-camera anti-shake: time constant of the slow path, milliseconds.
    static let oisTauMs: Double = 160

    /// Back-camera anti-shake: share of fast tremor that still shows through.
    /// The front camera has no anti-shake, so its keep is 1.
    static let oisTremorKeep: Double = 0.25

    /// Speed smoothing for the blur and lean shapes, milliseconds.
    static let speedTauMs: Double = 80

    /// The sensor's line-by-line readout time, seconds — the lean window.
    static let readoutSeconds: Double = 0.0133

    /// Shear the rolling-shutter lean never exceeds.
    static let leanMax: Double = 0.05

    /// Normalised radius where lateral chromatic aberration begins (outer 20%).
    static let fringeStartRadius: Double = 0.8

    /// Base lateral R/B chromatic aberration scale factor.
    static let fringeBaseGain: Double = 0.042

    /// Radial lateral chromatic aberration shift at normalised radius `r`
    /// (`0` inside `r <= 0.8`, growing quadratically as `(r - 0.8)²` in the
    /// outer 20% and scaled to `tan(fov / 2)`). Mirrors `kwFringeShift` in
    /// `StyleSheetProvider.swift` constant for constant.
    static func fringeShift(radius: Double, longSideFov: Double) -> Double {
        guard longSideFov > 0, longSideFov < 180, radius > fringeStartRadius else { return 0 }
        let edge = min(1, (radius - fringeStartRadius) / (1 - fringeStartRadius))
        let halfTan = tan(longSideFov * .pi / 360)
        return edge * edge * halfTan * fringeBaseGain
    }

    /// Corner alpha for the static lateral R/B fringe tile at a given lens FOV
    /// and frame size. Mirrors `kwFringeCornerAlpha` constant for constant.
    static func fringeCornerAlpha(longSideFov: Double, canvas: CGSize) -> Double {
        guard longSideFov > 0, longSideFov < 180,
              canvas.width > 0, canvas.height > 0 else { return 0 }
        let halfW = canvas.width / 2
        let halfH = canvas.height / 2
        let longHalf = max(halfW, halfH)
        guard longHalf > 0 else { return 0 }
        let cornerR = (halfW * halfW + halfH * halfH).squareRoot() / longHalf
        return min(0.085, fringeShift(radius: 1, longSideFov: longSideFov) * cornerR)
    }

    /// `kwGrainAlpha(lum)`: the grain amount the sensor model answers for a
    /// scene's luminance.
    ///
    /// The physical curve, not a linear fade: photocharge shot noise grows
    /// with √L while the read noise under it stays fixed, so relative grain
    /// contrast is σ(L)/L — loudest in the deep shadows and mids, quietest
    /// in highlights, never fully silent in blacks. With the signal scaled
    /// to 1 and a typical read floor, overlay contrast is
    /// `k·√(L+ε)/(L+s)` with `k=0.02213`, `ε=0.001`, `s=0.0889`, clamped to
    /// 0.0079…0.11. Must match the page's `kwGrainAlpha` constant for
    /// constant.
    static func grainAlphaForLuminance(_ luminance: Double) -> Double {
        let l = min(1, max(0, luminance))
        let alpha = 0.02213 * (l + 0.001).squareRoot() / (l + 0.0889)
        return min(0.11, max(0.0079, alpha))
    }

    /// The corner light a real lens loses: natural vignetting.
    ///
    /// Off-axis illuminance falls by the cos⁴ law — at normalised radius `r`
    /// from the optical centre, `(1/(1+r²·tan²θ))²` with θ the half angle
    /// the field of view covers. Returns the missing fraction at the frame
    /// corner for one lens, halved so the page's overlay stays under the
    /// physical amount a recorded video already carries. Must match the
    /// page's `kwVignetteMissing` constant for constant.
    static func vignetteMissing(longSideFov: Double, canvas: CGSize) -> Double {
        guard longSideFov > 0, longSideFov < 180,
              canvas.width > 0, canvas.height > 0 else { return 0 }
        let halfTan = tan(longSideFov * .pi / 360)
        let halfW = canvas.width / 2
        let halfH = canvas.height / 2
        let longHalf = max(halfW, halfH)
        guard longHalf > 0 else { return 0 }
        let r = (halfW * halfW + halfH * halfH).squareRoot() / longHalf
        let falloff = pow(1 / (1 + r * r * halfTan * halfTan), 2)
        return (1 - falloff) * 0.5
    }

    /// The cos⁴ falloff at normalised radius `r` for one lens — the stops
    /// the page's vignette gradient is drawn through.
    static func vignetteStops(longSideFov: Double, canvas: CGSize, radii: [Double]) -> [Double] {
        guard longSideFov > 0, longSideFov < 180 else { return [] }
        let halfTan = tan(longSideFov * .pi / 360)
        let halfW = canvas.width / 2
        let halfH = canvas.height / 2
        let longHalf = max(halfW, halfH, 1)
        return radii.map { r in
            let radius = r * (halfW * halfW + halfH * halfH).squareRoot() / longHalf
            return 1 - pow(1 / (1 + radius * radius * halfTan * halfTan), 2)
        }
    }

    /// The horizontal field of view that belongs to the frame's width.
    ///
    /// The lens figure is the sensor's long-side field of view; the frame's
    /// short side sees a narrower slice, by the aspect. A portrait frame
    /// (the audited 480×640 default) therefore gets the derived figure on x.
    static func fovXDeg(longSideFov: Double, canvas: CGSize) -> Double {
        let longSide = max(canvas.width, canvas.height)
        let shortSide = min(canvas.width, canvas.height)
        guard longSideFov > 0, longSide > 0, shortSide > 0, longSide != shortSide else {
            return longSideFov
        }
        let halfTan = tan(longSideFov * .pi / 360)
        let shortFov = 2 * atan(halfTan * shortSide / longSide) * 180 / .pi
        return canvas.width >= canvas.height ? longSideFov : shortFov
    }

    /// Frame pixels per radian of turn, on each axis, for one lens at one
    /// frame size. This is the whole angle-to-distance story: no scaling,
    /// no smoothing on the figure itself.
    static func pixelsPerRadian(longSideFov: Double, canvas: CGSize) -> (x: Double, y: Double) {
        guard canvas.width > 0, canvas.height > 0 else { return (0, 0) }
        let fovX = fovXDeg(longSideFov: longSideFov, canvas: canvas)
        guard fovX > 0 else { return (0, 0) }
        let halfTan = tan(fovX * .pi / 360)
        let fovY = 2 * atan(halfTan * canvas.height / canvas.width) * 180 / .pi
        let pprX = canvas.width / (fovX * .pi / 180)
        let pprY = canvas.height / (fovY * .pi / 180)
        return (pprX, pprY)
    }

    /// `motionBakeZoom(ppr,cw,ch)`: the bake margin a gentle swing needs, on
    /// both axes, so ordinary hand movement never uncovers the frame edge.
    static func bakeZoom(ppr: (x: Double, y: Double), canvas: CGSize) -> Double {
        let spanX = swingRad * ppr.x
        let spanY = swingRad * ppr.y
        guard canvas.width > 0, canvas.height > 0 else { return 1 }
        return 1 + 2 * max(spanX / canvas.width, spanY / canvas.height)
    }

    /// The margin each axis carries at that zoom, frame pixels.
    static func bakeMargin(ppr: Double, canvasSpan: Double) -> Double {
        swingRad * ppr
    }

    /// `oisStep(angle,slow,dt,keep)`: one step of the anti-shake path. The slow
    /// follower tracks the deliberate movement; the fast share that survives
    /// is scaled by `keep` (0.25 on the back camera, 1 on the front).
    static func oisStep(angle: Double, slow: Double, dtMs: Double, keep: Double) -> (slow: Double, out: Double) {
        let a = dtMs / (oisTauMs + dtMs)
        let s = slow + (angle - slow) * a
        let out = s + (angle - s) * keep
        return (s, out)
    }

    /// Motion-blur length in frame pixels: how far the scene travels during
    /// one exposure at this turning speed.
    static func blurPixels(speedRadPerS: Double, ppr: Double, exposureSeconds: Double, cap: Double) -> Double {
        min(cap, abs(speedRadPerS) * exposureSeconds * ppr)
    }

    /// Rolling-shutter lean: vertical lines shear while the sensor reads out
    /// during a sideways pan.
    static func leanShear(speedRadPerS: Double) -> Double {
        max(-leanMax, min(leanMax, speedRadPerS * readoutSeconds * 0.5))
    }

    /// The page's angle integrator: feeds readings, keeps the anti-shake
    /// filter state, and answers a sample for any moment inside the buffer.
    struct GyroTrack: Equatable {
        struct Sample: Equatable {
            var t: Double
            /// Integrated turn, radians: yaw about the long edge (left/right),
            /// pitch about the short edge (up/down), roll about the normal.
            var yaw: Double
            var pitch: Double
            var roll: Double
            /// Anti-shake filtered yaw and pitch — what the back camera shows.
            var fyaw: Double
            var fpitch: Double
            /// Smoothed rates, radians per second, for the blur and lean.
            var vy: Double
            var vx: Double
        }

        private(set) var samples: [Sample] = []
        private var slowYaw: Double = 0
        private var slowPitch: Double = 0
        private var smoothVy: Double = 0
        private var smoothVx: Double = 0
        private var lastT: Double?
        private var appliedKeep: Double = -1

        mutating func reset() {
            samples = []
            slowYaw = 0
            slowPitch = 0
            smoothVy = 0
            smoothVx = 0
            lastT = nil
            appliedKeep = -1
        }

        /// One reading. `keep` is the facing's anti-shake pass-through; a
        /// change of facing resets the filter, as the page does.
        mutating func feed(_ r: MotionReading, keep: Double) {
            if keep != appliedKeep {
                appliedKeep = keep
                slowYaw = 0
                slowPitch = 0
            }
            var dt = 1.0 / 60.0
            if let last = lastT {
                dt = (r.t - last) / 1000
                if dt <= 0 { return }
                if dt > 0.5 { reset(); dt = 1.0 / 60.0 }
            }
            lastT = r.t
            if samples.count > 240 { samples.removeFirst(samples.count - 240) }
            let yaw = (samples.last?.yaw ?? 0) + r.wy * dt
            let pitch = (samples.last?.pitch ?? 0) + r.wx * dt
            let roll = (samples.last?.roll ?? 0) + r.wz * dt
            let oy = oisStep(angle: yaw, slow: slowYaw, dtMs: dt * 1000, keep: keep)
            let op = oisStep(angle: pitch, slow: slowPitch, dtMs: dt * 1000, keep: keep)
            slowYaw = oy.slow
            slowPitch = op.slow
            let av = dt / (speedTauMs / 1000 + dt)
            smoothVy = smoothVy + (r.wy - smoothVy) * av
            smoothVx = smoothVx + (r.wx - smoothVx) * av
            samples.append(Sample(
                t: r.t,
                yaw: yaw,
                pitch: pitch,
                roll: roll,
                fyaw: oy.out,
                fpitch: op.out,
                vy: smoothVy,
                vx: smoothVx
            ))
        }

        /// Linear interpolation between the two readings around `t` — the
        /// page's `kwAt`. `nil` while the buffer does not yet cover the delay.
        func sample(atMs t: Double) -> Sample? {
            guard let first = samples.first, let last = samples.last else { return nil }
            guard t >= first.t, t <= last.t else { return nil }
            var lo = 0
            var hi = samples.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if samples[mid].t <= t { lo = mid } else { hi = mid }
            }
            let a = samples[lo]
            let b = samples[hi]
            guard b.t > a.t else { return a }
            let u = (t - a.t) / (b.t - a.t)
            return Sample(
                t: t,
                yaw: a.yaw + (b.yaw - a.yaw) * u,
                pitch: a.pitch + (b.pitch - a.pitch) * u,
                roll: a.roll + (b.roll - a.roll) * u,
                fyaw: a.fyaw + (b.fyaw - a.fyaw) * u,
                fpitch: a.fpitch + (b.fpitch - a.fpitch) * u,
                vy: a.vy + (b.vy - a.vy) * u,
                vx: a.vx + (b.vx - a.vx) * u
            )
        }

        /// True once the history reaches back past the sample delay, so the
        /// first hundred milliseconds after a feed opens hold still, exactly
        /// as the page does while its buffer fills.
        var isReady: Bool {
            guard let first = samples.first, let last = samples.last else { return false }
            return last.t - first.t >= sampleDelayMs
        }
    }

    // MARK: - Smooth value noise (`hnoise`/`vnoise`/`layered` in the page)

    static func noiseSeed(_ seed: UInt64) -> Double { Double(seed % 1000) }

    static func hnoise(_ sd: Double, _ i: Double) -> Double {
        let x = sin(i * 127.1 + sd * 311.7) * 43758.5453
        return (x - floor(x)) * 2 - 1
    }

    static func vnoise(_ sd: Double, _ x: Double) -> Double {
        let i = floor(x)
        let f = x - i
        let u = f * f * (3 - 2 * f)
        return hnoise(sd, i) * (1 - u) + hnoise(sd, i + 1) * u
    }

    static func layered(_ sd: Double, _ t: Double, _ a: Double, _ b: Double, _ c: Double) -> Double {
        vnoise(sd, t * a) * 0.6 + vnoise(sd + 3, t * b) * 0.3 + vnoise(sd + 7, t * c) * 0.1
    }

    /// Splitmix-style generator so a redraw at the same `t` gives the same frame.
    struct SeededGenerator {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678
        }

        mutating func unit() -> Double {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(UInt64(1) << 53)
        }
    }
}
