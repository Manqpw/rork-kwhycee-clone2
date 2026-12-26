import Foundation

/// Writes harness artifacts into Documents so a USB-tethered Linux host can
/// pull them with `pymobiledevice3 apps pull` even when LAN HTTP is blocked.
enum HostFileSink {
    static let folderName = "kestrel-host"

    static var directoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent(folderName, isDirectory: true)
    }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    static func writeEventsJSONL(_ text: String) {
        ensureDirectory()
        let url = directoryURL.appendingPathComponent("events.jsonl")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func writeStatusJSON(_ text: String) {
        ensureDirectory()
        let url = directoryURL.appendingPathComponent("status.json")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func writeMetricKit(kind: String, json: Data) {
        ensureDirectory()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = directoryURL.appendingPathComponent("\(kind)-\(stamp).json")
        try? json.write(to: url, options: .atomic)
    }
}
