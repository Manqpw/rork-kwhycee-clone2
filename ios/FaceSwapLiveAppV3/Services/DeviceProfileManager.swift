import Foundation
import os

@Observable
@MainActor
final class DeviceProfileManager {
    var profiles: [DeviceProfile] = []
    var activeProfileID: UUID?

    var activeProfile: DeviceProfile? {
        guard let id = activeProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    var hasActiveProfile: Bool { activeProfile != nil }

    private static let profilesKey = "device_profiles_v1"
    private static let activeProfileKey = "active_profile_id_v1"
    /// Where an undecodable profile blob is parked instead of being thrown away.
    private static let corruptProfilesKey = profilesKey + ".corrupt"
    private static let log = Logger(subsystem: "app.rork.kwhycee", category: "profiles")

    /// Injectable so tests can use a suite-named store instead of `.standard`.
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadProfiles()
        if Self.testShortcutRequested(ProcessInfo.processInfo.arguments) {
            seedTestProfileIfNeeded()
        }
    }

    // MARK: - Testing-only shortcut

    /// Launch argument that skips the device scan for automated simulator
    /// testing. Nothing in the app passes it; real launches never see it.
    nonisolated static let testShortcutArgument = "-uiTestDefaultProfile"

    nonisolated static func testShortcutRequested(_ arguments: [String]) -> Bool {
        arguments.contains("-uiTestDefaultProfile")
    }

    /// Adds and selects a basic "Test Device" profile when none is active.
    func seedTestProfileIfNeeded() {
        guard !hasActiveProfile else { return }
        if let first = profiles.first {
            selectProfile(first)
        } else {
            addProfile(Self.testProfile())
        }
    }

    static func testProfile() -> DeviceProfile {
        DeviceProfile(
            name: "Test Device",
            deviceHardware: DeviceHardwareSpec(
                modelName: "iPhone", modelIdentifier: "iPhone17,1",
                systemName: "iOS", systemVersion: "18.0",
                processorCount: 6, physicalMemoryGB: 8,
                screenNativeBounds: "1179x2556", screenScale: 3, screenNativeScale: 3,
                identifierForVendor: nil
            ),
            cameras: [],
            webFingerprint: WebFingerprintSpec(
                userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                platform: "iPhone", language: "en-US", languages: ["en-US"],
                hardwareConcurrency: 4, deviceMemory: 8, maxTouchPoints: 5,
                screenWidth: 393, screenHeight: 852, screenColorDepth: 24,
                devicePixelRatio: 3, timezoneOffset: 0, timezone: "UTC",
                doNotTrack: nil, vendor: "Apple Computer, Inc.",
                rendererInfo: "Apple GPU", vendorInfo: "Apple Inc.", webglVersion: "WebGL 1.0"
            )
        )
    }

    func addProfile(_ profile: DeviceProfile) {
        profiles.append(profile)
        activeProfileID = profile.id
        saveProfiles()
    }

    func deleteProfile(_ profile: DeviceProfile) {
        profiles.removeAll { $0.id == profile.id }
        if activeProfileID == profile.id {
            activeProfileID = profiles.first?.id
        }
        saveProfiles()
    }

    func selectProfile(_ profile: DeviceProfile) {
        activeProfileID = profile.id
        saveProfiles()
    }

    func updateProfile(_ profile: DeviceProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
            saveProfiles()
        }
    }

    /// Empties every stored profile and forgets the active selection.
    func wipeAll() {
        profiles = []
        activeProfileID = nil
        defaults.removeObject(forKey: Self.profilesKey)
        defaults.removeObject(forKey: Self.activeProfileKey)
        defaults.removeObject(forKey: Self.corruptProfilesKey)
    }

    private func loadProfiles() {
        if let data = defaults.data(forKey: Self.profilesKey) {
            do {
                profiles = try JSONDecoder().decode([DeviceProfile].self, from: data)
                    .map(DeviceProfile.sanitized)
            } catch {
                // Keep the bytes so nothing is lost; the next save overwrites
                // the live key with whatever decodes today.
                Self.log.error("Stored profiles failed to decode (\(data.count) bytes): \(error.localizedDescription, privacy: .public)")
                defaults.set(data, forKey: Self.corruptProfilesKey)
            }
        }
        if let idStr = defaults.string(forKey: Self.activeProfileKey),
           let id = UUID(uuidString: idStr),
           profiles.contains(where: { $0.id == id }) {
            activeProfileID = id
        } else {
            activeProfileID = profiles.first?.id
        }
    }

    /// The single persistence path: every mutation ends here.
    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.profilesKey)
        }
        if let id = activeProfileID {
            defaults.set(id.uuidString, forKey: Self.activeProfileKey)
        } else {
            defaults.removeObject(forKey: Self.activeProfileKey)
        }
    }
}
