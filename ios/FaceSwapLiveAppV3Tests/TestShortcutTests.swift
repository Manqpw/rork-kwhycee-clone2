import Foundation
import Testing
@testable import FaceSwapLiveAppV3

@MainActor
struct TestShortcutTests {
    @Test func shortcutOnlyWithItsLaunchArgument() {
        #expect(!DeviceProfileManager.testShortcutRequested(["app"]))
        #expect(DeviceProfileManager.testShortcutRequested(["app", "-uiTestDefaultProfile"]))
    }

    @Test func seedingCreatesAndSelectsOneProfile() {
        let d = UserDefaults(suiteName: "shortcut-\(UUID().uuidString)")!
        let m = DeviceProfileManager(defaults: d)
        #expect(!m.hasActiveProfile)
        m.seedTestProfileIfNeeded()
        m.seedTestProfileIfNeeded()
        #expect(m.hasActiveProfile)
        #expect(m.profiles.count == 1)
    }
}
