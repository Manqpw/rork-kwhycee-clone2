import Foundation
import Testing
@testable import FaceSwapLiveAppV3

/// The page-side scripts must look the disguise state up through the live
/// per-process key, in every frame they walk, and must answer the page with
/// the decision the user actually made.
@MainActor
struct MediaBehaviorScriptsTests {
    /// The one key every script must use. A hand-typed copy once carried an
    /// escaped backslash, turned the key into a literal and silenced every
    /// prompt answer.
    private static var liveKey: String {
        "Symbol.for('fsl\(StyleSheetProvider.fslStateKeySuffix)')"
    }

    /// The two characters an escaped Swift interpolation leaves behind.
    private static let escapedInterpolation = "\\("

    private static var frameWalkingScripts: [(String, String)] {
        [
            ("resolvePrompt", StyleSheetProvider.resolvePromptScript(id: 1, decision: .proceed)),
            ("resolveMotionPrompt", StyleSheetProvider.resolveMotionPromptScript(id: 1, granted: true)),
            ("mediaGate", StyleSheetProvider.mediaGateScript(armed: true)),
            ("variantPush", StyleSheetProvider.variantPushScript(isBack: false, slot: 0, mapJS: "{}"))
        ]
    }

    private static var singleWindowScripts: [(String, String)] {
        [
            ("fadeNext", StyleSheetProvider.fadeNextScript),
            ("forceReinject", StyleSheetProvider.forceReinjectScript),
            ("pipelineHealth", StyleSheetProvider.pipelineHealthScript),
            ("repairHooks", StyleSheetProvider.repairHooksScript),
            ("advanceBothQueues", StyleSheetProvider.advanceBothQueuesScript),
            ("siteState", StyleSheetProvider.siteStateScript(cameraGranted: true, microphoneGranted: false, motionGrant: "granted")),
            ("freeze", StyleSheetProvider.freezeScript(frozen: true)),
            ("liveZoomPush", StyleSheetProvider.liveZoomPushScript(front: 1.5, back: 1)),
            ("setQueueIndex", StyleSheetProvider.setQueueIndexScript(front: 1, back: nil))
        ]
    }

    @Test func resolvePromptScriptUsesLiveStateKey() {
        for (name, script) in Self.frameWalkingScripts {
            #expect(script.contains(Self.liveKey), "\(name) must look the state up through the live key")
            #expect(script.contains("('\(StyleSheetProvider.fslStateToken)')"), "\(name) must hand the guard the live token")
            #expect(!script.contains(Self.escapedInterpolation), "\(name) carries an escaped interpolation")
            #expect(script.contains("function st(w)"), "\(name) must declare the per-window lookup")
            #expect(script.contains("var wins=[window];"), "\(name) must walk frames")
        }
    }

    @Test func singleWindowScriptsUseLiveAccessor() {
        for (name, script) in Self.singleWindowScripts {
            #expect(script.contains(StyleSheetProvider.fslStateAccessorJS), "\(name) must use the shared accessor")
            #expect(!script.contains(Self.escapedInterpolation), "\(name) carries an escaped interpolation")
        }
    }

    @Test func promptScriptsCallResolvePromptWithId() {
        let media = StyleSheetProvider.resolvePromptScript(
            id: 7,
            decision: MediaRequestDecision(facing: .back, slot: 1, cancelled: false)
        )
        #expect(media.contains("s._resolvePrompt(7,{cancel:false,facing:'environment',slot:1});"))

        let cancelled = StyleSheetProvider.resolvePromptScript(
            id: 8,
            decision: MediaRequestDecision(facing: nil, slot: nil, cancelled: true)
        )
        #expect(cancelled.contains("s._resolvePrompt(8,{cancel:true});"))

        let granted = StyleSheetProvider.resolveMotionPromptScript(id: 9, granted: true)
        #expect(granted.contains("s._resolvePrompt(9,{answer:'granted'});"))
        let denied = StyleSheetProvider.resolveMotionPromptScript(id: 10, granted: false)
        #expect(denied.contains("s._resolvePrompt(10,{answer:'denied'});"))
    }

    @Test func allBehaviorScriptsParseAsFunctions() {
        for (name, script) in Self.frameWalkingScripts + Self.singleWindowScripts {
            #expect(script.hasPrefix("(function(){\ntry{"), "\(name) must open as a guarded IIFE")
            #expect(script.hasSuffix("})();"), "\(name) must close its IIFE")
            #expect(script.contains("}catch(e){"), "\(name) must swallow page errors")
        }
    }

    @Test func readerScriptsAnswerADefaultOnError() {
        #expect(StyleSheetProvider.fadeNextScript.contains("}catch(e){return 'none';}"))
        #expect(StyleSheetProvider.forceReinjectScript.contains("}catch(e){return 'idle';}"))
        #expect(StyleSheetProvider.pipelineHealthScript.contains("}catch(e){return 'none';}"))
        #expect(StyleSheetProvider.repairHooksScript.contains("}catch(e){return 'none';}"))
        #expect(StyleSheetProvider.advanceBothQueuesScript.contains("}catch(e){return '0:0';}"))
    }

    @Test func mediaGateWritesTheArmFlagPerFrame() {
        #expect(StyleSheetProvider.mediaGateScript(armed: true).contains("s.arm=true;"))
        #expect(StyleSheetProvider.mediaGateScript(armed: false).contains("s.arm=false;"))
    }

    @Test func siteStateEscapesTheMotionGrant() {
        let script = StyleSheetProvider.siteStateScript(cameraGranted: false, microphoneGranted: false, motionGrant: "it's")
        #expect(script.contains("s.mperm='it\\'s';"))
    }

    @Test func stampedWritesKeyAndTokenOnce() {
        let out = StyleSheetProvider.stamped("a=__FSL_KEY__;b='__FSL_TOKEN__';")
        #expect(out == "a=\(StyleSheetProvider.fslStateKeySuffix);b='\(StyleSheetProvider.fslStateToken)';")
    }

    @Test func behaviorApplyScriptIncludesPinIdsAndPinnedDeviceIdentifiers() {
        var settings = MediaBehaviorSettings()
        settings.useAuditProfile = true
        settings.pinRawDeviceIds = true
        let script = StyleSheetProvider.behaviorApplyScript(
            settings: settings,
            audit: DeviceAuditProfile.iPhone,
            reportStatus: false,
            errorCapture: false
        )
        #expect(script.contains("s.pinIds=true;"))
        #expect(script.contains("pinDid:'8FB931B6731DA1B0B5E4D2D51F240C5DCC207C6C'"))
        #expect(script.contains("pinGid:'4F2100B205264E2D0132C41216A7FA82C4DA9A8B'"))
    }

    @Test func constraintLoggingScriptInstallsWhenSitePipelineDebugIsOn() {
        let vm = BrowserViewModel()
        vm.behavior.settings.diagnosticsRecording = true
        let sources = vm.currentScriptSources()
        #expect(sources.contains { $0.contains("s._constraintLog=[]") })
        #expect(vm.behavior.settings.isErrorLogActive)
        #expect(vm.behavior.settings.isDeepTraceActive)
        #expect(vm.behavior.settings.isConstraintHistoryActive)
    }

    @Test func legacyLoggingTogglesMigrateToSitePipelineDebug() {
        var settings = MediaBehaviorSettings()
        settings.pipelineErrorLog = true
        settings.normalizeSitePipelineDebug()
        #expect(settings.diagnosticsRecording)
    }
}
