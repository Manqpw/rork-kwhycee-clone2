import Foundation
import Testing
@testable import FaceSwapLiveAppV3

/// The 7-stage Live Link diagnostics evaluator: stages exist and report the
/// right status for honest state, bench mode stays off by default so the
/// lifecycle-gate locks keep their meaning, wire layout metadata is tagged,
/// and the exported report never invents numbers ("not timed" / "no data").
@MainActor
struct LiveLinkDiagnosticsTests {
    private static func freshDefaults() -> UserDefaults {
        let name = "LiveLinkDiagnosticsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - Bench gate

    @Test func benchModeDefaultsOff() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        #expect(!controller.isBenchModeEnabled, "bench mode must default off so the lifecycle gate keeps its meaning")
        #expect(controller.lastProbeReport == nil)
        #expect(!controller.isRunningProbe)
        #expect(controller.debugEvents.isEmpty)
    }

    @Test func gateStageBlocksWhenSwitchedOff() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let stage = LiveLinkDiagnosticsEvaluator.gateStage(tracking: controller)
        #expect(stage.id == .gate)
        #expect(stage.status == .blocked, "a fresh controller has no reason to run")
        #expect(stage.remediation != nil)
    }

    @Test func gateStagePassesWithBenchModeInsteadOfAFeed() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        controller.mode = .secondPhone
        controller.isEnabled = true
        controller.isForeground = true
        controller.isBenchModeEnabled = true

        let stage = LiveLinkDiagnosticsEvaluator.gateStage(tracking: controller)
        #expect(stage.status == .healthy, "bench mode replaces the missing still for the gate")
        #expect(stage.remediation == nil)
    }

    @Test func benchModeCannotReplaceTheSwitchOrForeground() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        controller.mode = .secondPhone
        controller.isBenchModeEnabled = true

        let off = LiveLinkDiagnosticsEvaluator.gateStage(tracking: controller)
        #expect(off.status == .blocked)

        controller.isEnabled = true
        controller.isForeground = false
        let backgrounded = LiveLinkDiagnosticsEvaluator.gateStage(tracking: controller)
        #expect(backgrounded.status == .blocked)
    }

    // MARK: - Stage statuses

    @Test func networkStageStandsByWhileTheListenerIsClosed() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let stage = LiveLinkDiagnosticsEvaluator.networkStage(tracking: controller)
        #expect(stage.id == .network)
        #expect(stage.status == .standby, "listener not open yet — waiting on the gate, not broken")
    }

    @Test func decoderStageStandsByWithNoDatagrams() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let stage = LiveLinkDiagnosticsEvaluator.decoderStage(tracking: controller)
        #expect(stage.id == .decoder)
        #expect(stage.status == .standby)
        #expect(stage.headline.contains("No datagrams"))
    }

    @Test func makeStagesBuildsAllSevenInOrder() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let browser = BrowserViewModel()
        let stages = LiveLinkDiagnosticsEvaluator.makeStages(tracking: controller, viewModel: browser)

        #expect(stages.count == 7)
        #expect(stages.map(\.number) == [1, 2, 3, 4, 5, 6, 7])
        #expect(stages.map(\.id.rawValue)
            == ["gate", "network", "decoder", "pose", "rig", "renderer", "delivery"])
        // Every stage speaks plainly: a headline, at least one metric, and
        // honest values.
        for stage in stages {
            #expect(!stage.headline.isEmpty)
            #expect(!stage.metrics.isEmpty)
            for metric in stage.metrics {
                #expect(!metric.value.isEmpty)
            }
        }
    }

    // MARK: - Wire layout metadata

    @Test func wireLayoutTagsMatchDecodedPackets() throws {
        var channels = [Float](repeating: 0, count: FaceChannel.count)
        channels[FaceChannel.jawOpen.rawValue] = 0.3
        let packet = LiveLinkFacePacket(
            deviceID: "KWHYCEE-BENCH",
            subjectName: "Bench Sender",
            frameNumber: 120,
            subFrame: 0,
            frameRateNumerator: 30,
            frameRateDenominator: 1,
            values: channels
        )

        let decoded = try LiveLinkFacePacket.decodeWithLayout(packet.encoded())
        #expect(decoded.layout == .layoutB, "encoded() writes the modern length-prefixed layout")
        #expect(decoded.packet.deviceID == "KWHYCEE-BENCH")
        #expect(decoded.packet.frameNumber == 120)
        #expect(decoded.packet.frameRateNumerator == 30)
    }

    // MARK: - Sender clock honesty in the snapshot

    @Test func snapshotReportsUnmeasuredValuesAsNoData() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let browser = BrowserViewModel()

        let snapshot = LiveLinkDiagnosticsEvaluator.snapshot(tracking: controller, viewModel: browser)

        #expect(!snapshot.senderClockAnchored, "nothing received yet, so nothing anchored")
        #expect(snapshot.senderClockReanchors == 0)
        #expect(!snapshot.neutralBaselineCalibrated)
        #expect(snapshot.readingsPerSecond == 0)
        #expect(snapshot.lastSenderEndpoint == "no data")
        #expect(snapshot.lastPacketLayout == "no data")
        #expect(snapshot.lastSenderDeviceID == "no data")
        #expect(snapshot.peakChannelsSummary == "no data", "no tracking, no invented peak channels")
        #expect(snapshot.stages.count == 7)
        #expect(snapshot.lastProbeReport == nil)
        #expect(!snapshot.isBenchModeEnabled)
    }

    @Test func formattedReportIsHumanReadableAndHonest() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        let browser = BrowserViewModel()
        let report = LiveLinkDiagnosticsEvaluator.snapshot(tracking: controller, viewModel: browser)
            .formattedReport()

        #expect(report.contains("LIVE LINK & LIVING STILL DIAGNOSTICS"))
        #expect(report.contains("7-STAGE PIPELINE CHECKLIST"))
        #expect(report.contains("[STANDBY]"), "an idle system stands by, it does not fail")
        #expect(report.contains("anchored=false"), "the report never claims an unmeasured anchor")
        #expect(report.contains("no data"))
        #expect(!report.contains("Last End-to-End Probe"), "no probe has run, so no probe section")

        let stageLines = report.split(separator: "\n").filter { $0.contains("[STANDBY]") }
        #expect(stageLines.count >= 2, "gate and network both stand by on a fresh controller")
    }

    @Test func formattedReportIncludesProbeStepsWhenOneHasRun() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        controller.lastProbeReport = LiveLinkProbeReport(
            ranAt: Date(),
            passed: true,
            summary: "All 5 probe steps passed.",
            loopbackRttMs: 4.5,
            syntheticRenderMs: 6.2,
            syntheticJpegBytes: 84_000,
            frameServerPort: nil,
            steps: [
                LiveLinkProbeReport.Step(id: "gate", title: "Gate", passed: true, detail: "Bench mode holds the gate open."),
                LiveLinkProbeReport.Step(id: "loopback", title: "Loopback", passed: true, detail: "RTT 4.5 ms."),
                LiveLinkProbeReport.Step(id: "server", title: "Frame server", passed: false, warning: true, detail: "Frame server not running."),
            ]
        )

        let report = LiveLinkDiagnosticsEvaluator.snapshot(tracking: controller, viewModel: BrowserViewModel())
            .formattedReport()

        #expect(report.contains("LAST END-TO-END PROBE (PASS)"))
        #expect(report.contains("All 5 probe steps passed."))
        #expect(report.contains("RTT 4.5 ms."))
        #expect(report.contains("[FAIL] Frame server"), "a not-passed step reports FAIL even when it is only a warning")
    }

    @Test func probeStepDefaultsWarnFalse() {
        let step = LiveLinkProbeReport.Step(id: "render", title: "Render", passed: true, detail: "6.2 ms, 84000 B.")
        #expect(step.passed)
        #expect(!step.warning)
    }

    // MARK: - Runtime trace checks

    /// A harvested constraint-log row as the harvester builds it: the route
    /// JSON rides inside `fallbackReason` after the "route " tag.
    private static func logEntry(
        route: String, constraints: String, success: Bool, ms: Int?
    ) -> ConstraintLogEntry {
        ConstraintLogEntry(
            siteURL: "https://example.test/",
            requestedConstraints: constraints,
            negotiatedResult: success ? "{\"width\":1280}" : "error: NotReadableError",
            fallbackReason: "route {\"path\":\"\(route)\",\"a\":true}",
            wasSuccessful: success,
            durationMs: ms
        )
    }

    @Test func runtimeCheckRoutePathReadsHarvestedRows() {
        #expect(LiveLinkRuntimeCheck.routePath(in: "route {\"path\":\"served\",\"a\":true}") == "served")
        #expect(LiveLinkRuntimeCheck.routePath(in: "route {\"path\":\"native\",\"a\":false}") == "native")
        #expect(LiveLinkRuntimeCheck.routePath(in: "held | route {\"path\":\"native-audio\"} | 90ms") == "native-audio")
        #expect(LiveLinkRuntimeCheck.routePath(in: nil) == nil)
        #expect(LiveLinkRuntimeCheck.routePath(in: "no route here") == nil)
    }

    @Test func runtimeCheckHasVideoAskDistinguishesAudioPassThrough() {
        #expect(LiveLinkRuntimeCheck.hasVideoAsk("{\"video\":true,\"audio\":true}"))
        #expect(LiveLinkRuntimeCheck.hasVideoAsk("{\"video\":{\"width\":1920}}"))
        #expect(!LiveLinkRuntimeCheck.hasVideoAsk("{\"audio\":true}"))
        #expect(!LiveLinkRuntimeCheck.hasVideoAsk("{\"video\":false,\"audio\":true}"))
    }

    @Test func runtimeCheckNativePathPassesFailAndHonestNoData() {
        let served = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: 1300)
        let held = Self.logEntry(route: "held", constraints: "{\"video\":true}", success: false, ms: 1500)
        let leaked = Self.logEntry(route: "native", constraints: "{\"video\":true}", success: true, ms: nil)

        let pass = LiveLinkRuntimeCheck.nativePathAbsence(entries: [served, held], isProfileActive: true)
        #expect(pass.outcome == .pass)
        #expect(pass.detail.contains("zero reached the real camera"))

        let fail = LiveLinkRuntimeCheck.nativePathAbsence(entries: [leaked, served], isProfileActive: true)
        #expect(fail.outcome == .fail)
        #expect(fail.detail.contains("reached the real camera"))

        #expect(LiveLinkRuntimeCheck.nativePathAbsence(entries: [leaked], isProfileActive: false).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.nativePathAbsence(entries: [], isProfileActive: true).outcome == .noData)
        // Audio-only pass-through rows are by design and never a leak.
        let audioOnly = Self.logEntry(route: "native-audio", constraints: "{\"audio\":true}", success: true, ms: 90)
        #expect(LiveLinkRuntimeCheck.nativePathAbsence(entries: [audioOnly], isProfileActive: true).outcome == .noData)
    }

    @Test func runtimeCheckServedSpanHonorsTheHandoffBudget() {
        let inWindow = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: 1300)
        let fastEdge = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: 1100)
        let tooFast = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: 420)
        let tooSlow = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: 1900)

        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: [inWindow]).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: [fastEdge]).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: [tooFast, inWindow]).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: [tooSlow]).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: []).outcome == .noData)
        // A served row that never timed reads as no data, never a verdict.
        let untimed = Self.logEntry(route: "served", constraints: "{\"video\":true}", success: true, ms: nil)
        #expect(LiveLinkRuntimeCheck.servedGumSpan(entries: [untimed]).outcome == .noData)
    }

    @Test func runtimeCheckWatchdogReadsTracesAndCurrentHealth() {
        let healthyTick = "watchdog: feed=1 gum=1 enu=1 clk=1 live=1 frozen=0 idle=10ms"
        let droppedTick = "watchdog: feed=1 gum=1 enu=1 clk=1 live=0 frozen=0 idle=10ms"

        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [], currentDrop: nil).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [healthyTick], currentDrop: false).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [healthyTick], currentDrop: nil).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [droppedTick], currentDrop: nil).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [], currentDrop: true).outcome == .fail)
        // The most recent tick decides over history: a drop now fails a
        // previously clean tail.
        #expect(LiveLinkRuntimeCheck.watchdogLive(traceLines: [healthyTick], currentDrop: true).outcome == .fail)
    }

    @Test func runtimeCheckCadenceJudgesTheMeasurement() {
        #expect(LiveLinkRuntimeCheck.cadence(fromMeasurement: nil).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.cadence(fromMeasurement: "not json").outcome == .noData)
        #expect(LiveLinkRuntimeCheck.cadence(fromMeasurement: "{\"reason\":\"no-live-video\"}").outcome == .noData)
        #expect(LiveLinkRuntimeCheck.cadence(fromMeasurement: "{\"reason\":\"timeout\"}").outcome == .noData)

        let good = LiveLinkRuntimeCheck.cadence(fromMeasurement: "{\"frames\":89,\"mean\":33.4,\"min\":32.9,\"max\":35.1}")
        #expect(good.outcome == .pass)
        #expect(good.detail.contains("30 fps"))

        let slow = LiveLinkRuntimeCheck.cadence(fromMeasurement: "{\"frames\":72,\"mean\":41.7,\"min\":41.0,\"max\":42.4}")
        #expect(slow.outcome == .fail)

        let tooFew = LiveLinkRuntimeCheck.cadence(fromMeasurement: "{\"frames\":12,\"mean\":33.0,\"min\":32.0,\"max\":34.0}")
        #expect(tooFew.outcome == .noData, "a handful of frames is unproven, not a pass")
    }

    @Test func runtimeCheckReportSummaryIsHonest() {
        let allPass = LiveLinkRuntimeCheckReport(ranAt: Date(), checks: [
            LiveLinkRuntimeCheckReport.Check(id: "a", title: "A", outcome: .pass, detail: ""),
            LiveLinkRuntimeCheckReport.Check(id: "b", title: "B", outcome: .pass, detail: ""),
        ])
        #expect(allPass.passed)
        #expect(allPass.summary == "All 2 runtime checks passed.")

        let mixed = LiveLinkRuntimeCheckReport(ranAt: Date(), checks: [
            LiveLinkRuntimeCheckReport.Check(id: "a", title: "A", outcome: .pass, detail: ""),
            LiveLinkRuntimeCheckReport.Check(id: "b", title: "B", outcome: .fail, detail: ""),
            LiveLinkRuntimeCheckReport.Check(id: "c", title: "C", outcome: .noData, detail: ""),
        ])
        #expect(!mixed.passed)
        #expect(mixed.summary.contains("1 failed"))
        #expect(mixed.summary.contains("1 without data"))
    }

    @Test func formattedReportIncludesRuntimeCheckWhenOneHasRun() {
        let controller = FaceTrackingController(defaults: Self.freshDefaults())
        controller.lastRuntimeCheckReport = LiveLinkRuntimeCheckReport(ranAt: Date(), checks: [
            LiveLinkRuntimeCheckReport.Check(id: "native-path", title: "Native path absence", outcome: .pass, detail: "All 3 logged camera asks took the served or held path."),
            LiveLinkRuntimeCheckReport.Check(id: "rvfc-cadence", title: "rVFC cadence", outcome: .noData, detail: "No playing video on the open page."),
        ])

        let report = LiveLinkDiagnosticsEvaluator.snapshot(tracking: controller, viewModel: BrowserViewModel())
            .formattedReport()

        #expect(report.contains("LAST RUNTIME TRACE CHECK"))
        #expect(report.contains("[PASS] Native path absence"))
        #expect(report.contains("[NO DATA] rVFC cadence"))
        #expect(report.contains("without data"))
        #expect(report.contains("--- DELIVERY TIMING ---"))
        #expect(report.contains("Hidden-page survival: no data"))
    }

    @Test func screenLadderCheckJudgesTheSpread() {
        #expect(LiveLinkRuntimeCheck.screenLadder(fromMeasurement: nil).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.screenLadder(fromMeasurement: #"{"gaps":10,"onComb":1}"#).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.screenLadder(fromMeasurement: #"{"gaps":90,"onComb":11}"#).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.screenLadder(fromMeasurement: #"{"gaps":90,"onComb":80}"#).outcome == .fail)
    }

    @Test func hiddenSurvivalCheckJudgesTheResume() {
        #expect(LiveLinkRuntimeCheck.hiddenSurvival(fromMeasurement: #"{"frames":90}"#).outcome == .noData)
        #expect(LiveLinkRuntimeCheck.hiddenSurvival(fromMeasurement: #"{"hidden":{"ms":4000,"resume":60}}"#).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.hiddenSurvival(fromMeasurement: #"{"hidden":{"ms":4000,"resume":-1}}"#).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.hiddenSurvival(fromMeasurement: #"{"hidden":{"ms":4000,"resume":2400}}"#).outcome == .fail)
    }

    @Test func frameAgreementCheckCatchesAPerfectMediaClock() {
        let good = #"{"frames":90,"mean":33.4,"mtMean":33.6,"mtSd":2.1,"pfRising":true}"#
        let perfect = #"{"frames":90,"mean":33.4,"mtMean":33.333,"mtSd":0.0,"pfRising":true}"#
        let apart = #"{"frames":90,"mean":33.4,"mtMean":50.0,"mtSd":2.0,"pfRising":true}"#
        #expect(LiveLinkRuntimeCheck.frameDetailAgreement(fromMeasurement: good).outcome == .pass)
        #expect(LiveLinkRuntimeCheck.frameDetailAgreement(fromMeasurement: perfect).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.frameDetailAgreement(fromMeasurement: apart).outcome == .fail)
        #expect(LiveLinkRuntimeCheck.frameDetailAgreement(fromMeasurement: nil).outcome == .noData)
    }
}
