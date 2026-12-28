import AVFoundation
import UIKit
import WebKit

nonisolated enum SetupPhase: Sendable {
    case idle
    case requestingPermissions
    case discoveringDevices
    case testingDevice(String)
    case discoveringMicrophones
    case testingMicrophone(String)
    case probingWebKitCameras(String)
    case gatheringWebFingerprint
    case verifyingWebKitVariations
    case mediaTestReal
    case mediaTestProcessed
    case mediaTestComparing
    case complete
    case failed(String)

    var label: String {
        switch self {
        case .idle: "Ready"
        case .requestingPermissions: "Requesting permissions…"
        case .discoveringDevices: "Discovering devices…"
        case .testingDevice(let name): "Testing \(name)…"
        case .discoveringMicrophones: "Discovering microphones…"
        case .testingMicrophone(let name): "Testing \(name)…"
        case .probingWebKitCameras(let detail): "Probing WebKit cameras (\(detail))…"
        case .gatheringWebFingerprint: "Gathering web fingerprint…"
        case .verifyingWebKitVariations: "Verifying WebKit camera & mic variations…"
        case .mediaTestReal: "Loading Loom media test (real)…"
        case .mediaTestProcessed: "Loading Loom media test (processed)…"
        case .mediaTestComparing: "Comparing original vs processed…"
        case .complete: "Setup complete"
        case .failed(let msg): "Failed: \(msg)"
        }
    }
}

@Observable
@MainActor
final class SetupService {
    var phase: SetupPhase = .idle
    var progress: Double = 0
    var isScanning: Bool = false

    private var webView: WKWebView?
    private let mediaTestService = MediaTestService()
    private let fingerprintService = FingerprintService()

    init() {
        CameraArbiter.shared.registerStop(.testClip) {
            // Motion-match shares this owner and stops its own recorder.
            // Setup must drop whichever capture session it currently holds,
            // or a preempted scan keeps the device after the arbiter moves on.
            SetupCameraHold.shared.stopNow()
        }
    }

    func runFullScan() async -> DeviceProfile? {
        isScanning = true
        progress = 0

        phase = .requestingPermissions
        progress = 0.05

        let camGranted = await requestPermission(for: .video)
        guard camGranted else {
            phase = .failed("Camera permission denied")
            isScanning = false
            return nil
        }

        let micGranted = await requestPermission(for: .audio)
        guard micGranted else {
            phase = .failed("Microphone permission denied")
            isScanning = false
            return nil
        }
        progress = 0.1

        phase = .discoveringDevices
        let hardware = gatherHardwareSpec()
        progress = 0.12

        let captureDevices = discoverAllDevices()
        progress = 0.15

        var deviceSpecs: [CameraDeviceSpec] = []
        let deviceCount = max(captureDevices.count, 1)

        for (index, device) in captureDevices.enumerated() {
            phase = .testingDevice(device.localizedName)
            let spec = await testDevice(device)
            deviceSpecs.append(spec)
            progress = 0.15 + (0.45 * Double(index + 1) / Double(deviceCount))
        }

        phase = .discoveringMicrophones
        progress = 0.62
        let micDevices = discoverAllMicrophones()
        var micSpecs: [MicrophoneDeviceSpec] = []
        let micCount = max(micDevices.count, 1)

        for (index, device) in micDevices.enumerated() {
            phase = .testingMicrophone(device.localizedName)
            let spec = await testMicrophoneDevice(device)
            micSpecs.append(spec)
            progress = 0.62 + (0.1 * Double(index + 1) / Double(micCount))
        }

        phase = .probingWebKitCameras("enumerating lenses & presets")
        progress = 0.72
        let webKitProbe = await probeWebKitVariations(
            hardwareCameras: &deviceSpecs,
            hardwareMicrophones: &micSpecs
        )

        phase = .gatheringWebFingerprint
        progress = 0.75
        let fingerprint = await gatherWebFingerprint()
        progress = 0.76

        let fpBaseline = await fingerprintService.captureBaseline()
        progress = 0.78

        let frontDev = deviceSpecs.first { $0.position == .front && ($0.label == "Front Camera" || $0.deviceType == "Wide Angle") }
            ?? deviceSpecs.first { $0.position == .front }
        let backDev = deviceSpecs.first { $0.position == .back && ($0.label == "Back Camera" || $0.deviceType == "Wide Angle") }
            ?? deviceSpecs.first { $0.position == .back }

        var tempProfile = DeviceProfile(
            name: hardware.modelName,
            deviceHardware: hardware,
            cameras: deviceSpecs,
            microphones: micSpecs,
            webFingerprint: fingerprint,
            preferredFrontCameraID: frontDev?.id,
            preferredBackCameraID: backDev?.id,
            preferredMicrophoneID: micSpecs.first?.id,
            fingerprintBaseline: fpBaseline,
            webKitCameras: webKitProbe.cameras.isEmpty ? nil : webKitProbe.cameras,
            webKitMicrophones: webKitProbe.microphones.isEmpty ? nil : webKitProbe.microphones
        )

        phase = .verifyingWebKitVariations
        progress = 0.80
        let localVerification = await mediaTestService.runLocalVariationVerification(profile: tempProfile)
        tempProfile.webKitVerification = localVerification

        phase = .mediaTestReal
        progress = 0.85
        let testResult = await mediaTestService.runMediaTest(profile: tempProfile)
        progress = 0.98

        if let testResult {
            tempProfile.mediaTestResult = testResult
        } else if let fallbackResult = localVerification?.asMediaTestResult {
            tempProfile.mediaTestResult = fallbackResult
        }

        phase = .complete
        progress = 1.0
        isScanning = false
        return tempProfile
    }

    private func requestPermission(for mediaType: AVMediaType) async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: mediaType)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: mediaType)
        default:
            return false
        }
    }

    /// The window's own screen. `UIScreen.main` is the old accessor and is
    /// not used; setup always runs from a visible scene.
    private func currentScreen() -> UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return active?.screen
    }

    private func gatherHardwareSpec() -> DeviceHardwareSpec {
        let device = UIDevice.current
        let screen = currentScreen()
        let processInfo = ProcessInfo.processInfo

        var systemInfo = utsname()
        uname(&systemInfo)
        let identifier = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(validatingCString: $0) ?? "Unknown"
            }
        }

        return DeviceHardwareSpec(
            modelName: device.name == device.model || device.name.isEmpty
                ? device.model
                : device.model + " " + device.name,
            modelIdentifier: identifier,
            systemName: device.systemName,
            systemVersion: device.systemVersion,
            processorCount: processInfo.processorCount,
            physicalMemoryGB: Double(processInfo.physicalMemory) / (1024 * 1024 * 1024),
            screenNativeBounds: screen.map { "\(Int($0.nativeBounds.width))x\(Int($0.nativeBounds.height))" } ?? "0x0",
            screenScale: screen.map { Double($0.scale) } ?? 1,
            screenNativeScale: screen.map { Double($0.nativeScale) } ?? 1,
            identifierForVendor: device.identifierForVendor?.uuidString
        )
    }

    private func discoverAllDevices() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [
                .builtInWideAngleCamera,
                .builtInUltraWideCamera,
                .builtInTelephotoCamera,
                .builtInDualCamera,
                .builtInDualWideCamera,
                .builtInTripleCamera,
                .builtInTrueDepthCamera,
                .builtInLiDARDepthCamera,
                .external
            ],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices
    }

    private func discoverAllMicrophones() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified
        )
        return discovery.devices
    }

    private func testDevice(_ device: AVCaptureDevice) async -> CameraDeviceSpec {
        let position = CameraPosition(device.position)

        let deviceTypeString = deviceTypeLabel(device.deviceType)

        let presets: [AVCaptureSession.Preset] = [
            .low, .medium, .high, .photo,
            .hd1280x720, .hd1920x1080, .hd4K3840x2160,
            .vga640x480, .iFrame960x540, .iFrame1280x720
        ]
        var supportedPresetNames: [String] = []
        let tempSession = AVCaptureSession()
        let setupHeld = CameraArbiter.shared.acquireSetup()
        defer {
            SetupCameraHold.shared.detach(tempSession)
            if setupHeld { CameraArbiter.shared.releaseSetup() }
        }
        if setupHeld, let input = try? AVCaptureDeviceInput(device: device) {
            SetupCameraHold.shared.attach(tempSession)
            tempSession.beginConfiguration()
            if tempSession.canAddInput(input) {
                tempSession.addInput(input)
            }
            tempSession.commitConfiguration()
            for preset in presets {
                if tempSession.canSetSessionPreset(preset) {
                    supportedPresetNames.append(preset.rawValue)
                }
            }
        }

        var formats: [CameraFormatSpec] = []
        var maxWidth = 0
        var maxHeight = 0
        var globalMaxFPS: Double = 0
        var globalMinFPS: Double = 999

        for format in device.formats {
            let desc = format.formatDescription
            let dims = CMVideoFormatDescriptionGetDimensions(desc)
            let w = Int(dims.width)
            let h = Int(dims.height)

            var fmtMaxFPS: Double = 0
            var fmtMinFPS: Double = 999
            for range in format.videoSupportedFrameRateRanges {
                fmtMaxFPS = max(fmtMaxFPS, range.maxFrameRate)
                fmtMinFPS = min(fmtMinFPS, range.minFrameRate)
            }

            if w * h > maxWidth * maxHeight {
                maxWidth = w
                maxHeight = h
            }
            globalMaxFPS = max(globalMaxFPS, fmtMaxFPS)
            globalMinFPS = min(globalMinFPS, fmtMinFPS)

            let mediaType = CMFormatDescriptionGetMediaSubType(desc)
            let mediaTypeStr = String(format: "%c%c%c%c",
                                       (mediaType >> 24) & 0xFF,
                                       (mediaType >> 16) & 0xFF,
                                       (mediaType >> 8) & 0xFF,
                                       mediaType & 0xFF)

            formats.append(CameraFormatSpec(
                width: w,
                height: h,
                maxFrameRate: fmtMaxFPS,
                minFrameRate: fmtMinFPS,
                mediaType: mediaTypeStr,
                videoFieldOfView: format.videoFieldOfView,
                isMultiCamSupported: format.isMultiCamSupported
            ))
        }

        let activeFormat = device.activeFormat
        let activeDims = CMVideoFormatDescriptionGetDimensions(activeFormat.formatDescription)
        // `activeVideoMinFrameDuration` is the shortest interval the device will
        // deliver (the fastest rate); `activeVideoMaxFrameDuration` is the longest
        // (slowest). Diagnostics reads the min side, so the stored active rate must
        // too — reading the max side made conversion target the slowest rate while
        // diagnostics showed the fastest.
        let activeMinFPS = device.activeVideoMinFrameDuration.isValid && device.activeVideoMinFrameDuration.seconds > 0
            ? 1.0 / device.activeVideoMinFrameDuration.seconds
            : 30

        let colorSpace: String
        switch device.activeColorSpace {
        case .sRGB: colorSpace = "sRGB"
        case .P3_D65: colorSpace = "P3_D65"
        case .HLG_BT2020: colorSpace = "HLG_BT2020"
        case .appleLog: colorSpace = "AppleLog"
        default: colorSpace = "unknown"
        }

        let exposureSecs = CMTimeGetSeconds(device.exposureDuration)
        // AVFoundation exposes the field of view in degrees, not a focal length in
        // millimetres — stamping 69° as 69mm produced impossible lens values. The
        // EXIF layer falls back to the report-sourced values when this is nil.
        let lensAperture = device.lensAperture

        let gains = device.deviceWhiteBalanceGains
        let gainsStr = String(format: "R:%.2f G:%.2f B:%.2f", gains.redGain, gains.greenGain, gains.blueGain)

        var testBitrate: Int?
        var testDuration: Double?
        var testCodec: String?
        var testColorPrimaries: String?
        var testTransferFunc: String?
        var testColorMatrix: String?
        var testProfileLevel: String?

        let clipResult = await recordTestClip(device: device)
        if let clip = clipResult {
            testBitrate = clip.bitrate
            testDuration = clip.duration
            testCodec = clip.codec
            testColorPrimaries = clip.colorPrimaries
            testTransferFunc = clip.transferFunction
            testColorMatrix = clip.colorMatrix
            testProfileLevel = clip.profileLevel
            try? FileManager.default.removeItem(at: clip.url)
        }

        return CameraDeviceSpec(
            id: device.uniqueID,
            label: device.localizedName,
            position: position,
            deviceType: deviceTypeString,
            uniqueID: device.uniqueID,
            modelID: device.modelID,
            manufacturer: device.manufacturer,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            activeWidth: Int(activeDims.width),
            activeHeight: Int(activeDims.height),
            maxFrameRate: globalMaxFPS,
            activeFrameRate: activeMinFPS,
            minFrameRate: globalMinFPS,
            hasFlash: device.hasFlash,
            hasTorch: device.hasTorch,
            isAutoFocusSupported: device.isFocusModeSupported(.autoFocus),
            maxZoomFactor: device.maxAvailableVideoZoomFactor,
            minISO: device.activeFormat.minISO,
            maxISO: device.activeFormat.maxISO,
            supportedPresets: supportedPresetNames,
            supportedFormats: Self.dedupeFormats(formats),
            testClipDuration: testDuration,
            testClipBitrate: testBitrate,
            testClipCodec: testCodec,
            testClipColorPrimaries: testColorPrimaries,
            testClipTransferFunction: testTransferFunc,
            testClipColorMatrix: testColorMatrix,
            testClipProfileLevel: testProfileLevel,
            activeColorSpace: colorSpace,
            exposureDurationSeconds: exposureSecs,
            focalLength: nil,
            lensAperture: lensAperture,
            whiteBalanceGains: gainsStr
        )
    }

    private func testMicrophoneDevice(_ device: AVCaptureDevice) async -> MicrophoneDeviceSpec {
        let position = CameraPosition(device.position)

        let deviceTypeStr: String
        if device.deviceType == .microphone {
            deviceTypeStr = "Built-in Microphone"
        } else {
            deviceTypeStr = "Microphone"
        }

        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playAndRecord, mode: .measurement)
        try? audioSession.setActive(true)

        let sampleRate = audioSession.sampleRate
        let channelCount = audioSession.inputNumberOfChannels
        let preferredSampleRate = audioSession.preferredSampleRate
        let preferredBufferDuration = audioSession.preferredIOBufferDuration

        var dataSources: [MicrophoneDataSource] = []
        if let sources = audioSession.inputDataSources {
            for source in sources {
                // Deduplicated in first-seen order: the same pattern listed
                // twice is a tell, but so is an order the hardware never used.
                var patterns: [String] = []
                var seenPatterns = Set<String>()
                for raw in source.supportedPolarPatterns ?? [] {
                    let name = patternName(raw)
                    if seenPatterns.insert(name).inserted { patterns.append(name) }
                }
                let selectedPattern = source.selectedPolarPattern.map { patternName($0) }

                dataSources.append(MicrophoneDataSource(
                    dataSourceID: source.dataSourceID.intValue,
                    dataSourceName: source.dataSourceName,
                    orientation: source.orientation?.rawValue,
                    location: source.location?.rawValue,
                    selectedPolarPattern: selectedPattern,
                    supportedPolarPatterns: patterns
                ))
            }
        }

        var testSampleRate: Double?
        var testBitDepth: Int?
        var testChannelCount: Int?

        let testResult = await recordTestAudio(device: device)
        if let result = testResult {
            testSampleRate = result.sampleRate
            testBitDepth = result.bitDepth
            testChannelCount = result.channelCount
        }

        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)

        return MicrophoneDeviceSpec(
            id: device.uniqueID,
            label: device.localizedName,
            uniqueID: device.uniqueID,
            modelID: device.modelID,
            manufacturer: device.manufacturer,
            position: position,
            deviceType: deviceTypeStr,
            sampleRate: sampleRate,
            channelCount: channelCount,
            preferredSampleRate: preferredSampleRate > 0 ? preferredSampleRate : sampleRate,
            preferredBufferDuration: preferredBufferDuration,
            dataSources: dataSources,
            testSampleRate: testSampleRate,
            testBitDepth: testBitDepth,
            testChannelCount: testChannelCount
        )
    }

    private func patternName(_ pattern: AVAudioSession.PolarPattern) -> String {
        switch pattern {
        case .cardioid: return "cardioid"
        case .subcardioid: return "subcardioid"
        case .omnidirectional: return "omnidirectional"
        case .stereo: return "stereo"
        default: return pattern.rawValue
        }
    }

    /// The same format listed twice under one camera is a tell. Duplicates are
    /// dropped in first-seen order, so the list keeps the shape the hardware
    /// reported.
    static func dedupeFormats(_ formats: [CameraFormatSpec]) -> [CameraFormatSpec] {
        var seen = Set<String>()
        var unique: [CameraFormatSpec] = []
        for f in formats {
            let key = "\(f.width)x\(f.height)@\(f.maxFrameRate)|\(f.mediaType)"
            if seen.insert(key).inserted { unique.append(f) }
        }
        return unique
    }

    /// Records a short clip and reads its encoding back. Runs off the main
    /// actor so `startRunning()` never blocks the UI, and gives up after five
    /// seconds rather than leaving the scan stuck on one camera.
    private func recordTestClip(device: AVCaptureDevice) async -> TestClipResult? {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mov")
        let deviceID = device.uniqueID
        // `testDevice` already holds the setup claim while it records. Taking
        // it again and releasing it here would drop the camera before that
        // device test finishes.
        // Motion Match uses the same `.testClip` owner. Only a setup hold
        // that is already current may reuse the claim.
        let alreadyHeld = CameraArbiter.shared.owner == .testClip
            && SetupCameraHold.shared.hasSession
        if !alreadyHeld {
            guard CameraArbiter.shared.acquireSetup() else { return nil }
        }
        defer {
            // Stop the clip session before the claim is released. A timeout
            // cancels the recording task, and the camera must be down before
            // anyone else is allowed to open it.
            SetupCameraHold.shared.stopNow()
            if !alreadyHeld { CameraArbiter.shared.releaseSetup() }
        }
        return await withTimeout(.seconds(5)) {
            await TestClipRecording.record(deviceID: deviceID, to: outputURL)
        } ?? nil
    }

    /// Listens to the microphone for one second and reports the first
    /// buffer's format. Same off-main, bounded shape as the clip test.
    private func recordTestAudio(device: AVCaptureDevice) async -> TestAudioResult? {
        let deviceID = device.uniqueID
        return await withTimeout(.seconds(3)) {
            await TestAudioRecording.record(deviceID: deviceID)
        } ?? nil
    }

    private func gatherWebFingerprint() async -> WebFingerprintSpec {
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 812), configuration: config)
        wv.customUserAgent = StyleSheetProvider.safariUserAgent
        self.webView = wv
        defer { self.webView = nil }

        let js = """
            (function(){
                var c=document.createElement('canvas');
                var gl=c.getContext('webgl2')||c.getContext('webgl')||c.getContext('experimental-webgl');
                var ri='',vi='',wv='';
                if(gl){
                    var ext=gl.getExtension('WEBGL_debug_renderer_info');
                    if(ext){
                        ri=gl.getParameter(ext.UNMASKED_RENDERER_WEBGL)||'';
                        vi=gl.getParameter(ext.UNMASKED_VENDOR_WEBGL)||'';
                    }
                    wv=gl.getParameter(gl.VERSION)||'';
                }
                return JSON.stringify({
                    userAgent:navigator.userAgent,
                    platform:navigator.platform,
                    language:navigator.language,
                    languages:Array.from(navigator.languages||[]),
                    hardwareConcurrency:navigator.hardwareConcurrency||0,
                    deviceMemory:(typeof navigator.deviceMemory==='number')?navigator.deviceMemory:null,
                    maxTouchPoints:navigator.maxTouchPoints||0,
                    screenWidth:screen.width,
                    screenHeight:screen.height,
                    screenColorDepth:screen.colorDepth,
                    devicePixelRatio:window.devicePixelRatio||1,
                    timezoneOffset:new Date().getTimezoneOffset(),
                    timezone:Intl.DateTimeFormat().resolvedOptions().timeZone||'',
                    doNotTrack:navigator.doNotTrack||null,
                    vendor:navigator.vendor||'',
                    rendererInfo:ri,
                    vendorInfo:vi,
                    webglVersion:wv
                });
            })();
            """

        wv.loadHTMLString("<html><body></body></html>", baseURL: nil)

        // The blank page needs a moment to exist before the script can run
        // against it; this pause is part of the scan's own task, so cancelling
        // the scan cancels the wait.
        try? await Task.sleep(for: .milliseconds(500))

        // Honest fallback: if the WebView reading failed, the spec carries
        // empty values and an explicit `wasMeasured == false` instead of
        // invented numbers presented as a real scan.
        var spec = WebFingerprintSpec(
            userAgent: "", platform: "", language: "",
            languages: [], hardwareConcurrency: 0,
            deviceMemory: nil, maxTouchPoints: 0,
            screenWidth: 0, screenHeight: 0,
            screenColorDepth: 0, devicePixelRatio: 1,
            timezoneOffset: 0, timezone: "",
            doNotTrack: nil, vendor: "",
            rendererInfo: "", vendorInfo: "", webglVersion: "",
            wasMeasured: false
        )

        let result = try? await wv.evaluateJavaScript(js)
        if let jsonStr = result as? String,
           let data = jsonStr.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            spec.userAgent = dict["userAgent"] as? String ?? ""
            spec.platform = dict["platform"] as? String ?? ""
            spec.language = dict["language"] as? String ?? ""
            spec.languages = dict["languages"] as? [String] ?? []
            spec.hardwareConcurrency = dict["hardwareConcurrency"] as? Int ?? 0
            spec.deviceMemory = dict["deviceMemory"] as? Int
            spec.maxTouchPoints = dict["maxTouchPoints"] as? Int ?? 0
            spec.screenWidth = dict["screenWidth"] as? Int ?? 0
            spec.screenHeight = dict["screenHeight"] as? Int ?? 0
            spec.screenColorDepth = dict["screenColorDepth"] as? Int ?? 0
            spec.devicePixelRatio = dict["devicePixelRatio"] as? Double ?? 1
            spec.timezoneOffset = dict["timezoneOffset"] as? Int ?? 0
            spec.timezone = dict["timezone"] as? String ?? ""
            spec.doNotTrack = dict["doNotTrack"] as? String
            spec.vendor = dict["vendor"] as? String ?? ""
            spec.rendererInfo = dict["rendererInfo"] as? String ?? ""
            spec.vendorInfo = dict["vendorInfo"] as? String ?? ""
            spec.webglVersion = dict["webglVersion"] as? String ?? ""
            spec.wasMeasured = true
        }

        // Keep the language the phone actually reported. The stock Safari
        // capture on this Melbourne phone answered `en-US`.
        return spec
    }

    private func deviceTypeLabel(_ type: AVCaptureDevice.DeviceType) -> String {
        switch type {
        case .builtInWideAngleCamera: return "Wide Angle"
        case .builtInUltraWideCamera: return "Ultra Wide"
        case .builtInTelephotoCamera: return "Telephoto"
        case .builtInDualCamera: return "Dual"
        case .builtInDualWideCamera: return "Dual Wide"
        case .builtInTripleCamera: return "Triple"
        case .builtInTrueDepthCamera: return "TrueDepth"
        case .builtInLiDARDepthCamera: return "LiDAR"
        case .external: return "External"
        default: return "Unknown"
        }
    }

    // MARK: - WebKit Multi-Lens & Preset Camera/Microphone Variation Scanner

    static let probeWebKitVariationsScript: String = """
    (async function(){
        var out={cameras:[],microphones:[],error:null};
        var md=navigator.mediaDevices;
        if(!md||!md.enumerateDevices||!md.getUserMedia)return JSON.stringify({cameras:[],microphones:[],error:'mediaDevices unavailable'});
        try{
            var unlockStream=null;
            try{unlockStream=await md.getUserMedia({video:true,audio:true});}catch(_e1){
                try{unlockStream=await md.getUserMedia({video:true,audio:false});}catch(_e2){}
                try{var aStr=await md.getUserMedia({video:false,audio:true});aStr.getTracks().forEach(function(t){t.stop();});}catch(_e3){}
            }
            if(unlockStream)unlockStream.getTracks().forEach(function(t){t.stop();});
            var devs=await md.enumerateDevices();
            var vDevs=devs.filter(function(d){return d.kind==='videoinput';});
            var aDevs=devs.filter(function(d){return d.kind==='audioinput';});
            var presetDefs=[
                {name:'default',c:null},
                {name:'4K-2160p',w:3840,h:2160,c:{width:{ideal:3840},height:{ideal:2160}}},
                {name:'1080p-landscape',w:1920,h:1080,c:{width:{ideal:1920},height:{ideal:1080}}},
                {name:'1080p-min-pinned',w:1920,h:1080,c:{width:{min:1920,ideal:1920},height:{min:1080,ideal:1080}}},
                {name:'1080p-portrait',w:1080,h:1920,c:{width:{ideal:1080},height:{ideal:1920}}},
                {name:'720p-landscape',w:1280,h:720,c:{width:{ideal:1280},height:{ideal:720}}},
                {name:'720p-portrait',w:720,h:1280,c:{width:{ideal:720},height:{ideal:1280}}},
                {name:'vga-landscape',w:640,h:480,c:{width:{ideal:640},height:{ideal:480}}},
                {name:'vga-portrait',w:480,h:640,c:{width:{ideal:480},height:{ideal:640}}},
                {name:'square-1x1',ar:1.0,c:{aspectRatio:{ideal:1.0}}},
                {name:'fps-60',fps:60,c:{frameRate:{ideal:60}}}
            ];
            for(var i=0;i<vDevs.length;i++){
                var vd=vDevs[i];
                var camEntry={
                    order:i,
                    deviceId:vd.deviceId||'',
                    groupId:vd.groupId||'',
                    label:vd.label||('Camera '+(i+1)),
                    facingMode:(vd.label&&vd.label.toLowerCase().indexOf('back')!==-1)?'environment':'user',
                    defaultWidth:640,defaultHeight:480,
                    defaultFrameRate:30,defaultAspectRatio:4/3,
                    defaultResizeMode:'none',
                    minWidth:1,maxWidth:1920,
                    minHeight:1,maxHeight:1080,
                    minFrameRate:1,maxFrameRate:30,
                    minAspectRatio:0.00025,maxAspectRatio:4032,
                    minZoom:1,maxZoom:1,
                    whiteBalanceModes:[],
                    resizeModes:['none','crop-and-scale'],
                    supportsTorch:false,
                    supportsPowerEfficient:false,
                    focusDistanceMin:null,
                    backgroundBlurValues:[false],
                    presets:[]
                };
                try{
                    var vc=vd.deviceId?{deviceId:{exact:vd.deviceId}}:true;
                    var st=await md.getUserMedia({video:vc,audio:false});
                    var vt=st.getVideoTracks()[0];
                    if(vt){
                        var s=vt.getSettings?vt.getSettings():{};
                        var c=vt.getCapabilities?vt.getCapabilities():{};
                        if(s.deviceId)camEntry.deviceId=s.deviceId;
                        if(s.groupId)camEntry.groupId=s.groupId;
                        if(vt.label)camEntry.label=vt.label;
                        if(s.facingMode)camEntry.facingMode=s.facingMode;
                        else if(Array.isArray(c.facingMode)&&c.facingMode[0])camEntry.facingMode=c.facingMode[0];
                        camEntry.defaultWidth=s.width||640;
                        camEntry.defaultHeight=s.height||480;
                        camEntry.defaultFrameRate=s.frameRate||30;
                        camEntry.defaultAspectRatio=s.aspectRatio||((camEntry.defaultWidth&&camEntry.defaultHeight)?(camEntry.defaultWidth/camEntry.defaultHeight):(4/3));
                        camEntry.defaultResizeMode=s.resizeMode||'none';
                        if(c.width){camEntry.minWidth=c.width.min||1;camEntry.maxWidth=c.width.max||camEntry.defaultWidth;}
                        if(c.height){camEntry.minHeight=c.height.min||1;camEntry.maxHeight=c.height.max||camEntry.defaultHeight;}
                        if(c.frameRate){camEntry.minFrameRate=c.frameRate.min||1;camEntry.maxFrameRate=c.frameRate.max||camEntry.defaultFrameRate;}
                        if(c.aspectRatio){camEntry.minAspectRatio=c.aspectRatio.min||0.00025;camEntry.maxAspectRatio=c.aspectRatio.max||camEntry.maxWidth;}
                        if(c.zoom){camEntry.minZoom=c.zoom.min||1;camEntry.maxZoom=c.zoom.max||1;}
                        if(Array.isArray(c.whiteBalanceMode))camEntry.whiteBalanceModes=c.whiteBalanceMode.slice();
                        else if(s.whiteBalanceMode)camEntry.whiteBalanceModes=[s.whiteBalanceMode];
                        if(Array.isArray(c.resizeMode)&&c.resizeMode.length)camEntry.resizeModes=c.resizeMode.slice();
                        camEntry.supportsTorch=Boolean(c.torch||(typeof s.torch==='boolean'));
                        camEntry.supportsPowerEfficient=Array.isArray(c.powerEfficient)&&c.powerEfficient.indexOf(true)>=0;
                        if(c.focusDistance&&typeof c.focusDistance.min==='number')camEntry.focusDistanceMin=c.focusDistance.min;
                        if(Array.isArray(c.backgroundBlur))camEntry.backgroundBlurValues=c.backgroundBlur.slice();
                        camEntry.presets.push({
                            presetName:'default',
                            requestedWidth:null,requestedHeight:null,requestedFrameRate:null,requestedAspectRatio:null,
                            grantedWidth:camEntry.defaultWidth,grantedHeight:camEntry.defaultHeight,
                            grantedFrameRate:camEntry.defaultFrameRate,grantedAspectRatio:camEntry.defaultAspectRatio,
                            resizeMode:camEntry.defaultResizeMode,succeeded:true
                        });
                        if(vt.applyConstraints){
                            var maxC={width:{ideal:camEntry.maxWidth},height:{ideal:camEntry.maxHeight}};
                            try{
                                await vt.applyConstraints(maxC);
                                var ms=vt.getSettings?vt.getSettings():{};
                                camEntry.presets.push({
                                    presetName:'max-sensor',
                                    requestedWidth:camEntry.maxWidth,requestedHeight:camEntry.maxHeight,
                                    requestedFrameRate:null,requestedAspectRatio:null,
                                    grantedWidth:ms.width||camEntry.defaultWidth,grantedHeight:ms.height||camEntry.defaultHeight,
                                    grantedFrameRate:ms.frameRate||camEntry.defaultFrameRate,
                                    grantedAspectRatio:ms.aspectRatio||((ms.width&&ms.height)?(ms.width/ms.height):camEntry.defaultAspectRatio),
                                    resizeMode:ms.resizeMode||'none',succeeded:true
                                });
                            }catch(_me){}
                            for(var pi=1;pi<presetDefs.length;pi++){
                                var pd=presetDefs[pi];
                                try{
                                    await vt.applyConstraints(pd.c);
                                    var ps=vt.getSettings?vt.getSettings():{};
                                    camEntry.presets.push({
                                        presetName:pd.name,
                                        requestedWidth:pd.w||null,requestedHeight:pd.h||null,
                                        requestedFrameRate:pd.fps||null,requestedAspectRatio:pd.ar||null,
                                        grantedWidth:ps.width||camEntry.defaultWidth,grantedHeight:ps.height||camEntry.defaultHeight,
                                        grantedFrameRate:ps.frameRate||camEntry.defaultFrameRate,
                                        grantedAspectRatio:ps.aspectRatio||((ps.width&&ps.height)?(ps.width/ps.height):camEntry.defaultAspectRatio),
                                        resizeMode:ps.resizeMode||'none',succeeded:true
                                    });
                                }catch(_pe){
                                    camEntry.presets.push({
                                        presetName:pd.name,
                                        requestedWidth:pd.w||null,requestedHeight:pd.h||null,
                                        requestedFrameRate:pd.fps||null,requestedAspectRatio:pd.ar||null,
                                        grantedWidth:0,grantedHeight:0,grantedFrameRate:0,grantedAspectRatio:0,
                                        resizeMode:'none',succeeded:false
                                    });
                                }
                            }
                        }
                        st.getTracks().forEach(function(t){t.stop();});
                    }
                }catch(_ce){}
                out.cameras.push(camEntry);
            }
            for(var j=0;j<aDevs.length;j++){
                var ad=aDevs[j];
                var matchedCam=out.cameras.find(function(c){return c.groupId&&c.groupId===ad.groupId;});
                var micEntry={
                    order:j,
                    deviceId:ad.deviceId||'',
                    groupId:ad.groupId||'',
                    groupWithCameraPrefix:matchedCam?String(matchedCam.deviceId.slice(0,8)).toLowerCase():null,
                    label:ad.label||'iPhone Microphone',
                    sampleRate:48000,sampleSize:16,channelCount:1,
                    echoCancellation:true,autoGainControl:false,noiseSuppression:true,
                    latency:0.04
                };
                try{
                    var ac=ad.deviceId?{deviceId:{exact:ad.deviceId}}:true;
                    var ast=await md.getUserMedia({video:false,audio:ac});
                    var at=ast.getAudioTracks()[0];
                    if(at){
                        var as=at.getSettings?at.getSettings():{};
                        if(as.deviceId)micEntry.deviceId=as.deviceId;
                        if(as.groupId)micEntry.groupId=as.groupId;
                        if(at.label)micEntry.label=at.label;
                        if(as.sampleRate)micEntry.sampleRate=as.sampleRate;
                        if(as.sampleSize)micEntry.sampleSize=as.sampleSize;
                        if(as.channelCount)micEntry.channelCount=as.channelCount;
                        if(typeof as.echoCancellation==='boolean')micEntry.echoCancellation=as.echoCancellation;
                        if(typeof as.autoGainControl==='boolean')micEntry.autoGainControl=as.autoGainControl;
                        if(typeof as.noiseSuppression==='boolean')micEntry.noiseSuppression=as.noiseSuppression;
                        if(typeof as.latency==='number')micEntry.latency=as.latency;
                        ast.getTracks().forEach(function(t){t.stop();});
                    }
                }catch(_ae){}
                out.microphones.push(micEntry);
            }
        }catch(err){
            out.error=String(err);
        }
        return JSON.stringify(out);
    })()
    """

    static func parseWebKitProbeJSON(
        _ jsonStr: String
    ) -> (cameras: [WebKitCameraVariationSpec], microphones: [WebKitMicrophoneVariationSpec]) {
        guard let data = jsonStr.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], [])
        }
        var cameras: [WebKitCameraVariationSpec] = []
        if let camArray = dict["cameras"] as? [[String: Any]] {
            for (idx, c) in camArray.enumerated() {
                let rawDid = c["deviceId"] as? String ?? ""
                let rawGid = c["groupId"] as? String ?? ""
                let label = c["label"] as? String ?? "Camera \(idx + 1)"
                let shapedDid = AuditIdentifier.isShaped(rawDid)
                    ? rawDid
                    : AuditIdentifier.expand(rawDid.isEmpty ? "cam-\(idx)-\(label)" : rawDid)
                let shapedGid = AuditIdentifier.isShaped(rawGid)
                    ? rawGid
                    : AuditIdentifier.expand(rawGid.isEmpty ? "grp-\(idx)-\(label)" : rawGid, salt: 0x9E37)
                var presets: [WebKitCameraPresetProbe] = []
                if let pArr = c["presets"] as? [[String: Any]] {
                    for p in pArr {
                        presets.append(WebKitCameraPresetProbe(
                            presetName: p["presetName"] as? String ?? "preset",
                            requestedWidth: p["requestedWidth"] as? Int,
                            requestedHeight: p["requestedHeight"] as? Int,
                            requestedFrameRate: (p["requestedFrameRate"] as? NSNumber)?.doubleValue,
                            requestedAspectRatio: (p["requestedAspectRatio"] as? NSNumber)?.doubleValue,
                            grantedWidth: p["grantedWidth"] as? Int ?? 0,
                            grantedHeight: p["grantedHeight"] as? Int ?? 0,
                            grantedFrameRate: (p["grantedFrameRate"] as? NSNumber)?.doubleValue ?? 0,
                            grantedAspectRatio: (p["grantedAspectRatio"] as? NSNumber)?.doubleValue ?? 0,
                            resizeMode: p["resizeMode"] as? String ?? "none",
                            succeeded: p["succeeded"] as? Bool ?? false
                        ))
                    }
                }
                cameras.append(WebKitCameraVariationSpec(
                    order: c["order"] as? Int ?? idx,
                    deviceId: shapedDid,
                    groupId: shapedGid,
                    deviceIdPrefix: String(shapedDid.prefix(8)).lowercased(),
                    groupIdPrefix: String(shapedGid.prefix(8)).lowercased(),
                    label: label,
                    facingMode: c["facingMode"] as? String ?? "user",
                    defaultWidth: c["defaultWidth"] as? Int ?? 640,
                    defaultHeight: c["defaultHeight"] as? Int ?? 480,
                    defaultFrameRate: (c["defaultFrameRate"] as? NSNumber)?.doubleValue ?? 30,
                    defaultAspectRatio: (c["defaultAspectRatio"] as? NSNumber)?.doubleValue ?? (4.0 / 3.0),
                    defaultResizeMode: c["defaultResizeMode"] as? String ?? "none",
                    minWidth: c["minWidth"] as? Int ?? 1,
                    maxWidth: c["maxWidth"] as? Int ?? 1920,
                    minHeight: c["minHeight"] as? Int ?? 1,
                    maxHeight: c["maxHeight"] as? Int ?? 1080,
                    minFrameRate: (c["minFrameRate"] as? NSNumber)?.doubleValue ?? 1,
                    maxFrameRate: (c["maxFrameRate"] as? NSNumber)?.doubleValue ?? 30,
                    minAspectRatio: (c["minAspectRatio"] as? NSNumber)?.doubleValue ?? 0.00025,
                    maxAspectRatio: (c["maxAspectRatio"] as? NSNumber)?.doubleValue ?? 4032,
                    minZoom: (c["minZoom"] as? NSNumber)?.doubleValue ?? 1,
                    maxZoom: (c["maxZoom"] as? NSNumber)?.doubleValue ?? 1,
                    whiteBalanceModes: c["whiteBalanceModes"] as? [String] ?? [],
                    resizeModes: c["resizeModes"] as? [String] ?? ["none", "crop-and-scale"],
                    supportsTorch: c["supportsTorch"] as? Bool ?? false,
                    supportsPowerEfficient: c["supportsPowerEfficient"] as? Bool ?? false,
                    focusDistanceMin: (c["focusDistanceMin"] as? NSNumber)?.doubleValue,
                    backgroundBlurValues: c["backgroundBlurValues"] as? [Bool] ?? [false],
                    presets: presets
                ))
            }
        }

        var microphones: [WebKitMicrophoneVariationSpec] = []
        if let micArray = dict["microphones"] as? [[String: Any]] {
            for (idx, m) in micArray.enumerated() {
                let rawDid = m["deviceId"] as? String ?? ""
                let rawGid = m["groupId"] as? String ?? ""
                let label = m["label"] as? String ?? "iPhone Microphone"
                let shapedDid = AuditIdentifier.isShaped(rawDid)
                    ? rawDid
                    : AuditIdentifier.expand(rawDid.isEmpty ? "mic-\(idx)-\(label)" : rawDid)
                let matchedCam = cameras.first { $0.groupId == rawGid }
                    ?? (idx < cameras.count ? cameras[idx] : cameras.first)
                let shapedGid = matchedCam?.groupId
                    ?? (AuditIdentifier.isShaped(rawGid) ? rawGid : AuditIdentifier.expand(shapedDid, salt: 0x9E37))
                microphones.append(WebKitMicrophoneVariationSpec(
                    order: m["order"] as? Int ?? idx,
                    deviceId: shapedDid,
                    groupId: shapedGid,
                    deviceIdPrefix: String(shapedDid.prefix(8)).lowercased(),
                    groupWithCameraPrefix: (m["groupWithCameraPrefix"] as? String) ?? matchedCam?.deviceIdPrefix,
                    label: label,
                    sampleRate: m["sampleRate"] as? Int ?? 48_000,
                    sampleSize: m["sampleSize"] as? Int ?? 16,
                    channelCount: m["channelCount"] as? Int ?? 1,
                    echoCancellation: m["echoCancellation"] as? Bool ?? true,
                    autoGainControl: m["autoGainControl"] as? Bool ?? false,
                    noiseSuppression: m["noiseSuppression"] as? Bool ?? true,
                    latency: (m["latency"] as? NSNumber)?.doubleValue ?? 0.04
                ))
            }
        }
        return (cameras, microphones)
    }

    private func probeWebKitVariations(
        hardwareCameras: inout [CameraDeviceSpec],
        hardwareMicrophones: inout [MicrophoneDeviceSpec]
    ) async -> (cameras: [WebKitCameraVariationSpec], microphones: [WebKitMicrophoneVariationSpec]) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = StyleSheetProvider.safariUserAgent
        let permDelegate = WebKitProbePermissionDelegate()
        wv.navigationDelegate = permDelegate
        self.webView = wv
        defer {
            wv.navigationDelegate = nil
            self.webView = nil
        }

        wv.loadHTMLString("<html><body></body></html>", baseURL: URL(string: "https://webkit-probe.local/"))
        try? await Task.sleep(for: .milliseconds(450))

        var parsed: (cameras: [WebKitCameraVariationSpec], microphones: [WebKitMicrophoneVariationSpec]) = ([], [])
        if let result = try? await wv.callAsyncJavaScript(
            Self.probeWebKitVariationsScript,
            arguments: [:],
            contentWorld: .page
        ) as? String {
            parsed = Self.parseWebKitProbeJSON(result)
        }

        // Map discovered WebKit deviceIds / groupIds back onto hardware specs.
        for index in hardwareCameras.indices {
            let hw = hardwareCameras[index]
            let match = parsed.cameras.first { $0.label.caseInsensitiveCompare(hw.label) == .orderedSame }
                ?? parsed.cameras.first {
                    ($0.facingMode == "user" && hw.position == .front)
                    || ($0.facingMode == "environment" && hw.position == .back)
                }
            if let match {
                hardwareCameras[index].webDeviceId = match.deviceId
                hardwareCameras[index].webGroupId = match.groupId
            }
        }
        for index in hardwareMicrophones.indices {
            if let match = parsed.microphones.first {
                hardwareMicrophones[index].webDeviceId = match.deviceId
                hardwareMicrophones[index].webGroupId = match.groupId
            }
        }
        return parsed
    }
}

/// The setup capture session that is open right now, if any. Preemption stops
/// it from the arbiter handler; the scan task then sees a dead session and
/// returns. `AVCaptureSession` is safe to stop from another thread.
nonisolated final class SetupCameraHold: @unchecked Sendable {
    static let shared = SetupCameraHold()

    private let lock = NSLock()
    /// Start and stop share this queue so the two calls cannot overlap on one session.
    private let sessionQueue = DispatchQueue(label: "fsl.setup.session")
    private var session: AVCaptureSession?
    private var movie: AVCaptureMovieFileOutput?
    /// Bumped by `stopNow` so a recording that starts after preemption can
    /// see that its claim is already gone and shut the session down again.
    private var epoch = 0

    var hasSession: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session != nil
    }

    @discardableResult
    func attach(_ session: AVCaptureSession, movie: AVCaptureMovieFileOutput? = nil) -> Int {
        lock.lock()
        self.session = session
        self.movie = movie
        let current = epoch
        lock.unlock()
        return current
    }

    func detach(_ session: AVCaptureSession) {
        lock.lock()
        if self.session === session {
            self.session = nil
            self.movie = nil
        }
        lock.unlock()
    }

    func isCurrent(_ epoch: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.epoch == epoch
    }

    func currentEpoch() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    func stopNow() {
        lock.lock()
        epoch += 1
        let session = self.session
        let movie = self.movie
        self.session = nil
        self.movie = nil
        lock.unlock()
        if movie?.isRecording == true {
            movie?.stopRecording()
        }
        // Stop even when `isRunning` is still false. A start already in flight
        // finishes on `sessionQueue` first, and this stop then runs after it.
        sessionQueue.sync {
            session?.stopRunning()
        }
    }

    /// Starts the session only while this claim is still the live one.
    ///
    /// The epoch lock is not held across `startRunning()`. Start and stop are
    /// serialized on `sessionQueue`, and a claim revoked during startup stops
    /// the session before this returns.
    func startIfCurrent(_ claim: Int, session: AVCaptureSession) -> Bool {
        lock.lock()
        let current = epoch == claim
        lock.unlock()
        guard current else { return false }
        var started = false
        sessionQueue.sync {
            lock.lock()
            let stillCurrent = epoch == claim
            lock.unlock()
            guard stillCurrent else { return }
            session.startRunning()
            started = session.isRunning
        }
        lock.lock()
        let stillCurrent = epoch == claim
        lock.unlock()
        if !stillCurrent {
            sessionQueue.sync {
                if session.isRunning { session.stopRunning() }
            }
            return false
        }
        return started
    }
}

// MARK: - Test clip

/// One short recording, owned entirely by the task that runs it.
///
/// The session, output and device live as locals of `record`, so nothing
/// AVFoundation owns is ever shared. The only thing that crosses a thread is
/// the finished file's URL, handed back through a stream the delegate proxy
/// feeds exactly once.
nonisolated private enum TestClipRecording {
    /// Forwards AVFoundation's recording callback into a stream and holds
    /// nothing else, so it is trivially safe to hand across threads.
    private final class Delegate: NSObject, AVCaptureFileOutputRecordingDelegate, Sendable {
        private let finished: AsyncStream<URL?>.Continuation

        init(finished: AsyncStream<URL?>.Continuation) {
            self.finished = finished
            super.init()
        }

        func fileOutput(
            _ output: AVCaptureFileOutput,
            didFinishRecordingTo outputFileURL: URL,
            from connections: [AVCaptureConnection],
            error: (any Error)?
        ) {
            // Hitting `maxRecordedDuration` is reported as an error even
            // though the file is complete, so the file decides, not the error.
            let written = FileManager.default.fileExists(atPath: outputFileURL.path)
            finished.yield(written ? outputFileURL : nil)
            finished.finish()
        }
    }

    @concurrent
    static func record(deviceID: String, to outputURL: URL) async -> SetupService.TestClipResult? {
        // Never open a device the arbiter has not handed to setup: the
        // caller acquires, and a preempted scan must fail, not contend.
        let claim = SetupCameraHold.shared.currentEpoch()
        let ownsCamera = await MainActor.run { CameraArbiter.shared.owner == .testClip }
        guard ownsCamera,
              SetupCameraHold.shared.isCurrent(claim),
              let device = AVCaptureDevice(uniqueID: deviceID),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }

        let session = AVCaptureSession()
        let movieOutput = AVCaptureMovieFileOutput()
        let (finished, continuation) = AsyncStream<URL?>.makeStream()
        let delegate = Delegate(finished: continuation)

        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        movieOutput.maxRecordedDuration = CMTime(seconds: 1.5, preferredTimescale: 600)
        if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
        session.commitConfiguration()

        SetupCameraHold.shared.attach(session, movie: movieOutput)
        // Preemption can land after the ownership check and before this
        // attach. Re-read both the claim and the arbiter immediately before
        // opening the camera, or a stale scan restarts the device.
        let stillOwns = await MainActor.run {
            CameraArbiter.shared.owner == .testClip && SetupCameraHold.shared.isCurrent(claim)
        }
        guard stillOwns, !Task.isCancelled else {
            SetupCameraHold.shared.detach(session)
            continuation.finish()
            return nil
        }
        guard SetupCameraHold.shared.startIfCurrent(claim, session: session) else {
            if session.isRunning { session.stopRunning() }
            SetupCameraHold.shared.detach(session)
            continuation.finish()
            return nil
        }
        defer {
            if movieOutput.isRecording { movieOutput.stopRecording() }
            if session.isRunning { session.stopRunning() }
            SetupCameraHold.shared.detach(session)
        }

        movieOutput.startRecording(to: outputURL, recordingDelegate: delegate)

        // The duration cap ends the recording by itself and the delegate is
        // called exactly once per recording, so this wait ends on its own. A
        // camera that never delivers a frame is cut off by the caller's
        // timeout: cancelling this task ends the loop early.
        var fileURL: URL?
        for await url in finished {
            fileURL = url
            break
        }
        if movieOutput.isRecording {
            // Cut off mid-recording: close the file before the session goes.
            movieOutput.stopRecording()
        }
        guard let fileURL, !Task.isCancelled else {
            // Nothing usable came back; do not leave a stub in the temp folder.
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        return await describe(fileURL)
    }

    /// Reads back what the camera actually encoded.
    private static func describe(_ url: URL) async -> SetupService.TestClipResult {
        let asset = AVURLAsset(url: url)
        let duration = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)

        var bitrate = 0
        var codec = "h264"
        var colorPrimaries: String?
        var transferFunction: String?
        var colorMatrix: String?
        var profileLevel: String?

        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            bitrate = Int((try? await track.load(.estimatedDataRate)) ?? 0)
            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            for description in descriptions {
                switch CMFormatDescriptionGetMediaSubType(description) {
                case kCMVideoCodecType_HEVC: codec = "hevc"
                case kCMVideoCodecType_H264: codec = "h264"
                default: break
                }
                let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any]
                colorPrimaries = extensions?["ColorPrimaries"] as? String
                transferFunction = extensions?["TransferFunction"] as? String
                colorMatrix = extensions?["YCbCrMatrix"] as? String
                profileLevel = extensions?["ProfileLevel"] as? String
            }
        }

        return SetupService.TestClipResult(
            url: url,
            bitrate: bitrate,
            duration: duration,
            codec: codec,
            colorPrimaries: colorPrimaries,
            transferFunction: transferFunction,
            colorMatrix: colorMatrix,
            profileLevel: profileLevel
        )
    }
}

// MARK: - Test audio

/// One second of microphone input, reduced to the first buffer's format.
nonisolated private enum TestAudioRecording {
    /// Reports the first buffer's format into a stream and then goes quiet.
    private final class Delegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, Sendable {
        private let formats: AsyncStream<SetupService.TestAudioResult>.Continuation

        init(formats: AsyncStream<SetupService.TestAudioResult>.Continuation) {
            self.formats = formats
            super.init()
        }

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return }
            // Every later buffer is dropped by the stream's one-item buffer;
            // the first is all the scan needs.
            formats.yield(SetupService.TestAudioResult(
                sampleRate: asbd.mSampleRate,
                bitDepth: Int(asbd.mBitsPerChannel),
                channelCount: Int(asbd.mChannelsPerFrame)
            ))
            formats.finish()
        }
    }

    @concurrent
    static func record(deviceID: String) async -> SetupService.TestAudioResult? {
        guard let device = AVCaptureDevice(uniqueID: deviceID),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }

        let session = AVCaptureSession()
        let audioOutput = AVCaptureAudioDataOutput()
        let (formats, continuation) = AsyncStream<SetupService.TestAudioResult>.makeStream(
            bufferingPolicy: .bufferingOldest(1)
        )
        let delegate = Delegate(formats: continuation)
        let sampleQueue = DispatchQueue(label: "com.app.testaudio.samples")

        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        audioOutput.setSampleBufferDelegate(delegate, queue: sampleQueue)
        if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        session.commitConfiguration()

        session.startRunning()
        guard session.isRunning else {
            continuation.finish()
            return nil
        }
        defer { session.stopRunning() }

        // Silence for a whole second means the microphone never spoke up.
        return await withTimeout(.seconds(1)) {
            for await format in formats {
                return format
            }
            return nil
        } ?? nil
    }
}

extension SetupService {
    nonisolated struct TestClipResult: Sendable {
        let url: URL
        let bitrate: Int
        let duration: Double
        let codec: String
        let colorPrimaries: String?
        let transferFunction: String?
        let colorMatrix: String?
        let profileLevel: String?
    }

    nonisolated struct TestAudioResult: Sendable {
        let sampleRate: Double
        let bitDepth: Int
        let channelCount: Int
    }
}

private final class WebKitProbePermissionDelegate: NSObject, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }
}
