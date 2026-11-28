import Foundation

/// The in-page picture guard's vocabulary, shared by the app side and tests.
///
/// The page watches every video box showing our stream about four times a
/// second and, on any failure, runs the recovery ladder itself. The app reads
/// the outcome on its heartbeat, remembers which step fixed each site (so it
/// goes first next time), and owns the one step the page cannot: a reload.
nonisolated enum PictureGuard {

    /// Ladder order, gentlest first. Must match `PG_STEPS` in the page script.
    static let steps = ["clock", "play", "reattach", "source", "route", "surface", "resend"]

    /// Every symptom the page can report.
    static let symptoms = ["black", "frozen", "empty", "paused", "detached", "ended", "nostart"]

    /// Page constants, locked by tests against the script.
    static let tickMs = 250
    static let graceMs = 1800
    static let stepMs = 300
    static let darkLuma = 8

    static func stepTitle(_ step: String) -> String {
        switch step {
        case "clock": return "Restart picture clock"
        case "play": return "Play the video box again"
        case "reattach": return "Reconnect the box to the feed"
        case "source": return "Refresh the source picture"
        case "route": return "Switch connection route"
        case "surface": return "Rebuild drawing surface"
        case "resend": return "Fully re-send the feed"
        case "reload": return "Quiet page reload"
        default: return step
        }
    }

    static func symptomTitle(_ symptom: String) -> String {
        switch symptom {
        case "black": return "black picture"
        case "frozen": return "frozen picture"
        case "empty": return "zero-size picture"
        case "paused": return "video box paused"
        case "detached": return "video box detached"
        case "ended": return "feed ended"
        case "nostart": return "never started"
        default: return symptom
        }
    }

    /// One detected failure and how it ended.
    nonisolated struct Event: Codable, Sendable, Equatable, Identifiable {
        var id = UUID()
        var at: Date
        var site: String
        var symptom: String
        var stepsTried: [String]
        /// The step that brought picture back; nil when every step failed.
        var fixedBy: String?
        var recoveryMs: Int

        var recovered: Bool { fixedBy != nil }

        var line: String {
            let time = at.formatted(date: .omitted, time: .standard)
            let tried = stepsTried.map(PictureGuard.stepTitle).joined(separator: " → ")
            if let fixedBy {
                return "\(time) \(site): \(PictureGuard.symptomTitle(symptom)) — fixed by \"\(PictureGuard.stepTitle(fixedBy))\" in \(recoveryMs) ms (tried: \(tried))"
            }
            return "\(time) \(site): \(PictureGuard.symptomTitle(symptom)) — NOT recovered after \(recoveryMs) ms (tried: \(tried))"
        }
    }

    /// The page's read-out.
    nonisolated struct Readout: Sendable, Equatable {
        var events: [Event]
        var exhausted: Bool
    }

    /// Parses the page's JSON answer. Nil when the page did not answer.
    static func parse(_ raw: String?, site: String) -> Readout? {
        guard let raw, raw != "none", let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let list = dict["ev"] as? [[String: Any]] ?? []
        let events: [Event] = list.compactMap { e in
            guard let sym = e["sym"] as? String else { return nil }
            let ms = (e["t"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000
            let ok = (e["ok"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Event(
                at: Date(timeIntervalSince1970: ms / 1000),
                site: site,
                symptom: sym,
                stepsTried: e["steps"] as? [String] ?? [],
                fixedBy: ok,
                recoveryMs: (e["ms"] as? NSNumber)?.intValue ?? 0
            )
        }
        return Readout(events: events, exhausted: (dict["ex"] as? NSNumber)?.intValue == 1)
    }

    /// The step index to try first on a site, from its last successful fix.
    static func preferredIndex(for site: String, in memory: [String: String]) -> Int {
        guard let step = memory[site], let i = steps.firstIndex(of: step) else { return -1 }
        return i
    }

    /// Per-site remembered fixes survive relaunches. Unknown step names are
    /// dropped so a renamed step can never be sent to the page.
    static let fixMemoryKey = "pictureGuard.fixMemory"

    static func loadFixMemory(_ defaults: UserDefaults = .standard) -> [String: String] {
        let raw = defaults.dictionary(forKey: fixMemoryKey) as? [String: String] ?? [:]
        return raw.filter { steps.contains($0.value) }
    }

    static func saveFixMemory(_ memory: [String: String], _ defaults: UserDefaults = .standard) {
        defaults.set(memory.filter { steps.contains($0.value) }, forKey: fixMemoryKey)
    }

    /// Runtime-check verdict over the recorded events.
    static func check(events: [Event]) -> LiveLinkRuntimeCheckReport.Check {
        func check(_ o: LiveLinkRuntimeCheckReport.Outcome, _ d: String) -> LiveLinkRuntimeCheckReport.Check {
            .init(id: "picture-recovery", title: "Black-frame recovery", outcome: o, detail: d)
        }
        guard !events.isEmpty else {
            return check(.noData, "No black or stalled picture detected this session — nothing needed recovering.")
        }
        let failed = events.filter { !$0.recovered }
        if failed.isEmpty {
            let worst = events.map(\.recoveryMs).max() ?? 0
            return check(.pass, "All \(events.count) detected failure\(events.count == 1 ? "" : "s") recovered (slowest \(worst) ms).")
        }
        return check(.fail, "\(failed.count) of \(events.count) detected failures did not recover — first: \(PictureGuard.symptomTitle(failed[0].symptom)) on \(failed[0].site).")
    }
}
