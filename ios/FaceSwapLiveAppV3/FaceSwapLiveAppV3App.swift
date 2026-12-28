import SwiftUI

@main
struct FaceSwapLiveAppV3App: App {
    init() {
        Task { @MainActor in
            HostTelemetryHub.shared.record(.lifecycle, code: "cold_start", message: "Application did finish launching")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
