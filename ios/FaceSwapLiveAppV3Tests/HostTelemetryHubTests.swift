import Testing
@testable import FaceSwapLiveAppV3

@Suite struct HostTelemetryHubTests {
    @Test @MainActor func ringBufferCapsAt500() {
        let hub = HostTelemetryHub.shared
        let prior = hub.ring.count
        hub.applyPolicy(.linuxHarness)
        for i in 0..<600 {
            hub.record(.harness, code: "test", message: "fill \(i)")
        }
        #expect(hub.ring.count == 500)
        hub.applyPolicy(.production)
        _ = prior
    }

    @Test func diagnosticPolicyLinuxHarnessEnablesInspection() {
        let policy = BrowserDiagnosticPolicy.resolved(linuxHarnessEnabled: true, port: 8765)
        #expect(policy.allowWebInspection)
        #expect(policy.serveHostDiagnosticsHTTP)
        #expect(policy.hostDiagnosticsPort == 8765)
    }

    @Test func diagnosticPolicyProductionDisablesInspection() {
        let policy = BrowserDiagnosticPolicy.resolved(linuxHarnessEnabled: false, port: 8765)
        #expect(!policy.allowWebInspection)
        #expect(!policy.serveHostDiagnosticsHTTP)
    }
}