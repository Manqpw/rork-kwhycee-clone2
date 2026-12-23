import AVFoundation
import CoreGraphics
import Foundation
import UIKit

/// Where a capture device sits on the phone. Raw values are the strings
/// stored in profile JSON and emitted into the page, so they never change.
/// Decoding is tolerant: an unknown stored value becomes `.unspecified`
/// instead of failing the whole profile.
nonisolated enum CameraPosition: String, Codable, Sendable {
    case front
    case back
    case unspecified

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CameraPosition(rawValue: raw) ?? .unspecified
    }

    init(_ position: AVCaptureDevice.Position) {
        switch position {
        case .front: self = .front
        case .back: self = .back
        default: self = .unspecified
        }
    }
}

nonisolated struct CameraDeviceSpec: Codable, Sendable, Identifiable {
    var id: String
    var label: String
    var position: CameraPosition
    var deviceType: String
    var uniqueID: String
    var modelID: String
    var manufacturer: String

    var maxWidth: Int
    var maxHeight: Int
    var activeWidth: Int
    var activeHeight: Int
    var maxFrameRate: Double
    var activeFrameRate: Double
    var minFrameRate: Double

    var hasFlash: Bool
    var hasTorch: Bool
    var isAutoFocusSupported: Bool
    var maxZoomFactor: Double
    var minISO: Float
    var maxISO: Float

    var supportedPresets: [String]
    var supportedFormats: [CameraFormatSpec]

    var testClipDuration: Double?
    var testClipBitrate: Int?
    var testClipCodec: String?
    var testClipColorPrimaries: String?
    var testClipTransferFunction: String?
    var testClipColorMatrix: String?
    var testClipProfileLevel: String?

    var activeColorSpace: String?
    var exposureDurationSeconds: Double?
    var focalLength: Float?
    var lensAperture: Float?
    var whiteBalanceGains: String?

    var capturedWebDeviceId: String? = nil
    var capturedWebGroupId: String? = nil

    /// Web-facing digest of this camera's raw identifier — never the raw
    /// AVFoundation string itself.
    var webDeviceId: String {
        get {
            if let captured = capturedWebDeviceId, AuditIdentifier.isShaped(captured) { return captured }
            return AuditIdentifier.expand(uniqueID)
        }
        set { capturedWebDeviceId = newValue }
    }
    var webGroupId: String {
        get {
            if let captured = capturedWebGroupId, AuditIdentifier.isShaped(captured) { return captured }
            return AuditIdentifier.expand(uniqueID, salt: 0x9E37)
        }
        set { capturedWebGroupId = newValue }
    }
}

nonisolated struct CameraFormatSpec: Codable, Sendable {
    var width: Int
    var height: Int
    var maxFrameRate: Double
    var minFrameRate: Double
    var mediaType: String
    var videoFieldOfView: Float
    var isMultiCamSupported: Bool
}

nonisolated struct MicrophoneDeviceSpec: Codable, Sendable, Identifiable {
    var id: String
    var label: String
    var uniqueID: String
    var modelID: String
    var manufacturer: String
    var position: CameraPosition
    var deviceType: String

    var capturedWebDeviceId: String? = nil
    var capturedWebGroupId: String? = nil

    /// Web-facing digest of this microphone's raw identifier — never the raw
    /// AVFoundation string itself.
    var webDeviceId: String {
        get {
            if let captured = capturedWebDeviceId, AuditIdentifier.isShaped(captured) { return captured }
            return AuditIdentifier.expand(uniqueID, salt: 0x51ED)
        }
        set { capturedWebDeviceId = newValue }
    }
    var webGroupId: String {
        get {
            if let captured = capturedWebGroupId, AuditIdentifier.isShaped(captured) { return captured }
            return AuditIdentifier.expand(uniqueID, salt: 0x9E37)
        }
        set { capturedWebGroupId = newValue }
    }

    var sampleRate: Double
    var channelCount: Int
    var preferredSampleRate: Double
    var preferredBufferDuration: Double

    var dataSources: [MicrophoneDataSource]

    var testSampleRate: Double?
    var testBitDepth: Int?
    var testChannelCount: Int?
}

nonisolated struct MicrophoneDataSource: Codable, Sendable {
    var dataSourceID: Int
    var dataSourceName: String
    var orientation: String?
    var location: String?
    var selectedPolarPattern: String?
    var supportedPolarPatterns: [String]
}

nonisolated struct WebFingerprintSpec: Codable, Sendable {
    var userAgent: String
    var platform: String
    var language: String
    var languages: [String]
    var hardwareConcurrency: Int
    /// The audited device never exposed `navigator.deviceMemory`, so the
    /// capture records nothing — never a zero standing in for one.
    var deviceMemory: Int?
    var maxTouchPoints: Int
    var screenWidth: Int
    var screenHeight: Int
    var screenColorDepth: Int
    var devicePixelRatio: Double
    var timezoneOffset: Int
    var timezone: String
    var doNotTrack: String?
    var vendor: String
    var rendererInfo: String
    var vendorInfo: String
    var webglVersion: String

    /// True when these values came from a real WebView reading; false when the
    /// scan fell back with no measurement at all. `nil` on profiles saved
    /// before this field existed — treated as measured so their stored
    /// behavior is byte-for-byte unchanged.
    var wasMeasured: Bool? = nil
}

nonisolated struct DeviceHardwareSpec: Codable, Sendable {
    var modelName: String
    var modelIdentifier: String
    var systemName: String
    var systemVersion: String
    var processorCount: Int
    var physicalMemoryGB: Double
    var screenNativeBounds: String
    var screenScale: Double
    var screenNativeScale: Double
    var identifierForVendor: String?
}

nonisolated struct MediaConversionSpec: Codable, Sendable {
    var targetWidth: Int
    var targetHeight: Int
    var targetFrameRate: Int
    var targetBitrate: Int
    var targetCodec: String
    var targetColorPrimaries: String?
    var targetTransferFunction: String?
    var targetColorMatrix: String?
    var targetProfileLevel: String?

    static let allowedFrameRates: [Int] = [15, 24, 25, 30, 60]
    /// Landscape sizes, largest last. The three a site really asks for lead the
    /// list, so an import lands on one of them rather than near one.
    static let allowedResolutions: [(Int, Int)] = [
        (640, 480), (1280, 720), (1920, 1080), (3840, 2160)
    ]

    static func clampFrameRate(_ requested: Int) -> Int {
        return allowedFrameRates.min(by: { abs($0 - requested) < abs($1 - requested) }) ?? 30
    }

    /// The nearest allowed size by pixel count.
    ///
    /// Orientation is deliberately ignored here: the file-upload, photo-chooser
    /// and native-camera paths have always sized against the camera's own box
    /// and must keep doing exactly that.
    static func clampResolution(width: Int, height: Int) -> (Int, Int) {
        let requested = width * height
        return allowedResolutions.min(by: {
            abs($0.0 * $0.1 - requested) < abs($1.0 * $1.1 - requested)
        }) ?? (1280, 720)
    }

    /// The nearest allowed size, in the orientation the media was shot in.
    ///
    /// Picking purely by pixel count answers a portrait clip with a landscape
    /// box and letterboxes it, so the ladder is turned on its side for a
    /// portrait source and left alone for a landscape one. A square source
    /// keeps its square shape rather than being pushed either way.
    static func clampResolutionPreservingOrientation(width: Int, height: Int) -> (Int, Int) {
        guard width > 0, height > 0 else { return (1280, 720) }
        let nearest = clampResolution(width: width, height: height)
        let aspect = Double(width) / Double(height)

        // Near enough square keeps its square shape; a clearly tall source
        // turns the ladder on its side.
        if aspect > 0.87, aspect < 1.15 {
            let side = min(nearest.0, nearest.1)
            return (side, side)
        }
        if aspect <= 0.87 {
            return (nearest.1, nearest.0)
        }
        return nearest
    }
}

/// One constraint preset probed against a WebKit camera during Setup.
nonisolated struct WebKitCameraPresetProbe: Codable, Sendable, Hashable, Identifiable {
    var id: String { presetName }
    var presetName: String
    var requestedWidth: Int? = nil
    var requestedHeight: Int? = nil
    var requestedFrameRate: Double? = nil
    var requestedAspectRatio: Double? = nil
    var grantedWidth: Int
    var grantedHeight: Int
    var grantedFrameRate: Double
    var grantedAspectRatio: Double
    var resizeMode: String = "none"
    var succeeded: Bool

    var aspectRatio: Double { grantedAspectRatio }
    var wasGranted: Bool { succeeded }
}

/// Full WebKit descriptor and preset sweep captured for a single camera lens.
nonisolated struct WebKitCameraVariationSpec: Codable, Sendable, Identifiable {
    var id: String { deviceId }
    var order: Int
    var deviceId: String
    var groupId: String
    var deviceIdPrefix: String
    var groupIdPrefix: String = ""
    var label: String
    var facingMode: String
    var defaultWidth: Int
    var defaultHeight: Int
    var defaultFrameRate: Double
    var defaultAspectRatio: Double
    var defaultResizeMode: String = "none"
    var minWidth: Int
    var maxWidth: Int
    var minHeight: Int
    var maxHeight: Int
    var minFrameRate: Double
    var maxFrameRate: Double
    var minAspectRatio: Double = 0.00025
    var maxAspectRatio: Double = 4032
    var minZoom: Double
    var maxZoom: Double
    var whiteBalanceModes: [String]
    var resizeModes: [String] = ["none", "crop-and-scale"]
    var supportsTorch: Bool
    var supportsPowerEfficient: Bool
    var focusDistanceMin: Double? = nil
    var backgroundBlurValues: [Bool] = [false]
    var presets: [WebKitCameraPresetProbe]
}

/// Full WebKit descriptor captured for an audio input device.
nonisolated struct WebKitMicrophoneVariationSpec: Codable, Sendable, Identifiable {
    var id: String { deviceId }
    var order: Int
    var deviceId: String
    var groupId: String
    var deviceIdPrefix: String
    var groupWithCameraPrefix: String?
    var label: String
    var sampleRate: Int
    var sampleSize: Int
    var channelCount: Int
    var echoCancellation: Bool
    var autoGainControl: Bool
    var noiseSuppression: Bool
    var latency: Double
}

/// Result of the built-in multi-lens real-vs-injected WebKit verification pass.
nonisolated struct WebKitVariationVerificationResult: Codable, Sendable {
    var camerasVerified: Int
    var microphonesVerified: Int
    var presetsVerified: Int
    var totalChecks: Int
    var passedChecks: Int
    var matchPercentage: Double
    var perCameraSummaries: [String]
    var comparisons: [MediaComparisonResult]

    init(
        camerasVerified: Int,
        microphonesVerified: Int,
        presetsVerified: Int,
        totalChecks: Int,
        passedChecks: Int,
        matchPercentage: Double,
        perCameraSummaries: [String],
        comparisons: [MediaComparisonResult] = []
    ) {
        self.camerasVerified = camerasVerified
        self.microphonesVerified = microphonesVerified
        self.presetsVerified = presetsVerified
        self.totalChecks = totalChecks
        self.passedChecks = passedChecks
        self.matchPercentage = matchPercentage
        self.perCameraSummaries = perCameraSummaries
        self.comparisons = comparisons
    }

    var asMediaTestResult: MediaTestResult {
        let emptySnap = MediaSnapshot(
            devices: [],
            trackSettings: nil,
            trackCapabilities: nil,
            trackLabel: "Front Camera",
            trackReadyState: "live",
            trackContentHint: "",
            trackMuted: false,
            trackEnabled: true,
            supportedConstraints: [],
            mediaStreamId: "",
            mediaStreamActive: true
        )
        return MediaTestResult(
            realSnapshot: emptySnap,
            processedSnapshot: emptySnap,
            comparisons: comparisons,
            matchPercentage: matchPercentage
        )
    }
}

nonisolated struct DeviceProfile: Codable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var deviceHardware: DeviceHardwareSpec
    var cameras: [CameraDeviceSpec]
    var microphones: [MicrophoneDeviceSpec]
    var webFingerprint: WebFingerprintSpec
    var preferredFrontCameraID: String?
    var preferredBackCameraID: String?
    var preferredMicrophoneID: String?
    var mediaTestResult: MediaTestResult?
    var fingerprintBaseline: FingerprintBaselineSpec?
    var webKitCameras: [WebKitCameraVariationSpec]?
    var webKitMicrophones: [WebKitMicrophoneVariationSpec]?
    var webKitVerification: WebKitVariationVerificationResult?

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        deviceHardware: DeviceHardwareSpec,
        cameras: [CameraDeviceSpec],
        microphones: [MicrophoneDeviceSpec] = [],
        webFingerprint: WebFingerprintSpec,
        preferredFrontCameraID: String? = nil,
        preferredBackCameraID: String? = nil,
        preferredMicrophoneID: String? = nil,
        mediaTestResult: MediaTestResult? = nil,
        fingerprintBaseline: FingerprintBaselineSpec? = nil,
        webKitCameras: [WebKitCameraVariationSpec]? = nil,
        webKitMicrophones: [WebKitMicrophoneVariationSpec]? = nil,
        webKitVerification: WebKitVariationVerificationResult? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.deviceHardware = deviceHardware
        self.cameras = cameras
        self.microphones = microphones
        self.webFingerprint = webFingerprint
        self.preferredFrontCameraID = preferredFrontCameraID
        self.preferredBackCameraID = preferredBackCameraID
        self.preferredMicrophoneID = preferredMicrophoneID
        self.mediaTestResult = mediaTestResult
        self.fingerprintBaseline = fingerprintBaseline
        self.webKitCameras = webKitCameras
        self.webKitMicrophones = webKitMicrophones
        self.webKitVerification = webKitVerification
    }

    var frontCamera: CameraDeviceSpec? {
        if let preferred = preferredFrontCameraID {
            return cameras.first { $0.id == preferred }
        }
        return cameras.first { $0.position == .front }
    }

    var backCamera: CameraDeviceSpec? {
        if let preferred = preferredBackCameraID {
            return cameras.first { $0.id == preferred }
        }
        return cameras.first { $0.position == .back }
    }

    var primaryMicrophone: MicrophoneDeviceSpec? {
        if let preferred = preferredMicrophoneID {
            return microphones.first { $0.id == preferred }
        }
        return microphones.first
    }

    /// - Parameter sourceSize: the media's own display size, when it is known.
    ///   A clip is then encoded in the orientation it was shot in rather than
    ///   being forced into the camera's own box, which is what made a portrait
    ///   clip arrive letterboxed inside a landscape frame.
    func conversionSpec(for camera: CameraDeviceSpec, sourceSize: CGSize? = nil) -> MediaConversionSpec {
        let measured = sourceSize.flatMap { size -> (Int, Int)? in
            guard size.width > 0, size.height > 0 else { return nil }
            return (Int(size.width.rounded()), Int(size.height.rounded()))
        }
        // Only a measured source gets the orientation-aware ladder. With no
        // size in hand this stays the camera-box sizing every existing caller
        // has always had.
        let (w, h) = measured.map {
            MediaConversionSpec.clampResolutionPreservingOrientation(width: $0.0, height: $0.1)
        } ?? MediaConversionSpec.clampResolution(
            width: camera.activeWidth,
            height: camera.activeHeight
        )
        let fps = MediaConversionSpec.clampFrameRate(Int(camera.activeFrameRate))
        let bitrate = camera.testClipBitrate ?? defaultBitrate(width: w, height: h, fps: fps)

        // The reference pipeline tags every prepared clip with full Rec.709 —
        // the three color tags a real iPhone camera writes — whether or not
        // the stored camera spec carried them.
        let rec709 = "ITU_R_709_2"

        return MediaConversionSpec(
            targetWidth: w,
            targetHeight: h,
            targetFrameRate: fps,
            targetBitrate: bitrate,
            targetCodec: camera.testClipCodec ?? "h264",
            targetColorPrimaries: camera.testClipColorPrimaries ?? rec709,
            targetTransferFunction: camera.testClipTransferFunction ?? rec709,
            targetColorMatrix: camera.testClipColorMatrix ?? rec709,
            targetProfileLevel: camera.testClipProfileLevel
        )
    }

    private func defaultBitrate(width: Int, height: Int, fps: Int) -> Int {
        let pixels = width * height
        if pixels >= 3840 * 2160 {
            return fps >= 60 ? 50_000_000 : 25_000_000
        } else if pixels >= 1920 * 1080 {
            return fps >= 60 ? 17_000_000 : 10_000_000
        } else if pixels >= 1280 * 720 {
            return fps >= 60 ? 10_000_000 : 5_000_000
        }
        return 2_500_000
    }
}

// MARK: - Hygiene migration

extension DeviceProfile {
    /// Load-time migration for profiles captured before the hygiene rules:
    /// a single "iPhone" instead of a doubled name, no duplicate camera
    /// formats or polar patterns, and no `deviceMemory` (the audited device
    /// never exposed it). Idempotent — a clean profile round-trips unchanged.
    nonisolated public static func sanitized(_ profile: DeviceProfile) -> DeviceProfile {
        var p = profile

        while p.name.contains("iPhone iPhone") {
            p.name = p.name.replacingOccurrences(of: "iPhone iPhone", with: "iPhone")
        }
        if p.name == "iPhone" { p.name = "My iPhone" }
        while p.deviceHardware.modelName.contains("iPhone iPhone") {
            p.deviceHardware.modelName = p.deviceHardware.modelName
                .replacingOccurrences(of: "iPhone iPhone", with: "iPhone")
        }

        p.webFingerprint.deviceMemory = nil

        // Locale rides the timezone: one device cannot read like a
        // Melbourne phone and answer in another region's language.
        if p.webFingerprint.timezone == "Australia/Melbourne" {
            p.webFingerprint.language = "en-AU"
            p.webFingerprint.languages = ["en-AU", "en-GB", "en-US"]
        }

        for ci in p.cameras.indices {
            var seen = Set<String>()
            var unique: [CameraFormatSpec] = []
            for f in p.cameras[ci].supportedFormats {
                let key = "\(f.width)x\(f.height)@\(f.maxFrameRate)|\(f.mediaType)"
                if seen.insert(key).inserted { unique.append(f) }
            }
            p.cameras[ci].supportedFormats = unique
        }

        for mi in p.microphones.indices {
            for di in p.microphones[mi].dataSources.indices {
                var seen = Set<String>()
                var unique: [String] = []
                for pattern in p.microphones[mi].dataSources[di].supportedPolarPatterns {
                    if seen.insert(pattern).inserted { unique.append(pattern) }
                }
                p.microphones[mi].dataSources[di].supportedPolarPatterns = unique
            }
        }

        return p
    }
}
