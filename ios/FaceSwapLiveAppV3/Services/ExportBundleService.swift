import Darwin
import Foundation
import UIKit

/// Debug-bundle timestamps are written as ISO-8601 text with fractional
/// seconds, so an exported bundle reads the same in a text editor and a
/// script. The old 2001-epoch doubles needed decoding before they meant
/// anything to a human.
nonisolated enum BundleDates {
    /// Documented thread-safe, and encoding runs off the main actor inside
    /// JSONEncoder's custom date strategy.
    nonisolated(unsafe) static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// DateFormatter is not thread-safe, so this one stays main-actor only —
    /// the export path and the file name both build on the main actor.
    @MainActor static let readable: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        return formatter
    }()
}

@Observable
@MainActor
final class ExportBundleService {
    var isExporting: Bool = false
    var lastExportURL: URL?

    func exportBundle(
        profile: DeviceProfile?,
        constraintLogs: [ConstraintLogEntry],
        siteHistory: [SiteHistoryEntry],
        sessionDiagnostics: String,
        mediaMetadata: String,
        fingerprintResults: String,
        pipelineEvents: [PipelineEvent] = [],
        pipelineTraces: [PipelineEvent] = [],
        liveLinkSnapshot: LiveLinkDiagnosticsSnapshot? = nil,
        injectionTimeline: [InjectionStageEvent] = [],
        hostTelemetry: [HostTelemetryEvent] = []
    ) async -> URL? {
        isExporting = true

        let profileString: String
        if let profile {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(BundleDates.iso8601.string(from: date))
            }
            if let data = try? encoder.encode(profile) {
                profileString = String(data: data, encoding: .utf8) ?? "No profile"
            } else {
                profileString = "No profile"
            }
        } else {
            profileString = "No profile"
        }

        let now = Date()
        let bundle = DebugBundle(
            exportDate: now,
            exportDateText: BundleDates.readable.string(from: now),
            appVersion: Self.appVersionText,
            osVersion: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            deviceModel: Self.machineModel(),
            deviceProfile: profileString,
            sessionDiagnostics: sessionDiagnostics,
            constraintLogs: constraintLogs,
            mediaMetadata: mediaMetadata,
            fingerprintResults: fingerprintResults,
            siteHistory: siteHistory,
            pipelineEvents: pipelineEvents,
            pipelineTraces: pipelineTraces,
            liveLinkSnapshot: liveLinkSnapshot,
            injectionTimeline: injectionTimeline,
            hostTelemetry: hostTelemetry.isEmpty ? nil : hostTelemetry
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BundleDates.iso8601.string(from: date))
        }

        guard let data = try? encoder.encode(bundle) else {
            isExporting = false
            return nil
        }

        let fileName = "debug_bundle_\(BundleDates.readable.string(from: now).replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ":", with: "-")).json"
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        do {
            try data.write(to: fileURL)
            lastExportURL = fileURL
        } catch {
            isExporting = false
            return nil
        }

        isExporting = false
        return fileURL
    }

    func shareURL() -> URL? {
        guard let url = lastExportURL,
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    // MARK: - Bundle metadata

    private static var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// The hardware identifier (e.g. `iPhone18,3`), read straight from the
    /// kernel rather than invented from the marketing name.
    private static func machineModel() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in
            String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
        }
    }
}
