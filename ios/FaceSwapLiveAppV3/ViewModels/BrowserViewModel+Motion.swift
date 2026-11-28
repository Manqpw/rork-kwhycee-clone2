import AVFoundation
import Foundation
import UIKit
import WebKit

/// The real CoreMotion feed pumped into the page at 30 Hz.
extension BrowserViewModel {

    // MARK: - Real motion feed

    /// Starts pushing the phone's real motion readings into the page.
    ///
    /// One bridge, one source: the page's picture, its motion events and the
    /// checks all read the same sensor buffer.
    func startMotionFeed() {
        MotionSensorService.shared.start()
        guard motionFeedTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pumpMotionFeed()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        motionFeedTimer = timer
    }

    func stopMotionFeed() {
        motionFeedTimer?.invalidate()
        motionFeedTimer = nil
        motionLastSentMs = 0
        motionLatencyMs = 0
        motionFeedTicks = 0
    }

    /// One batch of fresh readings, ten numbers each, into the page's module.
    private func pumpMotionFeed() {
        guard let webView else {
            stopMotionFeed()
            return
        }
        let accessor = StyleSheetProvider.fslStateAccessorJS
        let flat = MotionSensorService.shared.batch(afterMs: motionLastSentMs, maxReadings: 8)
        motionLastSentMs = MotionSensorService.shared.latestTimestampMs
        let started = Date()
        if flat.isEmpty {
            // Nothing new: the module holds its own history, and the delay
            // probe below still runs on schedule.
            if motionFeedTicks % 60 == 0 {
                noteMotionRoundtrip(webView: webView, accessor: accessor, started: started)
            }
        } else {
            let numbers = flat.map { String(format: "%.4f", $0) }.joined(separator: ",")
            webView.evaluateJavaScript(
                "try{(\(accessor)).kwFeed([\(numbers)]);}catch(e){}",
                completionHandler: { [weak self] _, _ in
                    self?.noteMotionRoundtrip(webView: webView, accessor: accessor, started: started)
                }
            )
        }
        motionFeedTicks += 1
    }

    /// Measures the delivery leg of each batch and, every couple of seconds,
    /// trims the page's fixed motion delay by it, so the total stays on target.
    private func noteMotionRoundtrip(webView: WKWebView, accessor: String, started: Date) {
        let rtt = Date().timeIntervalSince(started) * 1000
        motionLatencyMs = motionLatencyMs == 0 ? rtt * 0.5 : motionLatencyMs * 0.8 + rtt * 0.5 * 0.2
        guard motionFeedTicks % 60 == 0 else { return }
        let delay = max(60, min(160, 110 - motionLatencyMs))
        webView.evaluateJavaScript(
            "try{(\(accessor)).kwSetDelay(\(Int(delay.rounded())));}catch(e){}",
            completionHandler: nil
        )
    }
}
