import Foundation

/// Holds every switch added by the device-matched media work, plus the pill's
/// parked position and the per-site prompt memory.
///
/// Nothing here reaches into the existing media delivery path. Callers read the
/// values and decide for themselves whether to act on them.
@Observable
@MainActor
final class MediaBehaviorStore {
    var settings: MediaBehaviorSettings {
        didSet {
            guard settings != oldValue else { return }
            persistSettings()
        }
    }

    var pillPlacement: PillPlacement {
        didSet {
            guard pillPlacement != oldValue else { return }
            persistPlacement()
        }
    }

    /// Hosts the user chose to stop asking about.
    private(set) var silencedHosts: Set<String> = []

    /// Hosts where the user asked for the picture to be held still.
    private(set) var frozenHosts: Set<String> = []

    /// Hosts that have already been granted a camera.
    ///
    /// A real phone remembers this per site: once granted, a reload shows the
    /// full named device list straight away, and a site that has never asked
    /// still sees the short nameless one.
    private(set) var grantedHosts: Set<String> = []

    /// Hosts that have been granted the microphone. Sound is a separate grant
    /// from the camera — a video-only request never opens it, and revoking one
    /// must not silently carry the other.
    private(set) var micGrantedHosts: Set<String> = []

    /// The real engine's own readings, seeded immediately from the phone's
    /// system version at launch and confirmed once the startup probe reports.
    private(set) var engineIdentity: EngineIdentity? = EngineIdentityProbe.latest ?? EngineIdentity.fallbackFromSystem()

    /// Active DeviceProfile from Setup, used to overlay scanned WebKit camera
    /// and microphone variations onto the reference sheet when present.
    var activeScannedProfile: DeviceProfile?

    /// The measured reference sheet, reconciled with the real engine and with
    /// the user's version choice applied.
    ///
    /// Reading it through here means the reconciliation owns the software story
    /// first and the user's choice is laid on top of a pairing the phone can
    /// actually run — the two can never produce an impossible combination.
    var audit: DeviceAuditProfile {
        DeviceAuditProfile.iPhone
            .reconciled(with: engineIdentity)
            .reconciled(withScannedProfile: activeScannedProfile)
            .withSafariVersion(settings.safariVersionOverride)
    }

    private let settingsKey = "media_behavior_settings_v1"
    private let placementKey = "media_pill_placement_v1"
    private let silencedKey = "media_prompt_silenced_hosts_v1"
    private let frozenKey = "media_motion_frozen_hosts_v1"
    private let grantedKey = "media_camera_granted_hosts_v1"
    private let micGrantedKey = "media_mic_granted_hosts_v1"
    private let identityKey = "media_identity_secret_v1"

    /// Stable for the life of this install.
    ///
    /// The page combines it with the site's own name, so every site gets its own
    /// device identifiers, the same site sees the same ones forever, and no two
    /// sites ever see a value in common.
    private(set) var identitySecret: String = ""

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(MediaBehaviorSettings.self, from: data) {
            var migrated = decoded
            migrated.normalizeSitePipelineDebug()
            settings = migrated
        } else {
            settings = .default
        }

        if let data = defaults.data(forKey: placementKey),
           let decoded = try? JSONDecoder().decode(PillPlacement.self, from: data) {
            pillPlacement = decoded
        } else {
            pillPlacement = .default
        }

        if let hosts = defaults.stringArray(forKey: silencedKey) {
            silencedHosts = Set(hosts)
        }

        if let hosts = defaults.stringArray(forKey: frozenKey) {
            frozenHosts = Set(hosts)
        }

        if let hosts = defaults.stringArray(forKey: grantedKey) {
            grantedHosts = Set(hosts)
        }

        if let hosts = defaults.stringArray(forKey: micGrantedKey) {
            micGrantedHosts = Set(hosts)
        }

        if let secret = defaults.string(forKey: identityKey), secret.count >= 32 {
            identitySecret = secret
        } else {
            regenerateIdentitySecret()
        }

        // The engine settles its own software story straight away, so the first
        // page this session ever opens already sees a pairing it can believe.
        EngineIdentityProbe.shared.request { [weak self] identity in
            if let identity {
                self?.engineIdentity = identity
            }
        }
    }

    // MARK: - Site root matching

    nonisolated private static let twoPartCountrySuffixes: Set<String> = [
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "asn.au", "id.au",
        "co.uk", "org.uk", "gov.uk", "ac.uk",
        "co.nz", "org.nz", "govt.nz",
        "com.br", "com.sg", "com.hk", "co.jp", "co.kr", "co.za", "co.in"
    ]

    /// Registrable site root so sibling subdomains of the same bank or IDV flow
    /// (e.g. `netbank.web.commbank.com.au` and `www.commbank.com.au`) share the
    /// same camera grant and prompt state.
    nonisolated static func siteRoot(_ rawHost: String) -> String {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return host }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        if twoPartCountrySuffixes.contains(lastTwo), parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return lastTwo
    }

    private static func containsSite(_ host: String, in set: Set<String>) -> Bool {
        if set.contains(host) { return true }
        let root = siteRoot(host)
        guard !root.isEmpty else { return false }
        return set.contains { siteRoot($0) == root }
    }

    private static func valueForSite(_ host: String, in map: [String: String]) -> String? {
        if let exact = map[host] { return exact }
        let root = siteRoot(host)
        guard !root.isEmpty else { return nil }
        return map.first { siteRoot($0.key) == root }?.value
    }

    // MARK: - Camera permission memory

    /// True when this site has already been granted a camera.
    func isCameraGranted(host: String?) -> Bool {
        guard let host, !host.isEmpty else { return false }
        return Self.containsSite(host, in: grantedHosts)
    }

    func markCameraGranted(host: String?) {
        guard let host, !host.isEmpty else { return }
        cameraAnswers[host] = "granted"
        guard !grantedHosts.contains(host) else { return }
        grantedHosts.insert(host)
        persistGranted()
    }

    /// True when this site has already been granted the microphone.
    func isMicrophoneGranted(host: String?) -> Bool {
        guard let host, !host.isEmpty else { return false }
        return Self.containsSite(host, in: micGrantedHosts)
    }

    func markMicrophoneGranted(host: String?) {
        guard let host, !host.isEmpty else { return }
        guard !micGrantedHosts.contains(host) else { return }
        micGrantedHosts.insert(host)
        persistGranted()
    }

    func clearGrantedHosts() {
        grantedHosts.removeAll()
        micGrantedHosts.removeAll()
        cameraAnswers.removeAll()
        persistGranted()
    }

    /// The hosts holding a camera or microphone grant, alphabetically —
    /// the list the Settings root shows.
    var grantedHostList: [String] {
        grantedHosts.union(micGrantedHosts).sorted()
    }

    /// Forgets one site's stored answers: its grants and its silences go,
    /// so the next visit is asked again from the start.
    func forgetHost(_ host: String) {
        let root = Self.siteRoot(host)
        grantedHosts = grantedHosts.filter { $0 != host && Self.siteRoot($0) != root }
        micGrantedHosts = micGrantedHosts.filter { $0 != host && Self.siteRoot($0) != root }
        silencedHosts = silencedHosts.filter { $0 != host && Self.siteRoot($0) != root }
        cameraAnswers = cameraAnswers.filter { $0.key != host && Self.siteRoot($0.key) != root }
        motionAnswers = motionAnswers.filter { $0.key != host && Self.siteRoot($0.key) != root }
        persistGranted()
        persistSilenced()
    }

    // MARK: - Motion permission memory

    /// This session's motion answers, one per site, Safari-style.
    ///
    /// Kept only as long as the app runs and never written to disk, exactly
    /// like Safari's own motion prompt: a fresh session asks again. A page
    /// never answered yet reads as nil and still goes through the
    /// ask-after-a-tap flow.
    private(set) var motionAnswers: [String: String] = [:]

    /// "granted" or "denied" once this site has been answered this session.
    func motionGrant(host: String?) -> String? {
        guard let host, !host.isEmpty else { return nil }
        return Self.valueForSite(host, in: motionAnswers)
    }

    func setMotionGrant(_ answer: String, host: String?) {
        guard let host, !host.isEmpty else { return }
        motionAnswers[host] = answer == "granted" ? "granted" : "denied"
    }

    /// This session's camera answers, one per site, like Safari's own prompt.
    private(set) var cameraAnswers: [String: String] = [:]

    func cameraGrant(host: String?) -> String? {
        guard let host, !host.isEmpty else { return nil }
        if let explicit = Self.valueForSite(host, in: cameraAnswers) {
            return explicit
        }
        if isCameraGranted(host: host) {
            return "granted"
        }
        return nil
    }

    func setCameraGrant(_ answer: String, host: String?) {
        guard let host, !host.isEmpty else { return }
        let normalized = answer == "granted" ? "granted" : "denied"
        cameraAnswers[host] = normalized
        if normalized == "granted" {
            markCameraGranted(host: host)
        }
    }

    func clearMotionGrants() {
        motionAnswers.removeAll()
    }

    // MARK: - Freeze memory

    /// True when this site's feed should hold the picture perfectly still.
    func isFrozen(host: String?) -> Bool {
        guard let host, !host.isEmpty else { return false }
        return Self.containsSite(host, in: frozenHosts)
    }

    func setFrozen(_ frozen: Bool, host: String?) {
        guard let host, !host.isEmpty else { return }
        if frozen {
            frozenHosts.insert(host)
        } else {
            let root = Self.siteRoot(host)
            frozenHosts = frozenHosts.filter { $0 != host && Self.siteRoot($0) != root }
        }
        persistFrozen()
    }

    func clearFrozenHosts() {
        frozenHosts.removeAll()
        persistFrozen()
    }

    // MARK: - Prompt memory

    func shouldPrompt(host: String?) -> Bool {
        guard let host, !host.isEmpty else { return true }
        return !Self.containsSite(host, in: silencedHosts)
    }

    func silence(host: String?) {
        guard let host, !host.isEmpty else { return }
        silencedHosts.insert(host)
        persistSilenced()
    }

    func unsilence(host: String) {
        silencedHosts.remove(host)
        persistSilenced()
    }

    func clearSilencedHosts() {
        silencedHosts.removeAll()
        persistSilenced()
    }

    // MARK: - Reset

    /// Returns every new switch to the pre-upgrade state in one action.
    func resetToPreUpgradeBehavior() {
        settings = .allOff
        pillPlacement = .default
        clearSilencedHosts()
        clearFrozenHosts()
        clearGrantedHosts()
    }

    func restoreShippedDefaults() {
        settings = .default
        pillPlacement = .default
    }

    /// First-launch state: shipped switches, default pill placement, every
    /// per-site memory emptied and a brand new identity secret, so a wiped
    /// install never shares identity with its past.
    func wipeAll() {
        settings = .default
        pillPlacement = .default
        clearSilencedHosts()
        clearFrozenHosts()
        clearGrantedHosts()
        regenerateIdentitySecret()
    }

    // MARK: - Persistence

    private func persistSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: settingsKey)
    }

    private func persistPlacement() {
        guard let data = try? JSONEncoder().encode(pillPlacement) else { return }
        UserDefaults.standard.set(data, forKey: placementKey)
    }

    private func persistSilenced() {
        UserDefaults.standard.set(Array(silencedHosts), forKey: silencedKey)
    }

    private func persistFrozen() {
        UserDefaults.standard.set(Array(frozenHosts), forKey: frozenKey)
    }

    private func persistGranted() {
        UserDefaults.standard.set(Array(grantedHosts), forKey: grantedKey)
        UserDefaults.standard.set(Array(micGrantedHosts), forKey: micGrantedKey)
    }

    private func regenerateIdentitySecret() {
        let generated = (0..<16)
            .map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }
            .joined()
        identitySecret = generated
        UserDefaults.standard.set(generated, forKey: identityKey)
    }
}
