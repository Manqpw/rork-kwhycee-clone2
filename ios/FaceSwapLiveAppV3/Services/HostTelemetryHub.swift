import Foundation
import MetricKit
import OSLog
import UIKit

/// Single-line JSON events for Linux `syslog live` filtering and HTTP export.
nonisolated struct HostTelemetryEvent: Codable, Sendable, Identifiable, Equatable {
    var id: UUID
    var t: String
    var cat: String
    var code: String
    var msg: String
    var fields: [String: String]?

    init(
        category: HostTelemetryCategory,
        code: String,
        message: String,
        fields: [String: String]? = nil,
        date: Date = Date()
    ) {
        id = UUID()
        t = HostTelemetryHub.iso8601.string(from: date)
        cat = category.rawValue
        self.code = code
        msg = message
        self.fields = fields
    }
}

nonisolated enum HostTelemetryCategory: String, Codable, Sendable {
    case lifecycle
    case camera
    case web
    case bridge
    case native
    case metric
    case harness
}

/// Dual-plane telemetry: `os.Logger` + signposts for Instruments (Profile builds),
/// ring buffer for LAN HTTP export. Safe on TestFlight (no `get-task-allow` needed).
@MainActor
final class HostTelemetryHub: NSObject, MXMetricManagerSubscriber {
    static let shared = HostTelemetryHub()

    static let logSubsystem = "app.rork.kwhyceelive"
    static let signpostSubsystem = "app.rork.kwhyceelive.telemetry"

    nonisolated(unsafe) static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let logger = Logger(subsystem: logSubsystem, category: "host")
    private let signposter = OSSignposter(subsystem: signpostSubsystem, category: "interval")

    private let ringCapacity = 500
    private(set) var ring: [HostTelemetryEvent] = []

    private(set) var policy: BrowserDiagnosticPolicy = .production
    private var httpServer: HostDiagnosticsHTTPServer?
    private var statusProvider: (() -> [String: String])?
    private var controlHandler: ((HostHTTPControlOp, [String: String]) async -> [String: String])?
    private var observers: [NSObjectProtocol] = []

    private override init() {
        super.init()
        MXMetricManager.shared.add(self)
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.record(.lifecycle, code: "memory_warning", message: "Memory warning")
            }
        })
        observers.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.record(
                    .lifecycle,
                    code: "thermal",
                    message: "Thermal state changed",
                    fields: ["thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"]
                )
            }
        })
    }

    func registerStatusProvider(_ provider: @escaping () -> [String: String]) {
        statusProvider = provider
    }

    func registerControlHandler(
        _ handler: @escaping (HostHTTPControlOp, [String: String]) async -> [String: String]
    ) {
        controlHandler = handler
    }

    func applyPolicy(_ policy: BrowserDiagnosticPolicy) {
        self.policy = policy
        if policy.serveHostDiagnosticsHTTP {
            let server = httpServer ?? HostDiagnosticsHTTPServer(hub: self)
            httpServer = server
            server.start(port: policy.hostDiagnosticsPort)
        } else {
            httpServer?.stop()
        }
        record(
            .harness,
            code: "policy",
            message: "Host diagnostics policy applied",
            fields: [
                "inspect": policy.allowWebInspection ? "1" : "0",
                "http": policy.serveHostDiagnosticsHTTP ? "1" : "0",
                "port": "\(policy.hostDiagnosticsPort)",
                "files": policy.persistHostFiles ? "1" : "0",
            ]
        )
        persistIfNeeded()
    }

    func record(
        _ category: HostTelemetryCategory,
        code: String,
        message: String,
        fields: [String: String]? = nil
    ) {
        let event = HostTelemetryEvent(category: category, code: code, message: message, fields: fields)
        if policy.retainRingBuffer {
            ring.append(event)
            if ring.count > ringCapacity {
                ring.removeFirst(ring.count - ringCapacity)
            }
        }
        if policy.emitUnifiedLog {
            if let fields, !fields.isEmpty {
                logger.info("[\(category.rawValue, privacy: .public):\(code, privacy: .public)] \(message, privacy: .public) \(fields.description, privacy: .public)")
            } else {
                logger.info("[\(category.rawValue, privacy: .public):\(code, privacy: .public)] \(message, privacy: .public)")
            }
        }
        persistIfNeeded()
    }

    private var openIntervals: [OSSignpostID: OSSignpostIntervalState] = [:]

    func beginInterval(_ name: StaticString, id: OSSignpostID) {
        openIntervals[id] = signposter.beginInterval(name, id: id)
    }

    func endInterval(_ name: StaticString, id: OSSignpostID) {
        if let state = openIntervals.removeValue(forKey: id) {
            signposter.endInterval(name, state)
        }
    }

    func makeSignpostID() -> OSSignpostID {
        signposter.makeSignpostID()
    }

    func snapshotStatus(extra: [String: String] = [:]) -> [String: String] {
        var status: [String: String] = [
            "bundle": Bundle.main.bundleIdentifier ?? "",
            "appVersion": HostTelemetryHub.appVersion,
            "os": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)",
            "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled ? "1" : "0",
            "ringCount": "\(ring.count)",
            "inspect": policy.allowWebInspection ? "1" : "0",
            "http": policy.serveHostDiagnosticsHTTP ? "1" : "0",
            "port": "\(policy.hostDiagnosticsPort)",
        ]
        for (k, v) in CameraArbiter.shared.telemetrySnapshot() { status[k] = v }
        if let provided = statusProvider?() {
            for (k, v) in provided { status[k] = v }
        }
        for (k, v) in extra { status[k] = v }
        return status
    }

    func exportRingJSONL() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return ring.compactMap { event -> String? in
            guard let data = try? encoder.encode(event) else { return nil }
            return String(data: data, encoding: .utf8)
        }.joined(separator: "\n")
    }

    func exportRingJSON() -> Data? {
        try? JSONEncoder().encode(ring)
    }

    func events(limit: Int?) -> [HostTelemetryEvent] {
        guard let limit, limit > 0, limit < ring.count else { return ring }
        return Array(ring.suffix(limit))
    }

    func runControl(_ op: HostHTTPControlOp, args: [String: String]) async -> [String: String] {
        guard policy.serveHostDiagnosticsHTTP else {
            return ["ok": "0", "error": "harness_off"]
        }
        guard let controlHandler else {
            return ["ok": "0", "error": "no_target"]
        }
        record(.harness, code: "control", message: "Host control", fields: ["op": op.rawValue])
        return await controlHandler(op, args)
    }

    func resetRingForTests() {
        ring.removeAll()
    }

    private func persistIfNeeded() {
        guard policy.persistHostFiles else { return }
        HostFileSink.writeEventsJSONL(exportRingJSONL() + "\n")
        if let data = try? JSONSerialization.data(withJSONObject: snapshotStatus(), options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            HostFileSink.writeStatusJSON(text + "\n")
        }
    }

    // MARK: - MetricKit

    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        Task { @MainActor in
            for payload in payloads {
                let json = payload.jsonRepresentation()
                if self.policy.persistHostFiles {
                    HostFileSink.writeMetricKit(kind: "mx-metric", json: json)
                }
                let preview = String(data: json.prefix(512), encoding: .utf8) ?? "\(json.count) bytes"
                record(.metric, code: "mx_metric", message: "MetricKit payload", fields: ["preview": preview])
            }
        }
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        Task { @MainActor in
            for payload in payloads {
                let json = payload.jsonRepresentation()
                if self.policy.persistHostFiles {
                    HostFileSink.writeMetricKit(kind: "mx-diagnostic", json: json)
                }
                let preview = String(data: json.prefix(512), encoding: .utf8) ?? "\(json.count) bytes"
                record(.metric, code: "mx_diagnostic", message: "MetricKit diagnostic", fields: ["preview": preview])
            }
        }
    }

    static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
