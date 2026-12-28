import AVFoundation
import Foundation
import UIKit
import WebKit

/// Stealth switches and the device-matched media layer the page reads.
extension BrowserViewModel {

    // MARK: - Stealth

    var stealthOptions: StyleSheetProvider.StealthOptions {
        StyleSheetProvider.StealthOptions(
            nativePickerMode: nativePickerMode,
            captureButtonPolicy: captureButtonHandling.jsValue,
            accessorHardening: accessorHardening,
            maskWrappersAsNative: maskWrappersAsNative
        )
    }

    /// Human-readable summary of what a site would currently observe.
    var stealthStatusSummary: String {
        var active: [String] = []
        if nativePickerMode {
            active.append("Native picker (\(captureButtonHandling.label.lowercased()))")
        }
        if accessorHardening {
            active.append(maskWrappersAsNative ? "Hardened + masked" : "Hardened")
        }
        return active.isEmpty ? "Standard \u{2014} automatic hand-off, both signals detectable." : active.joined(separator: " \u{00B7} ")
    }

    /// Applies options that only take effect while the page is being set up.
    /// The injected patch installs at document start, so the page is reloaded.
    func applyStealthOptionsRequiringReload() {
        updateUserScripts()
        if webView?.url == nil {
            showStealthNotice("Applied. Takes effect on the next page you open.")
            return
        }
        showStealthNotice("Reloading page to apply\u{2026}")
        webView?.reload()
    }

    private func showStealthNotice(_ message: String) {
        stealthNotice = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, self.stealthNotice == message else { return }
            self.stealthNotice = nil
        }
    }

    /// Applies options the injected script reads at request time — no reload needed.
    func applyLiveStealthOptions() {
        stealthNotice = nil
        updateUserScripts()
        guard let webView else { return }
        let js = """
        (function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(!s)return;\
        s.np=\(nativePickerMode);s.capMode='\(captureButtonHandling.jsValue)';})()
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - Device-matched media layer

    /// Current switch state, written into the page. All-off writes only `false`
    /// and `null`, which is what the patch script already installed.
    var shouldReportStatus: Bool {
        behavior.settings.isSitePipelineDebugActive
            || behavior.settings.showControlPill
            || behavior.settings.showObservedHUD
            || behavior.settings.autoOffAfterOnePass
            || behavior.settings.showSequenceRecap
    }

    var behaviorScript: String {
        StyleSheetProvider.behaviorApplyScript(
            settings: behavior.settings,
            audit: behavior.audit,
            reportStatus: shouldReportStatus,
            errorCapture: behavior.settings.isErrorLogActive,
            motionFrozen: isMotionFrozen,
            identitySecret: behavior.settings.useAuditProfile ? behavior.identitySecret : "",
            frontLiveZoom: frontLiveZoom,
            backLiveZoom: backLiveZoom,
            backFovDeg: Self.preferredFieldOfView(for: activeProfile?.backCamera) ?? 69.38,
            frontFovDeg: Self.preferredFieldOfView(for: activeProfile?.frontCamera) ?? 112.62,
            exposureSeconds: activeProfile?.backCamera?.exposureDurationSeconds ?? 0.01666667
        )
    }

    private static func preferredFieldOfView(for camera: CameraDeviceSpec?) -> Double? {
        guard let camera, !camera.supportedFormats.isEmpty else { return nil }
        for format in camera.supportedFormats {
            if format.width == camera.activeWidth && format.height == camera.activeHeight && format.videoFieldOfView > 0 {
                return Double(format.videoFieldOfView)
            }
        }
        return Double(camera.supportedFormats[0].videoFieldOfView)
    }

    /// Per-site state, applied once the page being loaded is really known.
    ///
    /// The document-start script is prepared before the app knows where it is
    /// going and is shared by every site, so anything that belongs to one site
    /// has to land here instead.
    func applySiteState() {
        guard let webView else { return }
        let granted = behavior.settings.useAuditProfile
            && behavior.isCameraGranted(host: currentURL?.host())
        let micGranted = behavior.settings.useAuditProfile
            && behavior.isMicrophoneGranted(host: currentURL?.host())
        let motionGrant = behavior.motionGrant(host: currentURL?.host())
        webView.evaluateJavaScript(
            StyleSheetProvider.siteStateScript(
                cameraGranted: granted,
                microphoneGranted: micGranted,
                motionGrant: motionGrant
            ),
            completionHandler: nil
        )
        // A site holding this session's Allow keeps its readings flowing
        // without waiting for a feed to open.
        if motionGrant == "granted" {
            startMotionFeed()
        }
    }

    /// Pushes the new switches into the live page. Nothing here needs a reload.
    ///
    /// Applies the profile first and the switches second, the same order the page
    /// uses at document start, so a live update can never land differently.
    func applyBehaviorSettings() {
        pipelineLog.deepTraceEnabled = behavior.settings.isDeepTraceActive
        let policy = BrowserDiagnosticPolicy.resolved(
            linuxHarnessEnabled: behavior.settings.hostLinuxHarnessEnabled,
            port: behavior.settings.hostDiagnosticsPort
        )
        HostTelemetryHub.shared.applyPolicy(policy)
        registerHostHarnessBridges()
        updateUserScripts()
        if let webView {
            webView.isInspectable = policy.allowWebInspection
            reinstallHostClientProbeIfNeeded()
            let probePresent = webView.configuration.userContentController.userScripts.contains {
                $0.source.contains(HostHarnessAttachment.probeMarker)
            }
            if !policy.allowWebInspection, probePresent {
                dropHostClientProbe()
            }
            // The version is settable, so the request header has to follow it too.
            // Leaving it behind would let the header and the page's own answers
            // name two different versions.
            webView.customUserAgent = StyleSheetProvider.safariUserAgent(for: behavior.audit)
            if let profile = activeProfile {
                webView.evaluateJavaScript(
                    StyleSheetProvider.profileApplyScript(
                        from: profile,
                        skipEnvironmentLocks: behavior.settings.graphicsAlignment
                    ),
                    completionHandler: nil
                )
            }
            if behavior.settings.isErrorLogActive || behavior.settings.isConstraintHistoryActive {
                webView.evaluateJavaScript(StyleSheetProvider.constraintLoggingScript, completionHandler: nil)
            }
            webView.evaluateJavaScript(behaviorScript, completionHandler: nil)
        }
        if !behavior.settings.showControlPill,
           !behavior.settings.showObservedHUD,
           !behavior.settings.isSitePipelineDebugActive {
            activeStreamFacing = nil
            isLiveStreamActive = false
        }
        // Grants may have been revoked by the change, so push this site's fresh
        // answer instead of letting the old one linger.
        applySiteState()
    }

    /// Reapplies the request header from the current sheet. Runs once when the
    /// engine probe lands, so a web view opened in the first beat of the app's
    /// life still ends up claiming the engine's own pairing.
    func refreshUserAgent() {
        webView?.customUserAgent = StyleSheetProvider.safariUserAgent(for: behavior.audit)
    }
}
