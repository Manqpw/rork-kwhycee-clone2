import Foundation
import Testing
@testable import FaceSwapLiveAppV3

/// The software story the app claims must be a pairing a real phone can run.
///
/// A browser can never be newer than the system it ships with. The recorded
/// sheet once carried Safari 27.0 on iOS 26.5.2 — an impossibility, and the
/// one thing an identity checker flagged outright. These tests hold the line:
/// the engine owns the story, the sheet can never claim a newer browser than
/// its own system, and the region readings stay the device's own Australian
/// truth.
@MainActor
struct VersionTruthTests {

    // MARK: - Version comparison

    @Test func newerBrowserThanItsSystemIsSpotted() {
        #expect(DeviceAuditProfile.version("27.0", exceeds: "26.5.2"))
        #expect(DeviceAuditProfile.version("26.6", exceeds: "26.5.2"))
        #expect(DeviceAuditProfile.version("26.5.2.1", exceeds: "26.5.2"))
    }

    @Test func validPairingsAreNeverSpottedAsExceeding() {
        #expect(!DeviceAuditProfile.version("26.5", exceeds: "26.5.2"))
        #expect(!DeviceAuditProfile.version("26.5.0", exceeds: "26.5"))
        #expect(!DeviceAuditProfile.version("26.5.2", exceeds: "26.5.2"))
        #expect(!DeviceAuditProfile.version("26.4", exceeds: "26.5.2"))
        #expect(!DeviceAuditProfile.version("26.5", exceeds: "27.0"))
    }

    @Test func versionComponentsTreatMissingPartsAsZero() {
        #expect(DeviceAuditProfile.versionComponents("26.5.2") == [26, 5, 2])
        #expect(DeviceAuditProfile.versionComponents("26.5") == [26, 5])
        #expect(!DeviceAuditProfile.version("26.5.0", exceeds: "26.5"))
    }

    // MARK: - Derivation

    @Test func theSystemShipsItsOwnMajorMinorPair() {
        #expect(DeviceAuditProfile.matchingSafariVersion(forIOS: "26.5.2") == "26.5")
        #expect(DeviceAuditProfile.matchingSafariVersion(forIOS: "18.0") == "18.0")
        #expect(DeviceAuditProfile.matchingSafariVersion(forIOS: "26") == nil)
    }

    @Test func versionFieldsTakeNumbersAndDotsOnly() {
        #expect(DeviceAuditProfile.isValidVersionString("26.5"))
        #expect(DeviceAuditProfile.isValidVersionString("27.0"))
        #expect(!DeviceAuditProfile.isValidVersionString(""))
        #expect(!DeviceAuditProfile.isValidVersionString("26abc"))
        #expect(!DeviceAuditProfile.isValidVersionString(".26"))
        #expect(!DeviceAuditProfile.isValidVersionString("26."))
        #expect(!DeviceAuditProfile.isValidVersionString("26..5"))
        #expect(!DeviceAuditProfile.isValidVersionString("26 5"))
    }

    // MARK: - Engine parsing

    @Test func theRealEngineHeaderParsesIntoAWorkingPairing() {
        let header = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1"
        let identity = EngineIdentity.parse(userAgent: header)
        #expect(identity != nil)
        #expect(identity?.iosVersion == "26.5.2")
        #expect(identity?.safariVersion == "26.5")
        #expect(identity?.mobileBuildToken == "15E148")
    }

    @Test func aHeaderClaimingANewerBrowserThanItsSystemIsRefused() {
        let impossible = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1"
        #expect(EngineIdentity.parse(userAgent: impossible) == nil)
    }

    @Test func aHeaderThatIsNotARealPhoneIsRefused() {
        #expect(EngineIdentity.parse(userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)") == nil)
        #expect(EngineIdentity.parse(userAgent: "") == nil)
    }

    // MARK: - Reconciliation

    @Test func reconciliationFixesAnImpossibleStoredPairEvenWithoutEngineReadings() {
        var sheet = DeviceAuditProfile.iPhone
        sheet.web.safariVersion = "27.0"
        sheet.photoSignature.software = "27.0"
        sheet.deviceName = "iPhone 17 · iOS 26.5.2 · Safari 27.0"

        let fixed = sheet.reconciled(with: nil)

        #expect(fixed.web.safariVersion == "26.5")
        #expect(fixed.photoSignature.software == "26.5")
        #expect(fixed.web.iosVersion == "26.5.2")
        #expect(fixed.deviceName == "iPhone 17 · iOS 26.5.2 · Safari 26.5")
        #expect(!DeviceAuditProfile.version(fixed.web.safariVersion, exceeds: fixed.web.iosVersion))
    }

    @Test func theEngineOwnsTheStoryWhenItHasSpoken() {
        let engine = EngineIdentity(
            iosVersion: "26.5.2",
            safariVersion: "26.5",
            mobileBuildToken: "23H317",
            rawUserAgent: "engine header"
        )

        let reconciled = DeviceAuditProfile.iPhone.reconciled(with: engine)

        #expect(reconciled.web.iosVersion == "26.5.2")
        #expect(reconciled.web.safariVersion == "26.5")
        #expect(reconciled.web.mobileBuildToken == "23H317")
        #expect(reconciled.web.engineReportedSafariVersion == "26.5")
        #expect(reconciled.deviceName == "iPhone 17 · iOS 26.5.2 · Safari 26.5")
    }

    @Test func theHeaderCarriesTheEngineTokenAndVersion() {
        let engine = EngineIdentity(
            iosVersion: "26.5.2",
            safariVersion: "26.5",
            mobileBuildToken: "23H317",
            rawUserAgent: "engine header"
        )
        let header = DeviceAuditProfile.iPhone.reconciled(with: engine).web.userAgent
        #expect(header.contains("Version/26.5"))
        #expect(header.contains("Mobile/23H317"))
        #expect(header.contains("CPU iPhone OS 26_5_2"))
        #expect(header.contains("Safari/604.1"))
    }

    // MARK: - Override validation

    @Test func theOverrideRefusesANewerBrowserThanTheSystem() {
        let problem = DeviceAuditProfile.overrideVersionProblem("27.0", iosVersion: "26.5.2")
        #expect(problem != nil)

        let accepted = DeviceAuditProfile.overrideVersionProblem("26.2", iosVersion: "26.5.2")
        #expect(accepted == nil)
    }

    @Test func theOverrideRefusesNonVersionText() {
        #expect(DeviceAuditProfile.overrideVersionProblem("abc", iosVersion: "26.5.2") != nil)
        #expect(DeviceAuditProfile.overrideVersionProblem("26..5", iosVersion: "26.5.2") != nil)
    }

    @Test func anEmptyOverrideMeansTheEnginesOwnVersion() {
        #expect(DeviceAuditProfile.overrideVersionProblem("", iosVersion: "26.5.2") == nil)
        #expect(DeviceAuditProfile.overrideVersionProblem("   ", iosVersion: "26.5.2") == nil)
    }

    @Test func theModelRefusesAnImpossibleOverrideToo() {
        var sheet = DeviceAuditProfile.iPhone
        sheet = sheet.reconciled(with: nil)
        let refused = sheet.withSafariVersion("27.0")
        #expect(refused.web.safariVersion == "26.5")

        let allowed = sheet.withSafariVersion("26.2")
        #expect(allowed.web.safariVersion == "26.2")
        #expect(allowed.photoSignature.software == "26.2")
    }

    // MARK: - Guard rails

    @Test func plausibilityCheckPassesOnTheReconciledSheetAndCatchesTheOldStory() {
        var old = DeviceAuditProfile.iPhone
        old.web.safariVersion = "27.0"

        let caught = old.crossCheck().first { $0.name == "Safari vs OS plausibility" }
        #expect(caught?.passed == false)

        let fixed = old.reconciled(with: nil).crossCheck()
            .first { $0.name == "Safari vs OS plausibility" }
        #expect(fixed?.passed == true)
    }

    @Test func theEngineAgreementCheckRunsWhenTheEngineHasSpoken() {
        let engine = EngineIdentity(
            iosVersion: "26.5.2",
            safariVersion: "26.5",
            mobileBuildToken: "23H317",
            rawUserAgent: "engine header"
        )
        var sheet = DeviceAuditProfile.iPhone.reconciled(with: engine)
        sheet.web.safariVersion = "26.4"

        let disagreement = sheet.crossCheck().first { $0.name == "Version vs engine report" }
        #expect(disagreement?.passed == false)
    }

    @Test func theRegionCheckHoldsTheStockCaptureLanguage() {
        let results = DeviceAuditProfile.iPhone.crossCheck()
        let region = results.first { $0.name == "Region readings" }
        #expect(region?.passed == true)
        #expect(DeviceAuditProfile.iPhone.web.locale.timeZone == "Australia/Melbourne")
        #expect(DeviceAuditProfile.iPhone.web.locale.languages == ["en-US"])
    }

    @Test func aRegionDriftFailsTheRegionCheck() {
        var sheet = DeviceAuditProfile.iPhone
        sheet.web.locale.timeZone = "America/New_York"

        let region = sheet.crossCheck().first { $0.name == "Region readings" }
        #expect(region?.passed == false)
    }

    @Test func theBuildTokenCheckRunsOnlyOnAKnownToken() {
        let engine = EngineIdentity(
            iosVersion: "26.5.2",
            safariVersion: "26.5",
            mobileBuildToken: "23H317",
            rawUserAgent: "engine header"
        )
        let withToken = DeviceAuditProfile.iPhone.reconciled(with: engine).crossCheck()
            .first { $0.name == "Build token" }
        #expect(withToken?.passed == true)

        let withoutToken = DeviceAuditProfile.iPhone.crossCheck()
        #expect(!withoutToken.contains { $0.name == "Build token" })
    }

    @Test func frozenWebKitOSTokenInUserAgentIsPreservedForIOS26And27() {
        let frozenSafariHeader = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Mobile/15E148 Safari/604.1"
        let parsed = EngineIdentity.parse(userAgent: frozenSafariHeader)
        #expect(parsed != nil)
        #expect(parsed?.safariVersion == "27.2")
        #expect(parsed?.uaOSToken == "18_7")

        let reconciled = DeviceAuditProfile.iPhone.reconciled(with: parsed)
        #expect(reconciled.web.userAgent.contains("CPU iPhone OS 18_7 like Mac OS X"))
        #expect(reconciled.web.userAgent.contains("Version/27.2"))
        #expect(reconciled.crossCheckFailures.isEmpty)
    }

    @Test func nativeHardwareAndWebGLPassThroughWithoutCrossContamination() {
        let hwScript = StyleSheetProvider.hardwareAlignmentJS(audit: DeviceAuditProfile.iPhone)
        #expect(!hwScript.contains("WebGLRenderingContext"))
        #expect(!hwScript.contains("WebGL2RenderingContext"))
        #expect(!hwScript.contains("screen,'width'"))
        #expect(!hwScript.contains("hardwareConcurrency"))
        #expect(hwScript.contains("MediaRecorder"))
        #expect(StyleSheetProvider.patchScript.contains("WebPageNamespace"))
        #expect(StyleSheetProvider.patchScript.contains("ApplePaySession"))
    }

    // MARK: - Handoff budget

    /// Build-failing guard: the span the page holds a granted ask for must
    /// land inside the hard cap for every audited camera, at its widest.
    /// A handoff past the cap is where sites give up and walk away.
    @Test func everyAuditedCameraAnswersInsideTheHardCap() {
        for camera in DeviceAuditProfile.iPhone.cameras {
            let span = HandoffBudget.servedSpanMs(openMs: camera.nativeMaxOpenMs)
            #expect(span <= Double(HandoffBudget.hardCapMs))
            #expect(span <= HandoffBudget.servedSpanCapMs)
        }
    }

    /// The page's own emulated open lands inside the native window — the
    /// script mirrors `servedSpanMs`, so its widest span is capped with slack
    /// and its floor holds the shaped window open.
    @Test func thePageScriptCapsTheServedSpanUnderTheHardCap() {
        #expect(StyleSheetProvider.patchScript.contains("if(openSpan>1480)openSpan=1480;"))
        #expect(StyleSheetProvider.patchScript.contains("if(openSpan<1150)openSpan=1150;"))
        #expect(HandoffBudget.servedSpanMs(openMs: 5_000) <= Double(HandoffBudget.hardCapMs))
        #expect(HandoffBudget.servedSpanMs(openMs: 0) == Double(HandoffBudget.servedFloorMs))
    }

    /// The feed runs on its own timer; the screen tick never delivers on its
    /// own (that was the black screen and the 16.7 ms ladder).
    @Test func theFeedRunsOnItsOwnClock() {
        let js = StyleSheetProvider.patchScript
        #expect(!js.contains("requestAnimationFrame(liveLoop)"))
        #expect(js.contains("s._pt=setTimeout(liveLoop,due);"))
        #expect(js.contains("s._ri=requestAnimationFrame(rafKick);"))
        #expect(js.contains("if(late>iv*0.75){liveLoop();return;}"))
        #expect(js.contains("document.addEventListener('visibilitychange',function(){"))
    }

    /// The warm pair matches the real size and rate, and a dead relay falls
    /// back to the direct track instead of handing over black.
    @Test func theWarmPairMatchesTheRealFormat() {
        let js = StyleSheetProvider.patchScript
        #expect(!js.contains("d.width=2;d.height=2;"))
        #expect(!js.contains("d.captureStream(15)"))
        #expect(js.contains("d.captureStream(30)"))
        #expect(js.contains("if(rt.muted===true||rt.readyState==='ended'){"))
    }

    /// Per-frame details follow the feed; stats carry natural loss.
    @Test func frameDetailsAndStatsFollowTheRealFeed() {
        let js = StyleSheetProvider.patchScript
        #expect(!js.contains("mediaTime:n/fps"))
        #expect(!js.contains("expectedDisplayTime:now+1000/60"))
        #expect(js.contains("presentedFrames:(lv&&lv.frames)||(++n)"))
        #expect(js.contains("entry.framesDropped=dropped;"))
        #expect(js.contains("entry.freezeCount=lv.freezes||0;"))
        #expect(js.contains("if(r<0.0062){"))
        #expect(js.contains("imageWidth:(flv&&flv.width)||st.width||1280"))
    }

    /// Micro-timing calibration locks. Each of these encodes a way the feed
    /// used to differ from hardware in a measurable, repeatable way.
    @Test func thePageScriptShapesOpenTimesLikeHardware() {
        let js = StyleSheetProvider.patchScript
        // The open span is a skewed bell around a mode, not a flat draw across
        // the window — hardware clusters and tails, it does not spread evenly.
        #expect(js.contains("for(var jk=0;jk<4;jk++)jb+=((jseed>>>(jk*8))&255)/256;"))
        #expect(js.contains("var openSpan=1206+Math.round((jsk-0.5)*2*154);"))
        // The first open of a page is the cold one and costs measurably more.
        #expect(js.contains("if(jseq===1)openSpan+=96+"))
    }

    /// Frame delivery runs a shade behind nominal with a tight body and two
    /// tiers of late frames, all drawn from one seeded stream so identical
    /// hardware replays identical gaps.
    @Test func thePageScriptPacesFramesLikeHardware() {
        let js = StyleSheetProvider.patchScript
        #expect(js.contains("var u=(trnd()+trnd()+trnd()+trnd())*0.25;"))
        #expect(js.contains("var f=1+(u-0.5)*2*0.024;"))
        #expect(js.contains("f+=0.0021;"))
        #expect(js.contains("if(r<0.0011)f+=0.72+trnd()*0.55;"))
        #expect(js.contains("else if(r<0.012)f+=0.09+trnd()*0.21;"))
        // The pacer must not draw fresh entropy: the seeded stream is the
        // whole point of a repeatable cadence.
        #expect(!js.contains("var u=(Math.random()+Math.random()+Math.random())"))
    }

    /// A fixed starting jitter estimate in every session is itself a
    /// fingerprint; it is derived per hardware instead.
    @Test func theStartingJitterEstimateIsNotAFixedConstant() {
        let js = StyleSheetProvider.patchScript
        #expect(js.contains("function seedJitter(){"))
        #expect(js.contains("return Number((0.0031+trnd()*0.0027).toFixed(4));"))
        #expect(!js.contains("jitterSec:0.0042"))
        #expect(!js.contains("frames*0.0028"))
    }

    /// One classification, shared by the log's duration capsule and the
    /// budget: the shaped served window (1150–1480, native reads 1226–1500)
    /// is healthy, up to the cap is late, past it is a failure — and so is
    /// answering far under the floor, which no real camera does.
    @Test func theBudgetClassifiesTargetAndCap() {
        #expect(HandoffBudget.classify(1) == .overCap, "instant answers are a tell, not a success")
        #expect(HandoffBudget.classify(1_100) == .withinTarget)
        #expect(HandoffBudget.classify(1_300) == .withinTarget)
        #expect(HandoffBudget.classify(1_480) == .withinTarget)
        #expect(HandoffBudget.classify(1_481) == .withinCap)
        #expect(HandoffBudget.classify(1_550) == .withinCap)
        #expect(HandoffBudget.classify(1_551) == .overCap)
        #expect(HandoffBudget.classify(60_000) == .overCap)
    }

    // MARK: - Portrait serving

    /// A phone held upright answers a LOOSE landscape ask (a plain number, an
    /// ideal, or nothing) with the tall frame — the turn a real engine makes
    /// with a frame it is free to shape, locked so it can never silently drop.
    @Test func anUprightPhoneTurnsALooseLandscapeAskTall() {
        #expect(FrameVariant.servedSize(width: 1920, height: 1080, portraitInterface: true) == (1080, 1920))
        #expect(FrameVariant.servedSize(width: 1280, height: 720, portraitInterface: true) == (720, 1280))
        #expect(FrameVariant.servedSize(width: 640, height: 480, portraitInterface: true) == (480, 640))
    }

    /// An ask pinned with a hard constraint (`exact` / `min`) is what the
    /// engine answers verbatim — it delivers what was demanded, it does not
    /// reshape it. The turn belongs to the loose ask alone.
    @Test func aHardPinnedAskIsAnsweredVerbatimNotTurned() {
        #expect(FrameVariant.servedSize(width: 1920, height: 1080, portraitInterface: true, sizePinned: true) == (1920, 1080))
        #expect(FrameVariant.servedSize(width: 1280, height: 720, portraitInterface: true, sizePinned: true) == (1280, 720))
        #expect(FrameVariant.servedSize(width: 640, height: 480, portraitInterface: false, sizePinned: true) == (640, 480))
    }

    @Test func aLandscapePhoneAndAnUprightAskStayAsTheyAre() {
        #expect(FrameVariant.servedSize(width: 1920, height: 1080, portraitInterface: false) == (1920, 1080))
        // The unconstrained default already comes back upright; it is left alone.
        #expect(FrameVariant.servedSize(width: 1080, height: 1920, portraitInterface: true) == (1080, 1920))
    }

    /// The page script carries the same rule, and the track settings answer
    /// exactly the eleven keys a real engine's `getSettings()` answers — no
    /// resizeMode, nothing carried over (the capabilities keep theirs).
    @Test func thePageScriptTurnsPortraitAndKeepsTheSettingsShapeHonest() {
        let script = StyleSheetProvider.patchScript
        #expect(script.contains("interfaceIsPortrait"))
        #expect(script.contains("outW=480;outH=640;"))
        #expect(script.contains("outW=640;outH=480;"))
        // Only the settings builder is judged — the capability builder writes
        // aspectRatio and resizeMode on purpose, so a whole-script substring
        // check cannot tell the two apart.
        let settingsBody = script.firstRange(of: "var buildSettings=function(base){")
            .flatMap { start in script[start.upperBound...].firstRange(of: "var buildCaps").map { String(script[start.lowerBound..<$0.lowerBound]) } }
        #expect(settingsBody != nil)
        for key in ["aspectRatio", "backgroundBlur", "deviceId", "facingMode", "frameRate",
                    "groupId", "height", "powerEfficient", "whiteBalanceMode", "width", "zoom"] {
            #expect(settingsBody?.contains("out.\(key)=") == true, "getSettings must answer \(key)")
        }
        #expect(settingsBody?.contains("resizeMode") != true)
        #expect(settingsBody?.contains("carryOver") != true)
        // The capability surface keeps what a real engine's capabilities keep.
        #expect(script.contains("out.aspectRatio={min:"))
        #expect(!script.contains("out.resizeMode="))
        #expect(script.contains("out.backgroundBlur=[false];"))
        #expect(script.contains("out.powerEfficient=(cam&&cam.pe&&cam.pe.length)?cam.pe.slice():[false];"))
        #expect(script.contains("['manual','continuous']"))
        #expect(!script.contains("single-shot"))
    }

    /// The page's sensor-and-lens layer must mirror `FrameRigMath` constant
    /// for constant — the grain curve, the cos⁴ vignette, the Gaussian and
    /// fixed-pattern tiles — or the tests and the Motion Match check stop
    /// describing what the page actually draws.
    @Test func thePageScriptCarriesTheSensorAndLensMirrors() {
        let script = StyleSheetProvider.patchScript
        // The shot-noise-over-read-floor grain curve, verbatim.
        #expect(script.contains("0.02213*Math.sqrt(L+0.001)/(L+0.0889)"))
        #expect(script.contains("Math.min(0.11,Math.max(0.0079,a))"))
        // The cos⁴ law, halved, on both the missing-corner and the stops form.
        #expect(script.contains("(1-f*f)*0.5"))
        #expect(script.contains("function kwVignetteMissing"))
        #expect(script.contains("function kwVignetteStops"))
        // The fixed-pattern tile is seeded, so it never re-rolls per frame.
        #expect(script.contains("function makeFPNTile"))
        #expect(script.contains("rig.fpn=makeFPNTile(96,rig.sd||7)"))
        // The vignette is baked per rig from the lens's own field of view.
        #expect(script.contains("rig.vig=makeVignetteTile(cw,ch,isBack)"))
        // The lateral chromatic fringe mirrors FrameRigMath constant for constant.
        #expect(script.contains("var KW_FRINGE_START=0.8;"))
        #expect(script.contains("var KW_FRINGE_GAIN=0.042;"))
        #expect(script.contains("function kwFringeShift(r,longFov)"))
        #expect(script.contains("function kwFringeCornerAlpha(longFov,cw,ch)"))
        #expect(script.contains("rig.fringe=makeFringeTile(cw,ch,isBack)"))
        // The temporal tile is Gaussian, not uniform sand.
        #expect(script.contains("128+gauss()*46"))
    }

    @Test func cameraBehaviourParityCoversImageCaptureTrackLifecycleAndStats() {
        let script = StyleSheetProvider.patchScript
        // ImageCapture photo capabilities, settings, takePhoto and grabFrame are native-masked.
        #expect(script.contains("function ensureImageCapture()"))
        #expect(script.contains("maskNative(function takePhoto()"))
        #expect(script.contains("maskNative(function getPhotoCapabilities()"))
        #expect(script.contains("maskNative(function getPhotoSettings()"))
        #expect(script.contains("maskNative(function grabFrame()"))
        #expect(script.contains("redEyeReduction:'never'"))

        // Track lifecycle: clone copies full track info + new UUID, muted getter + events work.
        #expect(script.contains("},'get muted')"))
        #expect(script.contains("function setTrackMuted(track,isMuted)"))
        #expect(script.contains("ci.constraints=i.constraints?Object.assign({},i.constraints):{};"))
        #expect(script.contains("ci.facing=i.facing;"))

        // RTCPeerConnection.prototype.getStats aligns with real delivered frame rate and counts.
        #expect(script.contains("function ensurePeerStats()"))
        #expect(script.contains("maskNative(function getStats()"))
        #expect(script.contains("entry.framesPerSecond=fps;"))
        #expect(script.contains("entry.jitter=jit;"))
    }

    // MARK: - Multi-step KYC / CommBank session resilience

    @Test func siteIdsAlwaysExpandsFallbackProfilesAndRunsAtBoot() {
        let script = StyleSheetProvider.patchScript
        #expect(script.contains("s.fp.deviceId=frontCam?frontCam.deviceId:expandId('e88c4ec8','device');"))
        #expect(script.contains("s.bp.deviceId=backCam?backCam.deviceId:expandId('f1b5e02c','device');"))
        #expect(script.contains("s.mp.deviceId=(s.auditMic&&s.auditMic.deviceId)?s.auditMic.deviceId:expandId('a19f30d2','device');"))
        #expect(script.contains("_s._siteIds();"))
        #expect(script.contains("var reqCam=auditCamFor(null,reqDid);"))
        // Device identifiers are 40-character uppercase hex digests — never a
        // UUID, never a raw AVFoundation string. The digest is a real SHA-1.
        #expect(script.contains("var _id40Re=/^[0-9A-F]{40}$/;"))
        #expect(script.contains("0x67452301"))
        #expect(script.contains("0xC3D2E1F0"))
        #expect(script.contains("'0123456789ABCDEF'"))
        #expect(script.contains("com.apple.avfoundation") == false)
        // The captured hardware digests are pinned byte for byte on the front
        // entry the reference capture served by name.
        #expect(AuditCamera.capturedFrontDeviceId == "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C")
        #expect(AuditCamera.capturedFrontGroupId == "4F2100B205264E2D0132C41216A7FA82C4DA9A8B")
        #expect(AuditIdentifier.isShaped(AuditIdentifier.expand("DD9F9811")))
        #expect(AuditIdentifier.expand("DD9F9811") == AuditIdentifier.expand("DD9F9811"))
        // A full-HD user-facing ask lands on the Front Ultra Wide entry.
        #expect(script.contains("auditCamByLabel('Front Ultra Wide Camera')"))
        #expect(script.contains("wantsUltraWide(vidC)"))
    }

    @Test func staleProbeTrackStopAndEphemeralProbeRollbackStaySafe() {
        let script = StyleSheetProvider.patchScript
        #expect(script.contains("s._streamGen=(s._streamGen||0)+1;"))
        #expect(script.contains("if(!st||(st._streamGen||0)!==myGen)return;"))
        #expect(script.contains("if(s._lastOpen&&(nowMs()-s._lastOpen.at)<1200&&s._lastOpen.isBack!==isBack)"))
    }

    @Test func siteRootAndPersistedCameraGrantsShareAcrossSiblingSubdomains() {
        #expect(MediaBehaviorStore.siteRoot("www.commbank.com.au") == "commbank.com.au")
        #expect(MediaBehaviorStore.siteRoot("netbank.web.commbank.com.au") == "commbank.com.au")
        #expect(MediaBehaviorStore.siteRoot("idv.example.com") == "example.com")

        let store = MediaBehaviorStore()
        store.clearGrantedHosts()
        store.markCameraGranted(host: "www.commbank.com.au")
        #expect(store.isCameraGranted(host: "www.commbank.com.au"))
        #expect(store.isCameraGranted(host: "netbank.web.commbank.com.au"))
        #expect(store.cameraGrant(host: "www.commbank.com.au") == "granted")
        #expect(store.cameraGrant(host: "netbank.web.commbank.com.au") == "granted")
        store.forgetHost("netbank.web.commbank.com.au")
        #expect(!store.isCameraGranted(host: "www.commbank.com.au"))
    }

    @Test func rapidProbeThenOpenPromptsNeverDoubleBlockOrRejectConcurrentCalls() {
        let vm = BrowserViewModel()
        vm.behavior.clearGrantedHosts()
        vm.behavior.settings.promptLiveRequests = true

        // First live call on an ungranted site opens a single prompt card (not chained alert + card).
        vm.handlePromptMessage([
            "id": 101,
            "kind": "live",
            "url": "https://www.commbank.com.au/retail/netbank/digitalidentityverification",
            "info": ["width": 1920, "height": 1080, "pinned": true]
        ])
        #expect(vm.pendingCameraPermission == nil)
        #expect(vm.pendingPrompt?.id == 101)

        // A concurrent live call while the card is up is queued rather than rejected.
        vm.handlePromptMessage([
            "id": 102,
            "kind": "live",
            "url": "https://www.commbank.com.au/retail/netbank/digitalidentityverification",
            "info": ["facing": "environment", "width": 1920, "height": 1080]
        ])
        #expect(vm.queuedLivePrompts.count == 1)

        // Approving the card grants the site, drains the queue, and starts the rapid follow-up window.
        vm.resolvePrompt(id: 101, decision: .proceed)
        #expect(vm.pendingPrompt == nil)
        #expect(vm.queuedLivePrompts.isEmpty)
        #expect(vm.behavior.cameraGrant(host: "www.commbank.com.au") == "granted")

        // A follow-up rear-camera request 47 ms later auto-proceeds without popping a second modal.
        vm.handlePromptMessage([
            "id": 103,
            "kind": "live",
            "url": "https://www.commbank.com.au/retail/netbank/digitalidentityverification",
            "info": ["facing": "environment", "width": 1920, "height": 1080]
        ])
        #expect(vm.pendingPrompt == nil)
        #expect(vm.pendingCameraPermission == nil)
    }

    @Test func steadyLoopAndFrontCameraParityStayLocked() {
        let script = StyleSheetProvider.patchScript
        // stepSteady must not double-gate lv.nextAt after advancing it at the top of the still branch.
        let steadyBody = script.firstRange(of: "function stepSteady(s,lv){")
            .flatMap { start in script[start.upperBound...].firstRange(of: "function fadeNext").map { String(script[start.lowerBound..<$0.lowerBound]) } }
        #expect(steadyBody != nil)
        #expect(steadyBody?.contains("if(n>=lv.nextAt)") == false)
        #expect(steadyBody?.contains("var cost=drawMotionFrame(rig,ctx,lay.img,cw,ch,lay.dw,lay.dh,opt);") == true)

        // _siteIds prefers Front Camera over Front Ultra Wide Camera so s.fp.deviceId matches auditCamFor.
        #expect(script.contains("c.label==='Front Camera'||(!frontCam&&c.facing==='user')"))
        #expect(script.contains("c.label==='Back Camera'||(!backCam&&c.facing==='environment')"))

        // Living Still MJPEG updates flow into rig.bmp when attached, and getVirtStream falls back across queues.
        #expect(script.contains("if(rig.live&&rig.bx&&img)"))
        #expect(StillDelivery.attachScript(port: 9).contains("lay.live=1;"))
        #expect(script.contains("if(!item){item=currentSeqItem(!isBack);if(item)itemSide=!isBack;}"))
    }

    @Test func commBankFramePumpAndCameraIdLockAndResolutionParityHold() {
        let script = StyleSheetProvider.patchScript

        // 1. Unthrottled 30 fps frame pump drivers (silent AudioContext ScriptProcessor + video rVFC + 4ms rAF kick).
        #expect(script.contains("function ensureAudioFramePump(s){"))
        #expect(script.contains("function armVideoFramePump(s,lv){"))
        #expect(script.contains("var _origRVFC=(window.HTMLVideoElement&&HTMLVideoElement.prototype"))
        #expect(script.contains("if(late>4){liveLoop();return;}"))

        // 2. Private RTCPeerConnection and AudioContext references captured at document-start.
        #expect(script.contains("var _OrigRTCPC=(typeof RTCPeerConnection!=='undefined')?RTCPeerConnection:null;"))
        #expect(script.contains("var _OrigAudioCtx=(typeof window.AudioContext!=='undefined')?window.AudioContext:"))
        #expect(script.contains("pc1=new PC();"))
        #expect(script.contains("pc2=new PC();"))
        #expect(script.contains("if(s._ac){try{s._ac.close();}catch(e){}s._ac=null;}"))

        // 3. Stable camera IDs across _siteIds, profileApplyScript, pinIds, and useAuditProfile toggles.
        #expect(script.contains("c.deviceId=fix(c.deviceId,c.h,'device',c.pinDid);"))
        #expect(script.contains("if(frontCam){s.fp.h=frontCam.h;s.fp.pinDid=frontCam.pinDid;s.fp.pinGid=frontCam.pinGid;}"))
        #expect(script.contains("if(backCam){s.bp.h=backCam.h;s.bp.pinDid=backCam.pinDid;s.bp.pinGid=backCam.pinGid;}"))
        #expect(script.contains("if(!chosen&&facing==='user'&&!pinned&&wantsUltraWide(vidC))"))

        // 4. Fallback camera descriptor when useAuditProfile is off + minW/minH floor in resolveMode.
        #expect(script.contains("if(!chosen){"))
        #expect(script.contains("if(minW!==null&&outW<minW)outW=Math.round(minW);"))
        #expect(script.contains("if(minH!==null&&outH<minH)outH=Math.round(minH);"))

        // 5. Fallback canvas track disguise + conditional whiteBalanceMode + live zoom.
        #expect(script.contains("function disguiseCanvasTrack(trk){"))
        #expect(script.contains("if(!cam||!cam.wb||cam.wb.length){"))
        #expect(script.contains("wbMode='continuous'"))
        #expect(script.contains("out.zoom=isEnv?(s.lzb||1):(s.lzf||1);"))
    }

    @Test func webKitCameraVariationScanAndReconcilerAndLocalVerifierMatch100Percent() {
        let sampleProbeJSON = """
        {
          "cameras": [
            {
              "order": 0,
              "deviceId": "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C",
              "groupId": "4F2100B205264E2D0132C41216A7FA82C4DA9A8B",
              "label": "Front Camera",
              "facingMode": "user",
              "defaultWidth": 640,
              "defaultHeight": 480,
              "defaultFrameRate": 30,
              "defaultAspectRatio": 1.3333333333333333,
              "defaultResizeMode": "none",
              "minWidth": 1,
              "maxWidth": 4032,
              "minHeight": 1,
              "maxHeight": 3024,
              "minFrameRate": 1,
              "maxFrameRate": 60,
              "minAspectRatio": 0.00033,
              "maxAspectRatio": 4032,
              "minZoom": 1,
              "maxZoom": 32,
              "whiteBalanceModes": [],
              "resizeModes": ["none", "crop-and-scale"],
              "supportsTorch": false,
              "supportsPowerEfficient": false,
              "backgroundBlurValues": [false],
              "presets": [
                {
                  "presetName": "1080p-min-pinned",
                  "requestedWidth": 1920,
                  "requestedHeight": 1080,
                  "grantedWidth": 1920,
                  "grantedHeight": 1080,
                  "grantedFrameRate": 30,
                  "grantedAspectRatio": 1.7777777777777777,
                  "resizeMode": "crop-and-scale",
                  "succeeded": true
                }
              ]
            },
            {
              "order": 1,
              "deviceId": "0DFCF86DEFF94C93B98E262BE0F3A26A18573504",
              "groupId": "9E37F00D05264E2D0132C41216A7FA82C4DA9A8B",
              "label": "Back Camera",
              "facingMode": "environment",
              "defaultWidth": 640,
              "defaultHeight": 480,
              "defaultFrameRate": 30,
              "defaultAspectRatio": 1.3333333333333333,
              "defaultResizeMode": "none",
              "minWidth": 1,
              "maxWidth": 4032,
              "minHeight": 1,
              "maxHeight": 3024,
              "minFrameRate": 1,
              "maxFrameRate": 120,
              "minAspectRatio": 0.00033,
              "maxAspectRatio": 4032,
              "minZoom": 1,
              "maxZoom": 123,
              "whiteBalanceModes": [],
              "resizeModes": ["none", "crop-and-scale"],
              "supportsTorch": true,
              "supportsPowerEfficient": false,
              "focusDistanceMin": 0.15,
              "backgroundBlurValues": [false],
              "presets": [
                {
                  "presetName": "1080p-min-pinned",
                  "requestedWidth": 1920,
                  "requestedHeight": 1080,
                  "grantedWidth": 1920,
                  "grantedHeight": 1080,
                  "grantedFrameRate": 30,
                  "grantedAspectRatio": 1.7777777777777777,
                  "resizeMode": "crop-and-scale",
                  "succeeded": true
                }
              ]
            }
          ],
          "microphones": [
            {
              "order": 0,
              "deviceId": "54B23244A1B2C3D4E5F60718293A4B5C6D7E8F90",
              "groupId": "4F2100B205264E2D0132C41216A7FA82C4DA9A8B",
              "label": "iPhone Microphone",
              "sampleRate": 48000,
              "sampleSize": 16,
              "channelCount": 1,
              "echoCancellation": true,
              "autoGainControl": false,
              "noiseSuppression": true,
              "latency": 0.04
            }
          ]
        }
        """

        let parsed = SetupService.parseWebKitProbeJSON(sampleProbeJSON)
        #expect(parsed.cameras.count == 2)
        #expect(parsed.microphones.count == 1)
        #expect(parsed.cameras[0].deviceId == "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C")
        #expect(parsed.cameras[0].presets.count == 1)
        #expect(parsed.cameras[0].presets[0].grantedWidth == 1920)

        let profile = DeviceProfile(
            name: "Scanned iPhone 17",
            deviceHardware: DeviceHardwareSpec(
                modelName: "iPhone 17",
                modelIdentifier: "iPhone18,3",
                systemName: "iOS",
                systemVersion: "26.5.2",
                processorCount: 6,
                physicalMemoryGB: 8,
                screenNativeBounds: "1179x2556",
                screenScale: 3,
                screenNativeScale: 3
            ),
            cameras: [],
            microphones: [],
            webFingerprint: WebFingerprintSpec(
                userAgent: "", platform: "iPhone", language: "en-AU", languages: ["en-AU"],
                hardwareConcurrency: 6, deviceMemory: nil, maxTouchPoints: 5,
                screenWidth: 393, screenHeight: 852, screenColorDepth: 24,
                devicePixelRatio: 3, timezoneOffset: -600, timezone: "Australia/Melbourne",
                doNotTrack: nil, vendor: "Apple Computer, Inc.", rendererInfo: "Apple GPU",
                vendorInfo: "Apple Inc.", webglVersion: "WebGL 2.0", wasMeasured: true
            ),
            webKitCameras: parsed.cameras,
            webKitMicrophones: parsed.microphones
        )

        let reconciled = DeviceAuditProfile.iPhone.reconciled(withScannedProfile: profile)
        #expect(reconciled.cameras.count == 2)
        #expect(reconciled.cameras[0].deviceId == "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C")
        #expect(reconciled.cameras[1].deviceId == "0DFCF86DEFF94C93B98E262BE0F3A26A18573504")
        #expect(reconciled.microphones.count == 1)
        #expect(reconciled.microphones[0].deviceId == "54B23244A1B2C3D4E5F60718293A4B5C6D7E8F90")

        let verifyJSON = """
        {
          "cameras": [
            {
              "order": 0,
              "enumDeviceId": "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C",
              "enumGroupId": "4F2100B205264E2D0132C41216A7FA82C4DA9A8B",
              "enumLabel": "Front Camera",
              "trackLabel": "Front Camera",
              "settings": {
                "deviceId": "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C",
                "groupId": "4F2100B205264E2D0132C41216A7FA82C4DA9A8B",
                "facingMode": "user",
                "width": 640,
                "height": 480
              },
              "capabilities": {
                "width": {"min": 1, "max": 4032},
                "height": {"min": 1, "max": 3024}
              },
              "presets": [
                {"name": "1080p-min-pinned", "width": 1920, "height": 1080, "deviceId": "8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C", "ok": true}
              ]
            },
            {
              "order": 1,
              "enumDeviceId": "0DFCF86DEFF94C93B98E262BE0F3A26A18573504",
              "enumGroupId": "9E37F00D05264E2D0132C41216A7FA82C4DA9A8B",
              "enumLabel": "Back Camera",
              "trackLabel": "Back Camera",
              "settings": {
                "deviceId": "0DFCF86DEFF94C93B98E262BE0F3A26A18573504",
                "groupId": "9E37F00D05264E2D0132C41216A7FA82C4DA9A8B",
                "facingMode": "environment",
                "width": 640,
                "height": 480
              },
              "capabilities": {
                "width": {"min": 1, "max": 4032},
                "height": {"min": 1, "max": 3024}
              },
              "presets": [
                {"name": "1080p-min-pinned", "width": 1920, "height": 1080, "deviceId": "0DFCF86DEFF94C93B98E262BE0F3A26A18573504", "ok": true}
              ]
            }
          ],
          "microphones": [
            {
              "order": 0,
              "enumDeviceId": "54B23244A1B2C3D4E5F60718293A4B5C6D7E8F90",
              "enumGroupId": "4F2100B205264E2D0132C41216A7FA82C4DA9A8B",
              "enumLabel": "iPhone Microphone"
            }
          ]
        }
        """
        let verification = MediaTestService.evaluateLocalVariationVerification(
            jsonStr: verifyJSON,
            expectedAudit: reconciled
        )
        #expect(verification != nil)
        #expect(verification?.matchPercentage == 100.0)
        #expect(verification?.passedChecks == verification?.totalChecks)
    }
}
