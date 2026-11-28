import Foundation

/// Averages two seconds of readings into a rest pose. Feed it smoothed but
/// *uncalibrated* readings; the result is what later readings are re-centred on.
///
/// The aggregation is a per-channel median, not a mean: a blink, a saccade,
/// a twitch or a dropped frame during the hold lands far from the true rest,
/// and a mean carries that into every later reading. A median ignores the
/// outliers entirely — with the same samples it returns the face the user
/// actually held still.
nonisolated struct NeutralCalibrator: Sendable, Equatable {
    /// How long the user holds still.
    static let holdDuration: TimeInterval = 2

    /// Fewer readings than this and the hold is not trusted.
    static let minimumSamples = 10

    private(set) var startedAt: TimeInterval?
    private var samples: [[Float]] = []
    private var sampleCount = 0

    var isRunning: Bool { startedAt != nil }

    /// 0…1 through the hold; 0 when not running.
    func progress(at time: TimeInterval) -> Double {
        guard let startedAt else { return 0 }
        return min(max((time - startedAt) / Self.holdDuration, 0), 1)
    }

    mutating func begin(at time: TimeInterval) {
        startedAt = time
        samples = []
        sampleCount = 0
    }

    mutating func cancel() {
        startedAt = nil
        samples = []
        sampleCount = 0
    }

    /// Folds in a reading. Once the hold has elapsed with enough readings the
    /// per-channel median is returned and the calibrator stops; otherwise nil.
    mutating func add(_ pose: FacePose, at time: TimeInterval) -> FacePose? {
        guard let startedAt, pose.hasFace else { return nil }
        samples.append(Array(pose.values))
        sampleCount += 1

        guard time - startedAt >= Self.holdDuration, sampleCount >= Self.minimumSamples else { return nil }
        var medians = [Float](repeating: 0, count: FaceChannel.count)
        for index in 0..<FaceChannel.count {
            var column = [Float]()
            column.reserveCapacity(samples.count)
            for sample in samples where sample.indices.contains(index) {
                column.append(sample[index])
            }
            medians[index] = Self.median(column)
        }
        cancel()
        return FacePose(values: medians, timestamp: time, hasFace: true)
    }

    /// The middle value of a copy, or the mean of the two middles on an even
    /// count. An empty column answers zero.
    static func median(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }
}
