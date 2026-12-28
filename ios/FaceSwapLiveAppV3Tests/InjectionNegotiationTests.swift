import Foundation
import Testing
import UIKit
@testable import FaceSwapLiveAppV3

struct InjectionNegotiationTests {
    @Test func unpinnedAsksUseBaselineCameras() {
        let script = StyleSheetProvider.patchScript(stealth: .default)
        #expect(script.contains("Front Ultra Wide Camera"))
        #expect(script.contains("Back Dual Wide Camera"))
        #expect(script.contains("preferred=(want==='environment')?'Back Dual Wide Camera':'Front Ultra Wide Camera'"))
    }

    @Test func unsizedAsksUseBaselineShapes() {
        let script = StyleSheetProvider.patchScript(stealth: .default)
        #expect(script.contains("outW=480;outH=640;"))
        #expect(script.contains("outW=640;outH=480;"))
        #expect(!script.contains("outW=outH;outH=t;"))
    }

    @Test func rearSettingsIncludeTorchAndCapsOmitResizeMode() {
        let script = StyleSheetProvider.patchScript(stealth: .default)
        #expect(script.contains("out.torch=false"))
        #expect(!script.contains("out.resizeMode="))
        #expect(script.contains("max:4032"))
    }

    @Test func pinnedBaselineCamerasStaySelectable() {
        let labels = DeviceAuditProfile.iPhone.cameras.map(\.label)
        #expect(labels.contains("Front Ultra Wide Camera"))
        #expect(labels.contains("Front Camera"))
        #expect(labels.contains("Back Dual Wide Camera"))
        #expect(labels.contains("Back Ultra Wide Camera"))
        #expect(labels.contains("Back Camera"))
        #expect(DeviceAuditProfile.iPhone.defaultUserCamera?.label == "Front Ultra Wide Camera")
        #expect(DeviceAuditProfile.iPhone.defaultEnvironmentCamera?.label == "Back Dual Wide Camera")
        #expect(DeviceAuditProfile.iPhone.cameras.filter { $0.facingMode == "environment" }.allSatisfy(\.hasTorch))
    }

    @Test @MainActor func captureBankKeepsTheLatestSlotImage() {
        let bank = CaptureBank.shared
        bank.invalidate(facing: "front", slot: 0)
        let image = UIImage()
        bank.store(image, facing: "front", slot: 0)
        #expect(bank.image(facing: "front", slot: 0) === image)
        bank.invalidate(facing: "front", slot: 0)
        #expect(bank.image(facing: "front", slot: 0) == nil)
    }

    @Test @MainActor func staleGenerationCannotPublishAFrame() {
        let relay = FrameRelay.shared
        relay.clear()
        relay.publish(Data([0xFF, 0xD8, 0x01]), generation: 4)
        relay.publish(Data([0xFF, 0xD8, 0x02]), generation: 3)
        let reply = relay.reply(after: 0, generation: 4)
        #expect(reply?["seq"] as? Int == 1)
        #expect(relay.reply(after: 0, generation: 3) == nil)
        relay.clear()
    }

    @Test func openQueueAndHeldCanvasAreInThePatch() {
        let script = StyleSheetProvider.patchScript(stealth: .default)
        #expect(script.contains("s._openChain"))
        #expect(script.contains("s._openGen"))
        #expect(script.contains("s._heldFrame"))
    }
}
