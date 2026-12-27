import AVFoundation
import Foundation
import UIKit
import WebKit

/// Pipeline health: the heartbeat watchdog, quiet reloads and the look-in.
/// The state it reads lives in the core file under "Pipeline health".
extension BrowserViewModel {

    /// Spacing between quiet reloads of one site: ten minutes. A site that
    /// loses its hooks gets at most one silent reload per cooldown; repairs
    /// on that site are paused for the same span, so a hostile page can never
    /// drag the watchdog into a reload loop.
    private static let reloadCooldown: TimeInterval = 600

    /// The page is going away: its status answers and health belonged to it.
    func bumpPipelineDocumentGeneration() {
        pipelineDocumentGeneration += 1
    }

    func notePipelinePageChange() {
        lastStatusAt = nil
        lastHealth = nil
        pipelineRepairStreak = 0
        hasRequestedCamera = false
        pageArrivedAt = Date()
        if livingPreview == nil {
            drawFps = 0
        }
    }

    static let pageWarmupGrace: TimeInterval = 6

    /// True when this site has not had a quiet reload inside the cooldown.
    private func canQuietReload(host: String) -> Bool {
        guard let last = quietReloadedAt[host] else { return true }
        return Date().timeIntervalSince(last) >= Self.reloadCooldown
    }

    /// While media is live the heartbeat runs at full cadence; with nothing to
    /// guard it backs off, so an idle app in a pocket is not waking the radio
    /// every three seconds.
    private static let watchdogActiveInterval: TimeInterval = 3
    private static let watchdogIdleInterval: TimeInterval = 12

    /// Starts the heartbeat once; every tick re-checks its own conditions.
    func ensurePipelineWatchdog() {  // used by +Prompts, core
        guard watchdogTask == nil else { return }
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = await self?.watchdogInterval ?? Self.watchdogIdleInterval
                try? await Task.sleep(for: .seconds(interval))
                guard let self, !Task.isCancelled else { return }
                self.runPipelineWatchdogTick()
            }
        }
    }

    private var watchdogInterval: TimeInterval {
        (isMediaActive && hasSource && UIApplication.shared.applicationState == .active)
            ? Self.watchdogActiveInterval
            : Self.watchdogIdleInterval
    }

    /// Harvests the page's constraint log on a steady cadence. The in-page log
    /// dies with its document, so waiting for the next navigation loses
    /// everything a session produced after its page finished loading — which is
    /// exactly what Diagnostics was showing as stale data.
    func ensureLogHarvester() {  // used by core
        guard logHarvestTask == nil else { return }
        logHarvestTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                self.fetchConstraintLogs()
            }
        }
    }

    /// One heartbeat. Asks the page for its own health and repairs silently.
    private func runPipelineWatchdogTick() {
        guard !watchdogTickRunning else { return }
        guard behavior.settings.watchdogAutoRepair else { return }
        guard isMediaActive, hasSource, let webView else {
            pipelineRepairStreak = 0
            return
        }
        // Discipline: never repair while a request card is up, while the page
        // is navigating or still loading, or while the app is not active — so
        // the watchdog can never race a navigation, fight the prompt-hold
        // machinery, or repair a half-loaded document. A skipped tick is
        // silent: the next one re-checks.
        guard pendingPrompt == nil, !isLoading,
              UIApplication.shared.applicationState == .active else { return }
        pollPictureGuard(webView)
        let generation = pipelineDocumentGeneration
        watchdogTickRunning = true
        Task { @MainActor [weak self] in
            defer { self?.watchdogTickRunning = false }
            guard let self else { return }
            let evaluated = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.pipelineHealthScript
            )
            guard self.pipelineDocumentGeneration == generation, self.webView === webView, !self.isLoading else { return }
            let raw: String
            switch evaluated {
            case .success(let text):
                raw = text ?? "none"
            case .failure:
                return
            }
            guard raw != "none",
                  let data = raw.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let withinPageGrace = self.pageArrivedAt.map {
                Date().timeIntervalSince($0) < Self.pageWarmupGrace
            } ?? false
            let health = PipelineHealth(
                feedActive: (dict["a"] as? Int ?? 0) == 1,
                getUserMediaHooked: (dict["gum"] as? Int ?? 0) == 1,
                enumerateDevicesHooked: (dict["enu"] as? Int ?? 0) == 1,
                clickHooked: (dict["clk"] as? Int ?? 1) == 1,
                liveFeed: (dict["live"] as? Int ?? 0) == 1,
                frozen: (dict["frz"] as? Int ?? 0) == 1,
                loopIdleMs: dict["tick"] as? Int ?? 0,
                hardened: (dict["hard"] as? Int ?? 0) == 1
            )
            self.lastHealth = health
            if self.livingPreview == nil {
                let pageFps = (dict["fps"] as? NSNumber)?.doubleValue ?? 0
                self.drawFps = (health.liveFeed && pageFps > 0) ? (pageFps * 10).rounded() / 10 : 0
            }
            // Inside the warm-up grace a not-yet-live feed is expected,
            // not a drop: stay quiet so transitions never read live=0.
            if withinPageGrace, !health.liveFeed {
                self.pipelineRepairStreak = 0
                return
            }
            self.pipelineLog.addTrace(
                site: self.currentURL?.host() ?? "",
                String(
                    format: "watchdog: feed=%d gum=%d enu=%d clk=%d live=%d frozen=%d idle=%dms",
                    health.feedActive ? 1 : 0,
                    health.getUserMediaHooked ? 1 : 0,
                    health.enumerateDevicesHooked ? 1 : 0,
                    health.clickHooked ? 1 : 0,
                    health.liveFeed ? 1 : 0,
                    health.frozen ? 1 : 0,
                    health.loopIdleMs
                )
            )
            guard health.feedActive else {
                self.pipelineRepairStreak = 0
                return
            }
            guard health.hasDroppedHook else {
                self.pipelineRepairStreak = 0
                // A page that proves itself healthy lifts the breaker for
                // its site, so a genuine page change recovers on its own.
                if health.feedActive {
                    self.repairsPausedUntil.removeValue(forKey: self.currentURL?.host() ?? "")
                }
                return
            }
            self.pipelineRepairStreak += 1
            let site = self.currentURL?.host() ?? ""
            // Circuit breaker engaged: watch only. The dot stays honest
            // because the health answer itself keeps reporting the drop.
            if let until = self.repairsPausedUntil[site], Date() < until { return }
            if self.pipelineRepairStreak >= 3 {
                self.pipelineRepairStreak = 0
                if self.canQuietReload(host: site) {
                    self.quietReloadedAt[site] = Date()
                    self.repairsPausedUntil[site] = Date().addingTimeInterval(Self.reloadCooldown)
                    self.pipelineLog.addRepair(site: site, "The page kept losing its hooks — one quiet reload, then watch-only for ten minutes.")
                    self.webView?.reload()
                } else {
                    self.pipelineLog.addError(site: site, "Hooks keep dropping past the reload cooldown — watching only, dot stays red.")
                }
                return
            }
            // First answer: put the page's own captured wrappers back, then
            // re-send the feed. The next heartbeat verifies the restore.
            guard let live = self.webView else { return }
            let repaired = await SafeScriptBridge.evaluateJSON(
                live,
                script: StyleSheetProvider.repairHooksScript
            )
            guard self.pipelineDocumentGeneration == generation, self.webView === live, !self.isLoading else { return }
            let outcome: String
            switch repaired {
            case .success(let text):
                outcome = text ?? "none"
            case .failure:
                outcome = "none"
            }
            switch outcome {
            case "intact":
                self.pipelineLog.addRepair(site: site, "Hooks read intact again — re-sending the feed.")
            case "none":
                self.pipelineLog.addError(site: site, "Could not reach the page state to restore its hooks.")
            default:
                self.pipelineLog.addRepair(site: site, "Restored \(outcome) — re-sending the feed.")
            }
            self.forceReinject()
        }
    }

    /// Reads the in-page picture guard: records each recovery, remembers the
    /// step that fixed the site, and runs the last-resort reload the page
    /// cannot run itself. A notice only appears when even that fails.
    private func pollPictureGuard(_ webView: WKWebView) {
        guard !pictureGuardPollRunning else { return }
        let site = currentURL?.host() ?? ""
        let pref = PictureGuard.preferredIndex(for: site, in: pictureFixMemory)
        let generation = pipelineDocumentGeneration
        pictureGuardPollRunning = true
        Task { @MainActor [weak self] in
            defer { self?.pictureGuardPollRunning = false }
            guard let self else { return }
            let evaluated = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.pictureGuardPeekScript(preferredStep: pref)
            )
            guard self.pipelineDocumentGeneration == generation, self.webView === webView else { return }
            let result: String?
            switch evaluated {
            case .success(let text):
                result = text
            case .failure:
                return
            }
            guard let readout = PictureGuard.parse(result, site: site) else { return }
            guard self.pipelineDocumentGeneration == generation, self.webView === webView else { return }
            for event in readout.events {
                self.pictureEvents.append(event)
                if let fix = event.fixedBy {
                    self.pictureFixMemory[site] = fix
                    self.pictureReloadPending.removeValue(forKey: site)
                    self.pipelineLog.addRepair(site: site, "Picture guard: \(event.line)")
                } else {
                    self.pipelineLog.addError(site: site, "Picture guard: \(event.line)")
                }
            }
            if self.pictureEvents.count > 50 {
                self.pictureEvents.removeFirst(self.pictureEvents.count - 50)
            }
            _ = await SafeScriptBridge.evaluateJSON(
                webView,
                script: StyleSheetProvider.pictureGuardAckScript(
                    ids: StyleSheetProvider.pictureGuardEventIDs(from: result)
                )
            )
            guard self.pipelineDocumentGeneration == generation, self.webView === webView else { return }
            guard readout.exhausted, readout.events.contains(where: { !$0.recovered }) else { return }
            if let at = self.pictureReloadPending[site], Date().timeIntervalSince(at) < 60 {
                self.pictureReloadPending.removeValue(forKey: site)
                self.reinjectNotice = "Couldn't recover the picture on this page"
                return
            }
            if self.canQuietReload(host: site) {
                self.quietReloadedAt[site] = Date()
                self.pictureReloadPending[site] = Date()
                self.pipelineLog.addRepair(site: site, "Picture guard: every in-page step failed, one quiet reload.")
                self.webView?.reload()
            } else {
                self.reinjectNotice = "Couldn't recover the picture on this page"
            }
        }
    }

    /// One look-in frame. The feed itself — a rendered living-still frame or
    /// the raw media mirror — needs no capture at all; the page snapshot is
    /// only the backup for the rare case neither exists, so the thumbnail
    /// never goes blank mid-feed.
    func capturePeekFrame() {
        guard behavior.settings.showLivePeek, isMediaActive, hasSource, let webView else { return }
        if peekImage != nil {
            peekFrame = nil
            return
        }
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            Task { @MainActor in
                guard let self else { return }
                self.peekFrame = image ?? self.sourceImage
            }
        }
    }
}
