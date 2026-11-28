import CoreMotion
import Foundation

/// One motion reading, exactly what the phone's own motion sensor produced.
///
/// Timestamps are wall-clock milliseconds so the page can line a reading up
/// with its own clock. Rates are radians per second on the device axes
/// (`x` = short edge, `y` = long edge, `z` = screen normal); gravity and user
/// acceleration are in g.
nonisolated struct MotionReading: Sendable, Equatable {
    var t: Double
    var wx: Double
    var wy: Double
    var wz: Double
    var gx: Double
    var gy: Double
    var gz: Double
    var ax: Double
    var ay: Double
    var az: Double

    /// Flat form for the page bridge: ten numbers per reading.
    var flat: [Double] {
        [t, wx, wy, wz, gx, gy, gz, ax, ay, az]
    }
}

/// Streams the phone's real motion sensor.
///
/// This is the same hardware a site reads after the motion permission, at the
/// same kind of rate. Every consumer — the page bridge, the Frame Check
/// preview, the Motion Match check — draws from this one buffer, so nothing
/// can disagree with anything else about how the phone moved.
nonisolated final class MotionSensorService: @unchecked Sendable {
    static let shared = MotionSensorService()

    /// 60 Hz, matching what Safari delivers to a page.
    static let updateHz: Double = 60
    /// About 4 seconds of history, plenty for the 110 ms draw delay.
    static let capacity: Int = 240

    private let motion = CMMotionManager()
    private let lock = NSLock()
    private var buffer: [MotionReading] = []
    private var lastT: Double = 0
    private var queue = OperationQueue()

    private(set) var isRunning: Bool = false

    var isAvailable: Bool { motion.isDeviceMotionAvailable }

    private init() {
        queue.maxConcurrentOperationCount = 1
        queue.name = "fsl.motion"
        motion.deviceMotionUpdateInterval = 1.0 / Self.updateHz
    }

    func start() {
        lock.lock()
        if isRunning || !motion.isDeviceMotionAvailable {
            lock.unlock()
            return
        }
        isRunning = true
        lock.unlock()
        // CoreMotion device motion needs no permission prompt on iOS — the
        // same readings a page gets after its own permission, with no gap
        // where one clock would run ahead of the other.
        motion.startDeviceMotionUpdates(to: queue) { [weak self] data, _ in
            guard let self, let data else { return }
            self.absorb(data)
        }
    }

    func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        lock.unlock()
        motion.stopDeviceMotionUpdates()
    }

    private func absorb(_ data: CMDeviceMotion) {
        // CoreMotion stamps readings in device-uptime seconds; the page lives
        // on the wall clock, so the stamp is converted once, here, where the
        // two clocks can be related exactly.
        let uptime = ProcessInfo.processInfo.systemUptime
        let wallMs = Date().timeIntervalSince1970 * 1000 - (uptime - data.timestamp) * 1000
        let reading = MotionReading(
            t: wallMs,
            wx: data.rotationRate.x,
            wy: data.rotationRate.y,
            wz: data.rotationRate.z,
            gx: data.gravity.x,
            gy: data.gravity.y,
            gz: data.gravity.z,
            ax: data.userAcceleration.x,
            ay: data.userAcceleration.y,
            az: data.userAcceleration.z
        )
        lock.lock()
        defer { lock.unlock() }
        // Wall-clock conversion can produce a small backwards step when the
        // uptime estimate drifts; never let the history run backwards.
        if reading.t < lastT {
            return
        }
        lastT = reading.t
        buffer.append(reading)
        if buffer.count > Self.capacity {
            buffer.removeFirst(buffer.count - Self.capacity)
        }
    }

    /// Every reading newer than `afterMs`, oldest first.
    func readings(afterMs: Double) -> [MotionReading] {
        lock.lock()
        defer { lock.unlock() }
        if afterMs <= 0 {
            return buffer
        }
        return buffer.filter { $0.t > afterMs }
    }

    /// The full recent history, oldest first.
    func recentReadings() -> [MotionReading] {
        readings(afterMs: 0)
    }

    var latestTimestampMs: Double {
        lock.lock()
        defer { lock.unlock() }
        return lastT
    }

    /// A flat batch for the page bridge: ten numbers per reading, oldest
    /// first, at most `maxReadings` of them.
    func batch(afterMs: Double, maxReadings: Int) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(maxReadings * 10)
        for reading in readings(afterMs: afterMs).suffix(maxReadings) {
            out.append(contentsOf: reading.flat)
        }
        return out
    }
}
