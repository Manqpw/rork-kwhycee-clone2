import SwiftUI

/// The screen QA and support live in, so it answers the questions they ask:
/// when exactly (local time, offset shown — the export bundle stays UTC),
/// what was asked, what was answered, how long the handoff took, and the raw
/// JSON a tap away. Filterable to just the failures when hunting a red row.
struct ConstraintLogView: View {
    let constraintLog: ConstraintLogService

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case passed = "Passed"
        case failed = "Failed"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var expandedEntryID: UUID?
    @State private var copiedEntryID: UUID?

    /// Local wall-clock with the offset suffix, so a row can be matched
    /// against a phone screenshot. Exports stay UTC; only this view localises.
    private static let localTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        formatter.timeZone = .current
        return formatter
    }()

    private var filteredEntries: [ConstraintLogEntry] {
        switch filter {
        case .all: constraintLog.entries
        case .passed: constraintLog.entries.filter(\.wasSuccessful)
        case .failed: constraintLog.entries.filter { !$0.wasSuccessful }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredEntries.isEmpty {
                    ContentUnavailableView {
                        Label(
                            constraintLog.entries.isEmpty ? "No Entries" : "Nothing Here",
                            systemImage: "list.clipboard"
                        )
                        .font(.subheadline)
                    } description: {
                        Text(constraintLog.entries.isEmpty
                             ? "Constraint negotiation entries will appear here as sites request media access."
                             : "No \(filter.rawValue.lowercased()) entries in the log.")
                            .font(.caption)
                    }
                } else {
                    List {
                        ForEach(filteredEntries) { entry in
                            entryRow(entry)
                                .listRowBackground(Color(.secondarySystemGroupedBackground))
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Constraint Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("Filter", selection: $filter) {
                        ForEach(Filter.allCases) { grade in
                            Text(grade.rawValue).tag(grade)
                        }
                    }
                    .pickerStyle(.menu)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        constraintLog.clearLog()
                    } label: {
                        Image(systemName: "trash")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                    .disabled(constraintLog.entries.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func entryRow(_ entry: ConstraintLogEntry) -> some View {
        let isExpanded = expandedEntryID == entry.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: entry.wasSuccessful ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(entry.wasSuccessful ? .green : .red)

                Text(entry.siteURL)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                Spacer()

                if let duration = entry.durationMs {
                    Text(durationText(duration))
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(durationTint(duration))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(durationTint(duration).opacity(0.14), in: Capsule())
                }

                copyButton(entry)
            }

            // Exact local time with the offset, not a relative "2 minutes ago"
            // that reads differently every time the log is opened.
            Text(Self.localTime.string(from: entry.timestamp))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

            if isExpanded {
                jsonBlock(title: "Requested", text: entry.requestedConstraints, tint: .cyan)
                jsonBlock(title: "Negotiated", text: entry.negotiatedResult, tint: .green)
                if let reason = entry.fallbackReason, !reason.isEmpty {
                    jsonBlock(title: "Fallback", text: reason, tint: .red)
                }
            } else {
                if !entry.negotiatedResult.isEmpty {
                    Text(entry.negotiatedResult)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let reason = entry.fallbackReason, !reason.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) {
                expandedEntryID = isExpanded ? nil : entry.id
            }
        }
        .accessibilityHint("Double-tap to \(isExpanded ? "collapse" : "expand") the raw negotiation")
    }

    private func jsonBlock(title: String, text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption2.monospaced())
                .foregroundStyle(tint.opacity(0.85))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(tint.opacity(0.07), in: .rect(cornerRadius: 8))
    }

    private func copyButton(_ entry: ConstraintLogEntry) -> some View {
        let isCopied = copiedEntryID == entry.id
        return Button {
            UIPasteboard.general.string = entry.exportText(timeFormatter: Self.localTime)
            copiedEntryID = entry.id
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copiedEntryID == entry.id { copiedEntryID = nil }
            }
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isCopied ? .green : .secondary)
                .frame(width: 28, height: 28)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy this entry")
    }

    /// The handoff budget is 600 ms; a second is a warn, a stall is red.
    private func durationText(_ ms: Int) -> String {
        ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }

    /// Reads from the one shared budget so the log, the tests and the page's
    /// served span can never drift apart.
    private func durationTint(_ ms: Int) -> Color {
        switch HandoffBudget.classify(ms) {
        case .withinTarget: return .green
        case .withinCap: return .yellow
        case .overCap: return .red
        }
    }
}

extension ConstraintLogEntry {
    /// The row as text for a bug report: one UTC line plus the raw JSON.
    /// The view shows local time; anything copied for an export reads UTC.
    func exportText(timeFormatter: DateFormatter) -> String {
        let utcFormatter = DateFormatter()
        utcFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        utcFormatter.timeZone = TimeZone(identifier: "UTC")
        let duration = durationMs.map { "\($0) ms" } ?? "not timed"
        return """
        site: \(siteURL)
        utc: \(utcFormatter.string(from: timestamp))
        local: \(timeFormatter.string(from: timestamp))
        duration: \(duration)
        success: \(wasSuccessful ? "yes" : "no")
        requested: \(requestedConstraints)
        negotiated: \(negotiatedResult)
        fallback: \(fallbackReason ?? "none")
        """
    }
}
