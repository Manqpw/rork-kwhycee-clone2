import Foundation
import Testing
@testable import FaceSwapLiveAppV3

/// Profiles are the one thing the user cannot rebuild quickly, so the store
/// must bring the selected profile back after a relaunch and must never lose
/// a stored blob just because it stopped decoding.
@MainActor
struct DeviceProfileManagerTests {
    /// A throwaway store so nothing here touches the app's real defaults.
    private static func freshDefaults() -> UserDefaults {
        let name = "DeviceProfileManagerTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static func profile(named name: String) -> DeviceProfile {
        DeviceProfile(
            name: name,
            deviceHardware: DeviceHardwareSpec(
                modelName: "iPhone",
                modelIdentifier: "iPhone17,1",
                systemName: "iOS",
                systemVersion: "18.0",
                processorCount: 6,
                physicalMemoryGB: 8,
                screenNativeBounds: "1179x2556",
                screenScale: 3,
                screenNativeScale: 3,
                identifierForVendor: nil
            ),
            cameras: [],
            webFingerprint: WebFingerprintSpec(
                userAgent: "ua",
                platform: "iPhone",
                language: "en-US",
                languages: ["en-US"],
                hardwareConcurrency: 6,
                deviceMemory: 8,
                maxTouchPoints: 5,
                screenWidth: 393,
                screenHeight: 852,
                screenColorDepth: 24,
                devicePixelRatio: 3,
                timezoneOffset: 0,
                timezone: "UTC",
                doNotTrack: nil,
                vendor: "Apple Computer, Inc.",
                rendererInfo: "Apple GPU",
                vendorInfo: "Apple Inc.",
                webglVersion: "WebGL 1.0"
            )
        )
    }

    @Test func selectingAProfileSurvivesARelaunch() {
        let defaults = Self.freshDefaults()
        let first = Self.profile(named: "First")
        let second = Self.profile(named: "Second")

        let manager = DeviceProfileManager(defaults: defaults)
        manager.addProfile(first)
        manager.addProfile(second)
        manager.selectProfile(first)
        #expect(manager.activeProfileID == first.id)

        let relaunched = DeviceProfileManager(defaults: defaults)
        #expect(relaunched.profiles.map(\.id) == [first.id, second.id])
        #expect(relaunched.activeProfileID == first.id)
    }

    @Test func deletingTheLastProfileClearsTheActiveSelection() {
        let defaults = Self.freshDefaults()
        let only = Self.profile(named: "Only")

        let manager = DeviceProfileManager(defaults: defaults)
        manager.addProfile(only)
        manager.deleteProfile(only)
        #expect(manager.activeProfileID == nil)

        let relaunched = DeviceProfileManager(defaults: defaults)
        #expect(relaunched.profiles.isEmpty)
        #expect(relaunched.activeProfileID == nil)
        #expect(defaults.string(forKey: "active_profile_id_v1") == nil)
    }

    @Test func aCorruptBlobIsKeptAsideInsteadOfDropped() {
        let defaults = Self.freshDefaults()
        let garbage = Data("not json".utf8)
        defaults.set(garbage, forKey: "device_profiles_v1")

        let manager = DeviceProfileManager(defaults: defaults)
        #expect(manager.profiles.isEmpty)
        #expect(defaults.data(forKey: "device_profiles_v1.corrupt") == garbage)

        // The next save writes a clean list and leaves the backup alone.
        manager.addProfile(Self.profile(named: "Fresh"))
        #expect(defaults.data(forKey: "device_profiles_v1.corrupt") == garbage)
        let relaunched = DeviceProfileManager(defaults: defaults)
        #expect(relaunched.profiles.count == 1)
    }

    @Test func unknownCameraPositionDecodesAsUnspecified() throws {
        let json = Data(#"["front","back","sideways"]"#.utf8)
        let decoded = try JSONDecoder().decode([CameraPosition].self, from: json)
        #expect(decoded == [.front, .back, .unspecified])

        let encoded = try JSONEncoder().encode(decoded)
        #expect(String(decoding: encoded, as: UTF8.self) == #"["front","back","unspecified"]"#)
    }
}
