import Foundation

/// Scripts for the device-matched media layer.
///
/// These only write into the `fsl` state object the patch script already
/// created. With `MediaBehaviorSettings.allOff` every value written here is
/// `false` or `null`, which is exactly what the patch script installed — so the
/// page behaves as it did before this feature set existed.
extension StyleSheetProvider {

    nonisolated static func jsEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// A decimal literal for injected page code.
    ///
    /// `String(format:)` follows the user's region, so a comma-decimal device
    /// would write `0,5` into JavaScript — code the page cannot parse and every
    /// switch silently dies. Page code always gets the POSIX form.
    nonisolated static func jsNumber(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// The one IIFE shell every page write goes through:
    /// `(function(){try{ ... }catch(e){ ... }})();`
    ///
    /// `onError` is the literal a reader script answers when the page throws
    /// (for example `"'none'"`); a plain write leaves it nil and swallows
    /// the error.
    nonisolated static func wrapped(_ body: [String], onError: String? = nil) -> String {
        let catchLine: String
        if let onError {
            catchLine = "}catch(e){return " + onError + ";}"
        } else {
            catchLine = "}catch(e){}"
        }
        return (["(function(){", "try{"] + body + [catchLine, "})();"]).joined(separator: "\n")
    }

    /// Body lines that walk every reachable frame and run `perFrame` with the
    /// frame's state bound to `s`, skipping frames without a patch.
    nonisolated static func perFrameState(_ perFrame: [String]) -> [String] {
        [StyleSheetProvider.frameWalkJS, StyleSheetProvider.fslWindowStateFunctionJS, "for(var q=0;q<wins.length;q++){", "var s=st(wins[q]);", "if(!s)continue;"]
            + perFrame
            + ["}"]
    }

    /// Pushes every device-matched media switch into the page. No reload needed.
    static func behaviorApplyScript(
        settings: MediaBehaviorSettings,
        audit: DeviceAuditProfile,
        reportStatus: Bool,
        errorCapture: Bool,
        motionFrozen: Bool = false,
        identitySecret: String = "",
        frontLiveZoom: Double = 1,
        backLiveZoom: Double = 1,
        backFovDeg: Double = 69.38,
        frontFovDeg: Double = 112.62,
        exposureSeconds: Double = 0.01666667
    ) -> String {
        let limits = audit.limits

        let auditListJS: String
        let auditMicsJS: String
        let auditMicJS: String
        if settings.useAuditProfile {
            auditListJS = "[" + audit.cameras
                .sorted { $0.order < $1.order }
                .map(cameraEntryJS)
                .joined(separator: ",") + "]"

            // Every input carries its own identity and borrows only the group of
            // the camera it sits with, which is what the readings measured.
            let mics = audit.microphones.sorted { $0.order < $1.order }.map { mic in
                // `h` is this input's own handle; `gh` is the camera whose GROUP
                // it shares. The page turns both into per-site values.
                let mDid = jsEscaped(mic.deviceId)
                let mGid = jsEscaped(mic.groupId(in: audit.cameras))
                return "{h:'\(jsEscaped(mic.deviceIdPrefix))',gh:'\(jsEscaped(mic.groupWithCameraPrefix ?? mic.deviceIdPrefix))',"
                    + "pinDid:'\(mDid)',pinGid:'\(mGid)',"
                    + "deviceId:'\(mDid)',groupId:'\(mGid)',"
                    + "label:'\(jsEscaped(mic.label))',sampleRate:\(mic.sampleRate),"
                    + "sampleSize:\(mic.sampleSize),channelCount:\(mic.channelCount),"
                    + "echoCancellation:\(mic.echoCancellation),"
                    + "autoGainControl:\(mic.autoGainControl),"
                    + "noiseSuppression:\(mic.noiseSuppression),"
                    + "latency:\(jsNumber(mic.latency, decimals: 6))}"
            }
            auditMicsJS = "[" + mics.joined(separator: ",") + "]"
            auditMicJS = mics.first ?? "null"
        } else {
            auditListJS = "null"
            auditMicsJS = "null"
            auditMicJS = "null"
        }

        let limitsJS: String
        if settings.capabilityValidation {
            limitsJS = "{maxWidth:\(limits.maxWidth),maxHeight:\(limits.maxHeight),"
                + "minWidth:\(limits.minWidth),minHeight:\(limits.minHeight),"
                + "maxFrameRate:\(Int(limits.maxFrameRate)),minFrameRate:\(Int(limits.minFrameRate)),"
                + "name:'\(jsEscaped(limits.rejectionErrorName))',msg:'\(jsEscaped(limits.rejectionErrorMessage))',"
                + "typeName:'\(jsEscaped(AuditRefusal.typeErrorName))',"
                + "typeMsg:'\(jsEscaped(AuditRefusal.nonFiniteMessage))'}"
        } else {
            limitsJS = "null"
        }

        let strength = jsNumber(settings.motionStrength.multiplier, decimals: 3)

        let body: [String] = [
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return;",
            "s.mo=\(settings.liveMotion);",
            "s.mok=\(strength);",
            // The audited lens figures the real-motion maths turns angles with:
            // each sensor's long-side field of view in degrees, and the
            // exposure time the motion blur is weighed with.
            "s.mf={fb:\(jsNumber(backFovDeg, decimals: 3)),ff:\(jsNumber(frontFovDeg, decimals: 3)),ex:\(jsNumber(exposureSeconds, decimals: 6))};",
            "s.grain=\(settings.sensorGrain);",
            "s.jit=\(settings.frameTimingJitter);",
            "s.skin=\(settings.skinRealism);",
            "s.expo=\(settings.exposureBreathing);",
            "s.frz=\(motionFrozen);",
            "s.pr=\(settings.promptLiveRequests);",
            "s.prf=\(settings.promptFileRequests);",
            "s.prsec=\(Int(settings.promptHoldSeconds));",
            "s.onepass=\(settings.autoOffAfterOnePass);",
            "s.lzf=\(jsNumber(frontLiveZoom, decimals: 4));",
            "s.lzb=\(jsNumber(backLiveZoom, decimals: 4));",
            "s.cap=\(settings.capabilityValidation);",
            "s.caplim=\(limitsJS);",
            "s.pinIds=\(settings.pinRawDeviceIds);",
            "s.auditList=\(auditListJS);",
            "s.auditMics=\(auditMicsJS);",
            "s.auditMic=\(auditMicJS);",
            // Left alone here on purpose. This script is prepared before the
            // app knows which site is loading, so baking a grant in would hand a
            // brand-new site the last site's state. `siteStateScript` sets it
            // per site once the page is really there.
            "s.idsec='\(jsEscaped(identitySecret))';",
            // Turns the handles above into this site's own identifiers. Done in
            // the page rather than handed in, so a page that asks at the very
            // first moment gets its own site's values and never the last one's.
            "if(s._siteIds)s._siteIds();",
            "s.rep=\(reportStatus);",
            // Pipeline error capture. With this off the page never posts a
            // failure and `fslErr` is one boolean check.
            "s.errs=\(errorCapture);"
        ]

        var lines = [wrapped(body)]
        if settings.graphicsAlignment {
            lines.append(hardwareAlignmentJS(audit: audit))
        }
        return lines.joined(separator: "\n")
    }

    /// One camera, with everything the readings measured about it.
    ///
    /// The size ladder travels with the camera because real hardware answers from
    /// its own short list of modes rather than a smooth range.
    private static func cameraEntryJS(_ camera: AuditCamera) -> String {
        let modes = camera.modes
            .map { "[\($0.width),\($0.height)]" }
            .joined(separator: ",")
        let rates = camera.frameRateSteps
            .map { String(Int($0)) }
            .joined(separator: ",")
        let wb = camera.whiteBalanceModes
            .map { "'" + jsEscaped($0) + "'" }
            .joined(separator: ",")
        // `h` is the handle the readings recorded for this camera. It is never
        // reported as-is: the page mixes it with the site's own name so each site
        // gets its own identifiers, which is what a real phone does.
        let cDid = jsEscaped(camera.deviceId)
        let cGid = jsEscaped(camera.groupId)
        return "{h:'\(jsEscaped(camera.deviceIdPrefix))',"
            + "pinDid:'\(cDid)',pinGid:'\(cGid)',"
            + "deviceId:'\(cDid)',groupId:'\(cGid)',"
            + "label:'\(jsEscaped(camera.label))',facing:'\(jsEscaped(camera.facingMode))',"
            + "modes:[\(modes)],rates:[\(rates)],"
            + "def:[\(camera.defaultMode.width),\(camera.defaultMode.height)],"
            + "nat:[\(camera.nativeMaxMode.width),\(camera.nativeMaxMode.height)],"
            + "fps:\(Int(camera.grantedFrameRate)),openMs:\(Int(camera.nativeMaxOpenMs)),"
            + "minZoom:\(camera.minZoom),maxZoom:\(camera.maxZoom),"
            + "wb:[\(wb)],torch:\(camera.hasTorch),"
            + "focusMin:\(jsNumber(camera.focusDistanceMin, decimals: 4)),"
            + "pe:[\(camera.powerEfficientModes.map { $0 ? "true" : "false" }.joined(separator: ","))],"
            + "arMin:\(jsNumber(camera.aspectRatioMin, decimals: 20))}"
    }

    /// Codec and media-environment answers taken from the audit sheet while
    /// leaving the physical iPhone's genuine screen, CPU, and WebGL 1/2
    /// contexts untouched so WebGL 1 and WebGL 2 never cross-contaminate and
    /// screen dimensions always match the live viewport.
    static func hardwareAlignmentJS(audit: DeviceAuditProfile) -> String {
        let web = audit.web
        let types = web.supportedRecordingTypes
            .map { "'" + jsEscaped($0.lowercased()) + "'" }
            .joined(separator: ",")

        var body: [String] = []
        body.append("(function(){")
        body.append("'use strict';")
        body.append("try{")
        body.append("var S=\(StyleSheetProvider.fslStateAccessorJS);")
        body.append("var NAT=(S&&S._asNative)?S._asNative:function(f){return f;};")
        body.append("var FIRST=(S&&S._firstTouch)?S._firstTouch:function(){return true;};")
        if web.deviceMemory == nil {
            // The audited device does not expose deviceMemory at all, so the
            // name is removed if ever present rather than answered with a blank.
            body.append("try{var NP=Object.getPrototypeOf(navigator);"
                + "if(NP&&Object.getOwnPropertyDescriptor(NP,'deviceMemory'))delete NP.deviceMemory;"
                + "if(Object.getOwnPropertyDescriptor(navigator,'deviceMemory'))delete navigator.deviceMemory;}catch(e){}")
        }
        // Real Safari answers per container and codec, not per exact string:
        // an avc1 profile level it never named still counts, a second codec in
        // the list is fine, and quoting or spacing changes nothing.
        body.append("var TYPES=[\(types)];")
        body.append("function normType(t){")
        body.append("var q=String(t).toLowerCase().split(' ').join('');")
        body.append("var semi=q.indexOf(';');")
        body.append("var base=semi>=0?q.slice(0,semi):q;")
        body.append("var codecs=[];")
        body.append("if(semi>=0){")
        body.append("var rest=q.slice(semi+1).replace(/\"/g,'');")
        body.append("if(rest.indexOf('codecs=')===0)rest=rest.slice(7);")
        body.append("if(rest){codecs=rest.split(',');}")
        body.append("}")
        body.append("return{base:base,codecs:codecs};")
        body.append("}")
        body.append("var BASES=Object.create(null);")
        body.append("var CODECS=Object.create(null);")
        body.append("for(var ti=0;ti<TYPES.length;ti++){")
        body.append("var e=normType(TYPES[ti]);")
        body.append("BASES[e.base]=true;")
        body.append("for(var tc=0;tc<e.codecs.length;tc++){CODECS[e.codecs[tc]]=true;}")
        body.append("}")
        body.append("if(typeof MediaRecorder!=='undefined'&&MediaRecorder.isTypeSupported&&FIRST(MediaRecorder)){")
        body.append("MediaRecorder.isTypeSupported=NAT(function isTypeSupported(t){")
        body.append("if(!t)return false;")
        body.append("var req=normType(t);")
        body.append("if(!BASES[req.base])return false;")
        body.append("if(!req.codecs.length)return true;")
        body.append("for(var i=0;i<req.codecs.length;i++){")
        body.append("var c=req.codecs[i];")
        body.append("if(CODECS[c])continue;")
        body.append("var ok=false;")
        body.append("var cfam=c.split('.')[0];")
        body.append("for(var k in CODECS){")
        body.append("if(k===c||k.indexOf(c)===0||c.indexOf(k)===0||k.split('.')[0]===cfam){ok=true;break;}")
        body.append("}")
        body.append("if(!ok)return false;")
        body.append("}")
        body.append("return true;")
        body.append("},'isTypeSupported');")
        body.append("}")
        body.append("}catch(e){}")
        body.append("})();")
        return body.joined(separator: "\n")
    }

    /// Asks a running feed to fade itself over to the next item in its queue.
    ///
    /// Returns `fade:<front>:<back>` when the page took the change on, `busy`
    /// when one is already running, and `none` when nothing is live — in which
    /// case the caller falls back to the plain queue step below.
    static var fadeNextScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._fadeNext)return 'none';",
            "return s._fadeNext(null)||'none';"
        ], onError: "'none'")
    }

    /// Clears what the live feed is holding and draws the current queue item in
    /// again, without renegotiating the site's own stream.
    ///
    /// Answers `live` when a running feed was re-drawn, `cleared` when only a
    /// stuck handover was dropped, and `idle` when nothing is live — in which
    /// case the caller re-sends the media state instead.
    static var forceReinjectScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._forceReinject)return 'idle';",
            "return s._forceReinject()||'idle';"
        ], onError: "'idle'")
    }

    /// Reads the page's pipeline health over the state accessor.
    ///
    /// Answers a JSON object describing the hooks and the feed loop, `none`
    /// when the page has no state yet. The reader lives behind the state
    /// token, installs nothing, and touches nothing a page could observe.
    static var pipelineHealthScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._health)return 'none';",
            "return JSON.stringify(s._health());"
        ], onError: "'none'")
    }

    /// Reads (and drains) the in-page picture guard's events, and hands it the
    /// ladder step to try first on this site. Answers JSON or `none`.
    static func pictureGuardReadScript(preferredStep: Int) -> String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._pgRead)return 'none';",
            "s._pg.pref=\(preferredStep);",
            "return JSON.stringify(s._pgRead());"
        ], onError: "'none'")
    }

    /// Copies picture-guard events without clearing them. Native acks only
    /// after the copy is in, so a timed-out read cannot drop a recovery.
    static func pictureGuardPeekScript(preferredStep: Int) -> String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._pgPeek)return 'none';",
            "s._pg.pref=\(preferredStep);",
            "return JSON.stringify(s._pgPeek());"
        ], onError: "'none'")
    }

    static func pictureGuardAckScript(ids: [Int]) -> String {
        let list = ids.map(String.init).joined(separator: ",")
        return wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._pgAck)return 'none';",
            "return String(s._pgAck([\(list)]));"
        ], onError: "'none'")
    }

    /// True when the live layer is already showing the current queue item.
    static var liveLayerMatchesQueueScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._lv||!s._lv.lay)return '0';",
            "var back=s._lv.facing==='environment';",
            "var seq=back?(s.bseq||[]):(s.fseq||[]);",
            "var idx=back?(s.bi||0):(s.fi||0);",
            "var item=seq[idx];",
            "if(!item||!item.u)return '0';",
            "if(s._lv.lay.src!==item.u)return '0';",
            "return (s._rin&&s._lv.lay.rin===s._rin)?'1':'0';"
        ], onError: "'0'")
    }

    /// True when no fade is in flight and a live layer is on screen.
    static var fadeSettledScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s||!s._lv||!s._lv.lay)return '0';",
            "return s._fx?'0':'1';"
        ], onError: "'0'")
    }

    /// Event ids from a picture-guard peek, so ack removes those events only.
    static func pictureGuardEventIDs(from raw: String?) -> [Int] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = dict["ev"] as? [[String: Any]] else { return [] }
        return list.compactMap { ($0["n"] as? NSNumber)?.intValue }
    }

    /// Puts the page's own captured hook references back on the prototypes.
    ///
    /// A page script that overwrote a hook is the one drop this can undo
    /// without a reload: the patch captured each wrapper as it installed it
    /// (and the constraint logger refreshed the camera capture afterwards),
    /// so restoring is a plain assignment of values the page already holds —
    /// inside the state token, invisible from outside. Names what it
    /// restored, `intact` when everything already reads as ours.
    static var repairHooksScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return 'none';",
            "var fixed=[];",
            "if(s._gumw&&MediaDevices.prototype.getUserMedia!==s._gumw){try{MediaDevices.prototype.getUserMedia=s._gumw;fixed.push('camera request hook');}catch(e){}}",
            "if(s._enuw&&MediaDevices.prototype.enumerateDevices!==s._enuw){try{MediaDevices.prototype.enumerateDevices=s._enuw;fixed.push('device list hook');}catch(e){}}",
            "if(s._clk&&HTMLInputElement.prototype.click!==s._clk){try{HTMLInputElement.prototype.click=s._clk;fixed.push('file input hook');}catch(e){}}",
            "return fixed.join(', ')||'intact';"
        ], onError: "'none'")
    }

    /// Arms or disarms the request gate in one invisible write.
    ///
    /// Arming is queued before the full media state, so a camera request fired
    /// inside the enable gap holds instead of reaching the real camera.
    /// Disarming returns the page to its unchanged behavior.
    static func mediaGateScript(armed: Bool) -> String {
        // Same reach as the full state write: every same-origin frame holds
        // its own state, and the gate only protects the frames it reaches.
        wrapped(perFrameState(["s.arm=\(armed);"]))
    }

    /// Advances both camera queues in the page, mirroring the pill's Next button.
    static var advanceBothQueuesScript: String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return '0:0';",
            "if(s.onepass){",
            "if(s.fseq&&s.fseq.length>1&&(s.fi||0)+1<s.fseq.length)s.fi=(s.fi||0)+1;",
            "if(s.bseq&&s.bseq.length>1&&(s.bi||0)+1<s.bseq.length)s.bi=(s.bi||0)+1;",
            "}else{",
            "if(s.fseq&&s.fseq.length>1)s.fi=((s.fi||0)+1)%s.fseq.length;",
            "if(s.bseq&&s.bseq.length>1)s.bi=((s.bi||0)+1)%s.bseq.length;",
            "}",
            "return (s.fi||0)+':'+(s.bi||0);"
        ], onError: "'0:0'")
    }

    /// Per-site state, applied once the page being loaded is really known.
    ///
    /// Kept out of the document-start script deliberately: that script is built
    /// before the app knows where it is going, and it is shared by every site.
    /// The granted list itself is never handed to a page — only this one site's
    /// answer about itself — so a page cannot learn anywhere else the user has
    /// been.
    ///
    /// Both grants are written absolutely, so revoking one in the app is
    /// reflected the next time this runs — a previously granted page drops back
    /// to `prompt` instead of holding the old answer forever.
    static func siteStateScript(cameraGranted: Bool, microphoneGranted: Bool, motionGrant: String? = nil) -> String {
        var body: [String] = [
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return;",
            "s.gr=\(cameraGranted);",
            "s.grm=\(microphoneGranted);"
        ]
        // This site's stored motion answer, Safari-style. A site never asked
        // yet gets no line, so its first request still goes through the
        // ask-after-a-tap flow.
        if let motionGrant {
            body.append("s.mperm='\(jsEscaped(motionGrant))';")
        }
        // Identifiers are recomputed here too, so a page that arrives before the
        // first apply still sees its own site's values.
        body.append("if(s._siteIds)s._siteIds();")
        return wrapped(body)
    }

    /// Holds the live picture perfectly still, or lets it move again.
    ///
    /// Kept separate from the full apply so the pill's Freeze button is a single
    /// cheap write rather than a re-application of every switch.
    static func freezeScript(frozen: Bool) -> String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(s)s.frz=\(frozen);"
        ])
    }

    /// Pushes the running feed's live zoom. One number per camera, read by
    /// the draw loop on its very next frame — still or clip, no rebuild, no
    /// reload.
    static func liveZoomPushScript(front: Double, back: Double) -> String {
        wrapped([
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return;",
            "s.lzf=\(jsNumber(front, decimals: 4));",
            "s.lzb=\(jsNumber(back, decimals: 4));"
        ])
    }

    /// Hands one slot's prepared copies to the page as they land.
    ///
    /// Writes the map onto the matching sequence item in every reachable
    /// frame, then asks a running feed on that item to re-fit itself, so a
    /// copy finishing mid-stream is picked up without a restart.
    static func variantPushScript(isBack: Bool, slot: Int, mapJS: String) -> String {
        wrapped(perFrameState([
            "var seq=\(isBack ? "s.bseq" : "s.fseq")||[];",
            "for(var i=0;i<seq.length;i++){if(seq[i]&&seq[i].i===\(slot))seq[i].vs=\(mapJS);}",
            "try{if(s._refit)s._refit();}catch(e2){}"
        ]))
    }

    /// Moves one camera queue to a specific slot so the pill and Next agree.
    static func setQueueIndexScript(front: Int?, back: Int?) -> String {
        var body: [String] = [
            "var s=\(StyleSheetProvider.fslStateAccessorJS);",
            "if(!s)return;"
        ]
        if let front {
            body.append("s.fi=\(front);")
        }
        if let back {
            body.append("s.bi=\(back);")
        }
        return wrapped(body)
    }

    /// Hands a prompt decision back to the waiting page.
    ///
    /// The request may have been raised inside a same-origin iframe — the patch
    /// runs in every frame, and its prompt queue lives in that frame's state.
    /// Resolving on the main frame alone left those requests waiting on a card
    /// that could never answer them, which is exactly the "pending forever"
    /// signature. The walk mirrors the state write: every reachable frame gets
    /// the decision, a cross-origin frame throws and is skipped untouched.
    static func resolvePromptScript(id: Int, decision: MediaRequestDecision) -> String {
        wrapped(perFrameState([
            "if(!s._resolvePrompt)continue;",
            "s._resolvePrompt(\(id),\(decision.jsLiteral));"
        ]))
    }

    /// Hands the motion permission answer back to the waiting page.
    ///
    /// Same frame walk as the media decision: the request may have been raised
    /// inside a frame, and every reachable frame gets the answer.
    static func resolveMotionPromptScript(id: Int, granted: Bool) -> String {
        wrapped(perFrameState([
            "if(!s._resolvePrompt)continue;",
            "s._resolvePrompt(\(id),{answer:'\(granted ? "granted" : "denied")'});"
        ]))
    }
}
