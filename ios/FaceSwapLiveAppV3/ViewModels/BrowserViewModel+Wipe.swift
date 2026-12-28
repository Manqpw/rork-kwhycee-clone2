import AVFoundation
import Foundation
import UIKit
import WebKit

/// Burn / wipe everything, and the constraint log harvest.
extension BrowserViewModel {

    func burnEverything() async {
        isBurning = true

        clearAllSequences()

        bookmarks.removeAll()
        UserDefaults.standard.removeObject(forKey: bookmarksKey)

        let dataStore = WKWebsiteDataStore.default()
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: allTypes)
        await dataStore.removeData(ofTypes: allTypes, for: records)

        let cookieStore = dataStore.httpCookieStore
        let cookies = await cookieStore.allCookies()
        for cookie in cookies {
            await cookieStore.deleteCookie(cookie)
        }

        URLCache.shared.removeAllCachedResponses()

        if let cookiesURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent("Cookies") {
            try? FileManager.default.removeItem(at: cookiesURL)
        }

        // Strip everything the pages picked up, then put the app's own
        // document-start set back: the web view survives the burn, and without
        // this a burned session never injects again until an app restart.
        updateUserScripts()

        goHome()

        isBurning = false
    }

    /// Everything clean: every log, every history, every saved bit and every
    /// setting back to first-launch defaults — plus the web view's own site
    /// data, burned the same way "Burn All Data" does. The app keeps running;
    /// every store is emptied in place.
    func wipeEverything(profileManager: DeviceProfileManager) async {
        isBurning = true
        defer { isBurning = false }

        clearAllSequences()
        photoMemory.removeAll()
        videoLibrary.wipeAll()
        downloadService.wipeAll()

        bookmarks.removeAll()
        UserDefaults.standard.removeObject(forKey: bookmarksKey)

        siteHistory.clearHistory()
        constraintLog.clearLog()
        pipelineLog.clear()
        injectionTimeline.clear()

        behavior.wipeAll()
        pipelineLog.deepTraceEnabled = behavior.settings.isDeepTraceActive
        profileManager.wipeAll()

        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: KeptStillStore.noticeSeenKey)
        defaults.removeObject(forKey: "settings.diagnostics.expanded")

        let dataStore = WKWebsiteDataStore.default()
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: allTypes)
        await dataStore.removeData(ofTypes: allTypes, for: records)

        let cookieStore = dataStore.httpCookieStore
        let cookies = await cookieStore.allCookies()
        for cookie in cookies {
            await cookieStore.deleteCookie(cookie)
        }

        URLCache.shared.removeAllCachedResponses()
        if let cookiesURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent("Cookies") {
            try? FileManager.default.removeItem(at: cookiesURL)
        }

        updateUserScripts()
        applyBehaviorSettings()
        goHome()
    }

    // MARK: - Constraint Log Integration

    private func parseJSTimestamp(from entry: [String: Any]) -> Date {
        if let ts = entry["timestamp"] as? Double {
            return Date(timeIntervalSince1970: ts / 1000.0)
        }
        return Date()
    }

    /// Pulls the page's own negotiation log into the app. `completion` fires
    /// once the fetched rows are in (also when nothing was fetched), so the
    /// debug export can wait for the freshest rows instead of shipping stale
    /// ones.
    func fetchConstraintLogs(completion: (() -> Void)? = nil) {
        guard behavior.settings.isConstraintHistoryActive || behavior.settings.isErrorLogActive,
              let webView, !isFetchingConstraintLogs else {
            completion?()
            return
        }
        isFetchingConstraintLogs = true
        let generation = pipelineDocumentGeneration
        Task { @MainActor [weak self] in
            guard let self else {
                completion?()
                return
            }
            let evaluated = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.constraintLogPeekScript
            )
            defer {
                self?.isFetchingConstraintLogs = false
                completion?()
            }
            guard self.pipelineDocumentGeneration == generation, self.webView === webView else { return }
            let jsonStr: String?
            switch evaluated {
            case .success(let text):
                jsonStr = text
            case .failure:
                return
            }
            guard let jsonStr,
                  let data = jsonStr.data(using: .utf8),
                  let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  !entries.isEmpty else { return }
            let rows = entries.compactMap { entry -> (timestamp: Double, result: String, done: Bool, stalled: Bool)? in
                guard let timestamp = entry["timestamp"] as? Double else { return nil }
                let result = entry["result"] as? String ?? ""
                return (
                    timestamp: timestamp,
                    result: result,
                    done: entry["done"] as? Bool ?? true,
                    stalled: result.hasPrefix("stalled:")
                )
            }
                let profileName = self.activeProfile?.name ?? "Unknown"
                let logEntries = entries.map { entry -> ConstraintLogEntry in
                    var trace: [String] = []
                    if let reason = entry["fallbackReason"] as? String, !reason.isEmpty { trace.append(reason) }
                    if let route = entry["route"] as? String { trace.append("route \(route)") }
                    // The handoff time the page itself measured, kept as a number
                    // for the budget capsule. A stalled row never timed one.
                    var timedMs: Int?
                    if let ms = entry["ms"] as? Double { timedMs = Int(ms); trace.append("\(Int(ms))ms") }
                    if let frame = entry["frame"] as? String { trace.append("frame \(frame)") }
                    if let track = entry["track"] as? String, !track.isEmpty { trace.append("track \(track)") }
                    return ConstraintLogEntry(
                        timestamp: self.parseJSTimestamp(from: entry),
                        siteURL: entry["url"] as? String ?? "",
                        requestedConstraints: entry["constraints"] as? String ?? "",
                        negotiatedResult: entry["result"] as? String ?? "",
                        fallbackReason: trace.isEmpty ? nil : trace.joined(separator: " | "),
                        wasSuccessful: entry["wasSuccessful"] as? Bool ?? false,
                        durationMs: timedMs
                    )
                }
                let siteEntries = entries.map { entry -> SiteHistoryEntry in
                    SiteHistoryEntry(
                        siteURL: entry["url"] as? String ?? "",
                        timestamp: self.parseJSTimestamp(from: entry),
                        requestedConstraints: entry["constraints"] as? String ?? "",
                        actualSettings: entry["result"] as? String ?? "",
                        profileUsed: profileName,
                        wasSuccessful: entry["wasSuccessful"] as? Bool ?? false
                    )
                }

            if self.behavior.settings.isConstraintHistoryActive {
                self.constraintLog.addEntries(logEntries)
                self.siteHistory.addEntries(siteEntries)
            }
            // Record first. A navigation during drain must not throw away rows
            // the app already copied. Drain only if this document is still up.
            guard self.pipelineDocumentGeneration == generation, self.webView === webView else { return }
            _ = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.constraintLogDrainScript(rows: rows)
            )
        }
    }
}
