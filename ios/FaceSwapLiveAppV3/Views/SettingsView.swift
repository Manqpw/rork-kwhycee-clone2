import SwiftUI
import WebKit

/// Device profiles and every diagnostics tool in one tab. Live Link has its
/// own tab, so nothing here repeats connection controls.
struct SettingsView: View {
    let profileManager: DeviceProfileManager
    let browserViewModel: BrowserViewModel

    @State private var libraryBytes: Int64 = 0
    @State private var webDataSiteCount: Int = 0

    private static let profilesAnchor = "settings.profiles"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        activeDeviceCard {
                            Haptics.tick()
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                                proxy.scrollTo(Self.profilesAnchor, anchor: .top)
                            }
                        }

                        ProfileListSection(profileManager: profileManager)
                            .id(Self.profilesAnchor)

                        sitePermissionsSection

                        VStack(alignment: .leading, spacing: 14) {
                            Text("Diagnostics")
                                .font(.title3.weight(.bold))
                            DiagnosticsView(viewModel: browserViewModel)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Settings")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Site permissions & storage

    /// Every site holding a stored answer, with a one-tap forget — the reset
    /// that used to live only in diagnostics, on the Settings root where the
    /// question actually comes up.
    private var sitePermissionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Site Permissions")
                .font(.title3.weight(.bold))

            VStack(spacing: 0) {
                let hosts = browserViewModel.behavior.grantedHostList
                if hosts.isEmpty {
                    Text("No site holds a camera or microphone grant yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                } else {
                    ForEach(hosts, id: \.self) { host in
                        HStack(spacing: 10) {
                            Image(systemName: "globe")
                                .font(.caption)
                                .foregroundStyle(.cyan)
                            Text(host)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(permissionChips(host))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Button {
                                Haptics.tick()
                                browserViewModel.behavior.forgetHost(host)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Forget \(host)")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        Divider().padding(.leading, 14)
                    }
                }

                storageReadout
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
        }
        .onAppear { refreshStorage() }
    }

    private var storageReadout: some View {
        HStack {
            Text("Storage")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(ByteCountFormatter.string(fromByteCount: libraryBytes, countStyle: .file)) media · \(webDataSiteCount) sites stored")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func permissionChips(_ host: String) -> String {
        var bits: [String] = []
        if browserViewModel.behavior.isCameraGranted(host: host) { bits.append("Camera") }
        if browserViewModel.behavior.isMicrophoneGranted(host: host) { bits.append("Mic") }
        return bits.isEmpty ? "Silenced prompts" : bits.joined(separator: " · ")
    }

    private func refreshStorage() {
        libraryBytes = browserViewModel.videoLibrary.videos
            .reduce(Int64(0)) { $0 + Int64($1.fileSizeBytes) }
        Task {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            let records = await WKWebsiteDataStore.default().dataRecords(ofTypes: types)
            webDataSiteCount = records.count
        }
    }

    // MARK: - Active device

    @ViewBuilder
    private func activeDeviceCard(onSwitch: @escaping () -> Void) -> some View {
        if let profile = profileManager.activeProfile {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.cyan)
                        .frame(width: 52, height: 52)
                        .background(
                            LinearGradient(colors: [.cyan.opacity(0.28), .blue.opacity(0.12)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .rect(cornerRadius: 14)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ACTIVE DEVICE")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                            .foregroundStyle(.cyan)
                        Text(profile.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text("\(profile.deviceHardware.modelName) · \(profile.deviceHardware.systemName) \(profile.deviceHardware.systemVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)

                    BatteryBadge()
                }

                HStack(spacing: 8) {
                    cameraChip("Front", profile.frontCamera)
                    cameraChip("Back", profile.cameras.first { $0.position == .back })
                }

                Button(action: onSwitch) {
                    Label("Switch profile", systemImage: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(profileManager.profiles.count < 2)
                .opacity(profileManager.profiles.count < 2 ? 0.5 : 1)
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(.cyan.opacity(0.22), lineWidth: 1)
            }
        }
    }

    private func cameraChip(_ title: String, _ camera: CameraDeviceSpec?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(camera.map { "\($0.maxWidth)×\($0.maxHeight) · \(Int($0.maxFrameRate)) fps" } ?? "—")
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 10))
    }
}

/// Battery readout beside the active device, because QA keeps running the
/// phone flat mid-capture: level, charge state, and a red tint under 20% —
/// the same threshold iOS uses for its own low-power colour.
struct BatteryBadge: View {
    @State private var level: Float = 0
    @State private var state: UIDevice.BatteryState = .unknown

    private var tint: Color {
        switch state {
        case .charging, .full: .green
        default: level < 0 ? .secondary : level <= 0.20 ? .red : (level <= 0.50 ? .orange : .green)
        }
    }

    private var glyph: String {
        switch state {
        case .charging: "battery.100percent.bolt"
        case .full: "battery.100percent"
        default: level > 0.75 ? "battery.100percent"
                 : level > 0.50 ? "battery.50percent"
                 : "battery.25percent"
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: glyph)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(level < 0 ? "--" : "\(Int((level * 100).rounded()))%")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.3), lineWidth: 0.8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            level = UIDevice.current.batteryLevel
            state = UIDevice.current.batteryState
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.batteryLevelDidChangeNotification
        )) { _ in
            level = UIDevice.current.batteryLevel
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.batteryStateDidChangeNotification
        )) { _ in
            state = UIDevice.current.batteryState
        }
    }

    private var accessibilityText: String {
        let percent = "\(Int((level * 100).rounded())) percent"
        switch state {
        case .charging: return "Battery \(percent), charging"
        case .full: return "Battery full"
        case .unplugged: return "Battery \(percent), on battery"
        case .unknown: return "Battery level unavailable"
        @unknown default: return "Battery \(percent)"
        }
    }
}
