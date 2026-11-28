import Foundation
import Testing
@testable import FaceSwapLiveAppV3

@MainActor
struct PictureGuardTests {

    private var js: String { StyleSheetProvider.patchScript }

    @Test func pageConstantsMatchTheAppSide() {
        #expect(js.contains("var PG_TICK=\(PictureGuard.tickMs),PG_GRACE=\(PictureGuard.graceMs),PG_STEP=\(PictureGuard.stepMs),PG_DARK=\(PictureGuard.darkLuma),"))
        let list = PictureGuard.steps.map { "'\($0)'" }.joined(separator: ",")
        #expect(js.contains("var PG_STEPS=[\(list)];"))
    }

    @Test func everySymptomIsDetectedInThePage() {
        for sym in PictureGuard.symptoms where sym != "detached" {
            #expect(js.contains("return '\(sym)';"), "missing symptom \(sym)")
        }
        #expect(js.contains("pgRun(lost[0],_pgOwn[r],'detached')"))
        #expect(js.contains("if(sym){pgRun(v,rec,sym);return;}"))
    }

    @Test func everyLadderStepHasAnAction() {
        for step in PictureGuard.steps {
            #expect(js.contains("case '\(step)':"), "missing step \(step)")
        }
    }

    @Test func handedOutStreamsAreGuarded() {
        #expect(js.contains("pgOwn(fin,st);"))
    }

    @Test func cooldownStopsLoops() {
        #expect(js.contains("PG_MAXRUNS=3,PG_COOL=20000"))
        #expect(js.contains("if(pg.busy||now<pg.coolUntil)return;"))
    }

    @Test func rememberedFixGoesFirst() {
        #expect(PictureGuard.preferredIndex(for: "a.com", in: ["a.com": "reattach"]) == 2)
        #expect(PictureGuard.preferredIndex(for: "b.com", in: ["a.com": "reattach"]) == -1)
        #expect(StyleSheetProvider.pictureGuardReadScript(preferredStep: 2).contains("s._pg.pref=2;"))
        #expect(js.contains("if(pg.pref>=0&&pg.pref<o.length){var p=o.splice(pg.pref,1)[0];o.unshift(p);}"))
    }

    @Test func parsesThePageReadout() {
        let raw = #"{"ev":[{"t":1700000000000,"sym":"black","steps":["clock","play"],"ok":"play","ms":610},{"t":1700000001000,"sym":"frozen","steps":["clock"],"ok":"","ms":2100}],"ex":1,"busy":0}"#
        let r = PictureGuard.parse(raw, site: "x.com")
        #expect(r?.events.count == 2)
        #expect(r?.events[0].fixedBy == "play")
        #expect(r?.events[1].fixedBy == nil)
        #expect(r?.exhausted == true)
        #expect(PictureGuard.parse("none", site: "x") == nil)
    }

    @Test func runtimeCheckVerdicts() {
        #expect(PictureGuard.check(events: []).outcome == .noData)
        let ok = PictureGuard.Event(at: Date(), site: "a", symptom: "black", stepsTried: ["clock"], fixedBy: "clock", recoveryMs: 300)
        var bad = ok; bad.fixedBy = nil
        #expect(PictureGuard.check(events: [ok]).outcome == .pass)
        #expect(PictureGuard.check(events: [ok, bad]).outcome == .fail)
    }

    @Test func rememberedFixSurvivesRelaunch() {
        let d = UserDefaults(suiteName: "pg-test-\(UUID().uuidString)")!
        PictureGuard.saveFixMemory(["a.com": "route", "b.com": "bogus"], d)
        let back = PictureGuard.loadFixMemory(d)
        #expect(back == ["a.com": "route"])
        #expect(PictureGuard.preferredIndex(for: "a.com", in: back) == 4)
    }

    @Test func noGiveawayWords() {
        for w in ["jawOpen", "LiveLink", "blendShape", "FaceTracking", "Face points", "couldntMap"] {
            #expect(!js.contains(w))
        }
    }
}
