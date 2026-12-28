import AVFoundation
import SwiftUI
import WebKit

@Observable
@MainActor
final class BrowserViewModel {
    var urlText: String = ""
    var currentURL: URL?
    var pageTitle: String = ""
    var isLoading: Bool = false
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var estimatedProgress: Double = 0

    var pendingNavigationURL: URL?
    /// Document token from the current page's document-start script. Native
    /// camera pings from a document that has already gone away are ignored.
    var nativeDocumentToken: String?
    /// Iframe document tokens that said hello while the current main document
    /// was current. Cleared on navigation commit.
    var nativeFrameTokens: Set<String> = []
    /// Iframe hellos that arrived before the main document token was set.
    var pendingNativeFrameTokens: Set<String> = []
    /// Bumped on navigation commit so a status message queued by the previous
    /// document cannot rewrite the next page's camera token.
    var nativeMessageEpoch: Int = 0
    /// Last size the page reported for the live camera request.
    var negotiatedWidth: Int = 0
    var negotiatedHeight: Int = 0

    var bookmarks: [Bookmark] = []
    var showBookmarks: Bool = false
    var showOverlayPanel: Bool = false
    var showDownloads: Bool = false

    // MARK: - Slot media (front 1/2, back 1/2)
    //
    // Read these through `previewImage / sourceType / isStill / videoURL /
    // hasSource(facing:slot:)` in +InjectSession rather than by raw name.

    /// Sequence slot 1 (primary) and optional slot 2 for each camera.
    var frontImage: UIImage?
    var frontVideoURL: URL?
    var frontSourceType: SourceMediaType?
    var frontImage2: UIImage?
    var frontVideoURL2: URL?
    var frontSourceType2: SourceMediaType?

    var backImage: UIImage?
    var backVideoURL: URL?
    var backSourceType: SourceMediaType?
    var backImage2: UIImage?
    var backVideoURL2: URL?
    var backSourceType2: SourceMediaType?

    var isConverting: Bool = false
    var conversionProgress: String = ""
    var conversionPercent: Double = 0

    var isMediaActive: Bool = false
    var mediaMode: MediaMode = .replaceAll

    /// Default facing when a site does not specify front/back.
    /// Real iPhone Safari opens the front camera when a page names no facing.
    var defaultFacingWhenUnspecified: CameraFacing = .front

    /// When sequence counters advance.
    var advanceMode: AdvanceMode = .onEachRequest

    // MARK: - Stealth options
    //
    // All default to the original behaviour, so nothing changes until the user opts in.

    /// Stops the automated hand-off; the page receives files from the real iOS picker instead.
    var nativePickerMode: Bool = false

    /// What to do with inputs that force the camera open. Only consulted in native picker mode.
    var captureButtonHandling: CaptureButtonHandling = .autoInject

    /// Drops the `files` fallback and stops replacing built-in input methods.
    var accessorHardening: Bool = true

    /// Reports remaining wrappers as built-in code. The disguise is shared
    /// across same-origin frames and installs before page code runs, so it is
    /// the shipped default; turn it off only to debug a hook's real source.
    var maskWrappersAsNative: Bool = true

    /// Transient note shown after a change that needed a page reload.
    var stealthNotice: String?

    /// Transient result of the last "Save to Photos" action.
    var photoSaveStatus: String?

    var isOverlayActive: Bool = false
    var overlayOpacity: Double = 1.0
    var showBurnConfirmation: Bool = false
    var isBurning: Bool = false

    // MARK: - Device-matched media layer
    //
    // Additive. Nothing below reaches into the existing delivery path; the media
    // itself is untouched and every switch has an off state that restores today.

    /// Every new switch, the pill's parked position and the per-site prompt memory.
    let behavior = MediaBehaviorStore()

    /// Read-only audit sheet screen.
    var showDeviceProfile: Bool = false

    /// Set when Media Controls should hand straight over to the audit sheet as it
    /// closes, so the two screens chain instead of racing a fixed pause.
    var opensDeviceProfileAfterDismiss: Bool = false

    /// Set when Media Controls should open the My Media tab as it closes.
    var opensMyMediaAfterDismiss: Bool = false

    /// Set by the Face Tracking sheet's "Open Live Link"; the app root
    /// switches tabs and clears it.
    var opensLiveLinkTab: Bool = false

    /// Camera a site is currently pulling from, reported by the page.
    var activeStreamFacing: CameraFacing?
    var isLiveStreamActive: Bool = false

    /// Queue positions mirrored from the page so the pill can show what is next.
    var frontQueueIndex: Int = 0
    var backQueueIndex: Int = 0

    /// True while a live feed is fading itself over to the next item.
    var isFadingMedia: Bool = false

    /// True while a force re-inject is being carried out, so the button can say
    /// so rather than looking like it did nothing.
    var isReinjecting: Bool = false
    /// What the last force re-inject did, shown briefly under the tools.
    var reinjectNotice: String?

    /// Request waiting on the user, if the prompt is switched on.
    var pendingPrompt: MediaRequestPrompt?
    /// Motion permission question waiting on the user, Safari-style.
    var pendingMotionPrompt: MotionPermissionPrompt?
    /// A camera request waiting on Safari's Allow / Don't Allow question.
    var pendingCameraPermission: MediaRequestPrompt?
    /// Whether the waiting camera question should open the picker card after Allow.
    var cameraPermissionWantsCard: Bool = false  // used by +Prompts
    /// Concurrent live camera requests that arrived while a permission alert or
    /// prompt card was already on screen; answered together with that prompt.
    var queuedLivePrompts: [MediaRequestPrompt] = []
    /// Timestamp and site root of the most recent live camera prompt approval,
    /// used to coalesce rapid probe-then-open `getUserMedia` pairs (e.g. 47 ms apart).
    var lastLivePromptApprovedAt: Date?
    var lastLivePromptApprovedSite: String?

    /// Live zoom for the running feed, per camera. Stills and clips alike take
    /// it live over the centred cover-fit, and it is forgotten when the feed
    /// ends or the media changes. 1 is the untouched fit.
    var frontLiveZoom: Double = 1
    var backLiveZoom: Double = 1

    /// The six prepared copies of every slot, keyed `front0`…`back1`.
    var slotVariants: [String: SlotVariants] = [:]
    /// The build running for each slot, so a fresh import cancels the last.
    var variantTasks: [String: Task<Void, Never>] = [:]
    let variantService = MediaVariantService()

    /// In-progress inject pass on this page visit.
    var injectSession = InjectSessionState()
    /// What the page was last told about the live feed.
    var observedFeed: ObservedFeedSnapshot?
    /// Recap sheet, shown when injection turns off and the recap switch is on.
    var pendingRecap: SequenceRecap?
    /// Optional front-still smirk/smile clips. Empty until prepared.
    var facePrep: FacePrep = .empty
    var facePrepError: String?
    /// A smirk/smile the pill is pressing into the living still, with its
    /// own envelope. Nil when nothing is being pumped.
    var facePump: FacePumpState?
    /// Last intercept the user answered, used to pair a live serve with asked-vs-sent.
    var lastPromptAsk: MediaRequestPrompt?
    var expectLiveServeFromPrompt: Bool = false

    /// Most recent refusal, surfaced in the hardware alignment section.
    var lastRefusalSummary: String?

    /// How far the page had to ease motion off to keep the feed smooth.
    /// 0 = full strength, 1 = reduced, 2 = stopped.
    var motionEasedLevel: Int = 0

    // MARK: - Living stills

    /// A still the page is already drawing, read without new page names.
    var livingFeed: LivingFeedSignal?
    /// The living-still preview. Nil when tracking is off or strength is 0.
    var livingPreview: UIImage?
    /// Bumps when the page rebuilds the still, so the warp can reattach.
    var mediaGeneration: Int = 0
    /// Last camera-open generation the page reported. A later open replaces
    /// the live layer, so the still bridge has to attach again.
    var lastPageOpenGeneration: Int = 0
    /// Live telemetry from `LivingStillDriver`, `StillRenderer`, and `StillFrameServer`.
    var livingStillTelemetry: LivingStillRenderTelemetry = .empty
    /// Face maps, remembered per still.
    let frameCache = StillFaceCache()

    weak var webView: WKWebView?
    let schemeHandler = LocalResourceHandler()
    let imageSchemeHandler = LocalResourceHandler()
    var activeProfile: DeviceProfile? {
        didSet {
            behavior.activeScannedProfile = activeProfile
        }
    }
    let videoLibrary = VideoLibraryService()
    let constraintLog = ConstraintLogService()
    /// Live tail of pipeline errors and repairs, shown in Diagnostics.
    let pipelineLog = PipelineLogStore()
    /// Compact injection timeline: permission, camera selection, first frames,
    /// media swaps — each with a timestamp, oldest first.
    let injectionTimeline = InjectionTimelineStore()
    /// The on-phone Motion Match check, run from Diagnostics.
    let motionMatch = MotionMatchService()
    let siteHistory = SiteHistoryService()
    let diagnostics = DiagnosticsService()
    let downloadService = DownloadService()

    /// Guards the Next button's lit state against overlapping presses.
    var mediaFadeToken: Int = 0  // used by +Queue
    /// Guards the re-inject button's lit state and its notice.
    var reinjectToken: Int = 0  // used by +Queue

    /// Pushes the phone's real motion readings into the live page while a feed
    /// (or a granted sensor reader) is active.
    var motionFeedTimer: Timer?  // used by +Motion
    /// Page-time of the newest reading already delivered, so each tick sends
    /// only fresh ones.
    var motionLastSentMs: Double = 0  // used by +Motion
    /// Smoothed one-way delivery time, measured from every batch.
    var motionLatencyMs: Double = 0  // used by +Motion
    var motionFeedTicks: Int = 0  // used by +Motion

    let mediaConverter = MediaConverterService()
    let exifService = EXIFMetadataService()  // used by +Photos, +Sources
    let photoLibrary = PhotoLibraryService()  // used by +Photos
    var convertedFrontVideoURL: URL?  // used by +Queue, +Sources
    var convertedBackVideoURL: URL?  // used by +Queue, +Sources
    var convertedFrontVideoURL2: URL?  // used by +Queue, +Sources
    var convertedBackVideoURL2: URL?  // used by +Queue, +Sources

    /// The still preparation running for each front slot. A fresh import
    /// into the same slot cancels the one before it, so a slow first photo
    /// can never land on top of a quicker second pick.
    var frontStillTasks: [Int: Task<Void, Never>] = [:]  // used by +Sources

    var hasFrontSource: Bool { frontSourceType != nil || frontSourceType2 != nil }
    var hasBackSource: Bool { backSourceType != nil || backSourceType2 != nil }
    var hasSource: Bool { hasFrontSource || hasBackSource }

    var frontSlotCount: Int {
        (frontSourceType != nil ? 1 : 0) + (frontSourceType2 != nil ? 1 : 0)
    }

    var backSlotCount: Int {
        (backSourceType != nil ? 1 : 0) + (backSourceType2 != nil ? 1 : 0)
    }

    var sourceImage: UIImage? { if frontSourceType != nil { return frontImage } else { return backImage } }
    var sourceVideoURL: URL? { if frontSourceType != nil { return frontVideoURL } else { return backVideoURL } }
    var sourceType: SourceMediaType? { frontSourceType ?? backSourceType }

    nonisolated enum SourceMediaType: Sendable {
        case image
        case video
    }

    nonisolated enum MediaMode: Sendable, CaseIterable, Identifiable {
        case replaceAll
        case addDevice

        nonisolated var id: Self { self }

        nonisolated var label: String {
            switch self {
            case .replaceAll: "Replace All Sources"
            case .addDevice: "Add as Selectable Source"
            }
        }
    }

    nonisolated enum AdvanceMode: String, Sendable, CaseIterable, Identifiable {
        case onEachRequest
        case onRequestAndVideoEnd

        nonisolated var id: Self { self }

        nonisolated var label: String {
            switch self {
            case .onEachRequest: "On each new request"
            case .onRequestAndVideoEnd: "On request + when video ends"
            }
        }

        /// Value pushed into the injected page state.
        nonisolated var jsValue: String {
            switch self {
            case .onEachRequest: "request"
            case .onRequestAndVideoEnd: "videoend"
            }
        }
    }

    nonisolated enum CaptureButtonHandling: String, Sendable, CaseIterable, Identifiable {
        case photoPicker
        case realCamera
        case autoInject

        nonisolated var id: Self { self }

        nonisolated var label: String {
            switch self {
            case .photoPicker: "Photo picker"
            case .realCamera: "Real camera"
            case .autoInject: "Auto-fill"
            }
        }

        nonisolated var detail: String {
            switch self {
            case .photoPicker: "Opens the iOS photo library so you pick the file yourself. Keeps events genuine."
            case .realCamera: "Fully hands off — the real camera opens and your media is not used."
            case .autoInject: "Falls back to the automatic hand-off for camera buttons only."
            }
        }

        /// Value pushed into the injected page state.
        nonisolated var jsValue: String {
            switch self {
            case .photoPicker: "picker"
            case .realCamera: "native"
            case .autoInject: "auto"
            }
        }
    }

    nonisolated enum SequenceSlot: Int, Sendable, CaseIterable, Identifiable {
        case one = 0
        case two = 1

        nonisolated var id: Int { rawValue }

        nonisolated var label: String {
            switch self {
            case .one: "1"
            case .two: "2"
            }
        }
    }

    let bookmarksKey = "browser_bookmarks_v1"  // used by +Navigation, +Wipe

    let keptStills = KeptStillStore()
    let photoMemory = PhotoMemoryStore()

    init() {
        pipelineLog.deepTraceEnabled = behavior.settings.isDeepTraceActive
        PipelineTrace.sink = { [weak self] line in
            self?.pipelineLog.addTrace(site: self?.currentURL?.host() ?? "", line)
        }
        loadBookmarks()
        restoreKeptStills()
    }

    // MARK: - Pipeline health (state; behaviour in +Pipeline)

    /// What the last page status message said, so the indicator can tell a
    /// live feed from a silent one. Any status message proves the patch is
    /// still alive on this page.
    var lastStatusAt: Date?  // used by +Pipeline, +Prompts
    /// The most recent heartbeat answer from the page.
    var lastHealth: PipelineHealth?  // used by +Pipeline
    /// Consecutive watchdog ticks that found a dropped hook.
    var pipelineRepairStreak: Int = 0  // used by +Pipeline
    var watchdogTask: Task<Void, Never>?  // used by +Pipeline
    var logHarvestTask: Task<Void, Never>?  // used by +Pipeline
    var isFetchingConstraintLogs = false  // used by +Wipe

    /// Reload circuit breaker: one quiet reload per site per cooldown. While
    /// the breaker is engaged the watchdog watches only — a hostile page that
    /// keeps clobbering its hooks gets a red dot and a logged warning, never
    /// a repair/reload loop.
    var quietReloadedAt: [String: Date] = [:]  // used by +Pipeline
    var repairsPausedUntil: [String: Date] = [:]  // used by +Pipeline

    /// Picture guard: every detected black/stalled picture and how it ended,
    /// plus the step that last fixed each site (tried first next time).
    var pictureEvents: [PictureGuard.Event] = []  // used by +Pipeline
    var pictureFixMemory: [String: String] = PictureGuard.loadFixMemory() {
        didSet { PictureGuard.saveFixMemory(pictureFixMemory) }
    }
    var pictureReloadPending: [String: Date] = [:]  // used by +Pipeline

    /// When the current document arrived. A fresh document has not built its
    /// feed yet, so the watchdog gives it a grace window before judging
    /// liveness — otherwise every page transition reads as `live=0` and can
    /// trip a repair.
    var pageArrivedAt: Date?  // used by +Pipeline
    /// Bumped synchronously when a navigation starts, so in-flight JS reads
    /// can tell the document changed before the deferred page-change task.
    var pipelineDocumentGeneration: Int = 0
    var watchdogTickRunning = false
    var pictureGuardPollRunning = false

    /// Latest native snapshot of the page, for the tiny look-in. Captured
    /// with the web view's own snapshot API, which the page cannot observe.
    var peekFrame: UIImage?  // used by +Pipeline

    /// True once this page has actually asked for the camera — the gum hook
    /// fired — whether the prompt was shown or auto-proceeded. The look-in
    /// only appears after this, so a page that never asks never shows it.
    var hasRequestedCamera = false  // used by +Pipeline, +Prompts

    /// What the look-in shows, in feed-truth order: the rendered living-still
    /// frame (the exact picture being served), then the raw media mirror, and
    /// only as a last resort the page snapshot. All three are native images
    /// the page cannot observe.
    var peekImage: UIImage? {
        livingPreview ?? sourceImage ?? peekFrame
    }

    /// Measured draw rate over a rolling two-second window, refreshed twice a
    /// second by the living-still driver — the only writer. Zero while the
    /// draw is idle. The feed rate the page reports sits beside it in the
    /// readouts.
    var drawFps: Double = 0

    /// True only while the page is actually pulling an injected feed right
    /// now. Two page-truth signals agree: the page's own active report and the
    /// camera it names (or the frame poll's facing/slot answer), and that side
    /// must still hold media. A front↔back switch flips this the moment either
    /// signal moves, so the look-in never shows "live" for a camera that is no
    /// longer the one being injected.
    var isInjectingNow: Bool {
        guard isMediaActive, hasSource, isLiveStreamActive else { return false }
        if let feed = livingFeed {
            return hasSource(facing: feed.facing, slot: feed.slot)
        }
        if let facing = activeStreamFacing {
            let slot = facing == .back ? backQueueIndex : frontQueueIndex
            return hasSource(facing: facing, slot: slot)
        }
        return false
    }

    /// The dot beside the pill. Green feed flowing, amber requested-but-silent,
    /// red hooks lost, grey no media — read from state this view model already
    /// holds, so it adds no new traffic.
    var pipelineIndicator: PipelineIndicator {
        guard isMediaActive, hasSource else { return .off }
        if pipelineRepairStreak > 0 { return .lost }
        if let health = lastHealth, health.hasDroppedHook { return .lost }
        // The page's own active/inactive reports are the truthful signal: they
        // arrive at stream start and end, and navigation resets them. A status
        // timestamp cannot be trusted for freshness — a healthy feed reports
        // once and then just keeps painting, so it must stay green.
        return isInjectingNow ? .flowing : .silent
    }


    /// Fingerprint of the document-start set currently installed on the live
    /// web view. Repeated state pushes with no change never tear scripts down,
    /// which is how the 4-vs-5 rebuild race (a `path:"native"` leak) is closed.
    private var installedScriptFingerprint: String?
    /// Set when a rebuild arrived while a navigation was in flight and was
    /// deferred to the navigation's finish instead of tearing scripts down.
    private var pendingScriptRebuild = false
    /// When the last install happened, so bursts of distinct rebuilds closer
    /// together than one coalescing window collapse into a single teardown.
    private var lastScriptInstallAt: Date?
    private var scriptRebuildTask: Task<Void, Never>?

    func updateUserScripts() {
        let fingerprint = currentScriptFingerprint()
        guard fingerprint != installedScriptFingerprint else { return }
        guard webView != nil else { return }
        // Never tear the set down while a navigation is in flight: the
        // committing document takes its script snapshot at a moment we do not
        // control, and a partial set is exactly the leak this closes. The
        // rebuild lands at did-finish instead.
        if webView?.isLoading == true {
            pendingScriptRebuild = true
            return
        }
        // Coalesce bursts: a second distinct change inside the window waits it
        // out and installs once, rather than rebuilding twice 10 ms apart.
        if let last = lastScriptInstallAt,
           Date().timeIntervalSince(last) < Self.scriptCoalesceWindow {
            scriptRebuildTask?.cancel()
            scriptRebuildTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(Self.scriptCoalesceWindow * 1000) + 10))
                guard !Task.isCancelled else { return }
                self?.installScriptsIfChanged()
            }
            return
        }
        installScriptsIfChanged()
    }

    /// Installs the document-start set when it differs from what is on the
    /// web view. Callers that arrive mid-navigation defer here.
    private func installScriptsIfChanged() {
        guard let webView else { return }
        let fingerprint = currentScriptFingerprint()
        guard fingerprint != installedScriptFingerprint else { return }
        if webView.isLoading {
            pendingScriptRebuild = true
            return
        }
        installedScriptFingerprint = fingerprint
        lastScriptInstallAt = Date()
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        for script in currentUserScripts() {
            controller.addUserScript(script)
        }
        // Page-world set is atomic. The harness probe lives in `.defaultClient`
        // and must be put back after every teardown or the next document is silent.
        reinstallHostClientProbeIfNeeded()
        pipelineLog.addTrace(
            site: currentURL?.host() ?? "",
            "scripts: rebuilt document-start set (\(controller.userScripts.count) atomic injection)"
        )
    }

    /// Tears the document-start set down so the isolated harness probe can
    /// leave with it. Page-world sources are unchanged.
    func dropHostClientProbe() {
        installedScriptFingerprint = nil
        updateUserScripts()
    }

    /// Runs a rebuild that was deferred because a navigation was in flight.
    /// Called from the navigation did-finish path.
    func flushPendingScriptRebuild() {
        guard pendingScriptRebuild else { return }
        pendingScriptRebuild = false
        updateUserScripts()
    }

    private static let scriptCoalesceWindow: TimeInterval = 0.05

    private func currentScriptFingerprint() -> String {
        let sources = currentScriptSources()
        var total: UInt64 = 1_469_598_103_934_665_6037
        for source in sources {
            for byte in source.utf8 {
                total = (total ^ UInt64(byte)) &* 1_099_511_628_211
            }
            total &+= 0x9e37_79b9_7f4a_7c15
        }
        return "\(sources.count):\(total)"
    }

    /// The complete document-start script set, in install order, built from the
    /// app's current state.
    ///
    /// One builder for every path that installs scripts: a web view created
    /// right now carries exactly what an updated one carries, so a page can
    /// never load without the media state its camera request depends on. The
    /// state script is the only thing that answers a camera request with
    /// injected media — without it at document start, a site that grabs the
    /// camera during the page load reaches the real one first.
    func currentScriptSources() -> [String] {
        var sources: [String] = []
        sources.append(StyleSheetProvider.patchScript(stealth: stealthOptions))

        if let profile = activeProfile {
            sources.append(StyleSheetProvider.profileApplyScript(
                from: profile,
                skipEnvironmentLocks: behavior.settings.graphicsAlignment
            ))
        }

        // Runs after the profile so audited values win when the switch is on.
        sources.append(behaviorScript)

        if behavior.settings.isErrorLogActive || behavior.settings.isConstraintHistoryActive {
            sources.append(StyleSheetProvider.constraintLoggingScript)
        }

        if isMediaActive, hasSource {
            sources.append(buildStateJS())
        }

        return sources
    }

    /// One atomic `WKUserScript` carrying every layer. A rebuild swaps one
    /// script for another, so a committing document can never observe half a
    /// set (4 of 5) — the shape the forensics caught leaking `path:"native"`.
    func currentUserScripts() -> [WKUserScript] {
        let source = currentScriptSources().joined(separator: "\n;\n")
        return [WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )]
    }

    func syncMediaToPage() {
        ensurePipelineWatchdog()
        ensureLogHarvester()
        // Rebuild the document-start set for every future navigation from the
        // live media state, so a page can never load on a stale script set
        // (media activated after this web view was created, a profile switch,
        // a mode change). The page that is open right now gets its state below.
        updateUserScripts()
        guard let webView else { return }

        // Arm the request gate first, in its own queued write, so a camera
        // request fired while the full state below is still in flight holds
        // instead of falling through to the real camera.
        webView.evaluateJavaScript(
            StyleSheetProvider.mediaGateScript(armed: isMediaActive && hasSource),
            completionHandler: nil
        )

        if frontSourceType == .video, let url = frontVideoURL {
            schemeHandler.frontVideoFileURL = url
        }
        if frontSourceType2 == .video, let url = frontVideoURL2 {
            schemeHandler.frontVideoFileURL2 = url
        }
        if backSourceType == .video, let url = backVideoURL {
            schemeHandler.backVideoFileURL = url
        }
        if backSourceType2 == .video, let url = backVideoURL2 {
            schemeHandler.backVideoFileURL2 = url
        }

        if let profile = activeProfile {
            let profileJS = StyleSheetProvider.profileApplyScript(
                from: profile,
                skipEnvironmentLocks: behavior.settings.graphicsAlignment
            )
            webView.evaluateJavaScript(profileJS, completionHandler: nil)
        }

        webView.evaluateJavaScript(behaviorScript, completionHandler: nil)
        applySiteState()

        if !isMediaActive || !hasSource {
            webView.evaluateJavaScript(
                "(function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(s){s.a=false;}try{navigator.mediaDevices.dispatchEvent(new Event('devicechange'));}catch(e){}})()",
                completionHandler: nil
            )
            return
        }

        let js = buildStateJS()
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// The fallback picture the live canvas draws until a prepared copy lands:
    /// the still in its own shape, only ever scaled down. It is never boxed
    /// into a camera frame, so a cover-fit of it can never show a bar.
    func resizeForWeb(_ image: UIImage, facing: CameraFacing) -> UIImage {  // used by +Photos
        let maxDim: CGFloat = 1280
        let size = image.size
        guard size.width > maxDim || size.height > maxDim else { return image }
        let scale = min(maxDim / size.width, maxDim / size.height)
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    func buildStateJS() -> String {
        let replaceAll = mediaMode == .replaceAll
        let defFacing = defaultFacingWhenUnspecified == .back ? "environment" : "user"
        let adv = advanceMode.jsValue

        guard hasSource else {
            return "(function(){var s=\(StyleSheetProvider.fslStateAccessorJS);if(s){s.a=false;}})()"
        }

        // Build sequence arrays. Images use data URLs for the live canvas's
        // fallback picture; back file capture still goes through fslimage://
        // with slot index for on-demand EXIF. `vs` carries the six prepared
        // copies that are ready so far; the page picks one by canvas size.
        // Each still is encoded once here; the legacy fields below reuse it.
        let frontItems = [sequenceItem(facing: .front, slot: 0), sequenceItem(facing: .front, slot: 1)].compactMap { $0 }
        let backItems = [sequenceItem(facing: .back, slot: 0), sequenceItem(facing: .back, slot: 1)].compactMap { $0 }
        let frontSeqJSON = frontItems.map(\.js)
        let backSeqJSON = backItems.map(\.js)

        // Legacy single-source fields for compatibility / first item quick path
        var lines: [String] = [
            "(function(){",
            // Same-origin embeds run the patch in their own frames and hold
            // their own state, so the write walks every frame it can reach —
            // that is how a mid-session enable covers a camera widget living
            // in an iframe. A cross-origin frame throws on access and is
            // skipped untouched.
            StyleSheetProvider.frameWalkJS,
            StyleSheetProvider.fslWindowStateFunctionJS,
            "for(var q=0;q<wins.length;q++){",
            "var s=st(wins[q]);",
            "if(!s)continue;",
            "s.a=true;",
            // The gate is armed for the document too: the full state below is
            // written in this same script, but the arm flag makes the gap
            // airtight even if a later write is ever delayed.
            "s.arm=true;",
            "s.ra=\(replaceAll);",
            "s.adv='\(adv)';",
            "s.defFacing='\(defFacing)';",
            "s.np=\(nativePickerMode);",
            "s.capMode='\(captureButtonHandling.jsValue)';",
            "s.is=null;s.vs=null;",
            "s.fis=null;s.fvs=null;",
            "s.bis=null;s.bvs=null;",
            "s.fseq=[\(frontSeqJSON.joined(separator: ","))];",
            "s.bseq=[\(backSeqJSON.joined(separator: ","))];",
            "if(typeof s.fi!=='number')s.fi=0;",
            "if(typeof s.bi!=='number')s.bi=0;",
            "if(s.fi>=s.fseq.length)s.fi=0;",
            "if(s.bi>=s.bseq.length)s.bi=0;"
        ]

        // Also set legacy fis/fvs/bis/bvs from first sequence items for older
        // code paths. A still only fills the legacy field from slot 1; a clip
        // always names the slot-1 route.
        if let first = frontItems.first {
            if first.isImage {
                if first.index == 0 { lines.append("s.fis='\(first.url)';") }
            } else {
                lines.append("s.fvs='fslvideo://front';")
            }
        }
        if let first = backItems.first {
            if first.isImage {
                if first.index == 0 { lines.append("s.bis='\(first.url)';") }
            } else {
                lines.append("s.bvs='fslvideo://back';")
            }
        }

        lines.append("if(s._lv&&s._refit){try{s._refit();}catch(eR){}}")
        lines.append("}")
        lines.append("try{navigator.mediaDevices.dispatchEvent(new Event('devicechange'));}catch(e){}")
        lines.append("})();")

        return lines.joined(separator: "\n")
    }

    /// One `{t,u,i,vs}` sequence item as the page reads it.
    private struct SequenceItem {
        let index: Int
        let isImage: Bool
        /// The data URL of the still, or the `fslvideo://` route of the clip.
        let url: String
        let js: String
    }

    /// The sequence item for one slot, or nil when the slot is empty or its
    /// media could not be encoded. Back stills are also handed to the image
    /// scheme handler here, for on-demand EXIF file capture.
    private func sequenceItem(facing: CameraFacing, slot: Int) -> SequenceItem? {
        let vs = variantMapJS(facing: facing, slot: slot)
        switch sourceType(facing: facing, slot: slot) {
        case .image:
            guard let img = previewImage(facing: facing, slot: slot) else { return nil }
            let key = facing == .back ? "back" : "front"
            let frame: UIImage
            if negotiatedWidth > 0, negotiatedHeight > 0,
               let prepared = CaptureBank.shared.prepared(
                facing: key,
                slot: slot,
                width: negotiatedWidth,
                height: negotiatedHeight
               ) {
                frame = prepared
            } else {
                frame = resizeForWeb(img, facing: facing)
            }
            guard let data = frame.jpegData(compressionQuality: 0.85) else { return nil }
            if facing == .back {
                imageSchemeHandler.setBackSourceImage(img, slot: slot)
            }
            let url = "data:image/jpeg;base64,\(data.base64EncodedString())"
            return SequenceItem(index: slot, isImage: true, url: url, js: "{t:'i',u:'\(url)',i:\(slot),vs:\(vs)}")
        case .video:
            guard videoURL(facing: facing, slot: slot) != nil else { return nil }
            let url = "fslvideo://\(facing == .front ? "front" : "back")\(slot == 0 ? "" : "2")"
            return SequenceItem(index: slot, isImage: false, url: url, js: "{t:'v',u:'\(url)',i:\(slot),vs:\(vs)}")
        case nil:
            return nil
        }
    }
}
