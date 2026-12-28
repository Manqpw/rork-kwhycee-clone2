import Foundation
import Testing
@testable import FaceSwapLiveAppV3

@MainActor
struct FrameRelayTests {
    @Test func replyAdvancesOnlyWhenANewerFrameExists() {
        let relay = FrameRelay.shared
        relay.clear()
        #expect(relay.reply(after: 0) == nil)

        relay.publish(Data([0xFF, 0xD8, 0xFF]))
        let first = relay.reply(after: 0)
        #expect(first?["seq"] as? Int == 1)
        #expect((first?["bytes"] as? [Int])?.isEmpty == false)
        #expect(first?["b64"] == nil)
        #expect(relay.reply(after: 1) == nil)

        relay.publish(Data([0xFF, 0xD8, 0x00]))
        #expect(relay.reply(after: 1)?["seq"] as? Int == 2)
        relay.clear()
    }

    @Test func faceModeLongSideIs1280() {
        #expect(StillRetarget.maxLongSide == 1280)
        #expect(StillRetarget.documentLongSide == 1920)
        #expect(StillRetarget.documentLongSide >= 1600)
    }

    @Test func auditConcurrencyMatchesTheSafariBaseline() {
        #expect(DeviceAuditProfile.iPhone.web.hardwareConcurrency == 4)
    }

    @Test func attachScriptPrefersTheMessageBridge() {
        let script = StillDelivery.attachScript(port: 9)
        #expect(script.contains("kestrelFrame"))
        #expect(script.contains("s._kf"))
        #expect(script.contains("reply.bytes"))
        #expect(script.contains("new Uint8Array(raw)"))
        #expect(script.contains("image/jpeg"))
        #expect(script.contains("lay.bridgeBusy"))
        #expect(script.contains("setTimeout(pull,33)"))
        #expect(!script.contains("setInterval(pull,33)"))
        #expect(script.contains("kestrelFrame"))
        #expect(script.range(of: "handler.postMessage")!.lowerBound < script.range(of: "if(!9)return 'idle';")!.lowerBound)
        let waiting = StillDelivery.attachScript(port: 0)
        #expect(waiting.contains("if(!0)return 'idle';"))
        #expect(!StillDelivery.mentionsFaceData(script))
    }
}
