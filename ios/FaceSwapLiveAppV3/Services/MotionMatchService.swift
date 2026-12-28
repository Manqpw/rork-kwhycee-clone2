import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import WebKit

/// The Motion Match check: does the injected feed's picture really move with
/// the phone's motion sensor, the same way the real camera does?
///
/// Two passes, each with a still part on a table and a waving part in the
/// hand. The reference pass films with the real camera while the motion sensor
/// reads; the injected pass asks the live page to measure its own output
/// canvas the same way. Both traces are compared against the sensor, and
/// against each other, on direction, distance per degree, delay, stillness
/// while flat, and how closely each trace follows the sensor.
@Observable
@MainActor
final class MotionMatchService: NSObject {

    // MARK: - Shapes

    /// One measured picture shift between two frames.
    nonisolated struct ShiftSample: Sendable {
        var tMs: Double
        var dx: Double
        var dy: Double
    }

    /// A cumulative curve resampled onto an even grid, with the sensor's
    /// angle alongside and the window indexes the analysis reads.
    nonisolated struct Series {
        var grid: [Double]
        var values: [Double]
        var deg: [Double]
        var stillRange: Range<Int>
        var waveRange: Range<Int>
        var width: Double
    }

    /// Where the check is, with a whole-second count during the timed parts.
    enum Stage: Equatable {
        case idle
        case refStill(Int)
        case refWave(Int)
        case injStill(Int)
        case injWave(Int)
        case analyzing
        case done
        case failed(String)
    }

    /// One axis's verdicts and measured numbers.
    struct AxisReport: Identifiable {
        var axis: String
        /// Which way the picture moves for a turn — must agree.
        var directionOK: Bool
        /// Frame-width-normalised distance per degree, real camera vs feed.
        var refPxPerDeg: Double
        var injPxPerDeg: Double
        var ratioPct: Double
        var ratioOK: Bool
        var refDelayMs: Double
        var injDelayMs: Double
        var delayDeltaMs: Double
        var delayOK: Bool
        /// Largest drift while the phone lay flat, pixels.
        var refStillMaxPx: Double
        var injStillMaxPx: Double
        var stillOK: Bool
        /// How closely each trace follows the sensor, −1...1.
        var refTraceR: Double
        var injTraceR: Double
        var traceOK: Bool

        var id: String { axis }
        var axisOK: Bool {
            directionOK && ratioOK && delayOK && stillOK && traceOK
        }
    }

    struct Report {
        var axes: [AxisReport]
        var ranAt: Date

        var passed: Bool { !axes.isEmpty && axes.allSatisfy(\.axisOK) }
        var summary: String {
            passed ? "Passed — the feed moves like the real camera"
                   : "Mismatch found — see the rows below"
        }
    }

    // MARK: - State

    private(set) var stage: Stage = .idle
    private(set) var facing: BrowserViewModel.CameraFacing = .back
    private(set) var report: Report?

    var isRunning: Bool {
        switch stage {
        case .idle, .done, .failed: false
        default: true
        }
    }

    /// The still and waving window lengths, milliseconds.
    nonisolated static let stillMs: Int = 5_000
    nonisolated static let waveMs: Int = 6_000
    /// How long the page's probe runs, with a beat to spare for the handover.
    nonisolated static let probeMs: Int = stillMs + waveMs + 1_500

    /// Pass bars.
    nonisolated static let ratioBarPct: Double = 3.0
    nonisolated static let delayBarMs: Double = 8.0
    nonisolated static let stillBarPx: Double = 0.5
    nonisolated static let traceBar: Double = 0.97

    /// The webview the probe runs against, handed in by the caller.
    weak var webView: WKWebView?

    private var refRecorder: RefCameraRecorder?
    /// True from the moment the reference pass asks for the camera until that
    /// pass releases it. The stage stays idle while the recorder is starting,
    /// so preemption cannot key off `isRunning` alone.
    private var refPassActive = false
    /// Set when a higher-priority owner takes the camera mid-check.
    private(set) var wasPreempted = false

    override init() {
        super.init()
        CameraArbiter.shared.registerStop(.testClip) { [weak self] in
            guard let self else { return }
            // Setup recording shares `.testClip`. Only a live reference pass
            // belongs to this check.
            guard self.refPassActive || self.refRecorder != nil else { return }
            self.wasPreempted = true
            self.refRecorder?.stop()
            self.refRecorder = nil
            self.refPassActive = false
            self.stage = .failed("The camera was taken by another session.")
        }
    }

    private var refSamples: [ShiftSample] = []
    private var injSamples: [ShiftSample] = []
    private var injCanvasWidth: Double = 0
    private var gyro: [MotionReading] = []
    private var gyroCursor: Double = 0

    // MARK: - Run

    func reset() {
        wasPreempted = false
        refPassActive = false
        refRecorder?.stop()
        refRecorder = nil
        refSamples = []
        injSamples = []
        injCanvasWidth = 0
        gyro = []
        gyroCursor = 0
        report = nil
        stage = .idle
    }

    /// Runs the whole check. About twenty-five seconds on the phone.
    func start(facing newFacing: BrowserViewModel.CameraFacing) async {
        reset()
        facing = newFacing
        MotionSensorService.shared.start()

        // Reference pass: the real camera films while the sensor reads.
        let recorder = RefCameraRecorder()
        let stillInt = Self.stillMs / 1_000
        let waveInt = Self.waveMs / 1_000
        // Publish the recorder and mark the pass live before `start`, so a
        // preemption that lands while the camera is coming up can stop it.
        refRecorder = recorder
        refPassActive = true
        stage = .refStill(stillInt)
        guard CameraArbiter.shared.acquire(.testClip) else {
            refRecorder = nil
            refPassActive = false
            stage = .failed("The camera is held by another session.")
            return
        }
        do {
            try await recorder.start(position: newFacing == .back ? .back : .front)
        } catch {
            recorder.stop()
            refRecorder = nil
            refPassActive = false
            CameraArbiter.shared.release(.testClip)
            if !wasPreempted {
                stage = .failed("No real camera here — run this check on your phone.")
            }
            return
        }
        if wasPreempted {
            recorder.stop()
            refRecorder = nil
            refPassActive = false
            return
        }
        for remaining in stride(from: stillInt, through: 1, by: -1) {
            if wasPreempted { return }
            stage = .refStill(remaining)
            pullGyro()
            try? await Task.sleep(for: .seconds(1))
        }
        for remaining in stride(from: waveInt, through: 1, by: -1) {
            if wasPreempted { return }
            stage = .refWave(remaining)
            pullGyro()
            try? await Task.sleep(for: .seconds(1))
        }
        if wasPreempted { return }
        pullGyro()
        refSamples = recorder.snapshotAndStop()
        refRecorder = nil
        refPassActive = false
        CameraArbiter.shared.release(.testClip)

        // Injected pass: the page measures its own delivered canvas.
        stage = .injStill(stillInt)
        guard let webView, await startProbe(webView) else {
            stage = .failed("No injected feed is running — open a site with a still feeding, then run the check.")
            return
        }
        for remaining in stride(from: stillInt, through: 1, by: -1) {
            stage = .injStill(remaining)
            pullGyro()
            try? await Task.sleep(for: .seconds(1))
        }
        for remaining in stride(from: waveInt, through: 1, by: -1) {
            stage = .injWave(remaining)
            pullGyro()
            try? await Task.sleep(for: .seconds(1))
        }
        // The page posts its samples when the probe ends; allow a beat extra.
        let deadline = Date().addingTimeInterval(6)
        while injSamples.isEmpty && Date() < deadline {
            pullGyro()
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !injSamples.isEmpty else {
            stage = .failed("The injected feed stopped answering — keep the feed running for the whole check.")
            return
        }

        stage = .analyzing
        report = analyze()
        stage = .done
    }

    /// Asks the live page to measure its canvas for the probe window.
    private func startProbe(_ webView: WKWebView) async -> Bool {
        guard let result = try? await webView.evaluateJavaScript(
            StyleSheetProvider.motionProbeScript(durationMs: Self.probeMs)
        ) else { return false }
        return (result as? Bool) == true
    }

    /// Called from the page's status message with `[t, dx, dy]` rows and the
    /// canvas width the page was drawing into.
    func ingestProbe(_ rows: [[Double]], canvasWidth: Double) {
        guard isRunning else { return }
        let parsed = rows.compactMap { row -> ShiftSample? in
            guard row.count >= 3 else { return nil }
            return ShiftSample(tMs: row[0], dx: row[1], dy: row[2])
        }
        guard !parsed.isEmpty else { return }
        injSamples = parsed
        injCanvasWidth = canvasWidth
    }

    private func pullGyro() {
        let fresh = MotionSensorService.shared.readings(afterMs: gyroCursor)
        gyro.append(contentsOf: fresh)
        let latest = MotionSensorService.shared.latestTimestampMs
        if latest > 0 { gyroCursor = max(gyroCursor, latest) }
    }

    // MARK: - Analysis

    private func analyze() -> Report {
        let keep = facing == .back ? FrameRigMath.oisTremorKeep : 1
        var track = FrameRigMath.GyroTrack()
        for reading in gyro {
            track.feed(reading, keep: keep)
        }

        // The reference films at 640 across; the feed's width comes from the
        // page, so both distances-per-degree land on the same scale.
        let refCum = Self.cumulative(refSamples)
        let injCum = Self.cumulative(injSamples)
        let refWidth = 640.0
        let injWidth = injCanvasWidth > 0 ? injCanvasWidth : 480.0

        func angleAt(yaw: Bool) -> (Double) -> Double {
            { t in
                guard let s = track.sample(atMs: t) else { return 0 }
                return (yaw ? s.yaw : s.pitch) * 180 / .pi
            }
        }

        let refX = Self.makeSeries(curve: refCum, axisY: false, width: refWidth, angleAt: angleAt(yaw: true))
        let injX = Self.makeSeries(curve: injCum, axisY: false, width: injWidth, angleAt: angleAt(yaw: true))
        let refY = Self.makeSeries(curve: refCum, axisY: true, width: refWidth, angleAt: angleAt(yaw: false))
        let injY = Self.makeSeries(curve: injCum, axisY: true, width: injWidth, angleAt: angleAt(yaw: false))

        func axisReport(_ name: String, ref: Series, inj: Series) -> AxisReport {
            let degR = Array(ref.deg[ref.waveRange])
            let valR = Array(ref.values[ref.waveRange])
            let degI = Array(inj.deg[inj.waveRange])
            let valI = Array(inj.values[inj.waveRange])
            let slopeR = Self.slope(independent: degR, dependent: valR)
            let slopeI = Self.slope(independent: degI, dependent: valI)
            let delayR = Self.bestDelay(trace: ref.values, against: ref.deg)
            let delayI = Self.bestDelay(trace: inj.values, against: inj.deg)
            let traceR = Self.correlation(degR, valR)
            let traceI = Self.correlation(degI, valI)
            let stillR = Self.stillMax(ref, before: ref.stillRange.upperBound)
            let stillI = Self.stillMax(inj, before: inj.stillRange.upperBound)
            let normR = slopeR.value / max(1, ref.width)
            let normI = slopeI.value / max(1, inj.width)
            let ratio = abs(normR) > 1e-9 ? abs(normI - normR) / abs(normR) * 100 : 999
            let delayDelta = abs(delayR.delayMs - delayI.delayMs)
            return AxisReport(
                axis: name,
                directionOK: slopeR.sign != 0 && slopeR.sign == slopeI.sign,
                refPxPerDeg: normR,
                injPxPerDeg: normI,
                ratioPct: ratio,
                ratioOK: ratio <= Self.ratioBarPct,
                refDelayMs: delayR.delayMs,
                injDelayMs: delayI.delayMs,
                delayDeltaMs: delayDelta,
                delayOK: delayDelta <= Self.delayBarMs,
                refStillMaxPx: stillR,
                injStillMaxPx: stillI,
                stillOK: stillR <= Self.stillBarPx && stillI <= Self.stillBarPx,
                refTraceR: traceR,
                injTraceR: traceI,
                traceOK: traceR >= Self.traceBar && traceI >= Self.traceBar
            )
        }

        return Report(
            axes: [
                axisReport("Left–right", ref: refX, inj: injX),
                axisReport("Up–down", ref: refY, inj: injY)
            ],
            ranAt: Date()
        )
    }

    // MARK: - Measurement primitives (pure, shared with the tests)

    /// Turns per-frame shifts into per-axis cumulative curves, demeaned over
    /// the first window so sensor noise does not read as a slow drift.
    nonisolated static func cumulative(_ samples: [ShiftSample]) -> (t: [Double], x: [Double], y: [Double]) {
        guard !samples.isEmpty else { return ([], [], []) }
        let stillCount = max(1, samples.count / 4)
        let biasX = samples.prefix(stillCount).map(\.dx).reduce(0, +) / Double(stillCount)
        let biasY = samples.prefix(stillCount).map(\.dy).reduce(0, +) / Double(stillCount)
        var t: [Double] = []
        var x: [Double] = []
        var y: [Double] = []
        var runX = 0.0
        var runY = 0.0
        for s in samples {
            runX += s.dx - biasX
            runY += s.dy - biasY
            t.append(s.tMs)
            x.append(runX)
            y.append(runY)
        }
        return (t, x, y)
    }

    /// Resamples one axis of a cumulative curve onto a 10 ms grid, with the
    /// sensor's angle curve alongside and the still/wave windows marked.
    nonisolated static func makeSeries(
        curve: (t: [Double], x: [Double], y: [Double]),
        axisY: Bool,
        width: Double,
        angleAt: (Double) -> Double
    ) -> Series {
        let step = 10.0
        guard curve.t.count > 8, let t0 = curve.t.first, let tN = curve.t.last else {
            return Series(grid: [], values: [], deg: [], stillRange: 0..<0, waveRange: 0..<0, width: width)
        }
        var grid: [Double] = []
        var values: [Double] = []
        var degs: [Double] = []
        var cursor = 0
        var t = t0
        while t <= tN {
            while cursor + 1 < curve.t.count && curve.t[cursor + 1] <= t { cursor += 1 }
            let raw = axisY ? curve.y : curve.x
            let v: Double
            if cursor + 1 < curve.t.count, curve.t[cursor + 1] > curve.t[cursor] {
                let u = (t - curve.t[cursor]) / (curve.t[cursor + 1] - curve.t[cursor])
                v = raw[cursor] + (raw[cursor + 1] - raw[cursor]) * u
            } else {
                v = raw[cursor]
            }
            grid.append(t)
            values.append(v)
            degs.append(angleAt(t))
            t += step
        }
        let stillTo = min(grid.count, max(0, Int(Double(stillMs) / step)))
        let waveFrom = min(grid.count, Int((Double(stillMs) + 200) / step))
        let waveTo = min(grid.count, max(waveFrom, Int(Double(stillMs + waveMs - 200) / step)))
        return Series(
            grid: grid,
            values: values,
            deg: degs,
            stillRange: 0..<stillTo,
            waveRange: waveFrom..<waveTo,
            width: width
        )
    }

    /// Largest move from the curve's start while the phone lay flat.
    nonisolated static func stillMax(_ series: Series, before upper: Int) -> Double {
        let end = min(upper, series.values.count)
        guard end > 0 else { return 999 }
        let base = series.values[0]
        var worst = 0.0
        for index in 0..<end {
            worst = max(worst, abs(series.values[index] - base))
        }
        return worst
    }

    /// Least-squares slope of the picture's pixels against the sensor's degrees.
    nonisolated static func slope(independent: [Double], dependent: [Double]) -> (value: Double, sign: Int) {
        guard independent.count == dependent.count, independent.count > 8 else { return (0, 0) }
        let n = Double(independent.count)
        let meanX = independent.reduce(0, +) / n
        let meanY = dependent.reduce(0, +) / n
        var num = 0.0
        var den = 0.0
        for index in independent.indices {
            num += (independent[index] - meanX) * (dependent[index] - meanY)
            den += (independent[index] - meanX) * (independent[index] - meanX)
        }
        guard den > 1e-9 else { return (0, 0) }
        let value = num / den
        return (value, value > 0 ? 1 : (value < 0 ? -1 : 0))
    }

    /// Pearson correlation of two equal-length series.
    nonisolated static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, a.count > 8 else { return 0 }
        let n = Double(a.count)
        let ma = a.reduce(0, +) / n
        let mb = b.reduce(0, +) / n
        var ab = 0.0
        var aa = 0.0
        var bb = 0.0
        for index in a.indices {
            let da = a[index] - ma
            let db = b[index] - mb
            ab += da * db
            aa += da * da
            bb += db * db
        }
        guard aa > 1e-9, bb > 1e-9 else { return 0 }
        return ab / (aa * bb).squareRoot()
    }

    /// How far the picture lags the sensor: the lag whose shifted comparison
    /// correlates best, searched 0...250 ms on the 10 ms grid. A lagging
    /// picture matches the sensor's own earlier values.
    nonisolated static func bestDelay(trace: [Double], against: [Double], stepMs: Double = 10, maxLagMs: Double = 250) -> (delayMs: Double, r: Double) {
        guard trace.count == against.count, trace.count > 16 else { return (0, 0) }
        let maxLag = min(Int(maxLagMs / stepMs), trace.count / 3)
        guard maxLag > 0 else { return (0, 0) }
        var bestDelayMs = 0.0
        var bestR = -2.0
        for lag in 0...maxLag {
            let kept = Array(trace.suffix(trace.count - lag))
            let shifted = Array(against.prefix(trace.count - lag))
            let r = correlation(kept, shifted)
            if r > bestR {
                bestR = r
                bestDelayMs = Double(lag) * stepMs
            }
        }
        return (bestDelayMs, bestR)
    }
}

// MARK: - Real camera reference

/// Films with the real camera at a small size and measures how far the picture
/// shifts frame to frame — the same measure the page's probe runs on the
/// injected feed.
nonisolated final class RefCameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "fsl.motionmatch.ref")
    private let lock = NSLock()
    private let sessionQueue = DispatchQueue(label: "fsl.motionmatch.session")
    private var samples: [MotionMatchService.ShiftSample] = []
    private var previous: [UInt8]?
    private var wallOffset: Double = 0
    private var running = false
    /// Set by `stop()` even before `startRunning`, so a preemption that lands
    /// while the camera is still being configured cannot leave it running.
    private var cancelled = false

    func start(position: AVCaptureDevice.Position) async throws {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard granted else { throw NSError(domain: "fsl.motion", code: 1) }
        lock.lock()
        let stoppedEarly = cancelled
        lock.unlock()
        guard !stoppedEarly else { throw NSError(domain: "fsl.motion", code: 3) }
        guard let device = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: position
        ).devices.first else {
            throw NSError(domain: "fsl.motion", code: 2)
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if session.canAddInput(input) { session.addInput(input) }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA)]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        let clock = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        wallOffset = Date().timeIntervalSince1970 * 1000 - clock * 1000
        lock.lock()
        samples = []
        previous = nil
        let stoppedBeforeStart = cancelled
        lock.unlock()
        if stoppedBeforeStart {
            throw NSError(domain: "fsl.motion", code: 3)
        }
        // `stop()` needs this lock, and `startRunning()` can block, so the
        // camera opens with the lock released. A cancel that lands during
        // startup is noticed immediately afterwards and the session is stopped.
        sessionQueue.sync {
            lock.lock()
            let stopped = cancelled
            lock.unlock()
            guard !stopped else { return }
            session.startRunning()
        }
        lock.lock()
        let stoppedDuringStart = cancelled || !session.isRunning
        if !stoppedDuringStart { running = true }
        lock.unlock()
        if stoppedDuringStart {
            sessionQueue.sync {
                if session.isRunning { session.stopRunning() }
            }
            throw NSError(domain: "fsl.motion", code: 3)
        }
    }

    func snapshotAndStop() -> [MotionMatchService.ShiftSample] {
        stop()
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    func stop() {
        lock.lock()
        cancelled = true
        running = false
        lock.unlock()
        sessionQueue.sync {
            session.stopRunning()
        }
    }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let w = 64
        let h = 48
        let gray = Self.gray(pixelBuffer, w: w, h: h)
        let tMs = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) * 1000 + wallOffset
        lock.lock()
        defer { lock.unlock() }
        if let previous {
            let shift = Self.shift(previous: previous, current: gray, w: w, h: h)
            samples.append(MotionMatchService.ShiftSample(tMs: tMs, dx: shift.dx, dy: shift.dy))
        }
        self.previous = gray
    }

    /// Downsampled luma, one byte per cell.
    nonisolated static func gray(_ pixelBuffer: CVPixelBuffer, w: Int, h: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return [UInt8](repeating: 0, count: w * h)
        }
        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let pointer = base.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let sy = min(srcH - 1, y * srcH / h)
            for x in 0..<w {
                let sx = min(srcW - 1, x * srcW / w)
                let offset = sy * stride + sx * 4
                let b = Double(pointer[offset])
                let g = Double(pointer[offset + 1])
                let r = Double(pointer[offset + 2])
                out[y * w + x] = UInt8(max(0, min(255, 0.299 * r + 0.587 * g + 0.114 * b)))
            }
        }
        return out
    }

    /// Whole-pixel shift of `current` against `previous` by summed absolute
    /// difference over a ±6 px search.
    nonisolated static func shift(previous: [UInt8], current: [UInt8], w: Int, h: Int, range: Int = 6) -> (dx: Double, dy: Double) {
        var best = Int.max
        var bestX = 0
        var bestY = 0
        for dy in -range...range {
            for dx in -range...range {
                var score = 0
                let x0 = max(0, -dx)
                let x1 = min(w, w - dx)
                let y0 = max(0, -dy)
                let y1 = min(h, h - dy)
                var y = y0
                while y < y1 {
                    let aRow = y * w
                    let bRow = (y + dy) * w + dx
                    var x = x0
                    while x < x1 {
                        let d = Int(previous[aRow + x]) - Int(current[bRow + x])
                        score += d < 0 ? -d : d
                        x += 1
                    }
                    y += 1
                }
                if score < best {
                    best = score
                    bestX = dx
                    bestY = dy
                }
            }
        }
        return (Double(bestX), Double(bestY))
    }
}
