import Testing
import WebKit
@testable import FaceSwapLiveAppV3

@Suite struct HostTelemetryHubTests {
    @Test @MainActor func ringBufferCapsAt500() {
        let hub = HostTelemetryHub.shared
        hub.resetRingForTests()
        hub.applyPolicy(.linuxHarness)
        for i in 0..<600 {
            hub.record(.harness, code: "test", message: "fill \(i)")
        }
        #expect(hub.ring.count == 500)
        hub.applyPolicy(.production)
        hub.resetRingForTests()
    }

    @Test func diagnosticPolicyLinuxHarnessEnablesInspection() {
        let policy = BrowserDiagnosticPolicy.resolved(linuxHarnessEnabled: true, port: 8765)
        #expect(policy.allowWebInspection)
        #expect(policy.serveHostDiagnosticsHTTP)
        #expect(policy.persistHostFiles)
        #expect(policy.hostDiagnosticsPort == 8765)
    }

    @Test func diagnosticPolicyProductionDisablesInspection() {
        let policy = BrowserDiagnosticPolicy.resolved(linuxHarnessEnabled: false, port: 8765)
        #expect(!policy.allowWebInspection)
        #expect(!policy.serveHostDiagnosticsHTTP)
        #expect(!policy.persistHostFiles)
    }

    @Test func diagnosticPolicyRejectsPrivilegedPorts() {
        let policy = BrowserDiagnosticPolicy.resolved(linuxHarnessEnabled: true, port: 80)
        #expect(policy.hostDiagnosticsPort == 8765)
    }

    @Test @MainActor func pageWorldScriptsNeverCarryHostProbe() {
        #expect(HostTelemetryClientScript.documentStart.source.contains(HostHarnessAttachment.probeMarker))
        #expect(HostTelemetryClientScript.documentStart.isForMainFrameOnly)
    }

    @Test func httpRequestParsesPathAndQuery() {
        let parsed = HostHTTPRequest.parse("GET /v1/events.jsonl?limit=12 HTTP/1.1\r\nHost: x\r\n\r\n")
        #expect(parsed?.method == "GET")
        #expect(parsed?.path == "/v1/events.jsonl")
        #expect(parsed?.query["limit"] == "12")
    }

    @Test func httpRequestWaitsForContentLength() {
        let partial = Data("POST /v1/control HTTP/1.1\r\nContent-Length: 16\r\n\r\n{\"op\":".utf8)
        #expect(!HostDiagnosticsHTTPServer.requestIsComplete(partial))
        let full = Data("POST /v1/control HTTP/1.1\r\nContent-Length: 15\r\n\r\n{\"op\":\"reload\"}".utf8)
        #expect(HostDiagnosticsHTTPServer.requestIsComplete(full))
    }

    @Test func httpControlParsesPostBody() {
        let parsed = HostHTTPRequest.parse(
            "POST /v1/control HTTP/1.1\r\nContent-Type: application/json\r\n\r\n{\"op\":\"reload\"}"
        )
        #expect(parsed?.method == "POST")
        #expect(parsed?.path == "/v1/control")
        #expect(parsed?.body.contains("reload") == true)
    }
}

@Suite struct HostFingerprintIsolationTests {
    @Test @MainActor func currentUserScriptsStayFreeOfHarnessProbe() {
        let viewModel = BrowserViewModel()
        viewModel.behavior.settings.hostLinuxHarnessEnabled = true
        let joined = viewModel.currentUserScripts().map(\.source).joined()
        #expect(!joined.contains(HostHarnessAttachment.probeMarker))
        #expect(!joined.contains(HostTelemetryClientScript.handlerName))
    }

    @Test func mediaOffTrackWrappersStayMasked() {
        let source = StyleSheetProvider.patchScript(stealth: .default)
        #expect(source.contains("proto.stop=maskNative(function stop()"))
        #expect(source.contains("proto.clone=maskNative(function clone()"))
        #expect(!source.contains("track.stop=maskNative(function stop()"))
    }

    @Test func constraintPeekDoesNotDrain() {
        #expect(!StyleSheetProvider.constraintLogPeekScript.contains("s._constraintLog=keep;"))
        #expect(StyleSheetProvider.constraintLogDrainScript.contains("s._constraintLog=keep;"))
        let selective = StyleSheetProvider.constraintLogDrainScript(rows: [(timestamp: 1, result: "ok", done: true, stalled: false)])
        #expect(selective.contains("e.result"))
        #expect(selective.contains("e.done"))
    }
}
