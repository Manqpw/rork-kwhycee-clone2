import WebKit
import AVFoundation

@Observable
@MainActor
final class MediaTestService {
    var phase: MediaTestPhase = .idle
    var progress: Double = 0

    private var webView: WKWebView?
    private var coordinator: MediaTestCoordinator?

    nonisolated enum MediaTestPhase: Sendable {
        case idle
        case loadingReal
        case capturingRealDescriptors
        case loadingProcessed
        case capturingProcessedDescriptors
        case comparing
        case complete
        case failed(String)

        var label: String {
            switch self {
            case .idle: "Ready"
            case .loadingReal: "Loading Loom media test (real)\u{2026}"
            case .capturingRealDescriptors: "Capturing real descriptors\u{2026}"
            case .loadingProcessed: "Loading Loom media test (processed)\u{2026}"
            case .capturingProcessedDescriptors: "Capturing processed descriptors\u{2026}"
            case .comparing: "Comparing original vs processed\u{2026}"
            case .complete: "Media test complete"
            case .failed(let msg): "Failed: \(msg)"
            }
        }
    }

    private static let captureJS: String = """
    (async function(){
        var result = {};
        var md = navigator.mediaDevices;
        if(!md) return JSON.stringify({error:'No mediaDevices'});

        var sc = md.getSupportedConstraints ? md.getSupportedConstraints() : {};
        result.supportedConstraints = Object.keys(sc).filter(function(k){return sc[k];});

        try {
            var stream = await md.getUserMedia({video:true, audio:false});
            var vt = stream.getVideoTracks()[0];
            if(vt){
                result.trackLabel = vt.label || '';
                result.trackReadyState = vt.readyState || '';
                result.trackContentHint = vt.contentHint || '';
                result.trackMuted = vt.muted || false;
                result.trackEnabled = vt.enabled;
                result.mediaStreamId = stream.id || '';
                result.mediaStreamActive = stream.active || false;

                if(vt.getSettings){
                    var s = vt.getSettings();
                    result.trackSettings = {
                        deviceId: s.deviceId || '',
                        groupId: s.groupId || '',
                        width: s.width || 0,
                        height: s.height || 0,
                        frameRate: s.frameRate || 0,
                        facingMode: s.facingMode || '',
                        aspectRatio: s.aspectRatio || 0,
                        resizeMode: s.resizeMode || ''
                    };
                }

                if(vt.getCapabilities){
                    try{
                        var c = vt.getCapabilities();
                        result.trackCapabilities = {
                            deviceId: c.deviceId || '',
                            groupId: c.groupId || '',
                            widthMin: c.width ? (c.width.min || 0) : 0,
                            widthMax: c.width ? (c.width.max || 0) : 0,
                            heightMin: c.height ? (c.height.min || 0) : 0,
                            heightMax: c.height ? (c.height.max || 0) : 0,
                            frameRateMin: c.frameRate ? (c.frameRate.min || 0) : 0,
                            frameRateMax: c.frameRate ? (c.frameRate.max || 0) : 0,
                            facingModes: c.facingMode || [],
                            resizeModes: c.resizeMode || []
                        };
                    }catch(e){}
                }

                stream.getTracks().forEach(function(t){t.stop();});
            }
        } catch(e) {
            result.error = e.toString();
        }

        var devs = await md.enumerateDevices();
        result.devices = devs.map(function(d){
            return {deviceId:d.deviceId||'',groupId:d.groupId||'',kind:d.kind||'',label:d.label||''};
        });

        return JSON.stringify(result);
    })()
    """

    func runMediaTest(profile: DeviceProfile) async -> MediaTestResult? {
        progress = 0

        phase = .loadingReal
        progress = 0.05
        let realSnapshot = await captureFromLoom(processed: false, profile: nil, realSnapshot: nil)
        guard let realSnapshot else {
            phase = .failed("Failed to capture real descriptors")
            return nil
        }
        progress = 0.4

        phase = .loadingProcessed
        progress = 0.45
        let processedSnapshot = await captureFromLoom(processed: true, profile: profile, realSnapshot: realSnapshot)
        guard let processedSnapshot else {
            // A capture that produced nothing is a failure, not a 0% match.
            phase = .failed("Failed to capture processed descriptors")
            return nil
        }
        progress = 0.8

        phase = .comparing
        progress = 0.85
        let comparisons = buildComparisons(real: realSnapshot, processed: processedSnapshot)
        let matchCount = comparisons.filter { $0.matches }.count
        let matchPct = comparisons.isEmpty ? 0 : (Double(matchCount) / Double(comparisons.count)) * 100

        progress = 1.0
        phase = .complete

        return MediaTestResult(
            realSnapshot: realSnapshot,
            processedSnapshot: processedSnapshot,
            comparisons: comparisons,
            matchPercentage: matchPct
        )
    }

    private func captureFromLoom(processed: Bool, profile: DeviceProfile?, realSnapshot: MediaSnapshot?) async -> MediaSnapshot? {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        if processed, let profile {
            let styleScript = WKUserScript(
                source: StyleSheetProvider.patchScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            config.userContentController.addUserScript(styleScript)

            let profileJS = StyleSheetProvider.profileApplyScript(from: profile, realSnapshot: realSnapshot)
            config.userContentController.addUserScript(WKUserScript(
                source: profileJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))

            var settings = MediaBehaviorSettings()
            settings.useAuditProfile = true
            settings.pinRawDeviceIds = true
            let audit = Self.reconcileAuditForSnapshot(profile: profile, realSnapshot: realSnapshot)
            let behaviorJS = StyleSheetProvider.behaviorApplyScript(
                settings: settings,
                audit: audit,
                reportStatus: false,
                errorCapture: false
            )
            config.userContentController.addUserScript(WKUserScript(
                source: behaviorJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))

            let activateJS = """
            (function(){
            var s=\(StyleSheetProvider.fslStateAccessorJS);
            if(!s)return;
            s.a=true;
            s.ra=true;
            s.gr=true;
            s.mgr=true;
            s.pinIds=true;
            if(s._siteIds)s._siteIds();
            s.is='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
            s.vs=null;
            try{navigator.mediaDevices.dispatchEvent(new Event('devicechange'));}catch(e){}
            })();
            """
            config.userContentController.addUserScript(WKUserScript(
                source: activateJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = StyleSheetProvider.safariUserAgent
        self.webView = wv

        let didLoad = await loadPage(in: wv, url: URL(string: "https://www.loom.com/webcam-mic-test")!)

        guard didLoad else {
            self.webView = nil
            self.coordinator = nil
            return nil
        }

        if processed {
            self.phase = .capturingProcessedDescriptors
        } else {
            self.phase = .capturingRealDescriptors
        }

        try? await Task.sleep(for: .seconds(3))

        let snapshot = await executeCapture(in: wv)
        self.webView = nil
        self.coordinator = nil
        return snapshot
    }

    /// Loads the page and waits for navigation to settle, giving up after
    /// twenty seconds. A failed load still counts as settled — the capture
    /// script decides what it can read — only a hang is a miss.
    private func loadPage(in webView: WKWebView, url: URL) async -> Bool {
        let (settled, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let coord = MediaTestCoordinator(onSettled: continuation)
        coordinator = coord
        webView.navigationDelegate = coord
        webView.load(URLRequest(url: url))

        // The coordinator stays attached for the page's whole life, so the
        // redirects and permission asks that follow the first load still
        // land on it; it is released together with the web view.
        return await withTimeout(.seconds(20)) {
            for await _ in settled { return true }
            return false
        } ?? false
    }

    private func executeCapture(in webView: WKWebView) async -> MediaSnapshot? {
        do {
            let result = try await webView.callAsyncJavaScript(
                Self.captureJS,
                arguments: [:],
                contentWorld: .page
            )

            guard let jsonStr = result as? String,
                  let data = jsonStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }

            return parseSnapshot(dict)
        } catch {
            return nil
        }
    }

    private func parseSnapshot(_ dict: [String: Any]) -> MediaSnapshot {
        var devices: [MediaDeviceEntry] = []
        if let devArray = dict["devices"] as? [[String: Any]] {
            for d in devArray {
                devices.append(MediaDeviceEntry(
                    deviceId: d["deviceId"] as? String ?? "",
                    groupId: d["groupId"] as? String ?? "",
                    kind: d["kind"] as? String ?? "",
                    label: d["label"] as? String ?? ""
                ))
            }
        }

        var trackSettings: MediaTrackSettings?
        if let s = dict["trackSettings"] as? [String: Any] {
            trackSettings = MediaTrackSettings(
                deviceId: s["deviceId"] as? String ?? "",
                groupId: s["groupId"] as? String ?? "",
                width: s["width"] as? Int ?? 0,
                height: s["height"] as? Int ?? 0,
                frameRate: s["frameRate"] as? Double ?? 0,
                facingMode: s["facingMode"] as? String ?? "",
                aspectRatio: s["aspectRatio"] as? Double ?? 0,
                resizeMode: s["resizeMode"] as? String ?? ""
            )
        }

        var trackCaps: MediaTrackCapabilities?
        if let c = dict["trackCapabilities"] as? [String: Any] {
            trackCaps = MediaTrackCapabilities(
                deviceId: c["deviceId"] as? String ?? "",
                groupId: c["groupId"] as? String ?? "",
                widthMin: c["widthMin"] as? Int ?? 0,
                widthMax: c["widthMax"] as? Int ?? 0,
                heightMin: c["heightMin"] as? Int ?? 0,
                heightMax: c["heightMax"] as? Int ?? 0,
                frameRateMin: c["frameRateMin"] as? Double ?? 0,
                frameRateMax: c["frameRateMax"] as? Double ?? 0,
                facingModes: c["facingModes"] as? [String] ?? [],
                resizeModes: c["resizeModes"] as? [String] ?? []
            )
        }

        return MediaSnapshot(
            devices: devices,
            trackSettings: trackSettings,
            trackCapabilities: trackCaps,
            trackLabel: dict["trackLabel"] as? String ?? "",
            trackReadyState: dict["trackReadyState"] as? String ?? "",
            trackContentHint: dict["trackContentHint"] as? String ?? "",
            trackMuted: dict["trackMuted"] as? Bool ?? false,
            trackEnabled: dict["trackEnabled"] as? Bool ?? true,
            supportedConstraints: dict["supportedConstraints"] as? [String] ?? [],
            mediaStreamId: dict["mediaStreamId"] as? String ?? "",
            mediaStreamActive: dict["mediaStreamActive"] as? Bool ?? false
        )
    }

    private func buildComparisons(real: MediaSnapshot, processed: MediaSnapshot?) -> [MediaComparisonResult] {
        guard let processed else { return [] }
        var results: [MediaComparisonResult] = []

        let realVideoDevices = real.devices.filter { $0.kind == "videoinput" }
        let procVideoDevices = processed.devices.filter { $0.kind == "videoinput" }

        results.append(MediaComparisonResult(
            field: "Video Device Count",
            realValue: "\(realVideoDevices.count)",
            processedValue: "\(procVideoDevices.count)",
            matches: realVideoDevices.count == procVideoDevices.count
        ))

        if let realFirst = realVideoDevices.first, let procFirst = procVideoDevices.first {
            results.append(MediaComparisonResult(
                field: "Device ID",
                realValue: String(realFirst.deviceId.prefix(24)),
                processedValue: String(procFirst.deviceId.prefix(24)),
                matches: realFirst.deviceId == procFirst.deviceId
            ))
            results.append(MediaComparisonResult(
                field: "Group ID",
                realValue: String(realFirst.groupId.prefix(24)),
                processedValue: String(procFirst.groupId.prefix(24)),
                matches: realFirst.groupId == procFirst.groupId
            ))
            results.append(MediaComparisonResult(
                field: "Device Label",
                realValue: realFirst.label,
                processedValue: procFirst.label,
                matches: realFirst.label == procFirst.label
            ))
        }

        results.append(MediaComparisonResult(
            field: "Track Label",
            realValue: real.trackLabel,
            processedValue: processed.trackLabel,
            matches: real.trackLabel == processed.trackLabel
        ))

        results.append(MediaComparisonResult(
            field: "Track Ready State",
            realValue: real.trackReadyState,
            processedValue: processed.trackReadyState,
            matches: real.trackReadyState == processed.trackReadyState
        ))

        if let rs = real.trackSettings, let ps = processed.trackSettings {
            results.append(MediaComparisonResult(
                field: "Settings: Width",
                realValue: "\(rs.width)",
                processedValue: "\(ps.width)",
                matches: rs.width == ps.width
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Height",
                realValue: "\(rs.height)",
                processedValue: "\(ps.height)",
                matches: rs.height == ps.height
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Frame Rate",
                realValue: String(format: "%.1f", rs.frameRate),
                processedValue: String(format: "%.1f", ps.frameRate),
                matches: abs(rs.frameRate - ps.frameRate) < 1.0
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Facing Mode",
                realValue: rs.facingMode,
                processedValue: ps.facingMode,
                matches: rs.facingMode == ps.facingMode
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Aspect Ratio",
                realValue: String(format: "%.4f", rs.aspectRatio),
                processedValue: String(format: "%.4f", ps.aspectRatio),
                matches: abs(rs.aspectRatio - ps.aspectRatio) < 0.01
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Device ID",
                realValue: String(rs.deviceId.prefix(24)),
                processedValue: String(ps.deviceId.prefix(24)),
                matches: rs.deviceId == ps.deviceId
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Group ID",
                realValue: String(rs.groupId.prefix(24)),
                processedValue: String(ps.groupId.prefix(24)),
                matches: rs.groupId == ps.groupId
            ))
            results.append(MediaComparisonResult(
                field: "Settings: Resize Mode",
                realValue: rs.resizeMode,
                processedValue: ps.resizeMode,
                matches: rs.resizeMode == ps.resizeMode
            ))
        }

        if let rc = real.trackCapabilities, let pc = processed.trackCapabilities {
            results.append(MediaComparisonResult(
                field: "Caps: Width Range",
                realValue: "\(rc.widthMin)-\(rc.widthMax)",
                processedValue: "\(pc.widthMin)-\(pc.widthMax)",
                matches: rc.widthMin == pc.widthMin && rc.widthMax == pc.widthMax
            ))
            results.append(MediaComparisonResult(
                field: "Caps: Height Range",
                realValue: "\(rc.heightMin)-\(rc.heightMax)",
                processedValue: "\(pc.heightMin)-\(pc.heightMax)",
                matches: rc.heightMin == pc.heightMin && rc.heightMax == pc.heightMax
            ))
            results.append(MediaComparisonResult(
                field: "Caps: FPS Range",
                realValue: String(format: "%.0f-%.0f", rc.frameRateMin, rc.frameRateMax),
                processedValue: String(format: "%.0f-%.0f", pc.frameRateMin, pc.frameRateMax),
                matches: abs(rc.frameRateMin - pc.frameRateMin) < 1 && abs(rc.frameRateMax - pc.frameRateMax) < 1
            ))
            results.append(MediaComparisonResult(
                field: "Caps: Facing Modes",
                realValue: rc.facingModes.joined(separator: ","),
                processedValue: pc.facingModes.joined(separator: ","),
                matches: rc.facingModes == pc.facingModes
            ))
        }

        results.append(MediaComparisonResult(
            field: "Supported Constraints",
            realValue: "\(real.supportedConstraints.count)",
            processedValue: "\(processed.supportedConstraints.count)",
            matches: real.supportedConstraints.count == processed.supportedConstraints.count
        ))

        return results
    }

    // MARK: - Local Multi-Camera & Preset Real-vs-Injected Verifier

    static func reconcileAuditForSnapshot(
        profile: DeviceProfile,
        realSnapshot: MediaSnapshot?
    ) -> DeviceAuditProfile {
        var reconciled = DeviceAuditProfile.iPhone.reconciled(withScannedProfile: profile)
        guard let realSnapshot else { return reconciled }
        let realVids = realSnapshot.devices.filter { $0.kind == "videoinput" }
        let realMics = realSnapshot.devices.filter { $0.kind == "audioinput" }
        guard !realVids.isEmpty else { return reconciled }

        var updatedCams = reconciled.cameras
        for (idx, rv) in realVids.enumerated() where idx < updatedCams.count {
            let shapedDid = AuditIdentifier.isShaped(rv.deviceId) ? rv.deviceId : updatedCams[idx].deviceId
            let shapedGid = AuditIdentifier.isShaped(rv.groupId) ? rv.groupId : updatedCams[idx].groupId
            var cam = updatedCams[idx]
            cam.pinnedDeviceId = shapedDid
            cam.pinnedGroupId = shapedGid
            cam.deviceIdPrefix = String(shapedDid.prefix(8)).lowercased()
            if !rv.label.isEmpty { cam.label = rv.label }
            if idx == 0, let rs = realSnapshot.trackSettings, rs.width > 0, rs.height > 0 {
                cam.defaultMode = AuditMode(width: rs.width, height: rs.height)
                if rs.frameRate > 0 { cam.grantedFrameRate = rs.frameRate }
            }
            if idx == 0, let rc = realSnapshot.trackCapabilities, rc.widthMax > 0, rc.heightMax > 0 {
                cam.nativeMaxMode = AuditMode(width: rc.widthMax, height: rc.heightMax)
                if rc.frameRateMax > 0 {
                    cam.frameRateSteps = Array(Set(cam.frameRateSteps + [rc.frameRateMax])).sorted()
                }
            }
            updatedCams[idx] = cam
        }
        reconciled.cameras = updatedCams

        if !realMics.isEmpty {
            var updatedMics = reconciled.microphones
            for (idx, rm) in realMics.enumerated() where idx < updatedMics.count {
                let shapedDid = AuditIdentifier.isShaped(rm.deviceId) ? rm.deviceId : updatedMics[idx].deviceId
                var mic = updatedMics[idx]
                mic.pinnedDeviceId = shapedDid
                if AuditIdentifier.isShaped(rm.groupId) { mic.pinnedGroupId = rm.groupId }
                mic.deviceIdPrefix = String(shapedDid.prefix(8)).lowercased()
                if !rm.label.isEmpty { mic.label = rm.label }
                updatedMics[idx] = mic
            }
            reconciled.microphones = updatedMics
        }
        return reconciled
    }

    static let localVariationVerificationScript: String = """
    (async function(){
        var md=navigator.mediaDevices;
        if(!md)return JSON.stringify({error:'no mediaDevices'});
        var devs=await md.enumerateDevices();
        var vDevs=devs.filter(function(d){return d.kind==='videoinput';});
        var aDevs=devs.filter(function(d){return d.kind==='audioinput';});
        var camResults=[];
        for(var i=0;i<vDevs.length;i++){
            var vd=vDevs[i];
            var entry={
                order:i,
                enumDeviceId:vd.deviceId||'',
                enumGroupId:vd.groupId||'',
                enumLabel:vd.label||'',
                trackLabel:'',
                settings:{},
                capabilities:{},
                presets:[]
            };
            try{
                var st=await md.getUserMedia({video:{deviceId:{exact:vd.deviceId}},audio:false});
                var vt=st.getVideoTracks()[0];
                if(vt){
                    entry.trackLabel=vt.label||'';
                    entry.settings=vt.getSettings?vt.getSettings():{};
                    entry.capabilities=vt.getCapabilities?vt.getCapabilities():{};
                    var presetChecks=[
                        {name:'1080p-min-pinned',c:{width:{min:1920,ideal:1920},height:{min:1080,ideal:1080}}},
                        {name:'1080p-landscape',c:{width:{ideal:1920},height:{ideal:1080}}},
                        {name:'720p-landscape',c:{width:{ideal:1280},height:{ideal:720}}},
                        {name:'vga',c:{width:{ideal:640},height:{ideal:480}}}
                    ];
                    for(var pi=0;pi<presetChecks.length;pi++){
                        var pc=presetChecks[pi];
                        try{
                            await vt.applyConstraints(pc.c);
                            var ps=vt.getSettings?vt.getSettings():{};
                            entry.presets.push({
                                name:pc.name,
                                width:ps.width||0,
                                height:ps.height||0,
                                deviceId:ps.deviceId||'',
                                ok:true
                            });
                        }catch(_pe){
                            entry.presets.push({name:pc.name,width:0,height:0,deviceId:'',ok:false});
                        }
                    }
                    st.getTracks().forEach(function(t){t.stop();});
                }
            }catch(_e){}
            camResults.push(entry);
        }
        var micResults=[];
        for(var j=0;j<aDevs.length;j++){
            var ad=aDevs[j];
            micResults.push({
                order:j,
                enumDeviceId:ad.deviceId||'',
                enumGroupId:ad.groupId||'',
                enumLabel:ad.label||''
            });
        }
        return JSON.stringify({cameras:camResults,microphones:micResults});
    })()
    """

    func runLocalVariationVerification(profile: DeviceProfile) async -> WebKitVariationVerificationResult? {
        let audit = DeviceAuditProfile.iPhone.reconciled(withScannedProfile: profile)
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        config.userContentController.addUserScript(WKUserScript(
            source: StyleSheetProvider.patchScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        config.userContentController.addUserScript(WKUserScript(
            source: StyleSheetProvider.profileApplyScript(from: profile),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))

        var settings = MediaBehaviorSettings()
        settings.useAuditProfile = true
        settings.pinRawDeviceIds = true
        let behaviorJS = StyleSheetProvider.behaviorApplyScript(
            settings: settings,
            audit: audit,
            reportStatus: false,
            errorCapture: false
        )
        config.userContentController.addUserScript(WKUserScript(
            source: behaviorJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))

        let activateJS = """
        (function(){
        var s=\(StyleSheetProvider.fslStateAccessorJS);
        if(!s)return;
        s.a=true;
        s.ra=true;
        s.gr=true;
        s.mgr=true;
        s.pinIds=true;
        if(s._siteIds)s._siteIds();
        s.is='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        s.vs=null;
        })();
        """
        config.userContentController.addUserScript(WKUserScript(
            source: activateJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = StyleSheetProvider.safariUserAgent(for: audit)
        self.webView = wv
        defer { self.webView = nil }

        wv.loadHTMLString("<html><body></body></html>", baseURL: URL(string: "https://webkit-verify.local/"))
        try? await Task.sleep(for: .milliseconds(450))

        guard let jsonStr = try? await wv.callAsyncJavaScript(
            Self.localVariationVerificationScript,
            arguments: [:],
            contentWorld: .page
        ) as? String else {
            return nil
        }
        return Self.evaluateLocalVariationVerification(jsonStr: jsonStr, expectedAudit: audit)
    }

    static func evaluateLocalVariationVerification(
        jsonStr: String,
        expectedAudit: DeviceAuditProfile
    ) -> WebKitVariationVerificationResult? {
        guard let data = jsonStr.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let camResults = dict["cameras"] as? [[String: Any]] ?? []
        let micResults = dict["microphones"] as? [[String: Any]] ?? []
        let expectedCams = expectedAudit.cameras.sorted { $0.order < $1.order }
        let expectedMics = expectedAudit.microphones.sorted { $0.order < $1.order }

        var comparisons: [MediaComparisonResult] = []
        var summaries: [String] = []
        var presetsVerified = 0

        comparisons.append(MediaComparisonResult(
            field: "WebKit Video Device Count",
            realValue: "\(expectedCams.count)",
            processedValue: "\(camResults.count)",
            matches: expectedCams.count == camResults.count
        ))
        comparisons.append(MediaComparisonResult(
            field: "WebKit Audio Device Count",
            realValue: "\(expectedMics.count)",
            processedValue: "\(micResults.count)",
            matches: expectedMics.count == micResults.count
        ))

        for (idx, expCam) in expectedCams.enumerated() where idx < camResults.count {
            let actual = camResults[idx]
            let enumDid = actual["enumDeviceId"] as? String ?? ""
            let enumGid = actual["enumGroupId"] as? String ?? ""
            let enumLbl = actual["enumLabel"] as? String ?? ""
            let settings = actual["settings"] as? [String: Any] ?? [:]
            let caps = actual["capabilities"] as? [String: Any] ?? [:]
            let presets = actual["presets"] as? [[String: Any]] ?? []

            let didMatch = enumDid == expCam.deviceId && (settings["deviceId"] as? String ?? "") == expCam.deviceId
            let gidMatch = enumGid == expCam.groupId && (settings["groupId"] as? String ?? "") == expCam.groupId
            let lblMatch = enumLbl == expCam.label && (actual["trackLabel"] as? String ?? "") == expCam.label
            let facingMatch = (settings["facingMode"] as? String ?? "") == expCam.facingMode
            let wbSetting = settings["whiteBalanceMode"] as? String
            let wbMatch = expCam.whiteBalanceModes.isEmpty ? (wbSetting == nil) : (wbSetting != nil)
            let capWidth = (caps["width"] as? [String: Any])?["max"] as? Int ?? 0
            let capHeight = (caps["height"] as? [String: Any])?["max"] as? Int ?? 0
            let capMatch = capWidth == expCam.maxWidth && capHeight == expCam.maxHeight

            comparisons.append(MediaComparisonResult(
                field: "\(expCam.label): Device & Group ID",
                realValue: "\(expCam.deviceId.prefix(12))… / \(expCam.groupId.prefix(12))…",
                processedValue: "\(enumDid.prefix(12))… / \(enumGid.prefix(12))…",
                matches: didMatch && gidMatch
            ))
            comparisons.append(MediaComparisonResult(
                field: "\(expCam.label): Label & Facing",
                realValue: "\(expCam.label) (\(expCam.facingMode))",
                processedValue: "\(enumLbl) (\(settings["facingMode"] as? String ?? ""))",
                matches: lblMatch && facingMatch
            ))
            comparisons.append(MediaComparisonResult(
                field: "\(expCam.label): Sensor Max & WhiteBalance",
                realValue: "\(expCam.maxWidth)x\(expCam.maxHeight) wb:\(expCam.whiteBalanceModes.isEmpty ? "none" : "yes")",
                processedValue: "\(capWidth)x\(capHeight) wb:\(wbSetting == nil ? "none" : "yes")",
                matches: capMatch && wbMatch
            ))

            var camPresetPass = 0
            for p in presets {
                let pName = p["name"] as? String ?? ""
                let ok = p["ok"] as? Bool ?? false
                let pDid = p["deviceId"] as? String ?? ""
                let pw = p["width"] as? Int ?? 0
                let ph = p["height"] as? Int ?? 0
                let stableId = pDid == expCam.deviceId
                let sizeValid: Bool
                if pName == "1080p-min-pinned" && expCam.maxWidth >= 1920 {
                    sizeValid = pw >= 1920 && ph >= 1080
                } else {
                    sizeValid = pw > 0 && ph > 0
                }
                if ok && stableId && sizeValid {
                    camPresetPass += 1
                    presetsVerified += 1
                }
                comparisons.append(MediaComparisonResult(
                    field: "\(expCam.label) [\(pName)]",
                    realValue: "\(expCam.deviceId.prefix(8)) (\(pName))",
                    processedValue: "\(pDid.prefix(8)) \(pw)x\(ph)",
                    matches: ok && stableId && sizeValid
                ))
            }
            summaries.append("\(expCam.label): \(didMatch && gidMatch && lblMatch && capMatch && wbMatch ? "PASS" : "CHECK") (\(camPresetPass)/\(presets.count) presets)")
        }

        for (idx, expMic) in expectedMics.enumerated() where idx < micResults.count {
            let actual = micResults[idx]
            let enumDid = actual["enumDeviceId"] as? String ?? ""
            let enumGid = actual["enumGroupId"] as? String ?? ""
            let enumLbl = actual["enumLabel"] as? String ?? ""
            let expGid = expMic.groupId(in: expectedCams)
            comparisons.append(MediaComparisonResult(
                field: "Mic #\(idx + 1): ID & Camera Group",
                realValue: "\(expMic.deviceId.prefix(12))… / \(expGid.prefix(12))…",
                processedValue: "\(enumDid.prefix(12))… / \(enumGid.prefix(12))…",
                matches: enumDid == expMic.deviceId && enumGid == expGid && enumLbl == expMic.label
            ))
        }

        let passed = comparisons.filter(\.matches).count
        let total = comparisons.count
        let pct = total > 0 ? (Double(passed) / Double(total)) * 100.0 : 0.0
        return WebKitVariationVerificationResult(
            camerasVerified: min(expectedCams.count, camResults.count),
            microphonesVerified: min(expectedMics.count, micResults.count),
            presetsVerified: presetsVerified,
            totalChecks: total,
            passedChecks: passed,
            matchPercentage: pct,
            perCameraSummaries: summaries,
            comparisons: comparisons
        )
    }
}

/// Reports the moment the page's navigation settles — finished or failed —
/// into a stream the loader is waiting on, and grants the media permissions
/// the test page needs.
private final class MediaTestCoordinator: NSObject, WKNavigationDelegate {
    private let onSettled: AsyncStream<Void>.Continuation

    init(onSettled: AsyncStream<Void>.Continuation) {
        self.onSettled = onSettled
        super.init()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        onSettled.yield()
        onSettled.finish()
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(.allow)
    }
}
