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
        #expect((first?["b64"] as? String)?.isEmpty == false)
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
        #expect(script.contains("data:image/jpeg;base64"))
        #expect(!StillDelivery.mentionsFaceData(script))
    }
}
