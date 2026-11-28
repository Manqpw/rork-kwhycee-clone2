import CoreImage
import Foundation
import Testing
import UIKit
@testable import FaceSwapLiveAppV3

/// The second-phone chain end to end, without any network: a Live Link Face
/// packet decodes, takes the sender lock, maps through the sender clock, and
/// lands on the 30 fps draw clock through the resampler — at 30 or 60 packets
/// a second, the draw still asks for exactly 30 poses a second.
@MainActor
struct LiveLinkChainTests {
    // MARK: - Sender lock

    @Test func senderLockAcceptsFirstAndRejectsOthers() {
        var lock = SenderLock()
        let first = lock.accept("Kai’s iPhone")
        #expect(first)
        #expect(lock.lockedName == "Kai’s iPhone")
        let rejected = lock.accept("Second Phone")
        #expect(!rejected)
        let sameSender = lock.accept("Kai’s iPhone ")
        #expect(sameSender)
        lock.release()
        #expect(lock.lockedName == nil)
        let afterRelease = lock.accept("Second Phone")
        #expect(afterRelease)
    }

    // MARK: - Sender clock

    @Test func senderClockHandlesNilAndAnchorsOnFirstGoodFrame() {
        var clock = SenderClock()
        #expect(clock.localTime(qualified: nil, receivedAt: 7) == 7)
        let anchored = clock.localTime(qualified: 100, receivedAt: 1)
        #expect(abs(anchored - 1) < 0.001)
        // A normal next frame maps onto the local clock, not onto the sender's.
        let next = clock.localTime(qualified: 100.016, receivedAt: 1.016)
        #expect(abs(next - 1.016) < 0.001)
    }

    @Test func senderClockReAnchorsOnImpossibleJumps() {
        var clock = SenderClock()
        _ = clock.localTime(qualified: 100, receivedAt: 1)
        // A sender restart jumps forward far beyond any network delay.
        let jumped = clock.localTime(qualified: 500, receivedAt: 2)
        #expect(abs(jumped - 2) < 0.001)
        // And a clock that lags too far behind is refused, not frozen.
        let backwards = clock.localTime(qualified: 400, receivedAt: 3)
        #expect(abs(backwards - 3) < 0.001)
    }

    // MARK: - Resampler on the 30 fps draw clock

    /// Poses for a sender at `rate` Hz whose jaw opens linearly with time.
    private func ramp(runningTo end: TimeInterval, at rate: Double, jawPerSecond: Float) -> [FacePose] {
        var poses: [FacePose] = []
        var t: TimeInterval = 0
        while t <= end {
            var pose = FacePose(values: [Float](repeating: 0, count: FaceChannel.count),
                                timestamp: t)
            pose[.jawOpen] = Float(t) * jawPerSecond
            poses.append(pose)
            t += 1 / rate
        }
        return poses
    }

    private func drawGrid(second count: Int, latency: TimeInterval) -> [TimeInterval] {
        (1...count).map { Double($0) / FaceTrackingController.drawRate - latency }
    }

    @Test func sixtyHertzSenderLandsOnThirtyFpsDraw() {
        var resampler = PoseResampler()
        // Readings arrive live, interleaved with the draw: each draw sees only
        // readings up to its own "now" (draw time + render latency). Adding the
        // whole ramp up front would let the 0.5 s window drop the early part.
        var pending = ramp(runningTo: 1.2, at: 60, jawPerSecond: 0.5)[...]
        let grid = drawGrid(second: 30, latency: FaceTrackingController.renderLatency)
        #expect(grid.count == 30)

        var previous: Float = -1
        for time in grid {
            let now = time + FaceTrackingController.renderLatency
            while let next = pending.first, next.timestamp <= now + 1e-9 {
                resampler.add(next)
                pending = pending.dropFirst()
            }
            let pose = resampler.sample(at: time)
            #expect(pose != nil)
            guard let jaw = pose?[.jawOpen] else { continue }
            // Interpolated between neighbours of the ramp, so never behind.
            #expect(jaw >= previous)
            #expect(jaw <= Float(time) * 0.5 + 0.02)
            previous = jaw
        }
        // The draw asked 30 times; the sender's 60 Hz never changed that.
        // Last draw lands at ~0.967 s on a 0.5/s ramp.
        #expect(previous > 0.45)
    }

    @Test func thirtyHertzSenderAlsoLandsOnThirtyFpsDraw() {
        var resampler = PoseResampler()
        for pose in ramp(runningTo: 1.2, at: 30, jawPerSecond: 0.5) {
            resampler.add(pose)
        }
        let grid = drawGrid(second: 30, latency: FaceTrackingController.renderLatency)
        var answered = 0
        for time in grid where resampler.sample(at: time) != nil {
            answered += 1
        }
        // A 30 fps sender feeds the 30 fps draw one reading per frame.
        #expect(answered == 30)
    }

    // MARK: - Packet → lock → clock → resampler

    @Test func fullChainFromPacketToDrawPose() throws {
        var channelValues = [Float](repeating: 0, count: FaceChannel.count)
        channelValues[FaceChannel.jawOpen.rawValue] = 0.42
        let packet = LiveLinkFacePacket(
            deviceID: "8A1F0C2E-DEAD-BEEF-0000-1234567890AB",
            subjectName: "Kai’s iPhone",
            frameNumber: 60,
            subFrame: 0,
            frameRateNumerator: 60,
            frameRateDenominator: 1,
            values: channelValues
        )

        let decoded = try LiveLinkFacePacket.decode(packet.encoded())
        #expect(decoded.subjectName == "Kai’s iPhone")

        var lock = SenderLock()
        let locked = lock.accept(decoded.subjectName)
        #expect(locked)
        #expect(lock.lockedName == "Kai’s iPhone")

        var clock = SenderClock()
        var resampler = PoseResampler()
        let receivedAt: TimeInterval = 10
        let pose = decoded.pose(timestamp: FaceClock.now())
        let local = clock.localTime(qualified: decoded.qualifiedSeconds, receivedAt: receivedAt)
        var stamped = pose
        stamped.timestamp = local
        resampler.add(stamped)

        let drawn = resampler.sample(at: receivedAt - FaceTrackingController.renderLatency)
        #expect(drawn != nil)
        #expect(drawn?[.jawOpen] == 0.42)
    }

    // MARK: - Link diagnosis

    @Test func linkProblemNamesTheCause() {
        // Packets flowing: no diagnosis, whatever else is true.
        #expect(FaceTrackingController.linkProblem(
            isListenerOpen: false, secondsListening: 0, addressCount: 0, hasPackets: true
        ) == .receiving)

        // Switch off: the listener was never open.
        #expect(FaceTrackingController.linkProblem(
            isListenerOpen: false, secondsListening: 30, addressCount: 2, hasPackets: false
        ) == .listenerClosed)

        // No address the sender could reach.
        #expect(FaceTrackingController.linkProblem(
            isListenerOpen: true, secondsListening: 30, addressCount: 0, hasPackets: false
        ) == .noNetwork)

        // Long silence with a bound port: the Local Network permission.
        #expect(FaceTrackingController.linkProblem(
            isListenerOpen: true,
            secondsListening: FaceTrackingController.deniedAfterSeconds,
            addressCount: 2,
            hasPackets: false
        ) == .localNetworkDenied)

        // Short silence: the sender just has not gone LIVE yet.
        #expect(FaceTrackingController.linkProblem(
            isListenerOpen: true, secondsListening: 2, addressCount: 2, hasPackets: false
        ) == .senderNotLive)
    }

    // MARK: - Stage 1 telemetry, thresholds & sparkline

    @Test func statusLevelThresholdsFollowHalfSecondAndTwoSecondBoundaries() {
        #expect(LiveLinkStatusLevel.evaluate(isListening: false, secondsSinceLastPacket: 0.1) == .critical)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: .infinity) == .critical)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: 0.0) == .healthy)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: 0.5) == .healthy)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: 0.51) == .warning)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: 2.0) == .warning)
        #expect(LiveLinkStatusLevel.evaluate(isListening: true, secondsSinceLastPacket: 2.01) == .critical)
    }

    @Test func sparklineHistoryIsFlatZeroWhenEmptyAndCountsOneSecondBuckets() {
        var tracker = PacketHealthTracker()
        let empty = tracker.rateHistory(at: 50)
        #expect(empty.count == PacketHealthTracker.sparklineBuckets)
        #expect(empty.allSatisfy { $0 == 0 })

        // Feed 30 packets in the 9th bucket (t in (48, 49]) and 60 in the 10th (t in (49, 50]).
        for i in 1...30 {
            tracker.record(at: 48.0 + Double(i) / 30.0)
        }
        for i in 1...60 {
            tracker.record(at: 49.0 + Double(i) / 60.0)
        }
        let history = tracker.rateHistory(at: 50.0)
        #expect(history.count == 10)
        #expect(history.prefix(8).allSatisfy { $0 == 0 })
        #expect(history[8] == 30)
        #expect(history[9] == 60)

        // Advance 15 seconds with no packets: history returns to all zeros, never a fake line.
        let stale = tracker.rateHistory(at: 65.0)
        #expect(stale.allSatisfy { $0 == 0 })
        #expect(tracker.snapshot(at: 65.0).ratePerSecond == 0)
    }

    @Test func qrCodeRendersAddressAndBonjourTypeIsConfigured() throws {
        let address = "192.168.1.23:11111"
        let qr = try #require(LinkQRCodeView.image(for: address))
        #expect(qr.size.width >= 160)
        if let cgImage = qr.cgImage {
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            let features = detector?.features(in: CIImage(cgImage: cgImage)) as? [CIQRCodeFeature]
            #expect(features?.first?.messageString == address)
        }
        #expect(LiveLinkListener.bonjourServiceType == "_kwlink._udp")
    }

    // MARK: - Stage 7 operator corner overlay

    @Test func operatorCornerOverlaySnapsToAllFourCornersAndReportsNotTimedWhenEmpty() {
        let bounds = CGSize(width: 400, height: 800)
        #expect(OperatorHUDCorner.nearestCorner(for: CGPoint(x: 40, y: 80), in: bounds) == .topLeading)
        #expect(OperatorHUDCorner.nearestCorner(for: CGPoint(x: 340, y: 80), in: bounds) == .topTrailing)
        #expect(OperatorHUDCorner.nearestCorner(for: CGPoint(x: 40, y: 700), in: bounds) == .bottomLeading)
        #expect(OperatorHUDCorner.nearestCorner(for: CGPoint(x: 340, y: 700), in: bounds) == .bottomTrailing)

        // When no data exists, every value honestly says "not timed".
        let empty = OperatorCornerHUDState.make(
            activeFacing: nil,
            frontQueueIndex: 0,
            backQueueIndex: 0,
            hasFrontSource: false,
            hasBackSource: false,
            drawFps: 0,
            liveLinkEnabled: false,
            liveLinkPort: 11111,
            hasRecentPacket: false,
            packetRateHz: 0,
            liveLinkStatusLevel: .critical,
            facePump: nil,
            now: 10.0
        )
        #expect(empty.slotLabel == "not timed")
        #expect(empty.drawFpsLabel == "not timed")
        #expect(empty.liveLinkLabel == "not timed")
        #expect(empty.expressionLabel == "not timed")
        #expect(empty.expressionProgress == nil)

        // With live slot, draw FPS, Live Link lock, and an active expression pump:
        let pump = FacePumpState(kind: .smile, startedAt: 10.0)
        let midTime = 10.0 + FacePumpKind.smile.totalDuration * 0.5
        let active = OperatorCornerHUDState.make(
            activeFacing: .front,
            frontQueueIndex: 1,
            backQueueIndex: 0,
            hasFrontSource: true,
            hasBackSource: false,
            drawFps: 29.8,
            liveLinkEnabled: true,
            liveLinkPort: 11111,
            hasRecentPacket: true,
            packetRateHz: 60.0,
            liveLinkStatusLevel: .healthy,
            facePump: pump,
            now: midTime
        )
        #expect(active.slotLabel == "Front · Slot 2")
        #expect(active.drawFpsLabel == "29.8 fps")
        #expect(active.liveLinkLabel == "Locked · 60 Hz")
        #expect(active.expressionProgress != nil)
        #expect(abs((active.expressionProgress ?? 0) - 0.5) < 0.05)
        #expect(active.expressionLabel.contains("Smile"))
    }
}
