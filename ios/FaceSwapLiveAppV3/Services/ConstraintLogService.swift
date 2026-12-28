import Foundation

@Observable
@MainActor
final class ConstraintLogService {
    var entries: [ConstraintLogEntry] = []

    private let storageKey = "constraint_log_v1"

    init() {
        loadEntries()
    }

    func addEntry(_ entry: ConstraintLogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > 200 {
            entries = Array(entries.prefix(200))
        }
        saveEntries()
    }

    func addEntries(_ newEntries: [ConstraintLogEntry]) {
        let fresh = newEntries.filter { incoming in
            !entries.contains {
                $0.timestamp == incoming.timestamp
                    && $0.siteURL == incoming.siteURL
                    && $0.requestedConstraints == incoming.requestedConstraints
                    && $0.negotiatedResult == incoming.negotiatedResult
            }
        }
        guard !fresh.isEmpty else { return }
        entries.insert(contentsOf: fresh, at: 0)
        if entries.count > 200 {
            entries = Array(entries.prefix(200))
        }
        saveEntries()
    }

    func clearLog() {
        entries = []
        saveEntries()
    }

    func entriesForSite(_ url: String) -> [ConstraintLogEntry] {
        entries.filter { $0.siteURL == url }
    }

    private func loadEntries() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        do {
            entries = try JSONDecoder().decode([ConstraintLogEntry].self, from: data)
        } catch {
            entries = []
        }
    }

    private func saveEntries() {
        do {
            let data = try JSONEncoder().encode(entries)
            UserDefaults.standard.set(data, forKey: storageKey)
        } catch {
            // Silently fail on encode error
        }
    }
}
