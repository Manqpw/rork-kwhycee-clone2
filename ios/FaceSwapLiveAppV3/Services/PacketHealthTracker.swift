import Foundation

/// A snapshot of how Live Link Face packets are arriving.
///
/// Loss is estimated from arrival gaps against the typical interval, since the
/// packets carry no sequence numbers. This is a signal for the sheet, not a
/// measurement the page ever sees.
nonisolated struct PacketHealth: Equatable, Sendable {
    /// Packets accepted in the last few seconds.
    var packetCount: Int = 0
    /// Accepted packets per second over the recent window.
    var ratePerSecond: Double = 0
    /// 0…1 estimated share of sent packets that never arrived.
    var lostFraction: Double = 0
    /// Mean wander of arrival gaps around their typical gap, in seconds.
    var jitterSeconds: Double = 0
    /// Seconds since the last packet; infinity when none has arrived yet.
    var secondsSinceLastPacket: Double = .infinity

    static let empty = PacketHealth()
}

/// Colour / urgency tier for the Live Link telemetry bar and sparkline.
///
/// Green when packets arrived within 0.5 s, amber between 0.5 s and 2.0 s,
/// and red when silent past 2.0 s or when the listener is not open.
nonisolated enum LiveLinkStatusLevel: String, Equatable, Sendable {
    case healthy
    case warning
    case critical

    static let warningAgeSeconds: Double = 0.5
    static let criticalAgeSeconds: Double = 2.0

    static func evaluate(isListening: Bool, secondsSinceLastPacket: Double) -> LiveLinkStatusLevel {
        guard isListening else { return .critical }
        guard secondsSinceLastPacket.isFinite, secondsSinceLastPacket >= 0 else { return .critical }
        if secondsSinceLastPacket <= warningAgeSeconds {
            return .healthy
        }
        if secondsSinceLastPacket <= criticalAgeSeconds {
            return .warning
        }
        return .critical
    }
}

/// Turns arrival times into a `PacketHealth`, with no clock or socket of its
/// own: the caller passes each arrival, so tests can feed synthetic gaps.
nonisolated struct PacketHealthTracker {
    /// How far back arrivals are remembered for instantaneous rate/loss.
    private static let window: TimeInterval = 4
    /// How many 1-second buckets the sparkline covers.
    static let sparklineBuckets = 10
    /// Total history span kept for the 10-second sparkline.
    private static let sparklineWindow: TimeInterval = TimeInterval(sparklineBuckets)
    /// How many recent gaps feed the median and jitter.
    private static let maxGaps = 120
    /// A long stall must not count as hundreds of losses in one step.
    private static let maxMissedPerGap = 30
    /// Smallest span the rate divides by, so the first second reads sanely.
    private static let minimumRateSpan: TimeInterval = 1

    private var arrivals: [TimeInterval] = []
    private var sparklineArrivals: [TimeInterval] = []
    private var gaps: [TimeInterval] = []
    private var missedByArrival: [Int] = []
    private var totalAccepted: Int = 0
    private var lastArrival: TimeInterval?

    /// Records one accepted packet at the given time.
    mutating func record(at now: TimeInterval) {
        if let last = lastArrival {
            guard now > last else { return }
            let gap = now - last
            gaps.append(gap)
            if gaps.count > Self.maxGaps { gaps.removeFirst(gaps.count - Self.maxGaps) }
            var missed = 0
            if let typical = Self.median(gaps), typical > 0 {
                let estimate = (gap / typical).rounded() - 1
                if estimate > 0 { missed = min(Int(estimate), Self.maxMissedPerGap) }
            }
            missedByArrival.append(missed)
        }
        lastArrival = now
        totalAccepted += 1
        arrivals.append(now)
        arrivals.removeAll { $0 < now - Self.window }
        missedByArrival.removeFirst(max(0, missedByArrival.count - arrivals.count))

        sparklineArrivals.append(now)
        sparklineArrivals.removeAll { $0 < now - Self.sparklineWindow }
    }

    /// Forgets everything, as a source restart should.
    mutating func reset() {
        arrivals.removeAll()
        sparklineArrivals.removeAll()
        gaps.removeAll()
        missedByArrival.removeAll()
        totalAccepted = 0
        lastArrival = nil
    }

    /// The health as of `now`, which keeps the last-seen age moving between
    /// packets and drops the rate to zero once the window passes in silence.
    func snapshot(at now: TimeInterval) -> PacketHealth {
        guard let last = lastArrival else { return .empty }
        let activeArrivals = arrivals.filter { $0 >= now - Self.window }
        let missedTotal = missedByArrival.suffix(activeArrivals.count).reduce(0, +)
        let accepted = activeArrivals.count
        let rate: Double
        if let first = activeArrivals.first {
            let span = max(Self.minimumRateSpan, min(Self.window, now - first))
            rate = Double(accepted) / span
        } else {
            rate = 0
        }
        let jitter: Double
        if let typical = Self.median(gaps), !gaps.isEmpty {
            let wander = gaps.reduce(0.0) { $0 + abs($1 - typical) }
            jitter = wander / Double(gaps.count)
        } else {
            jitter = 0
        }
        let sent = accepted + missedTotal
        return PacketHealth(
            packetCount: accepted > 0 ? accepted : totalAccepted,
            ratePerSecond: rate,
            lostFraction: sent > 0 ? Double(missedTotal) / Double(sent) : 0,
            jitterSeconds: jitter,
            secondsSinceLastPacket: max(0, now - last)
        )
    }

    /// Per-second packet counts over the last 10 seconds (`sparklineBuckets`
    /// buckets, oldest first, newest last). When no packets have arrived in a
    /// bucket, its value is 0 — never a synthetic waveform.
    func rateHistory(at now: TimeInterval) -> [Double] {
        let count = Self.sparklineBuckets
        guard lastArrival != nil else {
            return [Double](repeating: 0, count: count)
        }
        var buckets = [Double](repeating: 0, count: count)
        let windowStart = now - Self.sparklineWindow
        for timestamp in sparklineArrivals {
            guard timestamp > windowStart, timestamp <= now else { continue }
            let offset = timestamp - windowStart
            // Map (0, 10] into bucket indices 0..<10 so exact boundary hits
            // land in the bucket that just finished.
            let rawIndex = Int(ceil(offset)) - 1
            let index = min(count - 1, max(0, rawIndex))
            buckets[index] += 1
        }
        return buckets
    }

    private static func median(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}
