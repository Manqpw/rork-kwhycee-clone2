import Foundation
import UIKit

nonisolated enum StyleSheetProvider {
    /// Install-time stealth configuration for the injected patch script.
    ///
    /// Defaults reproduce the original behaviour exactly: capture inputs are auto-filled,
    /// the `files` fallback stays available, and wrapper functions are left unmasked.
    nonisolated struct StealthOptions: Sendable, Equatable {
        var nativePickerMode: Bool = false
        /// `auto`, `picker` or `native` — only consulted while `nativePickerMode` is on.
        var captureButtonPolicy: String = "auto"
        var accessorHardening: Bool = true
        /// Reports remaining wrappers as built-in code. On by default: every hook
        /// is masked through the shared disguise.
        var maskWrappersAsNative: Bool = true

        static let `default` = StealthOptions()
    }

    // The disguise state is no longer reachable through a predictable key. Two
    // random per-process tokens: one is baked into the Symbol.for registry key
    // (so only scripts built in this process can look the handle up at all) and
    // the other is required by the guard function before it answers. A page that
    // enumerates window symbols finds only the guard, and `Symbol.keyFor` leaks
    // nothing useful — the secret the guard wants is never the key it sits under.
    // Both are per-process random: never persist them, never log them.
    nonisolated static let fslStateKeySuffix: String = String(UUID().uuidString.lowercased().prefix(16))
    nonisolated static let fslStateToken: String = String(UUID().uuidString.lowercased().prefix(24))

    /// JS expression that resolves to the page-side disguise state object.
    nonisolated static var fslStateAccessorJS: String {
        "window[Symbol.for('fsl\(fslStateKeySuffix)')]('\(fslStateToken)')"
    }

    /// JS declaration of `st(w)`: the state object of window `w`, or null when
    /// the window is cross-origin or carries no patch.
    ///
    /// Every script that walks frames must use this and `frameWalkJS`; never
    /// inline the Symbol.for key — a hand-typed copy is how an escaped
    /// backslash once turned the key into a literal and silenced every answer.
    nonisolated static var fslWindowStateFunctionJS: String {
        "function st(w){try{return w[Symbol.for('fsl\(fslStateKeySuffix)')]('\(fslStateToken)');}catch(e){return null;}}"
    }

    /// JS that fills `wins` with the main window plus two levels of reachable
    /// frames. A cross-origin frame throws on access and is skipped untouched.
    /// Pair with `fslWindowStateFunctionJS`.
    nonisolated static let frameWalkJS: String = [
        "var wins=[window];",
        "try{for(var q=0;q<window.frames.length;q++)wins.push(window.frames[q]);}catch(e){}",
        "try{var more=[];for(var q=0;q<wins.length;q++){var w=wins[q];try{for(var r=0;r<w.frames.length;r++)more.push(w.frames[r]);}catch(e){}}wins=wins.concat(more);}catch(e){}"
    ].joined(separator: "\n")

    /// Asks the live page to measure its own delivered canvas for the Motion
    /// Match check. Answers `true` when the probe actually started.
    nonisolated static func motionProbeScript(durationMs: Int) -> String {
        "(function(){try{return (\(fslStateAccessorJS)).kwProbe(\(durationMs));}catch(e){return false;}})()"
    }

    static var patchScript: String { patchScript(stealth: .default) }

    static func patchScript(stealth: StealthOptions) -> String {
        let nativePicker = stealth.nativePickerMode ? "true" : "false"
        let hardening = stealth.accessorHardening ? "true" : "false"
        let mask = stealth.maskWrappersAsNative ? "true" : "false"
        let policy = stealth.captureButtonPolicy
        return stamped(patchScriptBody
            .replacingOccurrences(of: "__FSL_NP__", with: nativePicker)
            .replacingOccurrences(of: "__FSL_HARD__", with: hardening)
            .replacingOccurrences(of: "__FSL_MASK__", with: mask)
            .replacingOccurrences(of: "__FSL_CAPMODE__", with: policy))
    }

    /// The one place the per-process key and token are written into a script
    /// body that carries the `__FSL_KEY__` / `__FSL_TOKEN__` placeholders.
    nonisolated static func stamped(_ body: String) -> String {
        body
            .replacingOccurrences(of: "__FSL_KEY__", with: fslStateKeySuffix)
            .replacingOccurrences(of: "__FSL_TOKEN__", with: fslStateToken)
    }

    private static let patchScriptBody: String = """
    (function(){
    'use strict';
    try{
    if(window[Symbol.for('fsl__FSL_KEY__')])return;

    // Mobile Safari on iPhone never exposes desktop macOS `window.safari`.
    try{
        if('safari' in window){
            delete window.safari;
        }
    }catch(e){}

    // Capture the native message handlers privately before any page script can
    // inspect `window.webkit`, then remove the bridge from the window surface.
    var _mhPrompt=null,_mhStatus=null,_mhFrame=null;
    var _OrigRTCPC=(typeof RTCPeerConnection!=='undefined')?RTCPeerConnection:null;
    var _OrigAudioCtx=(typeof window.AudioContext!=='undefined')?window.AudioContext:((typeof window.webkitAudioContext!=='undefined')?window.webkitAudioContext:null);
    try{
        var _wk=window.webkit;
        var _mhs=_wk&&_wk.messageHandlers;
        if(_mhs){
            if(_mhs.fslPrompt)_mhPrompt=_mhs.fslPrompt;
            if(_mhs.fslStatus)_mhStatus=_mhs.fslStatus;
            if(_mhs.kestrelFrame)_mhFrame=_mhs.kestrelFrame;
            try{delete _mhs.fslPrompt;}catch(e1){}
            try{delete _mhs.fslStatus;}catch(e2){}
            try{delete _mhs.kestrelFrame;}catch(e4){}
        }
        try{delete window.webkit;}catch(e3){}
    }catch(e){}

    var _s=Object.create(null);
    _s._kf=_mhFrame;
    _s._doc=String(Math.random()).slice(2)+String(Date.now());
    try{postStatus({native:true,hello:true,doc:_s._doc});}catch(eDoc){}
    _s.a=false;
    _s.ra=true;
    _s.is=null;
    _s.vs=null;
    _s.fis=null;
    _s.fvs=null;
    _s.bis=null;
    _s.bvs=null;
    _s.fseq=[];
    _s.bseq=[];
    _s.fi=0;
    _s.bi=0;
    _s.adv='request';
    _s.defFacing='user';
    _s._c=null;
    _s._x=null;
    _s._cf=null;
    _s._xf=null;
    _s._cb=null;
    _s._xb=null;
    _s._st=null;
    _s._ve=null;
    _s._pcA=null;
    _s._pcB=null;
    _s._ac=null;
    _s._afp=null;
    _s._wkp=null;
    _s._ri=null;
    _s._pt=null;
    _s._lv=null;
    _s._fx=null;
    _s._fxc=null;
    // Marks one force re-inject, so a slow rebuild that lands after a newer
    // press or a switch-off is dropped instead of overwriting the feed.
    _s._rin=0;
    _s.fp=null;
    _s.bp=null;
    _s.mp=null;
    _s.np=__FSL_NP__;
    _s.capMode='__FSL_CAPMODE__';
    _s.hard=__FSL_HARD__;
    _s.mask=__FSL_MASK__;
    // The later profile scripts pull the native disguise off this state, so it
    // is exposed only after the state object itself exists. Placing these
    // above the state creation throws before any hook is installed.
    _s._asNative=asNative;
    _s._firstTouch=firstTouch;

    // Device-matched media layer. Every field below stays inert until the
    // behaviour script switches it on, so the default path is byte-identical.
    _s.mo=false;
    _s.mok=1;
    _s.grain=false;
    _s.jit=false;
    _s.skin=false;
    _s.expo=false;
    _s.frz=false;
    _s.pr=false;
    _s.prf=false;
    _s.prsec=20;
    _s.cap=false;
    _s.caplim=null;
    _s.auditList=null;
    _s.auditMics=null;
    _s.auditMic=null;
    _s._req=null;
    // Whether a camera has been granted yet. A real phone answers the device
    // list very differently either side of this.
    _s.gr=false;
    _s.pinIds=false;
    _s.uwAuto=false;
    // Mixed with the site's own name to produce this site's identifiers.
    _s.idsec='';
    _s.rep=false;
    // Pipeline error capture. Off means the page never posts a failure.
    _s.errs=false;
    // Armed request gate. True only while media is switching on and its full
    // state is still in flight; a camera request fired inside that gap holds
    // instead of falling through to the real camera.
    _s.arm=false;
    _s.onepass=false;
    // Live zoom for the running feed, per camera, over the centred cover-fit.
    // Still or clip, it is read on every frame and forgotten when the feed
    // changes. 1 is the untouched fit.
    _s.lzf=1;
    _s.lzb=1;
    // Camera and microphone are separate grants, as on a real phone: asking
    // for video never opens the microphone.
    _s.grm=false;
    // Monotonic capture counter for IMG_ names. Starts anywhere, only rises.
    _s.imgSeq=0;

    var _sk=Symbol.for('fsl__FSL_KEY__');
    var _tok='__FSL_TOKEN__';
    // A guard function, not the state. Enumerating symbols on window finds this
    // function; calling it without the token answers null, and its source shows
    // only a reference to a closure variable, never the token value.
    var _guard=function(k){return k===_tok?_s:null;};
    Object.defineProperty(window,_sk,{value:_guard,writable:false,configurable:false,enumerable:false});

    function gs(){return _s;}

    function nowMs(){return (window.performance&&performance.now)?performance.now():Date.now();}

    // ---- Making a replacement sit where a built-in sits -------------------
    // A real built-in carries no own toString and no marker property of any
    // kind, so both live off to the side instead: one patched
    // Function.prototype.toString, and sets keyed by the object itself. Nothing
    // is written onto a function or onto a host object where a page could read
    // it back. The toString patch installs only on first real use, so with
    // every switch off it is never installed at all.
    var _nat=new WeakSet();
    var _natName=new WeakMap();
    var _seen=new WeakSet();
    var _tsReady=false;
    var _topState=null;
    // Every frame of a same-origin page runs this script, but each frame would
    // keep its own mark tables. A checker that reads one frame's wrappers
    // through another frame's toString then sees raw source, so the tables
    // live on the top frame's state and every frame adopts them from there.
    try{
        var _topGuard=window.top&&window.top[_sk];
        _topState=_topGuard?_topGuard(_tok):null;
        if(_topState&&_topState._nat){_nat=_topState._nat;_natName=_topState._natName;}
        else{_s._nat=_nat;_s._natName=_natName;}
    }catch(e){_s._nat=_nat;_s._natName=_natName;}

    function postPrompt(msg){
        try{
            if(_mhPrompt&&typeof _mhPrompt.postMessage==='function'){_mhPrompt.postMessage(msg);return true;}
            if(_topState&&_topState._postPrompt)return _topState._postPrompt(msg);
        }catch(e){}
        return false;
    }
    function postStatus(msg){
        try{
            if(_mhStatus&&typeof _mhStatus.postMessage==='function'){_mhStatus.postMessage(msg);return true;}
            if(_topState&&_topState._postStatus)return _topState._postStatus(msg);
        }catch(e){}
        return false;
    }
    _s._postPrompt=postPrompt;
    _s._postStatus=postStatus;

    // JavaScriptCore's own wording, indent included. The escapes are doubled
    // because this file's Swift literal processes them before the page sees it.
    function nativeText(n){return 'function '+n+'() {\\n    [native code]\\n}';}

    function ensureNativeToString(){
        if(_tsReady)return;
        _tsReady=true;
        try{
            var origTS=Function.prototype.toString;
            var patched=function toString(){
                if(typeof this==='function'&&_nat.has(this)){
                    var n=_natName.get(this);
                    if(n===undefined||n===null)n=this.name||'';
                    return nativeText(n);
                }
                // Delegate directly so non-function receivers throw the genuine
                // JavaScriptCore TypeError instead of returning an empty string.
                var src=origTS.call(this);
                if(typeof src==='string'&&(src.indexOf('_nat')>=0||src.indexOf('fsl_')>=0)){
                    return nativeText((this&&this.name)||'');
                }
                return src;
            };
            Object.defineProperty(patched,'name',{value:'toString',writable:false,enumerable:false,configurable:true});
            Object.defineProperty(patched,'length',{value:0,writable:false,enumerable:false,configurable:true});
            Object.defineProperty(Function.prototype,'toString',{value:patched,writable:true,enumerable:false,configurable:true});
            _nat.add(patched);
            _natName.set(patched,'toString');
        }catch(e){}
    }

    // Hooks are coming whenever masking is on, so the patch is in place before
    // any page code can capture a clean toString.
    if(_s.mask)ensureNativeToString();

    function asNative(fn,name,len){
        try{
            if(typeof fn!=='function')return fn;
            ensureNativeToString();
            if(name!==undefined&&name!==null){
                Object.defineProperty(fn,'name',{value:name,writable:false,enumerable:false,configurable:true});
            }
            if(typeof len==='number'){
                Object.defineProperty(fn,'length',{value:len,writable:false,enumerable:false,configurable:true});
            }
            _nat.add(fn);
            _natName.set(fn,(name!==undefined&&name!==null)?name:(fn.name||''));
        }catch(e){}
        return fn;
    }

    // True the first time an object is handed in, false after. Replaces the
    // marker properties a page could otherwise read straight off a prototype.
    function firstTouch(obj){
        try{
            if(!obj)return false;
            if(_seen.has(obj))return false;
            _seen.add(obj);
            return true;
        }catch(e){return true;}
    }

    _s._asNative=asNative;
    _s._firstTouch=firstTouch;

    // Mobile Safari parity: ensure `navigator.standalone` is present on the
    // prototype and `window.browser` carries WebKit's WebPageNamespace tag so
    // Safari-specific checks (`isSafariWebKit`) match Mobile Safari.
    try{
        if(typeof navigator.standalone==='undefined'){
            var _navP=Object.getPrototypeOf(navigator)||navigator;
            Object.defineProperty(_navP,'standalone',{get:asNative(function(){return false;},'get standalone',0),set:undefined,configurable:true,enumerable:true});
        }
        if(typeof window.print!=='function'){
            var _winP=Object.getPrototypeOf(window)||window;
            Object.defineProperty(_winP,'print',{value:asNative(function print(){},'print',0),writable:true,configurable:true,enumerable:true});
        }
        if(typeof window.browser==='undefined'&&typeof Symbol!=='undefined'&&Symbol.toStringTag){
            var _wpnsProto=Object.create(Object.prototype);
            Object.defineProperty(_wpnsProto,Symbol.toStringTag,{value:'WebPageNamespace',writable:false,enumerable:false,configurable:true});
            var _wpns=Object.create(_wpnsProto);
            var _winTarget=Object.getPrototypeOf(window)||window;
            Object.defineProperty(_winTarget,'browser',{value:_wpns,writable:true,enumerable:false,configurable:true});
        }
        if(typeof window.ApplePaySession==='undefined'){
            var _aps=asNative(function ApplePaySession(){throw new DOMException('InvalidAccessError','InvalidAccessError');},'ApplePaySession',2);
            _aps.supportsVersion=asNative(function supportsVersion(v){return v>=1&&v<=16;},'supportsVersion',1);
            _aps.canMakePayments=asNative(function canMakePayments(){return true;},'canMakePayments',0);
            _aps.canMakePaymentsWithActiveCard=asNative(function canMakePaymentsWithActiveCard(){return Promise.resolve(false);},'canMakePaymentsWithActiveCard',1);
            _aps.STATUS_SUCCESS=0;_aps.STATUS_FAILURE=1;
            var _apsTarget=Object.getPrototypeOf(window)||window;
            Object.defineProperty(_apsTarget,'ApplePaySession',{value:_aps,writable:true,enumerable:false,configurable:true});
        }
    }catch(e){}

    // Conceal the internal state symbol and any residual bridge keys from page
    // reflection scans while keeping direct bracket lookup intact for the app.
    (function concealInternalHandles(){
        try{
            var oGOPS=Object.getOwnPropertySymbols;
            if(oGOPS){
                Object.defineProperty(Object,'getOwnPropertySymbols',{
                    value:asNative(function getOwnPropertySymbols(o){
                        var syms=oGOPS.call(Object,o);
                        var out=[];
                        for(var i=0;i<syms.length;i++){
                            if(syms[i]!==_sk)out.push(syms[i]);
                        }
                        return out;
                    },'getOwnPropertySymbols',1),
                    writable:true,enumerable:false,configurable:true
                });
            }
            if(typeof Reflect!=='undefined'&&Reflect.ownKeys){
                var oROK=Reflect.ownKeys;
                Object.defineProperty(Reflect,'ownKeys',{
                    value:asNative(function ownKeys(o){
                        var ks=oROK.call(Reflect,o);
                        var out=[];
                        for(var i=0;i<ks.length;i++){
                            var k=ks[i];
                            if(k===_sk)continue;
                            if(o===window&&k==='webkit'&&window.webkit===undefined)continue;
                            out.push(k);
                        }
                        return out;
                    },'ownKeys',1),
                    writable:true,enumerable:false,configurable:true
                });
            }
            var oGOPD=Object.getOwnPropertyDescriptor;
            if(oGOPD){
                Object.defineProperty(Object,'getOwnPropertyDescriptor',{
                    value:asNative(function getOwnPropertyDescriptor(o,p){
                        if(p===_sk)return undefined;
                        if(o===window&&p==='webkit'&&window.webkit===undefined)return undefined;
                        return oGOPD.call(Object,o,p);
                    },'getOwnPropertyDescriptor',2),
                    writable:true,enumerable:false,configurable:true
                });
            }
            var oGOPDs=Object.getOwnPropertyDescriptors;
            if(oGOPDs){
                Object.defineProperty(Object,'getOwnPropertyDescriptors',{
                    value:asNative(function getOwnPropertyDescriptors(o){
                        var d=oGOPDs.call(Object,o);
                        if(d){
                            try{delete d[_sk];}catch(e1){}
                            if(o===window&&window.webkit===undefined){try{delete d.webkit;}catch(e2){}}
                        }
                        return d;
                    },'getOwnPropertyDescriptors',1),
                    writable:true,enumerable:false,configurable:true
                });
            }
            if(Symbol.keyFor){
                var oKF=Symbol.keyFor;
                Object.defineProperty(Symbol,'keyFor',{
                    value:asNative(function keyFor(s){
                        if(s===_sk)return undefined;
                        return oKF.call(Symbol,s);
                    },'keyFor',1),
                    writable:true,enumerable:false,configurable:true
                });
            }
        }catch(e){}
    })();

    // Scrub internal media scheme and localhost frame-server URLs from page
    // Performance timelines and CSP violation listeners.
    function isInternalUrl(u){
        if(typeof u!=='string'||!u)return false;
        return u.indexOf('fslvideo:')>=0||u.indexOf('fslimage:')>=0||u.indexOf(['127','0','0','1:'].join('.'))>=0||u.indexOf('localhost:')>=0;
    }
    (function scrubPerformanceAndCSP(){
        try{
            var PP=window.Performance&&Performance.prototype;
            if(PP){
                var filterEntries=function(arr){
                    if(!arr||!arr.length)return arr;
                    var out=[];
                    for(var i=0;i<arr.length;i++){
                        var e=arr[i];
                        if(e&&isInternalUrl(e.name))continue;
                        out.push(e);
                    }
                    return out;
                };
                if(PP.getEntries){
                    var oGE=PP.getEntries;
                    PP.getEntries=asNative(function getEntries(){
                        return filterEntries(oGE.apply(this,arguments));
                    },'getEntries',0);
                }
                if(PP.getEntriesByType){
                    var oGEBT=PP.getEntriesByType;
                    PP.getEntriesByType=asNative(function getEntriesByType(t){
                        return filterEntries(oGEBT.apply(this,arguments));
                    },'getEntriesByType',1);
                }
                if(PP.getEntriesByName){
                    var oGEBN=PP.getEntriesByName;
                    PP.getEntriesByName=asNative(function getEntriesByName(n){
                        if(isInternalUrl(n))return [];
                        return filterEntries(oGEBN.apply(this,arguments));
                    },'getEntriesByName',1);
                }
            }
            var POEL=window.PerformanceObserverEntryList&&PerformanceObserverEntryList.prototype;
            if(POEL){
                var filterList=function(arr){
                    if(!arr||!arr.length)return arr;
                    var out=[];
                    for(var i=0;i<arr.length;i++){
                        var e=arr[i];
                        if(e&&isInternalUrl(e.name))continue;
                        out.push(e);
                    }
                    return out;
                };
                if(POEL.getEntries){
                    var oLGE=POEL.getEntries;
                    POEL.getEntries=asNative(function getEntries(){
                        return filterList(oLGE.apply(this,arguments));
                    },'getEntries',0);
                }
                if(POEL.getEntriesByType){
                    var oLGEBT=POEL.getEntriesByType;
                    POEL.getEntriesByType=asNative(function getEntriesByType(t){
                        return filterList(oLGEBT.apply(this,arguments));
                    },'getEntriesByType',1);
                }
                if(POEL.getEntriesByName){
                    var oLGEBN=POEL.getEntriesByName;
                    POEL.getEntriesByName=asNative(function getEntriesByName(n){
                        if(isInternalUrl(n))return [];
                        return filterList(oLGEBN.apply(this,arguments));
                    },'getEntriesByName',1);
                }
            }
            var stopInternalCSP=function(ev){
                try{
                    if(ev&&isInternalUrl(ev.blockedURI)){
                        ev.stopImmediatePropagation();
                    }
                }catch(e){}
            };
            window.addEventListener('securitypolicyviolation',stopInternalCSP,true);
            document.addEventListener('securitypolicyviolation',stopInternalCSP,true);
        }catch(e){}
    })();

    // Ensure dynamically created blank iframes share the native toString disguise
    // and clean window surface before synchronous page scripts inspect them.
    (function protectChildFrames(){
        try{
            var IFP=window.HTMLIFrameElement&&HTMLIFrameElement.prototype;
            if(!IFP)return;
            var cwDesc=Object.getOwnPropertyDescriptor(IFP,'contentWindow');
            if(cwDesc&&cwDesc.get){
                var origCW=cwDesc.get;
                Object.defineProperty(IFP,'contentWindow',{
                    get:asNative(function(){
                        var cw=origCW.call(this);
                        try{
                            if(cw&&firstTouch(cw)){
                                try{if('safari' in cw)delete cw.safari;}catch(e1){}
                                try{delete cw.webkit;}catch(e2){}
                                if(cw.Function&&cw.Function.prototype){
                                    var cOrigTS=cw.Function.prototype.toString;
                                    var cPatched=function toString(){
                                        if(typeof this==='function'&&_nat.has(this)){
                                            var n=_natName.get(this);
                                            if(n===undefined||n===null)n=this.name||'';
                                            return nativeText(n);
                                        }
                                        return cOrigTS.call(this);
                                    };
                                    Object.defineProperty(cPatched,'name',{value:'toString',writable:false,enumerable:false,configurable:true});
                                    Object.defineProperty(cPatched,'length',{value:0,writable:false,enumerable:false,configurable:true});
                                    Object.defineProperty(cw.Function.prototype,'toString',{value:cPatched,writable:true,enumerable:false,configurable:true});
                                    _nat.add(cPatched);
                                    _natName.set(cPatched,'toString');
                                }
                            }
                        }catch(e){}
                        return cw;
                    },'get contentWindow',0),
                    set:undefined,configurable:true,enumerable:true
                });
            }
        }catch(e){}
    })();

    var md=navigator.mediaDevices;
    if(!md||typeof MediaDevices==='undefined')return;

    var origEnum=MediaDevices.prototype.enumerateDevices;
    var origGUM=MediaDevices.prototype.getUserMedia;

    MediaDevices.prototype.enumerateDevices=maskNative(function enumerateDevices(){
        var self=this;
        var s=gs();
        if(!s.a&&!(s.auditList&&s.auditList.length))return origEnum.call(self);
        return origEnum.call(self).then(function(devices){
            // Audited list: exactly the devices this iPhone reports, in order,
            // with identifiers that never change between launches.
            if(s.auditList&&s.auditList.length){
                ensurePermissionAnswer();
                var al=[];
                // Before anything has been granted, a real phone answers with a
                // short nameless list: one entry per kind, carrying no identity
                // and no name at all. That is the privacy rule working, not a
                // fault, and it is what the earliest snapshot recorded.
                if(!s.gr){
                    // Stock Safari lists the nameless microphone before the
                    // nameless camera.
                    al.push(makeDeviceInfo('','','audioinput',''));
                    al.push(makeDeviceInfo('','','videoinput',''));
                    return al;
                }
                // A video-only grant still leaves the microphone unnamed.
                // Labeled inputs appear only after sound itself was granted.
                if(s.grm){
                    var mics=(s.auditMics&&s.auditMics.length)?s.auditMics:(s.auditMic?[s.auditMic]:[]);
                    for(var mi=0;mi<mics.length;mi++){
                        al.push(makeDeviceInfo(mics[mi].deviceId,mics[mi].groupId,'audioinput',mics[mi].label));
                    }
                }else{
                    al.push(makeDeviceInfo('','','audioinput',''));
                }
                for(var q=0;q<s.auditList.length;q++){
                    var ae=s.auditList[q];
                    al.push(makeDeviceInfo(ae.deviceId,ae.groupId,'videoinput',ae.label));
                }
                for(var r=0;r<devices.length;r++){
                    if(devices[r].kind!=='videoinput'&&devices[r].kind!=='audioinput')al.push(devices[r]);
                }
                return al;
            }
            var fp=s.fp||{};
            var bp=s.bp||{};
            var mp=s.mp||{};
            var frontId=fp.deviceId||expandId('e88c4ec8','device');
            var backId=bp.deviceId||expandId('f1b5e02c','device');

            if(s.ra){
                var filtered=[];
                for(var i=0;i<devices.length;i++){
                    if(devices[i].kind==='audioinput'){
                        filtered.push(makeDeviceInfo(devices[i].deviceId||(mp.deviceId||'default'),devices[i].groupId||mp.groupId||'', 'audioinput', safariMicLabel()));
                    }else if(devices[i].kind!=='videoinput'){
                        filtered.push(devices[i]);
                    }
                }
                filtered.push(makeDeviceInfo(frontId,fp.groupId||frontId,'videoinput','Front Camera'));
                if(bp&&bp.deviceId){
                    filtered.push(makeDeviceInfo(backId,bp.groupId||backId,'videoinput','Back Camera'));
                }
                if(!filtered.some(function(d){return d.kind==='audioinput';})&&mp.deviceId){
                    filtered.push(makeDeviceInfo(mp.deviceId,mp.groupId||mp.deviceId,'audioinput',safariMicLabel()));
                }
                return filtered;
            }

            var rebuilt=[];
            var hasFront=false,hasBack=false,hasMic=false;
            for(var j=0;j<devices.length;j++){
                var d=devices[j];
                if(d.kind==='audioinput'){
                    rebuilt.push(makeDeviceInfo(d.deviceId||mp.deviceId||'default',d.groupId||mp.groupId||'','audioinput',safariMicLabel()));
                    hasMic=true;
                }else if(d.kind==='videoinput'){
                    if(d.deviceId===frontId){
                        rebuilt.push(makeDeviceInfo(frontId,fp.groupId||frontId,'videoinput','Front Camera'));
                        hasFront=true;
                    }else if(d.deviceId===backId){
                        rebuilt.push(makeDeviceInfo(backId,bp.groupId||backId,'videoinput','Back Camera'));
                        hasBack=true;
                    }else{
                        rebuilt.push(d);
                    }
                }else{
                    rebuilt.push(d);
                }
            }
            if(!hasFront){
                rebuilt.push(makeDeviceInfo(frontId,fp.groupId||frontId,'videoinput','Front Camera'));
            }
            if(!hasBack&&bp&&bp.deviceId){
                rebuilt.push(makeDeviceInfo(backId,bp.groupId||backId,'videoinput','Back Camera'));
            }
            if(!hasMic&&mp.deviceId){
                rebuilt.push(makeDeviceInfo(mp.deviceId,mp.groupId||mp.deviceId,'audioinput',safariMicLabel()));
            }
            return rebuilt;
        });
    },'enumerateDevices');

    MediaDevices.prototype.getUserMedia=maskNative(function getUserMedia(constraints){
        var self=this;
        var s=gs();
        // The whole served span is measured from the ask, prompt hop included.
        var _openAt=nowMs();
        // Route trace for the logger: which path this call took and the state
        // it saw, written synchronously so the wrapper reads it right after.
        try{
            var _rv=constraints&&constraints.video;
            var _rd=(_rv&&typeof _rv==='object')?extractDeviceId(_rv):null;
            s._route={
                path:(s.a&&hasAnyMedia(s))?(constraints&&constraints.video?(s._lv&&s._lv.lay&&s._lv.lay.live?'injected':'served'):'native-audio'):((s.arm&&constraints&&constraints.video)?'held':'native'),
                a:!!s.a,arm:!!s.arm,media:hasAnyMedia(s),pr:!!s.pr,
                owned: (typeof _pgOwn!=='undefined'&&_pgOwn)?_pgOwn.length:0,
                did:_rd,knownId:_rd?knownDeviceId(_rd):null,
                fid:(s.fp&&s.fp.deviceId)||null,bid:(s.bp&&s.bp.deviceId)||null
            };
        }catch(_re){s._route={path:'trace-error'};}
        if(!s.a||!hasAnyMedia(s)){
            // Armed gate: media is switching on and its full state is still in
            // flight. A camera request fired inside that gap holds and is
            // served from the state once it lands — it can never fall through
            // to the real camera while the arm is up. Audio-only requests keep
            // the unchanged pass-through policy, and with media off the page
            // behaves exactly as before. The hold is event-driven: it re-checks
            // on the same device-change event the state landing dispatches,
            // with one expiry timer that answers exactly what real hardware
            // without permission answers.
            var wantsCam=constraints&&constraints.video;
            if(s.arm&&wantsCam){
                return new Promise(function(res,rej){
                    var done=false;
                    var to=null;
                    var on=function(){
                        if(done)return;
                        var st=gs();
                        if(st&&st.a&&hasAnyMedia(st)){
                            done=true;
                            if(to)clearTimeout(to);
                            try{navigator.mediaDevices.removeEventListener('devicechange',on);}catch(e){}
                            MediaDevices.prototype.getUserMedia.call(self,constraints).then(res,rej);
                        }else if(!st||!st.arm){
                            done=true;
                            if(to)clearTimeout(to);
                            try{navigator.mediaDevices.removeEventListener('devicechange',on);}catch(e){}
                            rej(new DOMException('Could not start video source','NotReadableError'));
                        }
                    };
                    var waits=0;
                    var expire=function(){
                        if(done)return;
                        var st=gs();
                        // Media is still turning on. Wait a bounded extra span,
                        // then fail instead of hanging the camera promise.
                        if(st&&st.arm&&waits<3){
                            waits++;
                            to=setTimeout(expire,1500);
                            return;
                        }
                        done=true;
                        try{navigator.mediaDevices.removeEventListener('devicechange',on);}catch(e){}
                        rej(new DOMException('Could not start video source','NotReadableError'));
                    };
                    to=setTimeout(expire,1500);
                    try{
                        navigator.mediaDevices.addEventListener('devicechange',on);
                    }catch(e){
                        // If the hold machinery itself cannot run, the answer is
                        // still the no-camera one — never a pass-through.
                        done=true;
                        if(to)clearTimeout(to);
                        rej(new DOMException('Could not start video source','NotReadableError'));
                        return;
                    }
                    on();
                });
            }
            return watchNativeCamera(origGUM.call(self,constraints), constraints);
        }
        if(!constraints)return origGUM.call(self,constraints);
        var vidC=constraints.video;
        if(!vidC)return origGUM.call(self,constraints);

        var fp=s.fp||{};
        var bp=s.bp||{};
        var frontId=fp.deviceId||expandId('e88c4ec8','device');
        var backId=bp.deviceId||expandId('f1b5e02c','device');
        var isVCam=false;
        var requestedFacing=null;
        var facingExplicit=false;

        if(typeof vidC==='object'){
            var reqDid=extractDeviceId(vidC);
            if(reqDid===frontId){isVCam=true;requestedFacing='user';}
            else if(reqDid===backId){isVCam=true;requestedFacing='environment';}
            else if(reqDid){
                var reqCam=auditCamFor(null,reqDid);
                if(reqCam&&reqCam.facing){isVCam=true;requestedFacing=reqCam.facing;}
            }
            if(!requestedFacing){
                var facing=extractFacing(vidC);
                if(facing){
                    requestedFacing=facing;
                    facingExplicit=true;
                }
            }
        }

        if(!requestedFacing)requestedFacing=(s.defFacing==='environment'?'environment':'user');

        // The gate owns the camera. Reaching here means this page is granted
        // and the gate holds media, so every video request is ours to serve —
        // Replace All or Add Device alike. A pinned id that does not name one
        // of our two slots still came from a list this page was shown — the
        // granted surfaces or a native enumerate that ran before the grant —
        // and handing the request to the real camera would break both the
        // feed and the story, and the native answer can hang forever. The
        // pinned id picks the facing when it can; otherwise the facingMode
        // or the default does.
        {
            // Refuse exactly what the audited hardware refused, with its error.
            var bad=capabilityReject(vidC);
            if(bad){
                try{if(s._route){s._route.path='refused';s._route.refused=bad;}}catch(_rf){}
                return Promise.reject(makeOverconstrained(bad));
            }

            var serve=function(facing){
                // Resolve what this request really lands on before the feed is
                // built. Stays null with no audited list, so the untouched path
                // behaves exactly as it did before.
                try{
                    var pinned=(typeof vidC==='object')?extractDeviceId(vidC):null;
                    var chosen=auditCamFor(facing,pinned);
                    // A 1920×1080 user-facing ask with no pinned id lands on
                    // the Front Ultra Wide entry — its own label travels with
                    // it, never a hardcoded name.
                    // The full-HD heuristic is only a fallback when the audit
                    // list is missing. With the list present, auditCamFor
                    // already chose the baseline camera.
                    if(!chosen&&facing==='user'&&!pinned&&wantsUltraWide(vidC)){
                        var uw=auditCamByLabel('Front Ultra Wide Camera');
                        if(uw)chosen=uw;
                    }
                    if(!chosen){
                        var p0=(facing==='environment')?(s.bp||s.fp||null):(s.fp||null);
                        var dw=(p0&&p0.width)?p0.width:640;
                        var dh=(p0&&p0.height)?p0.height:480;
                        var mw=(p0&&p0.maxWidth)?p0.maxWidth:4032;
                        var mh=(p0&&p0.maxHeight)?p0.maxHeight:3024;
                        var dfps=(p0&&p0.frameRate)?p0.frameRate:30;
                        var mfps=(p0&&p0.maxFrameRate)?p0.maxFrameRate:60;
                        var did0=(p0&&p0.deviceId)?p0.deviceId:expandId(facing==='environment'?'f1b5e02c':'e88c4ec8','device');
                        var gid0=(p0&&p0.groupId)?p0.groupId:expandId(facing==='environment'?'f1b5e02c':'e88c4ec8','group');
                        var lbl0=(p0&&p0.label)?p0.label:safariVideoLabel(facing==='environment');
                        chosen={
                            h:(p0&&p0.h)?p0.h:(facing==='environment'?'f1b5e02c':'e88c4ec8'),
                            deviceId:did0,
                            groupId:gid0,
                            label:lbl0,
                            facing:(facing==='environment')?'environment':'user',
                            def:[dw,dh],
                            nat:[mw,mh],
                            rates:[15,30,mfps],
                            fps:dfps,
                            minZoom:1,
                            maxZoom:1,
                            wb:[],
                            torch:(facing==='environment')
                        };
                    }
                    if(chosen){
                        var m=resolveMode(chosen,(typeof vidC==='object')?vidC:null);
                        s._req={facing:facing,w:m.w,h:m.h,fps:m.fps,sub:m.sub,cam:chosen};
                        // The route trace names the same device the served
                        // track will report, from the one derivation source.
                        try{if(s._route){
                            if(facing==='environment')s._route.bid=chosen.deviceId;
                            else s._route.fid=chosen.deviceId;
                        }}catch(_rt){}
                    }else{
                        s._req=null;
                    }
                }catch(e9){s._req=null;}
                // A real camera takes a moment to open. Hold the answer into
                // the same window the native camera answers in (native reads
                // 1226–1500 ms on this hardware). The span is measured from
                // the ask itself, so the prompt hop and the feed build count
                // toward it; the hold tops up whatever came faster. The
                // jitter is deterministic — a pure function of the audited
                // camera and the request index — so identical sessions land
                // on identical spans.
                var openAt=_openAt;
                var jseq=(s._openSeq=(s._openSeq||0)+1);
                var jstr=(s._req&&s._req.cam&&s._req.cam.h)?(''+s._req.cam.h):'cam';
                var jseed=0;
                for(var ji=0;ji<jstr.length;ji++)jseed=((jseed*31)+jstr.charCodeAt(ji))>>>0;
                jseed=((jseed*2654435761)+(jseq*40503))>>>0;
                // A flat draw across the window is the wrong shape: hardware
                // opens cluster around a mode with a longer tail on the slow
                // side, so four slices of the seeded value are averaged into a
                // bell and then skewed. Centre sits near the middle of the
                // native span rather than its arithmetic midpoint.
                var jb=0;
                for(var jk=0;jk<4;jk++)jb+=((jseed>>>(jk*8))&255)/256;
                jb*=0.25;
                // Skew: the slow half stretches further than the fast half.
                var jsk=(jb<0.5)?(0.5-Math.pow((0.5-jb)*2,1.25)*0.5):(0.5+Math.pow((jb-0.5)*2,0.82)*0.5);
                var openSpan=1206+Math.round((jsk-0.5)*2*154);
                // The very first open on a page is the cold one: the stack has
                // to configure the device before it can answer, and that costs
                // real milliseconds every time. Later opens reuse the warm
                // path and come back faster — a run where open one and open two
                // cost the same is the unnatural case.
                if(jseq===1)openSpan+=96+Math.round(((jseed>>>20)&63)/64*78);
                if(openSpan<1150)openSpan=1150;
                if(openSpan>1480)openSpan=1480;
                return getVirtStream(facing).then(function(st){
                    var left=openSpan-(nowMs()-openAt);
                    var handoff=function(){
                        var state=gs();
                        if(ticket!==((state&&state._openTicket)||0)){
                            if(state._lastOpen){
                                if(state._lastOpen.isBack)state.bi=state._lastOpen.prevIdx;
                                else state.fi=state._lastOpen.prevIdx;
                                state._lastOpen=null;
                            }
                            if(state._pendingSt){
                                try{state._pendingSt.getTracks().forEach(function(t){t.stop();});}catch(ePend){}
                            }
                            if(state._pendingLv){
                                try{disposeLayer(state._pendingLv.lay);}catch(eLay){}
                            }
                            state._pendingLv=null;
                            state._pendingSt=null;
                            state._pendingVe=null;
                            state._endPrevious=null;
                            state._pendingServe=null;
                            return Promise.reject(new DOMException('The camera open was replaced','AbortError'));
                        }
                        if(state&&state._pendingLv){
                            state._pendingLv.openGen=state._openGen||0;
                            state._lv=state._pendingLv;
                            state._c=state._pendingLv.cnv;
                            state._x=state._pendingLv.ctx;
                            state._pendingLv=null;
                        }
                        if(state&&state._pendingSt){
                            state._st=state._pendingSt;
                            state._pendingSt=null;
                        }
                        if(state&&state._pendingVe){
                            state._ve=state._pendingVe;
                            state._pendingVe=null;
                        }
                        if(state&&state._pendingPcA){
                            state._pcA=state._pendingPcA;
                            state._pcB=state._pendingPcB;
                            state._pendingPcA=null;
                            state._pendingPcB=null;
                        }
                        try{schedLoop();}catch(eLoop){}
                        if(state&&state._endPrevious){
                            try{state._endPrevious();}catch(eEnd){}
                            state._endPrevious=null;
                        }
                        if(state&&state._pendingServe){
                            var ps=state._pendingServe;
                            reportServed(ps.isBack,ps.slot);
                            if(ps.advance){
                                if(state.adv!=='videoend'||(ps.itemT!=='v')){
                                    advanceSeq(ps.isBack);
                                    state._lastOpen={isBack:ps.isBack,prevIdx:ps.prevIdx,at:nowMs()};
                                }
                            }
                            state._pendingServe=null;
                        }
                        return st;
                    };
                    if(!(left>4))return handoff();
                    return new Promise(function(res){setTimeout(function(){res(handoff());},left);});
                }).then(function(st){
                    if(constraints.audio)addSilentAudio(st);
                    // Granted from here on: the device list gains its names and
                    // the permission answer changes to match, together. Sound is
                    // its own grant and only opens when it was asked for.
                    s.gr=true;
                    if(constraints.audio)s.grm=true;
                    ensurePermissionAnswer();
                    reportStatus(facing,true,!!constraints.audio);
                    return st;
                });
            };

            // Every camera request goes through the app first, so the site
            // always gets the normal Allow / Don't Allow question.

            var openFacing=requestedFacing;
            s._openTicket=(s._openTicket||0)+1;
            // A newer ask cancels an older open that has not handed a stream
            // to the page. The in-flight build sees the new generation and stops.
            if(s._pendingLv||s._endPrevious)s._openGen=(s._openGen||0)+1;
            var ticket=s._openTicket;
            var startOpen=function(){
                // One open runs at a time. A newer request cancels an older
                // open that has not yet returned a stream to the page.
                if(ticket!==gs()._openTicket){
                    return Promise.reject(new DOMException('The camera open was replaced','AbortError'));
                }
                return askNative('live',{
                    facing:openFacing,
                    facingExplicit:facingExplicit,
                    width:reqNum(vidC&&vidC.width),
                    height:reqNum(vidC&&vidC.height),
                    pinned:hardPinnedSize(vidC),
                    deviceId:extractDeviceId(vidC)||'',
                    label:(function(){
                        var id=extractDeviceId(vidC);
                        var row=id?auditCamFor(null,id):null;
                        return row&&row.label?row.label:'';
                    })(),
                    frameRate:reqNum(vidC&&vidC.frameRate),
                    audio:!!constraints.audio
                }).then(function(d){
                    if(d&&d.cancel)return Promise.reject(new DOMException('Permission denied','NotAllowedError'));
                    if(ticket!==gs()._openTicket){
                        return Promise.reject(new DOMException('The camera open was replaced','AbortError'));
                    }
                    var f=(d&&d.facing)?d.facing:openFacing;
                    if(d&&typeof d.slot==='number'){
                        if(f==='environment')s.bi=d.slot; else s.fi=d.slot;
                    }
                    return serve(f);
                });
            };
            // One virtual open at a time. A newer request waits for the one
            // in flight, then opens with its own camera and size.
            var prior=s._openChain||Promise.resolve();
            var queued=prior.then(startOpen,startOpen);
            s._openChain=queued.then(function(){},function(){});
            return queued;
        }
    },'getUserMedia');
    // ---- Per-feed answers, held where a real feed holds them ---------------
    // A real live feed carries no own properties at all: its name is an accessor
    // on the shared prototype and its describe-yourself calls are methods there
    // too. Putting them on the feed itself is visible to any page that asks the
    // feed for its own property names, so the answers live in a side table and
    // the prototype is consulted once.
    var _tinfo=new WeakMap();
    var _tproto=false;

    function trackInfo(track){
        var i=_tinfo.get(track);
        if(!i){i={};_tinfo.set(track,i);}
        return i;
    }

    function ensureTrackProto(){
        if(_tproto)return;
        _tproto=true;
        try{
            var TP=(window.MediaStreamTrack&&MediaStreamTrack.prototype)||null;
            if(!TP)return;
            var dl=Object.getOwnPropertyDescriptor(TP,'label');
            if(dl&&dl.get){
                var oLabel=dl.get;
                Object.defineProperty(TP,'label',{
                    get:maskNative(function(){
                        try{
                            var i=_tinfo.get(this);
                            if(i&&typeof i.label==='string')return i.label;
                        }catch(e){}
                        return oLabel.call(this);
                    },'get label'),
                    set:undefined,configurable:true,enumerable:true
                });
            }
            var di=Object.getOwnPropertyDescriptor(TP,'id');
            if(di&&di.get){
                var oId=di.get;
                Object.defineProperty(TP,'id',{
                    get:maskNative(function(){
                        try{
                            var i=_tinfo.get(this);
                            if(i&&typeof i.id==='string')return i.id;
                        }catch(e){}
                        return oId.call(this);
                    },'get id'),
                    set:undefined,configurable:true,enumerable:true
                });
            }
            var dm=Object.getOwnPropertyDescriptor(TP,'muted');
            if(dm&&dm.get){
                var oMuted=dm.get;
                Object.defineProperty(TP,'muted',{
                    get:maskNative(function(){
                        try{
                            var i=_tinfo.get(this);
                            if(i&&typeof i.muted==='boolean')return i.muted;
                        }catch(e){}
                        return oMuted.call(this);
                    },'get muted'),
                    set:undefined,configurable:true,enumerable:true
                });
            }
            var oGS=TP.getSettings;
            if(typeof oGS==='function'){
                TP.getSettings=maskNative(function getSettings(){
                    var base=oGS.call(this);
                    try{
                        var i=_tinfo.get(this);
                        if(i&&i.settings)return i.settings(base);
                    }catch(e){}
                    return base;
                },'getSettings');
            }
            var oGC=TP.getCapabilities;
            if(typeof oGC==='function'){
                TP.getCapabilities=maskNative(function getCapabilities(){
                    var base=oGC.call(this);
                    try{
                        var i=_tinfo.get(this);
                        if(i&&i.caps)return i.caps(base);
                    }catch(e){}
                    return base;
                },'getCapabilities');
            }
            var oGCn=TP.getConstraints;
            if(typeof oGCn==='function'){
                TP.getConstraints=maskNative(function getConstraints(){
                    try{
                        var i=_tinfo.get(this);
                        if(i&&i.constraints)return i.constraints;
                    }catch(e){}
                    return oGCn.call(this);
                },'getConstraints');
            }
            var oAC=TP.applyConstraints;
            if(typeof oAC==='function'){
                TP.applyConstraints=maskNative(function applyConstraints(c){
                    try{
                        var i=_tinfo.get(this);
                        if(i){
                            if(c&&typeof c==='object')i.constraints=Object.assign({},c);
                            else if(!c)i.constraints={};
                            if(i.apply)return i.apply(c);
                        }
                    }catch(e){}
                    return oAC.apply(this,arguments);
                },'applyConstraints');
            }
            var oClone=TP.clone;
            if(typeof oClone==='function'){
                TP.clone=maskNative(function clone(){
                    var cl=oClone.apply(this,arguments);
                    try{
                        var i=_tinfo.get(this);
                        if(i&&cl){
                            var ci=trackInfo(cl);
                            ci.label=i.label;
                            ci.settings=i.settings;
                            ci.caps=i.caps;
                            ci.apply=i.apply;
                            ci.constraints=i.constraints?Object.assign({},i.constraints):{};
                            ci.muted=(typeof i.muted==='boolean')?i.muted:false;
                            ci.facing=i.facing;
                            ci.maxW=i.maxW;
                            ci.maxH=i.maxH;
                            ci.hasTorch=i.hasTorch;
                            ensureUuidId(cl);
                            watchTrackEnd(cl);
                        }
                    }catch(e){}
                    return cl;
                },'clone');
            }
            var oStop=TP.stop;
            if(typeof oStop==='function'){
                TP.stop=maskNative(function stop(){
                    var r=oStop.apply(this,arguments);
                    try{
                        var i=_tinfo.get(this);
                        if(i&&i.onstop){var f=i.onstop;i.onstop=null;f();}
                    }catch(e){}
                    return r;
                },'stop');
            }
        }catch(e){}
    }

    function setTrackMuted(track,isMuted){
        try{
            if(!track)return;
            ensureTrackProto();
            var i=trackInfo(track);
            var next=!!isMuted;
            if(i.muted===next)return;
            i.muted=next;
            var ev=new Event(next?'mute':'unmute');
            track.dispatchEvent(ev);
        }catch(e){}
    }
    _s._setTrackMuted=setTrackMuted;

    // ---- ImageCapture & RTCPeerConnection.getStats parity ------------------
    var _icInfo=new WeakMap();
    var _icDone=false;
    function ensureImageCapture(){
        if(_icDone)return;
        _icDone=true;
        try{
            var capturePhotoBlob=function(ic){
                var s=gs();
                var meta=_icInfo.get(ic)||{};
                var trk=meta.track||ic.track||null;
                var ti=trk?_tinfo.get(trk):null;
                var isBack=!!(ti&&ti.facing==='environment');
                if(s&&s._c&&s._c.toBlob){
                    return new Promise(function(resolve,reject){
                        try{
                            s._c.toBlob(function(b){
                                if(b)resolve(b);
                                else reject(new DOMException('Photo capture failed','OperationError'));
                            },'image/jpeg',0.92);
                        }catch(e){reject(e);}
                    });
                }
                var slot=isBack?((s&&s.bi)||0):((s&&s.fi)||0);
                var url=(isBack?'fslimage://back':'fslimage://front')+'?i='+slot+'&t='+Date.now();
                return fetch(url).then(function(r){return r.blob();});
            };
            var buildPhotoCaps=function(ic){
                var meta=_icInfo.get(ic)||{};
                var trk=meta.track||ic.track||null;
                var ti=trk?_tinfo.get(trk):null;
                var st=(trk&&trk.getSettings)?trk.getSettings():{};
                var maxW=(ti&&ti.maxW)||st.width||4032;
                var maxH=(ti&&ti.maxH)||st.height||3024;
                var hasTorch=!!(ti&&ti.hasTorch);
                return Promise.resolve({
                    redEyeReduction:'never',
                    imageHeight:{min:1,max:maxH,step:1},
                    imageWidth:{min:1,max:maxW,step:1},
                    fillLightMode:hasTorch?['off','auto','flash']:['off']
                });
            };
            var buildPhotoSettings=function(ic){
                var meta=_icInfo.get(ic)||{};
                var trk=meta.track||ic.track||null;
                var st=(trk&&trk.getSettings)?trk.getSettings():{};
                var gl=gs();
                var flv=(gl&&gl.a&&gl._lv&&gl._lv.cnv)?gl._lv.cnv:null;
                return Promise.resolve({
                    imageWidth:(flv&&flv.width)||st.width||1280,
                    imageHeight:(flv&&flv.height)||st.height||720,
                    fillLightMode:'off',
                    redEyeReduction:false
                });
            };
            var grabBitmap=function(){
                var s=gs();
                if(s&&s._c&&typeof createImageBitmap==='function'){
                    return createImageBitmap(s._c);
                }
                return Promise.reject(new DOMException('No active video frame','InvalidStateError'));
            };
            if(typeof window.ImageCapture==='function'){
                var ICP=window.ImageCapture.prototype;
                if(ICP){
                    ICP.takePhoto=maskNative(function takePhoto(){return capturePhotoBlob(this);},'takePhoto');
                    ICP.getPhotoCapabilities=maskNative(function getPhotoCapabilities(){return buildPhotoCaps(this);},'getPhotoCapabilities');
                    ICP.getPhotoSettings=maskNative(function getPhotoSettings(){return buildPhotoSettings(this);},'getPhotoSettings');
                    ICP.grabFrame=maskNative(function grabFrame(){return grabBitmap();},'grabFrame');
                }
            }else{
                var IC=maskNative(function ImageCapture(videoTrack){
                    if(!(this instanceof IC))throw new TypeError("Failed to construct 'ImageCapture': Please use the 'new' operator.");
                    if(!videoTrack||videoTrack.kind!=='video')throw new DOMException('Track must be a video MediaStreamTrack','NotSupportedError');
                    _icInfo.set(this,{track:videoTrack});
                },'ImageCapture');
                Object.defineProperty(IC.prototype,'track',{
                    get:maskNative(function(){
                        var m=_icInfo.get(this);
                        return m?m.track:null;
                    },'get track'),
                    set:undefined,configurable:true,enumerable:true
                });
                IC.prototype.takePhoto=maskNative(function takePhoto(){return capturePhotoBlob(this);},'takePhoto');
                IC.prototype.getPhotoCapabilities=maskNative(function getPhotoCapabilities(){return buildPhotoCaps(this);},'getPhotoCapabilities');
                IC.prototype.getPhotoSettings=maskNative(function getPhotoSettings(){return buildPhotoSettings(this);},'getPhotoSettings');
                IC.prototype.grabFrame=maskNative(function grabFrame(){return grabBitmap();},'grabFrame');
                Object.defineProperty(window,'ImageCapture',{value:IC,writable:true,configurable:true,enumerable:false});
            }
        }catch(e){}
    }

    var _statsDone=false;
    function ensurePeerStats(){
        if(_statsDone)return;
        _statsDone=true;
        try{
            var alignReport=function(report){
                try{
                    var s=gs();
                    var lv=s&&s.a?s._lv:null;
                    if(!lv||!report||typeof report.forEach!=='function')return report;
                    var fps=Math.max(1,Math.round(lv.measuredFps||lv.fps||30));
                    var frames=Math.max(1,lv.frames||1);
                    var fw=(lv.cnv&&lv.cnv.width)||1280;
                    var fh=(lv.cnv&&lv.cnv.height)||720;
                    var jit=Number((lv.jitterSec||seedJitter()).toFixed(4));
                    report.forEach(function(entry){
                        if(!entry||typeof entry!=='object')return;
                        var isVid=(entry.kind==='video'||entry.mediaType==='video');
                        if(!isVid)return;
                        if(entry.type==='inbound-rtp'){
                            entry.framesPerSecond=fps;
                            var dropped=lv.dropped||0;
                            // Received runs a little ahead of decoded, and the
                            // gap is exactly the frames delivery really lost.
                            if(!(entry.framesReceived>=frames+dropped))entry.framesReceived=frames+dropped;
                            if(!(entry.framesDecoded>=frames))entry.framesDecoded=frames;
                            entry.framesDropped=dropped;
                            entry.freezeCount=lv.freezes||0;
                            entry.totalFreezesDuration=Number(((lv.freezeMs||0)/1000).toFixed(3));
                            entry.packetsLost=Math.floor(dropped*0.4+(lv.freezes||0));
                            entry.frameWidth=fw;
                            entry.frameHeight=fh;
                            entry.jitter=jit;
                            // Per-frame decode cost is not one fixed number on
                            // real hardware; it drifts with content and clock.
                            entry.totalDecodeTime=Number((frames*(0.0024+(jit*0.09))).toFixed(4));
                        }else if(entry.type==='outbound-rtp'){
                            entry.framesPerSecond=fps;
                            if(!(entry.framesEncoded>=frames))entry.framesEncoded=frames;
                            if(!(entry.framesSent>=frames))entry.framesSent=frames;
                            entry.frameWidth=fw;
                            entry.frameHeight=fh;
                        }else if(entry.type==='media-source'||entry.type==='track'){
                            entry.framesPerSecond=fps;
                            entry.width=fw;
                            entry.height=fh;
                            if(typeof entry.frames==='number'&&entry.frames<frames)entry.frames=frames;
                        }
                    });
                }catch(e){}
                return report;
            };
            var patchTarget=function(Proto){
                if(!Proto||typeof Proto.getStats!=='function')return;
                var orig=Proto.getStats;
                Proto.getStats=maskNative(function getStats(){
                    var p=orig.apply(this,arguments);
                    if(p&&typeof p.then==='function')return p.then(alignReport);
                    return p;
                },'getStats');
            };
            if(typeof RTCPeerConnection!=='undefined')patchTarget(RTCPeerConnection.prototype);
            if(typeof RTCRtpReceiver!=='undefined')patchTarget(RTCRtpReceiver.prototype);
            if(typeof RTCRtpSender!=='undefined')patchTarget(RTCRtpSender.prototype);
        }catch(e){}
    }
    ensureImageCapture();
    ensurePeerStats();

    // ---- Identifiers, one set per site ------------------------------------
    // A real phone hands a different set to every site, keeps a site's own set
    // the same forever, and never lets two sites share one. The site's own name
    // goes into the mix, so a page that asks at the very first moment gets its
    // own values and never the previous site's.

    function siteKey(){
        try{
            var h=location.hostname;
            if(h)return h;
            var o=location.origin;
            if(o&&o!=='null')return o;
        }catch(e){}
        return 'local';
    }

    // Deterministic per site and handle: a 40-character uppercase hex SHA-1
    // digest, the shape Safari reports for device identifiers — never a UUID.
    var _id40Re=/^[0-9A-F]{40}$/;
    function expandId(handle,tag){
        var s=gs();
        var msg=((s&&s.idsec)||'')+'|'+siteKey()+'|'+(tag||'')+'|'+(handle||'');
        var ml=msg.length;
        var words=[];
        var i;
        for(i=0;i<ml;i++)words[i>>2]=(words[i>>2]||0)|(msg.charCodeAt(i)<<((3-(i&3))*8));
        words[ml>>2]=(words[ml>>2]||0)|(0x80<<((3-(ml&3))*8));
        var wl=(((ml+8)>>6)+1)*16;
        while(words.length<wl)words.push(0);
        words[wl-1]=ml*8;
        var h0=0x67452301,h1=0xEFCDAB89,h2=0x98BADCFE,h3=0x10325476,h4=0xC3D2E1F0;
        var w=new Array(80);
        var j,k,n,a,b,c,d,e,f,t,tmp;
        for(j=0;j<wl;j+=16){
            for(k=0;k<16;k++)w[k]=words[j+k]||0;
            for(k=16;k<80;k++){n=w[k-3]^w[k-8]^w[k-14]^w[k-16];w[k]=((n<<1)|(n>>>31))>>>0;}
            a=h0;b=h1;c=h2;d=h3;e=h4;
            for(k=0;k<80;k++){
                if(k<20){f=(b&c)|(~b&d);t=0x5A827999;}
                else if(k<40){f=b^c^d;t=0x6ED9EBA1;}
                else if(k<60){f=(b&c)|(b&d)|(c&d);t=0x8F1BBCDC;}
                else{f=b^c^d;t=0xCA62C1D6;}
                tmp=((((a<<5)|(a>>>27))+f+e+t+w[k])>>>0);
                e=d;d=c;c=b;b=((a<<30)|(a>>>2))>>>0;a=tmp;
            }
            h0=(h0+a)>>>0;h1=(h1+b)>>>0;h2=(h2+c)>>>0;h3=(h3+d)>>>0;h4=(h4+e)>>>0;
        }
        var fin=[h0,h1,h2,h3,h4];
        var out='';
        for(i=0;i<5;i++)for(k=7;k>=0;k--)out+='0123456789ABCDEF'[(fin[i]>>>k*4)&15];
        return out;
    }

    // The shape the readings recorded: a lowercase version-4 identifier.
    // Track ids alone are UUIDs; device identifiers are 40-hex digests.
    var _uuidRe=/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

    // Rewrites the handles the app handed in into this site's own identifiers.
    // The audit sheet already carries full-length digests from the app, so an
    // entry is only derived here when it is missing or in some stale shape —
    // one derivation source, so every surface answers the same value.
    _s._siteIds=function(){
        try{
            var s=gs();
            if(!s)return;
            var i;
            var fix=function(v,handle,tag,pin){
                if(s.pinIds&&typeof pin==='string'&&_id40Re.test(pin))return pin;
                if(!s.idsec&&typeof v==='string'&&_id40Re.test(v))return v;
                return expandId(handle,tag);
            };
            var frontCam=null,backCam=null;
            if(s.auditList&&s.auditList.length){
                for(i=0;i<s.auditList.length;i++){
                    var c=s.auditList[i];
                    if(!c||!c.h)continue;
                    if(!c.pinDid&&typeof c.deviceId==='string'&&_id40Re.test(c.deviceId))c.pinDid=c.deviceId;
                    if(!c.pinGid&&typeof c.groupId==='string'&&_id40Re.test(c.groupId))c.pinGid=c.groupId;
                    c.deviceId=fix(c.deviceId,c.h,'device',c.pinDid);
                    c.groupId=fix(c.groupId,c.h,'group',c.pinGid);
                    if((!frontCam||frontCam.label!=='Front Camera')&&(c.label==='Front Camera'||(!frontCam&&c.facing==='user')))frontCam=c;
                    if((!backCam||backCam.label!=='Back Camera')&&(c.label==='Back Camera'||(!backCam&&c.facing==='environment')))backCam=c;
                }
            }
            if(s.auditMics&&s.auditMics.length){
                for(i=0;i<s.auditMics.length;i++){
                    var m=s.auditMics[i];
                    if(!m||!m.h)continue;
                    if(!m.pinDid&&typeof m.deviceId==='string'&&_id40Re.test(m.deviceId))m.pinDid=m.deviceId;
                    if(!m.pinGid&&typeof m.groupId==='string'&&_id40Re.test(m.groupId))m.pinGid=m.groupId;
                    m.deviceId=fix(m.deviceId,m.h,'device',m.pinDid);
                    // Shares the GROUP of the camera it sits beside, and never
                    // an identity -- no real device shares one of those.
                    m.groupId=fix(m.groupId,m.gh||m.h,'group',m.pinGid);
                }
                s.auditMic=s.auditMics[0]||s.auditMic;
            }
            if(s.fp){
                if(frontCam){s.fp.h=frontCam.h;s.fp.pinDid=frontCam.pinDid;s.fp.pinGid=frontCam.pinGid;}
                s.fp.deviceId=frontCam?frontCam.deviceId:expandId('e88c4ec8','device');
                s.fp.groupId=frontCam?frontCam.groupId:expandId('e88c4ec8','group');
                if(!frontCam&&s.fp.h){
                    s.fp.deviceId=fix(s.fp.deviceId,s.fp.h,'device',s.fp.pinDid);
                    s.fp.groupId=fix(s.fp.groupId,s.fp.h,'group',s.fp.pinGid);
                }
            }
            if(s.bp){
                if(backCam){s.bp.h=backCam.h;s.bp.pinDid=backCam.pinDid;s.bp.pinGid=backCam.pinGid;}
                s.bp.deviceId=backCam?backCam.deviceId:expandId('f1b5e02c','device');
                s.bp.groupId=backCam?backCam.groupId:expandId('f1b5e02c','group');
                if(!backCam&&s.bp.h){
                    s.bp.deviceId=fix(s.bp.deviceId,s.bp.h,'device',s.bp.pinDid);
                    s.bp.groupId=fix(s.bp.groupId,s.bp.h,'group',s.bp.pinGid);
                }
            }
            if(s.mp){
                if(s.auditMic){s.mp.h=s.auditMic.h;s.mp.gh=s.auditMic.gh;s.mp.pinDid=s.auditMic.pinDid;s.mp.pinGid=s.auditMic.pinGid;}
                s.mp.deviceId=(s.auditMic&&s.auditMic.deviceId)?s.auditMic.deviceId:expandId('a19f30d2','device');
                s.mp.groupId=(s.auditMic&&s.auditMic.groupId)?s.auditMic.groupId:expandId('f1b5e02c','group');
                if(!s.auditMic&&s.mp.h){
                    s.mp.deviceId=fix(s.mp.deviceId,s.mp.h,'device',s.mp.pinDid);
                    s.mp.groupId=fix(s.mp.groupId,s.mp.gh||s.mp.h,'group',s.mp.pinGid);
                }
            }
        }catch(e){}
    };
    _s._siteIds();

    function makeUuid(){
        try{
            if(window.crypto&&crypto.randomUUID)return crypto.randomUUID();
        }catch(e){}
        var b=null;
        try{b=new Uint8Array(16);crypto.getRandomValues(b);}catch(e2){b=null;}
        if(!b){
            b=new Array(16);
            for(var i=0;i<16;i++)b[i]=Math.floor(Math.random()*256);
        }
        b[6]=(b[6]&15)|64;
        b[8]=(b[8]&63)|128;
        var out='';
        for(var j=0;j<16;j++){
            var h=b[j].toString(16);
            if(h.length<2)h='0'+h;
            out+=h;
            if(j===3||j===5||j===7||j===9)out+='-';
        }
        return out;
    }

    // Only steps in when the engine's own value is not already in that shape, so
    // a correct identifier is never replaced for the sake of it.
    function ensureUuidId(track){
        try{
            var cur=track.id;
            if(typeof cur==='string'&&_uuidRe.test(cur))return;
            trackInfo(track).id=makeUuid();
        }catch(e){}
    }

    // ---- Request prompt bridge -------------------------------------------
    // Resolves with null whenever anything is missing, so a page can never hang.
    var _prq=Object.create(null);
    var _prid=0;

    function askNative(kind,info){
        return new Promise(function(resolve){
            try{
                var s=gs();
                var id=++_prid;
                var done=false;
                var finish=function(d){if(done)return;done=true;delete _prq[id];resolve(d);};
                _prq[id]=finish;
                if(!postPrompt({id:id,kind:kind,info:info||{},url:location.href})){
                    finish(null);
                    return;
                }
                setTimeout(function(){finish(null);},(((s&&s.prsec)||20)*1000)+2500);
            }catch(e){resolve(null);}
        });
    }

    _s._resolvePrompt=function(id,d){var f=_prq[id];if(f)f(d);};

    // ---- Motion permission, exactly Safari's flow --------------------------
    // The question only ever appears after a tap, with Safari's wording, once
    // per site per session; Don't Allow makes later calls reject the way
    // Safari's do. After Allow, the motion events a page listens for are fed
    // from the phone's real sensor — the same readings the picture moves by —
    // in Safari's units (degrees per second, metres per second squared).
    var kwEv={ls:[],lastT:0,patched:false};

    function kwTrackMotionEvents(){
        if(kwEv.patched)return;
        kwEv.patched=true;
        try{
            var TW=EventTarget.prototype;
            var oa=TW.addEventListener;
            TW.addEventListener=maskNative(function addEventListener(type){
                try{
                    if(type==='devicemotion'&&arguments.length>1&&arguments[1]){
                        if(kwEv.ls.indexOf(arguments[1])<0)kwEv.ls.push(arguments[1]);
                    }
                }catch(e){}
                return oa.apply(this,arguments);
            },'addEventListener');
        }catch(e){kwEv.patched=false;}
    }

    // One event per fresh reading, carrying exactly what the sensor produced.
    function kwPumpEvents(){
        try{
            var s=gs();
            if(!s||s.mperm!=='granted'||!kwEv.ls.length)return;
            var r=kwM.raw.length?kwM.raw[kwM.raw.length-1]:null;
            if(!r||r.t===kwEv.lastT)return;
            kwEv.lastT=r.t;
            var D2R=57.29577951308232;
            var G=9.80665;
            var rr={alpha:r.wz*D2R,beta:r.wx*D2R,gamma:r.wy*D2R};
            var ac={x:r.ax*G,y:r.ay*G,z:r.az*G};
            var ag={x:(-r.gx+r.ax)*G,y:(-r.gy+r.ay)*G,z:(-r.gz+r.az)*G};
            var ev=null;
            try{
                ev=new DeviceMotionEvent('devicemotion',{interval:0.01666667,rotationRate:rr,acceleration:ac,accelerationIncludingGravity:ag});
            }catch(e1){
                try{ev=document.createEvent('DeviceMotionEvent');}catch(e2){return;}
            }
            if(!ev)return;
            for(var i=0;i<kwEv.ls.length;i++){
                try{kwEv.ls[i].call(window,ev);}catch(e3){}
            }
        }catch(e){}
    }

    (function patchMotionPermission(){
        try{
            kwTrackMotionEvents();
            var DME=window.DeviceMotionEvent;
            if(!DME)return;
            DME.requestPermission=maskNative(function requestPermission(){
                var s=gs();
                if(!s)return Promise.resolve('granted');
                if(s.mperm==='granted')return Promise.resolve('granted');
                if(s.mperm==='denied')return Promise.reject(new DOMException('Permission denied','NotAllowedError'));
                // Safari only ever shows the question after a tap; without a
                // gesture the answer is a rejection and nothing appears.
                var gest=false;
                try{gest=!!(navigator.userActivation&&navigator.userActivation.isActive);}catch(x){}
                if(!gest)return Promise.reject(new DOMException('Permission denied','NotAllowedError'));
                return askNative('motion',{host:location.hostname}).then(function(d){
                    var ans=(d&&d.answer==='granted')?'granted':'denied';
                    s.mperm=ans;
                    if(ans==='granted')return 'granted';
                    throw new DOMException('Permission denied','NotAllowedError');
                });
            },'requestPermission');
        }catch(e){}
    })();

    // Native camera, media off: the page gets the real stream, and the app
    // has to hear when that stream starts and when its tracks end. The
    // injected status ping is not sent on this path.
    // Media-off tracks keep stop/clone on the prototype, the way Safari
    // exposes them. Own properties on the track object are a tell.
    var _nativeWatch=typeof WeakMap==='function'?new WeakMap():null;
    var _nativeProtoArmed=false;
    function armNativeTrackProto(){
        if(_nativeProtoArmed||typeof MediaStreamTrack==='undefined')return;
        _nativeProtoArmed=true;
        var proto=MediaStreamTrack.prototype;
        var origStop=proto.stop;
        var origClone=proto.clone;
        if(typeof origStop==='function'){
            proto.stop=maskNative(function stop(){
                var result=origStop.apply(this,arguments);
                try{
                    var watched=_nativeWatch&&_nativeWatch.get(this);
                    if(watched)watched.finish();
                }catch(eStop){}
                return result;
            },'stop');
        }
        if(typeof origClone==='function'){
            proto.clone=maskNative(function clone(){
                var cloned=origClone.apply(this,arguments);
                try{
                    var watched=_nativeWatch&&_nativeWatch.get(this);
                    if(watched&&cloned)watched.watch(cloned);
                }catch(eClone){}
                return cloned;
            },'clone');
        }
        // MediaStream.clone copies tracks inside the engine and does not call
        // MediaStreamTrack.prototype.clone. Watch those copies too.
        if(typeof MediaStream!=='undefined'&&MediaStream.prototype&&typeof MediaStream.prototype.clone==='function'){
            var origStreamClone=MediaStream.prototype.clone;
            MediaStream.prototype.clone=maskNative(function clone(){
                var cloned=origStreamClone.apply(this,arguments);
                try{
                    var sources=this.getVideoTracks?this.getVideoTracks():[];
                    var copies=cloned&&cloned.getVideoTracks?cloned.getVideoTracks():[];
                    for(var i=0;i<copies.length;i++){
                        var watched=null;
                        for(var j=0;j<sources.length;j++){
                            watched=_nativeWatch&&_nativeWatch.get(sources[j]);
                            if(watched)break;
                        }
                        if(watched)watched.watch(copies[i]);
                    }
                }catch(eStream){}
                return cloned;
            },'clone');
        }
    }

    // Install the stop/clone wrappers before a page script can copy the
    // original methods. Arming only after the stream starts is too late.
    try{armNativeTrackProto();}catch(eArm){}

    function watchNativeCamera(pending, constraints){
        if(!constraints||!constraints.video||!pending||typeof pending.then!=='function')return pending;
        return pending.then(function(stream){
            try{
                var tracks=stream.getVideoTracks();
                if(tracks.length){
                    postStatus({native:true,active:true,doc:(gs()&&gs()._doc)||''});
                    var left=tracks.length;
                    var done=false;
                    var finish=function(){
                        if(done)return;
                        left--;
                        if(left<=0){
                            done=true;
                            postStatus({native:true,active:false,doc:(gs()&&gs()._doc)||''});
                        }
                    };
                    var watch=function(track){
                        var ended=false;
                        var finishTrack=function(){
                            if(ended)return;
                            ended=true;
                            finish();
                        };
                        track.addEventListener('ended', finishTrack);
                        // WebKit does not reliably fire `ended` for stop(),
                        // and stop() is how sites release the camera. A stop
                        // that also fires `ended` must count only once.
                        armNativeTrackProto();
                        if(_nativeWatch){
                            _nativeWatch.set(track,{
                                finish:finishTrack,
                                watch:function(cloned){
                                    left++;
                                    watch(cloned);
                                    if(cloned&&cloned.readyState==='ended'){
                                        var again=_nativeWatch&&_nativeWatch.get(cloned);
                                        if(again)again.finish();
                                    }
                                }
                            });
                        }
                    };
                    tracks.forEach(watch);
                }
            }catch(e){}
            return stream;
        }, function(error){
            postStatus({native:true,active:false,failed:true,doc:(gs()&&gs()._doc)||''});
            throw error;
        });
    }

    function reportStatus(facing,active,audio){
        try{
            var s=gs();
            if(!s||!s.rep)return;
            var rq=s._req||{};
            var liveOpen=(s._lv&&s._lv.openGen)||0;
            var msg={facing:facing||'',active:!!active,audio:!!audio,fi:s.fi||0,bi:s.bi||0,open:liveOpen};
            if(active){
                msg.w=rq.w||0;
                msg.h=rq.h||0;
                msg.fps=rq.fps||0;
                msg.label=(rq.cam&&rq.cam.label)||'';
                msg.format='I420';
                // The frame really being drawn into, which is what the app's
                // live zoom and its framing have to act on. Taken off the
                // canvas rather than the request, because a request that named
                // no size is answered from the camera's own default.
                if(s._lv&&s._lv.cnv){
                    msg.cw=s._lv.cnv.width||0;
                    msg.ch=s._lv.cnv.height||0;
                }
            }
            postStatus(msg);
        }catch(e){}
    }

    function reportServed(isBack,slot){
        try{
            var s=gs();
            if(!s||!s.rep)return;
            postStatus({served:true,facing:isBack?'environment':'user',slot:slot,fi:s.fi||0,bi:s.bi||0});
        }catch(e){}
    }

    function reportPass(isBack,done){
        try{
            var s=gs();
            if(!s||!s.rep)return;
            postStatus({pass:true,done:!!done,facing:isBack?'environment':'user',fi:s.fi||0,bi:s.bi||0});
        }catch(e){}
    }

    // Keeps the pill and the request card showing the item that really is next.
    function reportQueue(){
        try{
            var s=gs();
            if(!s||!s.rep)return;
            postStatus({queue:true,fi:s.fi||0,bi:s.bi||0});
        }catch(e){}
    }

    function reportEased(level,facing){
        try{
            var s=gs();
            if(!s||!s.rep)return;
            postStatus({eased:level,facing:facing||''});
        }catch(e){}
    }

    // Pipeline error capture. Posts a swallowed failure over the private status
    // channel so the app's own log can show it. Gated on `errs`, so with the
    // switch off this is one boolean check — and nothing ever crosses the
    // bridge. Nothing here is installed on any prototype: it is an internal
    // helper only our own catch blocks call.
    function fslErr(where,e){
        try{
            var s=gs();
            if(!s||!s.errs)return;
            var msg=(e&&(e.message||e.name))||String(e||'unknown');
            postStatus({err:true,w:String(where||'').slice(0,24),m:String(msg).slice(0,160)});
        }catch(e2){}
    }

    // ---- Capability checking ---------------------------------------------
    // Only a hard constraint can make a request impossible; ideal values always fit.
    function hardVal(c){
        if(c===null||c===undefined)return null;
        if(typeof c==='object'){
            if(typeof c.exact==='number')return c.exact;
            if(typeof c.min==='number')return c.min;
        }
        return null;
    }

    function reqNum(c){
        if(c===null||c===undefined)return null;
        if(typeof c==='number')return c;
        if(typeof c==='object'){
            if(typeof c.exact==='number')return c.exact;
            if(typeof c.ideal==='number')return c.ideal;
            if(typeof c.min==='number')return c.min;
            if(typeof c.max==='number')return c.max;
        }
        return null;
    }

    // The ask pins its size with a hard constraint (`exact` / `min`) on either
    // dimension. That is the ask an engine answers verbatim; a loose ask (a
    // plain number, an ideal, `max` alone, or nothing) is the one the sensor
    // turn reshapes.
    function hardPinnedSize(vidC){
        return hardVal(vidC&&vidC.width)!==null||hardVal(vidC&&vidC.height)!==null;
    }

    // ---- The measured mode ladder -----------------------------------------
    // What the readings actually show this platform doing: an explicit size is
    // honoured verbatim, a missing dimension is filled in at 4:3, an
    // aspect-only ask is answered from a 640-wide base by truncation -- which
    // is why an exact 16:9 comes back 640x359 and not 640x360 -- and an
    // over-large IDEAL is quietly substituted with the camera's own maximum
    // rather than refused. Only a HARD value over the ceiling is refused.

    // Tuning knobs. AR_BASE is the short side a bare request is sized
    // against when it names no width; AR_FALLBACK is the 4:3 aspect used
    // when neither the request nor the audit sheet fixes one. The KW_*
    // motion knobs further down are each documented in place.
    var AR_BASE=640;
    var AR_FALLBACK=1.3333;

    // The camera a request lands on. A pinned id wins. An unpinned user ask,
    // including `{video:true}`, lands on Front Ultra Wide. An unpinned
    // environment ask lands on Back Dual Wide. The plain labels are only the
    // fallback when those baseline defaults are missing from the audit list.
    function auditCamFor(facing,devId){
        var s=gs();
        var list=s.auditList;
        if(!list||!list.length)return null;
        var i;
        if(devId){
            for(i=0;i<list.length;i++){if(list[i].deviceId===devId)return list[i];}
        }
        if(!facing)return null;
        var want=(facing==='environment')?'environment':'user';
        var preferred=(want==='environment')?'Back Dual Wide Camera':'Front Ultra Wide Camera';
        for(i=0;i<list.length;i++){if(list[i].label===preferred)return list[i];}
        var plain=(want==='environment')?'Back Camera':'Front Camera';
        for(i=0;i<list.length;i++){if(list[i].label===plain)return list[i];}
        for(i=0;i<list.length;i++){if(list[i].facing===want)return list[i];}
        return null;
    }

    // The camera an entry names, when the facing-and-id path cannot pick one.
    function auditCamByLabel(label){
        var s=gs();
        var list=s.auditList;
        if(!list||!list.length)return null;
        for(var i=0;i<list.length;i++){if(list[i].label===label)return list[i];}
        return null;
    }

    // A full-HD ask. The capture recorded this exact request landing on the
    // multi-lens front entry rather than the plain one.
    function wantsUltraWide(vidC){
        if(!vidC||typeof vidC!=='object')return false;
        var w=reqNum(vidC.width),h=reqNum(vidC.height);
        return (w===1920&&h===1080)||(w===1080&&h===1920);
    }

    function knownDeviceId(did){
        var s=gs();
        var list=s.auditList;
        if(!list||!list.length)return true;
        for(var i=0;i<list.length;i++){if(list[i].deviceId===did)return true;}
        var fp=s.fp||{},bp=s.bp||{};
        if(fp.deviceId&&fp.deviceId===did)return true;
        if(bp.deviceId&&bp.deviceId===did)return true;
        return false;
    }

    // Only an exact facing can contradict a pinned id. An ideal one is a wish.
    function exactFacing(vidC){
        if(!vidC||typeof vidC!=='object')return null;
        var fm=vidC.facingMode;
        if(!fm||typeof fm!=='object')return null;
        var e=fm.exact;
        if(typeof e==='string')return e;
        if(Array.isArray(e)&&typeof e[0]==='string')return e[0];
        return null;
    }

    // How the phone is being held, read from the page's own viewport and the
    // screen's reported orientation when it is available. A real engine
    // delivers the camera's landscape sensor frame turned to match: held
    // upright, every landscape answer comes back tall.
    function interfaceIsPortrait(){
        try{
            var so=screen.orientation&&screen.orientation.type;
            if(so==='portrait-primary'||so==='portrait-secondary')return true;
            if(so==='landscape-primary'||so==='landscape-secondary')return false;
        }catch(e){}
        try{return window.innerHeight>=window.innerWidth;}catch(e2){return false;}
    }

    function maxVal(c){
        if(c&&typeof c==='object'&&typeof c.max==='number')return c.max;
        return null;
    }

    function resolveMode(cam,vidC){
        // The baseline capture was portrait-primary. The negotiator reads that
        // orientation so a later landscape capture can change the loose size
        // without a second code path. The locked sizes below stay the ones
        // the JSON recorded for this portrait session.
        var portrait=interfaceIsPortrait();
        var natW=(cam&&cam.nat)?cam.nat[0]:0;
        var natH=(cam&&cam.nat)?cam.nat[1]:0;
        var defW=(cam&&cam.def)?cam.def[0]:0;
        var defH=(cam&&cam.def)?cam.def[1]:0;
        var rates=(cam&&cam.rates&&cam.rates.length)?cam.rates:[15,30,60];
        var outFps=(cam&&cam.fps)?cam.fps:30;

        var w=reqNum(vidC&&vidC.width);
        var h=reqNum(vidC&&vidC.height);
        var ar=reqNum(vidC&&vidC.aspectRatio);
        var fr=reqNum(vidC&&vidC.frameRate);
        var minW=hardVal(vidC&&vidC.width);
        var minH=hardVal(vidC&&vidC.height);

        var outW,outH,sub=false;
        if(w>0&&h>0){outW=Math.round(w);outH=Math.round(h);}
        else if(w>0){outW=Math.round(w);outH=Math.floor(outW/AR_FALLBACK);}
        else if(h>0){outH=Math.round(h);outW=Math.floor(outH*AR_FALLBACK);}
        else if(ar>0){outW=AR_BASE;outH=Math.floor(AR_BASE/ar);}
        else{
            // No size in the request. `{video:true}`, a pinned id, and an
            // environment ask answer 640×480. Only a user facingMode ask
            // answers the tall 480×640 frame.
            var askedUser=false;
            if(vidC&&typeof vidC==='object'){
                var fm=vidC.facingMode;
                if(fm==='user')askedUser=true;
                else if(fm&&typeof fm==='object'){
                    if(fm.exact==='user'||fm.ideal==='user')askedUser=true;
                    if(Array.isArray(fm.exact)&&fm.exact[0]==='user')askedUser=true;
                }
            }
            if(askedUser&&(!cam||cam.facing!=='environment')){outW=480;outH=640;}
            else{outW=640;outH=480;}
            if(!(outW>0)){outW=defW;outH=defH;}
        }
        if(minW!==null&&outW<minW)outW=Math.round(minW);
        if(minH!==null&&outH<minH)outH=Math.round(minH);
        var capW=maxVal(vidC&&vidC.width);
        var capH=maxVal(vidC&&vidC.height);
        if(capW!==null&&outW>capW)outW=Math.round(capW);
        if(capH!==null&&outH>capH)outH=Math.round(capH);

        // Over the ceiling on an ideal: hand back this camera's own maximum,
        // ignoring the asked-for shape, exactly as every camera did.
        if(natW>0&&natH>0&&(outW>natW||outH>natH)){outW=natW;outH=natH;sub=true;}
        if(!(outW>0))outW=natW||1280;
        if(!(outH>0))outH=natH||720;

        if(fr>0){
            var bd=-1;
            for(var i=0;i<rates.length;i++){
                var d=Math.abs(rates[i]-fr);
                if(bd<0||d<bd){bd=d;outFps=rates[i];}
            }
        }
        return {w:outW,h:outH,fps:outFps,sub:sub,portrait:portrait};
    }

    // ---- Refusals, in the order and wording the readings recorded ---------

    // The browser's own type layer throws these out before a camera is asked.
    function nonFinite(c){
        if(c===null||c===undefined)return false;
        if(typeof c==='number')return !isFinite(c);
        if(typeof c==='object'){
            var k=['exact','ideal','min','max'];
            for(var i=0;i<k.length;i++){
                var v=c[k[i]];
                if(typeof v==='number'&&!isFinite(v))return true;
            }
        }
        return false;
    }

    function invertedRange(c){
        if(!c||typeof c!=='object')return false;
        return typeof c.min==='number'&&typeof c.max==='number'&&c.min>c.max;
    }

    // Text where a number belongs, or a negative one. A fraction is fine --
    // the readings show 640.5 granted.
    function malformed(c){
        if(c===null||c===undefined)return false;
        if(typeof c==='string')return true;
        if(typeof c==='number')return c<0;
        if(typeof c==='object'){
            var k=['exact','ideal','min','max'];
            for(var i=0;i<k.length;i++){
                var v=c[k[i]];
                if(typeof v==='string')return true;
                if(typeof v==='number'&&v<0)return true;
            }
        }
        return false;
    }

    function capabilityReject(vidC){
        var s=gs();
        if(!s.cap||!vidC||typeof vidC!=='object')return null;
        var lim=s.caplim;
        if(!lim)return null;

        if(nonFinite(vidC.frameRate)||nonFinite(vidC.width)
            ||nonFinite(vidC.height)||nonFinite(vidC.aspectRatio))return 'nonfinite';

        if(invertedRange(vidC.width)||invertedRange(vidC.height)
            ||malformed(vidC.width)||malformed(vidC.height))return 'width';
        if(invertedRange(vidC.frameRate)||malformed(vidC.frameRate))return 'frameRate';

        var did=extractDeviceId(vidC);
        // An id outside the audited set still names our camera while the gate
        // holds media: the page can only have learned it from a list the app
        // itself showed — the granted surfaces, a profile snapshot, or a
        // native enumerate that ran before the grant. Real hardware never
        // refuses an id its own list carried, so neither do we; the id picks
        // the facing where it can and the default camera serves the rest.
        if(did&&!knownDeviceId(did)&&!hasAnyMedia(s))return 'deviceId';

        var cam=did?auditCamFor(null,did):null;
        var wantFacing=exactFacing(vidC);
        if(cam&&wantFacing&&cam.facing!==wantFacing)return 'facingMode';
        if(!cam)cam=auditCamFor(wantFacing||extractFacing(vidC),null);

        var maxW=(cam&&cam.nat)?cam.nat[0]:lim.maxWidth;
        var maxH=(cam&&cam.nat)?cam.nat[1]:lim.maxHeight;
        var maxFps=lim.maxFrameRate;
        if(cam&&cam.rates&&cam.rates.length)maxFps=cam.rates[cam.rates.length-1];

        var fr=hardVal(vidC.frameRate);
        // A hard zero is not video at all, and was refused naming frameRate.
        if(fr!==null&&(fr>maxFps||fr===0))return 'frameRate';
        var w=hardVal(vidC.width);
        if(w!==null&&w>maxW)return 'width';
        var h=hardVal(vidC.height);
        // An impossible size was only ever blamed on width, never on height.
        if(h!==null&&h>maxH)return 'width';
        return null;
    }

    function makeOverconstrained(which){
        var s=gs();
        var lim=s.caplim||{};
        // A non-finite number never reaches a camera: the type layer rejects it
        // with a TypeError, and that is a different answer to a refusal.
        if(which==='nonfinite'){
            var tmsg=lim.typeMsg||'The provided value is non-finite';
            var te=new TypeError(tmsg);
            try{
                postStatus({refused:'',name:lim.typeName||'TypeError',message:tmsg,url:location.href});
            }catch(t2){}
            return te;
        }
        var msg=lim.msg||'Invalid constraint';
        var nm=lim.name||'OverconstrainedError';
        var e=null;
        try{e=new OverconstrainedError(which,msg);}catch(x){e=null;}
        if(!e){
            try{e=new DOMException(msg,nm);}catch(y){e=new Error(msg);e.name=nm;}
            try{Object.defineProperty(e,'constraint',{value:which,configurable:true,enumerable:true});}catch(z){}
        }
        try{
            postStatus({refused:which,name:nm,message:msg,url:location.href});
        }catch(w2){}
        return e;
    }

    // ---- Live-feed motion, driven by the phone's real motion sensor --------
    // The picture moves only when the phone moves. The app feeds this script
    // the readings of the phone's own motion sensor — the same hardware a site
    // can read after its permission — and this module turns angles into
    // picture movement with the audited lens figures. Nothing here is random,
    // there is no made-up drift, and a still phone holds the picture dead
    // still.

    // Half of the gentle swing (±4°) the baked margin covers before the
    // cover-zoom guard has to step in.
    var KW_SWING=0.07;
    // How far behind the draw the sensor is sampled, in milliseconds — the
    // pipeline delay a real iPhone carries between capture and delivery.
    var KW_DELAY=110;
    // Back-camera anti-shake: slow-path time constant, and the share of fast
    // tremor that still shows through. The front lens has no anti-shake.
    var KW_OIS_TAU=160;
    var KW_OIS_KEEP=0.25;
    // Speed smoothing for the blur and lean shapes, and the sensor's
    // line-by-line readout window the lean comes from.
    var KW_SPEED_TAU=80;
    var KW_READOUT=0.0133;
    var KW_LEAN_MAX=0.05;

    // Angle integrator and delay buffer, fed from the app. Mirrors the app's
    // FrameRigMath.GyroTrack constant for constant; a change must land there
    // as well.
    var kwM={
        buf:[],raw:[],lastT:0,pvY:0,pvP:0,pvR:0,slowY:0,slowP:0,svy:0,svx:0,pvMs:0,keep:-1,dl:KW_DELAY,
        reset:function(){this.buf.length=0;this.raw.length=0;this.pvY=0;this.pvP=0;this.pvR=0;this.slowY=0;this.slowP=0;this.svy=0;this.svx=0;this.pvMs=0;},
        setDelay:function(ms){var v=+ms;if(v>=60&&v<=160)this.dl=v;},
        // `flat` carries ten numbers per reading: t, wx, wy, wz, gx, gy, gz,
        // ax, ay, az — exactly what the sensor produced, in wall-clock
        // milliseconds and radians per second. Nothing is rescaled here.
        feed:function(flat){
            try{
                var n=(flat&&flat.length)||0;
                for(var i=0;i+9<n;i+=10){
                    var t=+flat[i];
                    if(!(t>this.lastT))continue;
                    var dt=this.pvMs>0?(t-this.pvMs)/1000:0.01666667;
                    if(dt<=0)continue;
                    if(dt>0.5){this.reset();dt=0.01666667;}
                    this.pvMs=t;
                    var wx=+flat[i+1],wy=+flat[i+2],wz=+flat[i+3];
                    var yaw=this.pvY+wy*dt,pitch=this.pvP+wx*dt,roll=this.pvR+wz*dt;
                    var a=dt*1000/(KW_OIS_TAU+dt*1000);
                    this.slowY+=(yaw-this.slowY)*a;
                    this.slowP+=(pitch-this.slowP)*a;
                    var oy=this.slowY+(yaw-this.slowY)*this.keep;
                    var op=this.slowP+(pitch-this.slowP)*this.keep;
                    var av=dt/(KW_SPEED_TAU/1000+dt);
                    this.svy+=(wy-this.svy)*av;
                    this.svx+=(wx-this.svx)*av;
                    this.pvY=yaw;this.pvP=pitch;this.pvR=roll;this.lastT=t;
                    this.buf.push({t:t,y:yaw,p:pitch,r:roll,fy:oy,fp:op,vy:this.svy,vx:this.svx});
                    if(this.buf.length>240)this.buf.splice(0,this.buf.length-240);
                    this.raw.push({t:t,wx:wx,wy:wy,wz:wz,gx:+flat[i+4],gy:+flat[i+5],gz:+flat[i+6],ax:+flat[i+7],ay:+flat[i+8],az:+flat[i+9]});
                    if(this.raw.length>12)this.raw.splice(0,this.raw.length-12);
                }
            }catch(e){}
        },
        // Linear interpolation between the two readings around `ms`.
        at:function(ms){
            var b=this.buf;
            if(!b.length)return null;
            if(ms<b[0].t||ms>b[b.length-1].t)return null;
            var lo=0,hi=b.length-1;
            while(hi-lo>1){var mid=(lo+hi)>>1;if(b[mid].t<=ms)lo=mid;else hi=mid;}
            var a=b[lo],c=b[hi];
            if(c.t<=a.t)return a;
            var u=(ms-a.t)/(c.t-a.t);
            return {y:a.y+(c.y-a.y)*u,p:a.p+(c.p-a.p)*u,r:a.r+(c.r-a.r)*u,fy:a.fy+(c.fy-a.fy)*u,fp:a.fp+(c.fp-a.fp)*u,vy:a.vy+(c.vy-a.vy)*u,vx:a.vx+(c.vx-a.vx)*u};
        },
        ready:function(){var b=this.buf;return b.length>1&&(b[b.length-1].t-b[0].t)>=this.dl;}
    };

    // The app pushes fresh readings and its measured delivery delay here. Kept
    // on the state object behind the accessor, so no page-reachable name is
    // added to the window.
    _s.kwFeed=function(flat){kwM.feed(flat);kwPumpEvents();};
    _s.kwSetDelay=function(ms){kwM.setDelay(ms);};
    _s.kwProbe=function(ms){try{return kwProbeRun(ms);}catch(e){return false;}};

    function kwKeepFor(isBack){return isBack?KW_OIS_KEEP:1;}
    function kwSetKeep(isBack){var k=kwKeepFor(isBack);if(k!==kwM.keep){kwM.keep=k;kwM.slowY=0;kwM.slowP=0;}}

    // The audited lens figures. `fb`/`ff` are the sensors' long-side fields of
    // view in degrees, `ex` the exposure time in seconds the blur is weighed
    // with; all three arrive from the app with the rest of the profile.
    function kwLongFov(isBack){
        var s=gs();
        var mf=(s&&s.mf)||{};
        return (isBack?(mf.fb||69.38):(mf.ff||112.62));
    }
    function kwExpo(){
        var s=gs();
        var mf=(s&&s.mf)||{};
        return (mf.ex>0)?mf.ex:0.01666667;
    }

    // The horizontal field of view that belongs to the frame's width: the lens
    // figure is the long side's, and the short side sees a narrower slice by
    // the aspect.
    function kwFovX(longFov,cw,ch){
        var longSide=Math.max(cw,ch),shortSide=Math.min(cw,ch);
        if(!(longFov>0)||!(longSide>0)||!(shortSide>0)||longSide===shortSide)return longFov;
        var ht=Math.tan(longFov*Math.PI/360);
        return 2*Math.atan(ht*shortSide/longSide)*180/Math.PI;
    }

    // Frame pixels per radian of turn on each axis — the whole
    // angle-to-distance story, straight from the lens figure. No scaling.
    function kwPpr(longFov,cw,ch){
        if(!(cw>0)||!(ch>0))return {x:0,y:0};
        var fx=kwFovX(longFov,cw,ch);
        if(!(fx>0))return {x:0,y:0};
        var ht=Math.tan(fx*Math.PI/360);
        var fy=2*Math.atan(ht*ch/cw)*180/Math.PI;
        return {x:cw/(fx*Math.PI/180),y:ch/(fy*Math.PI/180)};
    }

    // The bake margin a gentle swing needs, so ordinary hand movement never
    // uncovers the frame edge.
    function kwBakeZoom(px,py,cw,ch){return 1+2*Math.max(KW_SWING*px/cw,KW_SWING*py/ch);}

    // Rolling-shutter lean from a sideways pan speed, and the fresh-grain
    // amount for a scene's darkness.
    //
    // The grain curve is the sensor model, not a linear fade: photocharge
    // shot noise grows with √L while the read noise under it stays fixed,
    // so relative grain contrast is σ(L)/L — loudest in the deep shadows
    // and mids, quietest in highlights, never fully silent in blacks.
    // FrameRigMath.grainAlphaForLuminance mirrors this constant for constant.
    function kwLean(v){return Math.max(-KW_LEAN_MAX,Math.min(KW_LEAN_MAX,v*KW_READOUT*0.5));}
    function kwGrainAlpha(lum){var L=Math.min(1,Math.max(0,lum));var a=0.02213*Math.sqrt(L+0.001)/(L+0.0889);return Math.min(0.11,Math.max(0.0079,a));}

    // The corner light a real lens loses — natural vignetting by the cos⁴
    // law: at normalised radius r, illuminance falls to (1/(1+r²·tan²θ))²
    // with θ the half angle the field of view covers. Returned halved, so
    // the overlay stays under what a recorded video already carries.
    // FrameRigMath.vignetteMissing mirrors this constant for constant.
    function kwVignetteMissing(longFov,cw,ch){
        if(!(longFov>0)||longFov>=180||!(cw>0)||!(ch>0))return 0;
        var ht=Math.tan(longFov*Math.PI/360);
        var hw=cw/2,hh=ch/2,lh=Math.max(hw,hh);
        var r=Math.sqrt(hw*hw+hh*hh)/lh;
        var f=1/(1+r*r*ht*ht);
        return (1-f*f)*0.5;
    }
    // The cos⁴ falloff at radii through 0→1 — the stops the vignette
    // gradient is drawn through. FrameRigMath.vignetteStops mirrors it.
    function kwVignetteStops(longFov,cw,ch){
        if(!(longFov>0)||longFov>=180||!(cw>0)||!(ch>0))return [0];
        var ht=Math.tan(longFov*Math.PI/360);
        var hw=cw/2,hh=ch/2,lh=Math.max(hw,hh,1);
        var dr=Math.sqrt(hw*hw+hh*hh)/lh;
        var out=[];
        for(var i=0;i<=4;i++){var r=i/4*dr;var f=1/(1+r*r*ht*ht);out.push(1-f*f);}
        return out;
    }
    // Lateral R/B chromatic aberration in the outer 20% of the frame (r > 0.8),
    // growing as (r - 0.8)² and scaled to tan(fov / 2). Mirrors FrameRigMath
    // constant for constant.
    var KW_FRINGE_START=0.8;
    var KW_FRINGE_GAIN=0.042;
    function kwFringeShift(r,longFov){
        if(!(longFov>0)||longFov>=180||!(r>KW_FRINGE_START))return 0;
        var e=Math.min(1,(r-KW_FRINGE_START)/(1-KW_FRINGE_START));
        var ht=Math.tan(longFov*Math.PI/360);
        return e*e*ht*KW_FRINGE_GAIN;
    }
    function kwFringeCornerAlpha(longFov,cw,ch){
        if(!(longFov>0)||longFov>=180||!(cw>0)||!(ch>0))return 0;
        var hw=cw/2,hh=ch/2,lh=Math.max(hw,hh);
        var cr=Math.sqrt(hw*hw+hh*hh)/lh;
        return Math.min(0.085,kwFringeShift(1,longFov)*cr);
    }

    // Average luminance of a baked bitmap, measured once at bake time through
    // a tiny copy, so the grain amount tracks the scene without a per-frame
    // readback.
    function kwMeasureLum(cnv){
        try{
            var t=document.createElement('canvas');
            t.width=16;t.height=12;
            var x=t.getContext('2d');
            x.drawImage(cnv,0,0,16,12);
            var d=x.getImageData(0,0,16,12).data;
            var sum=0;
            for(var i=0;i<d.length;i+=4){sum+=0.2126*d[i]+0.7152*d[i+1]+0.0722*d[i+2];}
            return (sum/(d.length/4))/255;
        }catch(e){return 0.5;}
    }

    // Identifies what the baked bitmap was built for. Switches apply without a
    // reload, so a change of look, lens figure, frame size or zoom rebuilds it.
    function motionSig(s,z,cw,ch,isBack){
        return (s.grain?1:0)+'|'+(s.skin?1:0)+'|'+(isBack?1:0)+'|'+kwLongFov(isBack)+'|'+cw+'x'+ch+'|'+(z||1);
    }

    // The running feed's live zoom for one camera. 1 is the centred cover-fit
    // every still and clip is drawn at, so an untouched feed draws plain.
    function liveZoomFor(isBack){
        var s=gs();
        if(!s)return 1;
        var z=+(isBack?s.lzb:s.lzf);
        return (z>0)?z:1;
    }

    // ---- Prepared copies ---------------------------------------------------
    // Every slot arrives with up to six copies already cut to the frames sites
    // ask for (item.vs: key '1920x1080' -> URL). The copy that fits the canvas
    // is drawn one pixel to one; anything else is served from the nearest
    // shape with a centred cover-fit. FrameVariant.swift carries the same six
    // sizes and the same choice rule; a change here must land there as well.
    function parseVariantKey(k){
        if(typeof k!=='string')return null;
        var at=k.indexOf('x');
        if(at<=0||at>=k.length-1)return null;
        var w=parseInt(k.slice(0,at),10),h=parseInt(k.slice(at+1),10);
        if(!(w>0)||!(h>0))return null;
        return {k:k,w:w,h:h};
    }

    // The URL to draw for one item in a cw x ch canvas: the prepared copy
    // that fits best, or the item's own picture when none is ready yet.
    function pickVariant(item,cw,ch){
        if(!item)return null;
        var vs=item.vs;
        if(!vs||!(cw>0)||!(ch>0))return item.u;
        var exact=vs[cw+'x'+ch];
        if(exact)return exact;
        var a=cw/ch;
        var best=null,bl=0,bc=false,bp=0;
        var keys=Object.keys(vs);
        for(var i=0;i<keys.length;i++){
            var v=parseVariantKey(keys[i]);
            if(!v||!vs[keys[i]])continue;
            var r=(v.w/v.h)/a;
            // Share of the copy a cover-fit into this frame throws away.
            var loss=1-Math.min(r,1/r);
            var covers=(v.w>=cw&&v.h>=ch);
            var px=v.w*v.h;
            var better;
            if(!best)better=true;
            else if(Math.abs(loss-bl)>0.005)better=loss<bl;
            else if(covers!==bc)better=covers;
            // Both cover: the smaller is the sharper one-to-one draw.
            // Neither covers: the larger loses the least on the way up.
            else better=covers?(px<bp):(px>bp);
            if(better){best=vs[keys[i]];bl=loss;bc=covers;bp=px;}
        }
        return best||item.u;
    }

    // The sequence item a running layer was built from, by address first and
    // by slot when the app has since replaced the media behind it.
    function itemForLayer(lay,isBack){
        var s=gs();
        if(!s||!lay)return null;
        var seq=isBack?(s.bseq||[]):(s.fseq||[]);
        for(var i=0;i<seq.length;i++){if(seq[i]&&seq[i].u===lay.src)return seq[i];}
        if(typeof lay.slot==='number'){
            for(var j=0;j<seq.length;j++){if(seq[j]&&seq[j].i===lay.slot)return seq[j];}
        }
        return null;
    }

    // The canvas resamples with the best filter it has, so a copy that is not
    // an exact match still comes down (or up) cleanly rather than aliased.
    function tuneContext(ctx){
        try{ctx.imageSmoothingEnabled=true;}catch(e){}
        try{ctx.imageSmoothingQuality='high';}catch(e2){}
    }

    // Real frame delivery clusters tightly around the camera's own rate, with the
    // occasional late one. A flat spread across a wide band is the one shape
    // hardware never produces, so the gap is drawn from a peak instead and a rare
    // outlier is added on top.
    // ---- Deterministic micro-timing source ---------------------------------
    // Every timing wobble below comes from one seeded stream keyed to the
    // audited hardware, so two identical sessions on the same hardware move
    // through the same sequence of gaps instead of drawing fresh entropy each
    // run. An unseeded stream is itself a tell: the spread is right but the
    // sequence never repeats, and nothing on real hardware behaves that way.
    function tseed(){
        var s=gs();
        if(s._tsd!==undefined)return s._tsd;
        var str='';
        try{str=(s.fp&&s.fp.deviceId)?(''+s.fp.deviceId):'';}catch(_ts){}
        if(!str)str='base';
        var h=2166136261>>>0;
        for(var i=0;i<str.length;i++){h^=str.charCodeAt(i);h=Math.imul(h,16777619)>>>0;}
        s._tsd=h>>>0;
        return s._tsd;
    }
    // One advance of the seeded stream, in 0…1.
    function trnd(){
        var s=gs();
        var a=(s._tst===undefined)?(s._tst=tseed()):s._tst;
        a=(a+0x6D2B79F5)|0;
        s._tst=a;
        var t=Math.imul(a^(a>>>15),1|a);
        t=(t+Math.imul(t^(t>>>7),61|t))^t;
        return ((t^(t>>>14))>>>0)/4294967296;
    }

    function frameGap(interval){
        var s=gs();
        if(!s.jit)return interval;
        // Four uniforms average closer to a bell than three and keep the body
        // of the distribution tight: measured capture sits inside about ±2.4%
        // of nominal, not the ±4.5% a looser band produces.
        var u=(trnd()+trnd()+trnd()+trnd())*0.25;
        var f=1+(u-0.5)*2*0.024;
        // Real delivery runs a shade behind nominal rather than straddling it:
        // a 30 fps track measures ~33.40 ms mean, not an exact 33.333. The bias
        // is what makes a long cadence sample read as hardware.
        f+=0.0021;
        // Roughly one frame in ninety arrives noticeably late, which is what a
        // real pipeline does whenever it has to wait for anything, and about
        // one in nine hundred waits a whole extra interval.
        var r=trnd();
        if(r<0.0011)f+=0.72+trnd()*0.55;
        else if(r<0.012)f+=0.09+trnd()*0.21;
        return interval*f;
    }

    // A plausible starting jitter estimate for this hardware, in seconds.
    // A fixed constant in every session is a fingerprint; real estimates start
    // somewhere in the low single-digit milliseconds and settle from there.
    function seedJitter(){
        return Number((0.0031+trnd()*0.0027).toFixed(4));
    }

    // Brightness and warmth as a camera's own metering really behaves: always
    // drifting, never settling on one number. Returns null when the switch is
    // off, which leaves the wipe exactly the clear it has always been.
    // Smooth value noise: random but continuous, so drift never loops.
    function hnoise(sd,i){var x=Math.sin(i*127.1+sd*311.7)*43758.5453;return (x-Math.floor(x))*2-1;}
    function vnoise(sd,x){var i=Math.floor(x),f=x-i,u=f*f*(3-2*f);return hnoise(sd,i)*(1-u)+hnoise(sd,i+1)*u;}
    function layered(sd,t,a,b,c){return vnoise(sd,t*a)*0.6+vnoise(sd+3,t*b)*0.3+vnoise(sd+7,t*c)*0.1;}

    function exposureAt(t,rig){
        var s=gs();
        if(!s.expo)return null;
        // Eased down with everything else when frames start costing too much, so
        // this can never be the thing that ruins a feed.
        var g=(rig&&rig.ease!==undefined)?rig.ease:1;
        if(!(g>0))return null;
        // Two slow waves at unrelated speeds, so it never reads as a loop.
        var esd=(rig&&rig.sd)?rig.sd:0;
        var b=vnoise(esd+83,t*0.000181)*0.6+vnoise(esd+89,t*0.000437)*0.4;
        var w=vnoise(esd+97,t*0.000149)*0.6+vnoise(esd+101,t*0.000353)*0.4;
        var hunt=0;
        if(rig&&rig.reAt>=0){
            // A hand-over points the feed at something new, so it meters again:
            // one overshoot, a settle, then back to the slow drift.
            var p=(t-rig.reAt)/900;
            if(p<0)p=0;
            if(p<1){hunt=Math.sin(p*Math.PI*1.5)*(1-p)*(1-p);}
            else{rig.reAt=-1;}
        }
        var lift=(b*0.018+hunt*0.05)*g;
        var warm=w*0.013*g;
        var r,gg,bb;
        if(lift>=0){r=255;gg=249;bb=240;}
        else{r=9;gg=11;bb=17;}
        r=r+warm*90;bb=bb-warm*90;
        if(r<0)r=0;else if(r>255)r=255;
        if(bb<0)bb=0;else if(bb>255)bb=255;
        return {lift:lift,css:'rgb('+(r|0)+','+(gg|0)+','+(bb|0)+')'};
    }

    // Box–Muller: the photoelectric noise a sensor adds is Gaussian, not
    // uniform — a uniform tile reads as sand, a Gaussian one as grain.
    function gauss(){
        var u=0,v=0;
        while(u===0)u=Math.random();
        while(v===0)v=Math.random();
        return Math.sqrt(-2*Math.log(u))*Math.cos(2*Math.PI*v);
    }
    // A seeded uniform generator, so the fixed pattern stays fixed.
    function prng(sd){
        var a=(sd*10000)|0;
        return function(){
            a|=0;a=(a+0x6D2B79F5)|0;
            var t=Math.imul(a^(a>>>15),1|a);
            t=(t+Math.imul(t^(t>>>7),61|t))^t;
            return ((t^(t>>>14))>>>0)/4294967296;
        };
    }
    function makeNoiseTile(size){
        var c=document.createElement('canvas');
        c.width=size;c.height=size;
        var x=c.getContext('2d');
        var id=x.createImageData(size,size);
        var d=id.data;
        for(var i=0;i<d.length;i+=4){
            // σ≈0.18 in 0…1 — the temporal shot noise, clipped at full well.
            var v=128+gauss()*46;
            if(v<1)v=1;else if(v>254)v=254;
            d[i]=v;d[i+1]=v;d[i+2]=v;d[i+3]=255;
        }
        x.putImageData(id,0,0);
        return c;
    }
    // Fixed-pattern noise: the per-photosite gain differences a sensor's
    // own rows and columns carry. Drawn from the rig's seed so it is STATIC
    // for the rig's life — real FPN never re-rolls frame to frame.
    function makeFPNTile(size,sd){
        var rnd=prng(sd);
        var c=document.createElement('canvas');
        c.width=size;c.height=size;
        var x=c.getContext('2d');
        var id=x.createImageData(size,size);
        var d=id.data;
        // Seeded Gaussians, σ≈0.06 — about a third of the temporal σ.
        var spare=null;
        function sg(){
            if(spare!==null){var s2=spare;spare=null;return s2;}
            var u=0,v=0;
            while(u===0)u=rnd();
            while(v===0)v=rnd();
            var m=Math.sqrt(-2*Math.log(u))*Math.cos(2*Math.PI*v);
            spare=Math.sqrt(-2*Math.log(u))*Math.sin(2*Math.PI*v);
            return m;
        }
        for(var i=0;i<d.length;i+=4){
            var v=128+sg()*22;
            if(v<1)v=1;else if(v>254)v=254;
            d[i]=v;d[i+1]=v;d[i+2]=v;d[i+3]=255;
        }
        x.putImageData(id,0,0);
        return c;
    }
    // The lens's own static corner shading, baked once per rig: a radial
    // gradient walked through the cos⁴ stops of this lens's field of view.
    function makeVignetteTile(cw,ch,isBack){
        var stops=kwVignetteStops(kwLongFov(isBack),cw,ch);
        var missing=kwVignetteMissing(kwLongFov(isBack),cw,ch);
        if(!(missing>0.01))return null;
        var c=document.createElement('canvas');
        c.width=cw;c.height=ch;
        var x=c.getContext('2d');
        var r=Math.sqrt(cw*cw+ch*ch)/2;
        var g=x.createRadialGradient(cw/2,ch/2,0,cw/2,ch/2,r);
        for(var i=0;i<=4;i++){
            var a=stops[i]*0.5;
            g.addColorStop(i/4,'rgba(0,0,0,'+a.toFixed(4)+')');
        }
        x.fillStyle=g;
        x.fillRect(0,0,cw,ch);
        return c;
    }
    // Faint red/blue lateral chromatic aberration in the outer 20% of the
    // frame (r > 0.8), completely transparent across the inner 80%.
    function makeFringeTile(cw,ch,isBack){
        var fa=kwFringeCornerAlpha(kwLongFov(isBack),cw,ch);
        if(!(fa>0.002))return null;
        var c=document.createElement('canvas');
        c.width=cw;c.height=ch;
        var x=c.getContext('2d');
        var r=Math.sqrt(cw*cw+ch*ch)/2;
        var g=x.createRadialGradient(cw/2,ch/2,r*KW_FRINGE_START,cw/2,ch/2,r);
        var blueA=(fa*0.65).toFixed(4);
        var redA=fa.toFixed(4);
        g.addColorStop(0,'rgba(0,0,0,0)');
        g.addColorStop(0.45,'rgba(36,110,255,'+blueA+')');
        g.addColorStop(1,'rgba(255,48,64,'+redA+')');
        x.fillStyle=g;
        x.fillRect(0,0,cw,ch);
        return c;
    }

    // Bakes the source, and any one-off look, into a bitmap at draw size,
    // sized to the margin the lens maths says a gentle swing needs. Per frame
    // the loop then does one wipe and one blit of this already-sized bitmap.
    function makeMotionRig(img,cw,ch,z,isBack){
        var s=gs();
        kwSetKeep(isBack);
        var ppr=kwPpr(kwLongFov(isBack),cw,ch);
        var zoom=kwBakeZoom(ppr.x,ppr.y,cw,ch);
        var bw=Math.max(2,Math.round(cw*zoom));
        var bh=Math.max(2,Math.round(ch*zoom));
        var rig={
            t0:nowMs(),sd:Math.random()*1000,
            bmp:null,bw:bw,bh:bh,ease:1,cost:0,frozenDrawn:false,
            // A real camera meters the moment it opens, so the settle runs once
            // at the start too, not only after a hand-over.
            reAt:0,
            isBack:!!isBack,keep:kwM.keep,pprx:ppr.x,ppry:ppr.y,bz:zoom,lum:0.5,
            delay:kwM.dl,tiles:null,tile:0,
            sig:motionSig(s,z,cw,ch,isBack)
        };
        try{
            var b=document.createElement('canvas');
            b.width=bw;b.height=bh;
            var bx=b.getContext('2d');
            var iw=img.naturalWidth||img.width||bw;
            var ih=img.naturalHeight||img.height||bh;
            var sc=Math.max(bw/iw,bh/ih)*((z>0)?z:1);
            var dw=iw*sc,dh=ih*sc;
            var x=(bw-dw)*0.5,y=(bh-dh)*0.5;
            tuneContext(bx);
            // Below the fit the picture no longer covers the bake, so the
            // bitmap is wiped first rather than left with uninitialised edges.
            if(z<1){bx.fillStyle='#000';bx.fillRect(0,0,bw,bh);}
            bx.drawImage(img,x,y,dw,dh);
            rig.bx=bx;rig.ix=x;rig.iy=y;rig.idw=dw;rig.idh=dh;rig.z=z;
            // The natural size this framing was derived from. The live redraw
            // re-checks it every frame, so a stream that changes shape under
            // the rig is re-framed instead of squashed into a stale rect.
            rig.iw=iw;rig.ih=ih;
            if(s.skin){
                try{
                    var g=bx.createRadialGradient(bw*0.5,bh*0.42,Math.min(bw,bh)*0.08,bw*0.5,bh*0.52,Math.max(bw,bh)*0.78);
                    g.addColorStop(0,'rgba(255,228,201,0.15)');
                    g.addColorStop(0.55,'rgba(255,214,188,0.05)');
                    g.addColorStop(1,'rgba(20,15,24,0.20)');
                    bx.save();
                    bx.globalCompositeOperation='soft-light';
                    bx.fillStyle=g;
                    bx.fillRect(0,0,bw,bh);
                    bx.restore();
                }catch(e){}
            }
            // Grain is no longer baked in: it is laid on fresh every frame, so
            // it never repeats the way a fixed overlay would. The fixed-pattern
            // and the lens vignette ARE static — a sensor's per-photosite gain
            // and a lens's corner shading do not re-roll — so each is built
            // once per rig, from the rig's own seed.
            if(s.grain){
                try{
                    rig.tiles=[makeNoiseTile(96),makeNoiseTile(96),makeNoiseTile(96)];
                    rig.fpn=makeFPNTile(96,rig.sd||7);
                    rig.vig=makeVignetteTile(cw,ch,isBack);
                    rig.fringe=makeFringeTile(cw,ch,isBack);
                }catch(e2){rig.tiles=null;rig.fpn=null;rig.vig=null;rig.fringe=null;}
            }
            rig.bmp=b;
            rig.lum=kwMeasureLum(b);
        }catch(e){rig.bmp=null;}
        return rig;
    }

    // One wipe, one blit, moved by the phone's real motion.
    //
    // `o` carries a handover fade's opacity, travel (dx/dy) and the zoom that
    // keeps that travel covered. The live zoom is already baked into the rig
    // bitmap; on the no-bitmap fallback it is carried in dw/dh.
    //
    // FrameRigMath.swift mirrors the real-motion maths here constant for
    // constant; a change here must land there as well.
    function drawMotionFrame(rig,ctx,img,cw,ch,dw,dh,o){
        var s=gs();
        var al=(o&&o.alpha!==undefined)?o.alpha:1;
        var ox=o?(o.dx||0):0;
        var oy=o?(o.dy||0):0;
        var cx=o?(o.cx||0):0;
        var cy=o?(o.cy||0):0;
        var oz=o?(o.zoom||1):1;
        if(!rig||!rig.bmp){
            if(o&&o.clear)ctx.clearRect(0,0,cw,ch);
            var pw=dw*oz,ph=dh*oz;
            if(al!==1){ctx.save();ctx.globalAlpha=al;}
            ctx.drawImage(img,(cw-pw)*0.5+ox+cx,(ch-ph)*0.5+oy+cy,pw,ph);
            if(al!==1)ctx.restore();
            return 0;
        }
        var began=nowMs();
        var t=began-rig.t0;
        if(rig.live&&rig.bx&&img){
            try{
                // Re-derive the framing if the picture under the rig changed
                // shape (the frame hand-off swaps this <img> to a portrait
                // stream). One cover-fit recomputed from the real size keeps
                // every frame inside the bake, never stretched.
                var niw=img.naturalWidth||img.width||rig.iw,nih=img.naturalHeight||img.height||rig.ih;
                if(niw&&nih&&(niw!==rig.iw||nih!==rig.ih)){
                    rig.iw=niw;rig.ih=nih;
                    var nsc=Math.max(rig.bw/niw,rig.bh/nih)*((rig.z>0)?rig.z:1);
                    rig.idw=niw*nsc;rig.idh=nih*nsc;
                    rig.ix=(rig.bw-rig.idw)*0.5;rig.iy=(rig.bh-rig.idh)*0.5;
                }
                if(rig.z<1){rig.bx.fillStyle='#000';rig.bx.fillRect(0,0,rig.bw,rig.bh);}
                rig.bx.drawImage(img,rig.ix,rig.iy,rig.idw,rig.idh);
            }catch(e){}
        }

        // The sensor sample is taken one delivery delay behind the draw, the
        // lag a captured frame carries. Until the buffer covers that delay the
        // frame holds still, exactly as a feed just opening does — and a phone
        // lying still samples to zero, so the picture is dead still.
        var dx=0,dy=0,rot=0,lean=0,bl=0,mvx=0,mvy=0;
        var mo=(!s.frz&&kwM.ready())?kwM.at(began-rig.delay):null;
        if(mo){
            var yaw=(rig.keep<1)?mo.fy:mo.y;
            var pitch=(rig.keep<1)?mo.fp:mo.p;
            // Angles to pixels, straight from the lens: no easing, no scaling.
            dx=yaw*rig.pprx;
            dy=pitch*rig.ppry;
            rot=-mo.r;
            mvy=mo.vy;mvx=mo.vx;
            var vxPx=mvy*rig.pprx,vyPx=mvx*rig.ppry;
            var speed=Math.sqrt(vxPx*vxPx+vyPx*vyPx);
            bl=Math.min(Math.max(cw,ch)*0.12,speed*kwExpo());
            lean=kwLean(mvy);
        }

        // Wipe first so a border can never keep the previous frame, then move
        // the picture with one even scale. No squeeze, ever.
        //
        // The wipe doubles as the exposure drift: filling it with the drift
        // colour instead of clearing it is the same single operation, and the
        // blit below carries the amount as its own opacity. So brightness and
        // warmth breathe for nothing -- no per-frame filter, no second pass.
        var lift=0;
        if(!o||o.clear){
            var ex=exposureAt(t,rig);
            if(ex){
                lift=ex.lift;
                ctx.fillStyle=ex.css;
                ctx.fillRect(0,0,cw,ch);
            }else{
                ctx.clearRect(0,0,cw,ch);
            }
        }
        ctx.save();
        var alEff=lift?al*(1-(lift<0?-lift:lift)):al;
        if(alEff!==1)ctx.globalAlpha=alEff;
        ctx.translate(cw*0.5+ox,ch*0.5+oy);
        if(rot)ctx.rotate(rot);
        if(lean)ctx.transform(1,0,lean,1,0,0);
        var evenScale=rig.bz*oz;
        if(evenScale!==1)ctx.scale(evenScale,evenScale);
        if(bl>0.5){
            // Motion blur: a three-tap smear along the direction the scene is
            // travelling, as wide as one exposure at this turning speed.
            var sp2=Math.sqrt(mvy*mvy+mvx*mvx);
            var ux=sp2>1e-9?(mvy*rig.pprx)/sp2:0;
            var uy=sp2>1e-9?(mvx*rig.ppry)/sp2:0;
            var half=bl*0.5;
            ctx.globalAlpha=alEff*0.35;
            ctx.drawImage(rig.bmp,-rig.bw*0.5-ux*half,-rig.bh*0.5-uy*half,rig.bw,rig.bh);
            ctx.globalAlpha=alEff*0.35;
            ctx.drawImage(rig.bmp,-rig.bw*0.5+ux*half,-rig.bh*0.5+uy*half,rig.bw,rig.bh);
            ctx.globalAlpha=alEff;
            ctx.drawImage(rig.bmp,-rig.bw*0.5,-rig.bh*0.5,rig.bw,rig.bh);
        }else{
            ctx.drawImage(rig.bmp,-rig.bw*0.5,-rig.bh*0.5,rig.bw,rig.bh);
        }
        ctx.restore();

        // The lens's corner shading first: static, frame-sized, so it sits
        // under the grain exactly as the optics sit under the sensor.
        if(s.grain&&rig.vig){
            try{
                ctx.save();
                ctx.globalAlpha=al;
                ctx.drawImage(rig.vig,0,0,cw,ch);
                if(rig.fringe){
                    ctx.globalCompositeOperation='screen';
                    ctx.drawImage(rig.fringe,0,0,cw,ch);
                }
                ctx.restore();
            }catch(e5){}
        }

        // Fresh grain on every frame: a Gaussian tile at a random offset, in
        // the amount the sensor model answers for the scene's darkness, over
        // the rig's own static fixed-pattern tile — which holds its offset,
        // because per-photosite gain does not move.
        if(s.grain&&rig.tiles&&rig.tiles.length){
            try{
                if(rig.fpn){
                    var fp=ctx.createPattern(rig.fpn,'repeat');
                    if(fp){
                        ctx.save();
                        ctx.globalCompositeOperation='overlay';
                        ctx.globalAlpha=al*kwGrainAlpha(rig.lum)*0.35;
                        ctx.fillStyle=fp;
                        ctx.fillRect(0,0,cw,ch);
                        ctx.restore();
                    }
                }
                var pat=ctx.createPattern(rig.tiles[(Math.random()*rig.tiles.length)|0],'repeat');
                if(pat){
                    var gxp=(Math.random()*96)|0,gyp=(Math.random()*96)|0;
                    ctx.save();
                    ctx.globalCompositeOperation='overlay';
                    ctx.globalAlpha=al*kwGrainAlpha(rig.lum);
                    ctx.translate(gxp,gyp);
                    ctx.fillStyle=pat;
                    ctx.fillRect(-gxp,-gyp,cw,ch);
                    ctx.restore();
                }
            }catch(e){}
        }

        var spent=nowMs()-began;
        rig.cost=rig.cost?(rig.cost*0.85+spent*0.15):spent;
        return rig.cost;
    }

    // Diagnostics-only Motion Match probe. Measures how far the delivered
    // canvas shifts frame to frame — the same measure the app runs on the
    // real camera — for a bounded window when the app asks, then posts its
    // numbers once and removes itself. It touches nothing else.
    function kwProbeRun(ms){
        var s=gs();
        if(!s||!s._c)return false;
        if(s._prb)return false;
        var W=64,H=48;
        var c=document.createElement('canvas');
        c.width=W;c.height=H;
        var cx=null;
        try{cx=c.getContext('2d',{willReadFrequently:true});}catch(e){}
        if(!cx)cx=c.getContext('2d');
        if(!cx)return false;
        var prev=null,samples=[];
        s._prb=setInterval(function(){
            try{
                cx.drawImage(s._c,0,0,W,H);
                var d=cx.getImageData(0,0,W,H).data;
                var g=new Float64Array(W*H);
                for(var i=0,j=0;i<g.length;i++,j+=4){g[i]=d[j]*0.299+d[j+1]*0.587+d[j+2]*0.114;}
                if(prev){
                    var sh=kwProbeShift(prev,g,W,H);
                    samples.push([Date.now(),sh[0],sh[1]]);
                }
                prev=g;
            }catch(e){}
        },33);
        setTimeout(function(){
            try{
                if(s._prb){clearInterval(s._prb);s._prb=null;}
                postStatus({probe:samples,w:(s._c&&s._c.width)||0});
            }catch(e){}
        },ms);
        return true;
    }
    function kwProbeShift(a,b,w,h){
        var r=6,bd=Infinity,bx=0,by=0;
        for(var dy=-r;dy<=r;dy++){
            for(var dx=-r;dx<=r;dx++){
                var sc=0,x0=Math.max(0,-dx),x1=Math.min(w,w-dx),y0=Math.max(0,-dy),y1=Math.min(h,h-dy);
                for(var y=y0;y<y1;y++){
                    var ia=y*w,ib=(y+dy)*w+dx;
                    for(var x=x0;x<x1;x++){
                        var d0=a[ia+x]-b[ib+x];
                        sc+=d0<0?-d0:d0;
                    }
                }
                if(sc<bd){bd=sc;bx=dx;by=dy;}
            }
        }
        return [bx,by];
    }

    function initCanvas(facing){
        var s=gs();
        var isBack=(facing==='environment');
        var p=isBack?(s.bp||s.fp||{}):(s.fp||{});
        var w=(p&&p.width)?p.width:1280;
        var h=(p&&p.height)?p.height:720;
        // The picture is made at exactly the size the track will report.
        var rq=s._req;
        if(rq&&rq.facing===(isBack?'environment':'user')&&rq.w>0&&rq.h>0){
            w=rq.w;h=rq.h;
        }
        var ck=isBack?'_cb':'_cf';
        var xk=isBack?'_xb':'_xf';
        if(!s[ck]){
            s[ck]=document.createElement('canvas');
            s[ck].width=w;
            s[ck].height=h;
            s[xk]=s[ck].getContext('2d');
            tuneContext(s[xk]);
        } else if(s[ck].width!==w||s[ck].height!==h){
            // Keep the frame that is already on screen. Resizing clears the
            // canvas, so the previous pixels are copied back until the new
            // layer paints.
            var prev=document.createElement('canvas');
            prev.width=s[ck].width;prev.height=s[ck].height;
            try{prev.getContext('2d').drawImage(s[ck],0,0);}catch(ePrev){}
            s[ck].width=w;
            s[ck].height=h;
            tuneContext(s[xk]);
            try{s[xk].drawImage(prev,0,0,w,h);}catch(eBlit){}
        }
        s._c=s[ck];
        s._x=s[xk];
    }

    function cleanup(){
        var s=gs();
        s._streamGen=(s._streamGen||0)+1;
        s._genTracks=0;
        // Leave the draw loop, clip, and audio context running until the
        // replacement feed is handed to the page.
        if(s._prb){clearInterval(s._prb);s._prb=null;}
        // The warm relay pair goes down with everything else and is rebuilt
        // right away, so connections only ever appear outside a camera open.
        if(s._pcP){try{s._pcP.close();}catch(e){}s._pcP=null;}
        if(s._pcQ){try{s._pcQ.close();}catch(e){}s._pcQ=null;}
        s._pcRt=null;
        if(s._pcPt){try{s._pcPt.stop();}catch(e){}s._pcPt=null;}
        if(s._pcPiv){clearInterval(s._pcPiv);s._pcPiv=null;}
        try{prewarmPair();}catch(e){}
        // The live layer, clip, audio context, and page tracks stay up until
        // the replacement feed is handed over. The open path releases them.
        s._st=null;
    }

    function paintHeldFrame(ctx,cnv){
        var s=gs();
        if(!s||!s._heldFrame||!ctx||!cnv)return;
        try{ctx.drawImage(s._heldFrame,0,0,cnv.width,cnv.height);}catch(eHold){}
        s._heldFrame=null;
    }

    // A reopen paints the next feed on its own canvas. The canvas the page is
    // still capturing stays untouched until that new stream is handed over.
    function makeFeedCanvas(facing){
        var s=gs();
        var isBack=(facing==='environment');
        var p=isBack?(s.bp||s.fp||{}):(s.fp||{});
        var w=(p&&p.width)?p.width:1280;
        var h=(p&&p.height)?p.height:720;
        var rq=s&&s._req;
        if(rq&&rq.facing===(isBack?'environment':'user')&&rq.w>0&&rq.h>0){
            w=rq.w;h=rq.h;
        }
        var cnv=document.createElement('canvas');
        cnv.width=w;cnv.height=h;
        var ctx=cnv.getContext('2d');
        tuneContext(ctx);
        paintHeldFrame(ctx,cnv);
        return {cnv:cnv,ctx:ctx};
    }

    function safariVideoLabel(isEnv){return isEnv?'Back Camera':'Front Camera';}
    function safariMicLabel(){return 'iPhone Microphone';}

    function forceTrackLabel(track,label){
        try{
            Object.defineProperty(track,'label',{configurable:true,enumerable:true,get:maskNative(function(){return label;},'get label')});
        }catch(e){
            try{track.label=label;}catch(e2){}
        }
    }

    function advanceSeq(isBack){
        var s=gs();
        var seq=isBack?(s.bseq||[]):(s.fseq||[]);
        if(!seq||seq.length<=1){
            if(s.onepass)reportPass(isBack,true);
            return;
        }
        if(s.onepass){
            var idx=isBack?(s.bi||0):(s.fi||0);
            if(idx+1>=seq.length){
                reportPass(isBack,true);
                return;
            }
            if(isBack)s.bi=idx+1; else s.fi=idx+1;
            reportQueue();
            reportPass(isBack,false);
            return;
        }
        if(isBack){s.bi=((s.bi||0)+1)%seq.length;}
        else{s.fi=((s.fi||0)+1)%seq.length;}
        // The page owns the position, so tell the app which item is next now.
        reportQueue();
    }

    function currentSeqItem(isBack){
        var s=gs();
        var seq=isBack?(s.bseq||[]):(s.fseq||[]);
        if(seq&&seq.length){
            var idx=isBack?(s.bi||0):(s.fi||0);
            if(idx<0||idx>=seq.length)idx=0;
            return seq[idx];
        }
        return null;
    }

    function hasAnyMedia(s){
        if(!s)return false;
        if(s.is||s.vs||s.fis||s.fvs||s.bis||s.bvs)return true;
        if(s.fseq&&s.fseq.length)return true;
        if(s.bseq&&s.bseq.length)return true;
        return false;
    }

    // Reports the feed ending so the live indicator cannot stay lit after a site
    // is done with the camera. Inert unless status reporting is switched on.
    function watchTrackEnd(track){
        try{
            var s=gs();
            if(!s||!s.rep||!track)return;
            if(!firstTouch(track))return;
            var myGen=s._streamGen||0;
            s._genTracks=(s._genTracks||0)+1;
            var done=false;
            var fire=function(){
                if(done)return;
                done=true;
                var st=gs();
                if(!st||(st._streamGen||0)!==myGen)return;
                st._genTracks=Math.max(0,(st._genTracks||1)-1);
                if(st._genTracks===0){
                    reportStatus('',false);
                }
            };
            try{track.addEventListener('ended',fire);}catch(e){}
            // Always watch from the shared prototype so the track instance
            // carries zero own properties.
            ensureTrackProto();
            trackInfo(track).onstop=fire;
        }catch(e){}
    }

    function patchTrack(stream,requestedFacing){
        try{
            var tracks=stream.getVideoTracks();
            if(tracks.length>0){
                var track=tracks[0];
                var s=gs();
                watchTrackEnd(track);
                var isEnv=(requestedFacing==='environment');
                var p=isEnv?(s.bp||s.fp||{}):(s.fp||{});
                var devId=p.deviceId||expandId(isEnv?'f1b5e02c':'e88c4ec8','device');
                var grpId=p.groupId||expandId(isEnv?'f1b5e02c':'e88c4ec8','group');
                var w=p.width||1280;
                var h=p.height||720;
                var fps=p.frameRate||30;
                var fm=requestedFacing||p.facingMode||'user';
                var ar=p.aspectRatio||(w/h);
                // With the ladder on, the track reports the size the request
                // really resolved to, and the picture is made at that same size,
                // so getSettings and videoWidth can never disagree.
                var cam=null;
                var rq=s._req;
                if(rq&&rq.facing===(isEnv?'environment':'user')){
                    if(rq.w>0)w=rq.w;
                    if(rq.h>0)h=rq.h;
                    if(rq.fps>0)fps=rq.fps;
                    ar=w/h;
                    cam=rq.cam||null;
                }
                if(cam){
                    devId=cam.deviceId;
                    grpId=cam.groupId;
                    fm=cam.facing||fm;
                }
                var lbl=cam?cam.label:safariVideoLabel(isEnv);

                // Rebuilt in the order the engine itself fills these in.
                // Appending ours to whatever the canvas feed happened to carry
                // would put them in an order no real feed uses, and key order is
                // readable on its own.
                var buildSettings=function(base){
                    // Exactly the eleven keys a real engine's getSettings()
                    // answers, in the order it fills them in. Nothing is
                    // carried over from the canvas feed's own answer — a
                    // settings dictionary carrying a key no camera track ever
                    // reported is a tell on its own.
                    var out={};
                    out.aspectRatio=ar;
                    out.backgroundBlur=false;
                    out.deviceId=devId;
                    out.facingMode=fm;
                    out.frameRate=fps;
                    out.groupId=grpId;
                    out.height=h;
                    out.powerEfficient=false;
                    if(isEnv||(cam&&cam.torch))out.torch=false;
                    if(!cam||!cam.wb||cam.wb.length){
                        var wbMode='continuous';
                        if(cam&&cam.wb&&cam.wb.length&&cam.wb.indexOf('continuous')<0)wbMode=cam.wb[0];
                        out.whiteBalanceMode=wbMode;
                    }
                    out.width=w;
                    out.zoom=isEnv?(s.lzb||1):(s.lzf||1);
                    return out;
                };
                var buildCaps=function(base){
                    // Key order and values follow the stock Safari capture.
                    // Canvas-only keys such as resizeMode are not copied in.
                    var out={};
                    var maxW=(cam&&cam.nat)?cam.nat[0]:(p.maxWidth||w);
                    var maxH=(cam&&cam.nat)?cam.nat[1]:(p.maxHeight||h);
                    out.aspectRatio={min:(cam&&cam.arMin>0)?cam.arMin:0.00033068783068783067,max:4032};
                    out.backgroundBlur=[false];
                    out.deviceId=devId;
                    out.facingMode=cam?[cam.facing]:(p.capFacingModes||[fm]);
                    if(cam&&cam.focusMin>0)out.focusDistance={min:cam.focusMin};
                    out.frameRate={min:1,max:(cam&&cam.rates&&cam.rates.length)?cam.rates[cam.rates.length-1]:(p.maxFrameRate||fps)};
                    out.groupId=grpId;
                    out.height={min:1,max:maxH};
                    out.powerEfficient=(cam&&cam.pe&&cam.pe.length)?cam.pe.slice():[false];
                    if(cam&&cam.torch)out.torch=true;
                    if(!cam||!cam.wb||cam.wb.length)out.whiteBalanceMode=(cam&&cam.wb&&cam.wb.length)?cam.wb.slice():['manual','continuous'];
                    out.width={min:1,max:maxW};
                    if(cam)out.zoom={min:cam.minZoom,max:cam.maxZoom};
                    return out;
                };

                // A site re-asking for a size on the running feed gets what a
                // real camera gives: the same track, reconfigured. The ask is
                // checked against the camera exactly as a fresh request is,
                // the frame is resized in place and the settings follow it.
                var applyLive=function(c){
                    try{
                        if(c===null||c===undefined||typeof c!=='object')return Promise.resolve();
                        var bad=capabilityReject(c);
                        if(bad)return Promise.reject(makeOverconstrained(bad));
                        var nw=w,nh=h,nf=fps;
                        var asksSize=(reqNum(c.width)>0||reqNum(c.height)>0||reqNum(c.aspectRatio)>0);
                        if(cam){
                            var m=resolveMode(cam,c);
                            if(asksSize){nw=m.w;nh=m.h;}
                            if(reqNum(c.frameRate)>0)nf=m.fps;
                        }else{
                            var rw=reqNum(c.width),rh=reqNum(c.height),rf=reqNum(c.frameRate);
                            var rar=reqNum(c.aspectRatio);
                            if(rw>0&&rh>0){nw=Math.round(rw);nh=Math.round(rh);}
                            else if(rw>0){nw=Math.round(rw);nh=Math.round(rw/(rar>0?rar:(w/h)));}
                            else if(rh>0){nh=Math.round(rh);nw=Math.round(rh*(rar>0?rar:(w/h)));}
                            else if(rar>0){nh=h;nw=Math.round(h*rar);}
                            if(rf>0)nf=Math.round(rf);
                        }
                        var st=gs();
                        var rz=reqNum(c.zoom);
                        if(!(rz>0)&&Array.isArray(c.advanced)){
                            for(var ai=0;ai<c.advanced.length;ai++){
                                var az=reqNum(c.advanced[ai]&&c.advanced[ai].zoom);
                                if(az>0){rz=az;break;}
                            }
                        }
                        if(rz>0&&st){
                            var minZ=(cam&&cam.minZoom>0)?cam.minZoom:1;
                            var maxZ=(cam&&cam.maxZoom>=minZ)?cam.maxZoom:10;
                            var cz=Math.min(maxZ,Math.max(minZ,rz));
                            if(isEnv)st.lzb=cz;else st.lzf=cz;
                        }
                        if(ti)ti.constraints=c;
                        if( !(nw>0)||!(nh>0) )return Promise.resolve();
                        w=nw;h=nh;ar=w/h;
                        if(nf>0)fps=nf;
                        if(st&&st._req&&st._req.facing===(isEnv?'environment':'user')){
                            st._req.w=w;st._req.h=h;if(nf>0)st._req.fps=fps;
                        }
                        try{resizeLive(w,h);}catch(e3){}
                        return Promise.resolve();
                    }catch(e){return Promise.resolve();}
                };

                // Always place track metadata on the shared prototype WeakMap
                // so `Object.getOwnPropertyNames(track)` stays empty (`[]`).
                ensureTrackProto();
                var ti=trackInfo(track);
                ti.label=lbl;
                ti.settings=buildSettings;
                ti.caps=buildCaps;
                ti.apply=applyLive;
                ti.constraints={};
                ti.muted=false;
                ti.facing=fm;
                ti.maxW=cam?cam.nat[0]:(p.maxWidth||4032);
                ti.maxH=cam?cam.nat[1]:(p.maxHeight||3024);
                ti.hasTorch=!!(cam&&cam.torch);
                ensureUuidId(track);
            }
        }catch(e){}
        return stream;
    }

    function patchAudioTrack(stream){
        try{
            var s=gs();
            var mp=s.mp||{};
            // The audited input: its own identity, and only the GROUP shared with
            // the camera it sits beside. Sharing an identity is what no real
            // device does.
            var am=s.auditMic||null;
            var tracks=stream.getAudioTracks();
            if(tracks.length>0){
                var track=tracks[0];
                ensureTrackProto();
                var ati=trackInfo(track);
                if(am){
                    ati.label=am.label||safariMicLabel();
                    ati.settings=function(base){
                        var out={};
                        out.sampleRate=am.sampleRate||48000;
                        out.sampleSize=am.sampleSize||16;
                        out.channelCount=am.channelCount||1;
                        out.deviceId=am.deviceId;
                        out.groupId=am.groupId;
                        out.echoCancellation=!!am.echoCancellation;
                        out.autoGainControl=!!am.autoGainControl;
                        out.noiseSuppression=!!am.noiseSuppression;
                        out.latency=(typeof am.latency==='number')?am.latency:0;
                        try{
                            var ks=Object.keys(base||{});
                            for(var i=0;i<ks.length;i++){
                                if(!(ks[i] in out))out[ks[i]]=base[ks[i]];
                            }
                        }catch(e){}
                        return out;
                    };
                    // The same facts as ranges, so getCapabilities and
                    // getSettings never disagree with each other.
                    ati.caps=function(base){
                        var out={};
                        var lat=(typeof am.latency==='number')?am.latency:0;
                        var sr=am.sampleRate||48000;
                        var ss=am.sampleSize||16;
                        var cc=am.channelCount||1;
                        out.sampleRate={min:sr,max:sr};
                        out.sampleSize={min:ss,max:ss};
                        out.channelCount={min:cc,max:cc};
                        out.latency={min:lat,max:lat};
                        out.echoCancellation=[!!am.echoCancellation];
                        out.autoGainControl=[!!am.autoGainControl];
                        out.noiseSuppression=[!!am.noiseSuppression];
                        out.deviceId=am.deviceId;
                        out.groupId=am.groupId;
                        try{
                            var ks=Object.keys(base||{});
                            for(var i=0;i<ks.length;i++){
                                if(!(ks[i] in out))out[ks[i]]=base[ks[i]];
                            }
                        }catch(e){}
                        return out;
                    };
                    ensureUuidId(track);
                    return stream;
                }
                ati.label=safariMicLabel();
                ati.settings=function(base){
                    var out=Object.assign({},base||{});
                    out.deviceId=mp.deviceId||out.deviceId||'default';
                    out.groupId=mp.groupId||out.groupId||'';
                    out.sampleRate=mp.sampleRate||out.sampleRate||44100;
                    out.channelCount=mp.channelCount||out.channelCount||1;
                    return out;
                };
                ensureUuidId(track);
            }
        }catch(e){}
        return stream;
    }

    // ---- A genuine track for the canvas feed -------------------------------
    // A canvas stream's track is a CanvasCaptureMediaStreamTrack, and that
    // constructor name is a hard flag on trust scanners. The canvas stream is
    // therefore looped through a local WebRTC pair, so the page receives an
    // ordinary remote MediaStreamTrack — the same class a hardware camera
    // produces. Falls back to the canvas track if the pair cannot form.
    //
    // The pair is built once, before any site script can run, and kept warm.
    // A site watching for connections appearing at the moment the camera
    // opens sees nothing: the open only swaps the real track into a sender
    // that already exists. Quality is locked on the sender from the start, so
    // the first frames carry the full picture instead of a soft ramp-up.
    function prewarmPair(){
        try{
            var s=gs();
            var PC=_OrigRTCPC||((typeof RTCPeerConnection!=='undefined')?RTCPeerConnection:null);
            if(!s||!PC)return;
            if(s._pcP||s._pcQ)return;
            var pc1=null,pc2=null;
            try{
                pc1=new PC();
                pc2=new PC();
                var d=document.createElement('canvas');
                // Warm at the real target size and rate, so swapping the real
                // picture in changes nothing about the format and the receiver
                // has no stale size to get stuck on (the second black frame).
                var pw=(s._c&&s._c.width>2)?s._c.width:1280;
                var ph=(s._c&&s._c.height>2)?s._c.height:720;
                d.width=pw;d.height=ph;
                var dxx=d.getContext('2d');
                dxx.fillStyle='#000';
                dxx.fillRect(0,0,pw,ph);
                var dst=d.captureStream(30);
                var dtrk=dst.getVideoTracks()[0];
                if(!dtrk)throw new Error('no track');
                pc1.onicecandidate=function(e){if(e.candidate){try{pc2.addIceCandidate(e.candidate);}catch(x){}}};
                pc2.onicecandidate=function(e){if(e.candidate){try{pc1.addIceCandidate(e.candidate);}catch(x){}}};
                pc2.ontrack=function(e){
                    try{
                        var rt=(e.receiver&&e.receiver.track)||(e.track||null);
                        if(s&&!s._pcRt)s._pcRt=rt;
                    }catch(x){}
                };
                var sender=pc1.addTrack(dtrk,dst);
                lockSenderParams(sender);
                // Keep the warm pair actually delivering: a quiet canvas track
                // never unmutes the far side, and an unmuted receiver is what
                // makes the swap instant.
                var iv=setInterval(function(){
                    try{
                        dxx.fillStyle=(dxx.fillStyle==='#000000')?'#010101':'#000000';
                        dxx.fillRect(0,0,2,2);
                    }catch(x){}
                },200);
                s._pcPiv=iv;
                s._pcP=pc1;s._pcQ=pc2;s._pcPt=dtrk;
                pc1.createOffer().then(function(off){return pc1.setLocalDescription(off);})
                    .then(function(){return pc2.setRemoteDescription(pc1.localDescription);})
                    .then(function(){return pc2.createAnswer();})
                    .then(function(ans){return pc2.setLocalDescription(ans);})
                    .then(function(){return pc1.setRemoteDescription(pc2.localDescription);})
                    .catch(function(){});
            }catch(e2){
                try{if(pc1)pc1.close();if(pc2)pc2.close();}catch(x3){}
            }
        }catch(e){fslErr('prewarm',e);}
    }

    // Full size, full rate, high quality — set once and re-asserted at every
    // swap, so no opener ever sees the low-bitrate ramp a renegotiation
    // otherwise begins with.
    function lockSenderParams(sender){
        try{
            if(!sender||!sender.getParameters)return;
            var ps=sender.getParameters();
            ps.encodings=ps.encodings&&ps.encodings.length?ps.encodings:[{}];
            ps.encodings[0].maxBitrate=12000000;
            ps.encodings[0].scaleResolutionDownBy=1;
            ps.encodings[0].maxFramerate=60;
            if(sender.setParameters){
                try{sender.setParameters(ps).catch(function(){});}catch(x){}
            }
        }catch(e){}
    }

    function disguiseCanvasTrack(trk){
        try{
            if(trk&&typeof MediaStreamTrack!=='undefined'&&MediaStreamTrack.prototype&&Object.getPrototypeOf(trk)!==MediaStreamTrack.prototype){
                Object.setPrototypeOf(trk,MediaStreamTrack.prototype);
            }
        }catch(e){}
        return trk;
    }

    function holdRelay(s,a,b){
        if(!s)return;
        if(s._endPrevious){s._pendingPcA=a;s._pendingPcB=b;}
        else{s._pcA=a;s._pcB=b;}
    }

    function clearRelay(s,a){
        if(!s)return;
        if(s._pendingPcA===a){s._pendingPcA=null;s._pendingPcB=null;}
        if(s._pcA===a){s._pcA=null;s._pcB=null;}
    }

    function loopbackTrack(stream){
        return new Promise(function(resolve){
            var src=stream&&stream.getVideoTracks?stream.getVideoTracks()[0]:null;
            var PC=_OrigRTCPC||((typeof RTCPeerConnection!=='undefined')?RTCPeerConnection:null);
            if(!src||!PC){resolve(disguiseCanvasTrack(src));return;}
            // Warm path: a pair is already negotiated and delivering. Swap the
            // real track into the waiting sender, hand the page the receiver
            // track it never saw appear, and start warming the next pair.
            var s=gs();
            var pc1=s?s._pcP:null,pc2=s?s._pcQ:null,rt=s?s._pcRt:null,sender=(pc1&&pc1.getSenders&&pc1.getSenders()[0])||null;
            if(pc1&&pc2&&rt&&sender&&pc1.signalingState==='stable'){
                try{
                    holdRelay(s,pc1,pc2);
                    s._pcP=null;s._pcQ=null;s._pcRt=null;
                    if(s._pcPiv){clearInterval(s._pcPiv);s._pcPiv=null;}
                    if(s._pcPt){try{s._pcPt.stop();}catch(x1){}s._pcPt=null;}
                    if(sender.replaceTrack){
                        lockSenderParams(sender);
                        sender.replaceTrack(src).then(function(){
                            prewarmPair();
                            if(rt.muted===false){resolve(rt);return;}
                            var gave=false;
                            var give=function(){if(gave)return;gave=true;try{rt.removeEventListener('unmute',give);}catch(x){}resolve(rt);};
                            try{rt.addEventListener('unmute',give);}catch(x){resolve(rt);return;}
                            // Liveness check: if the relayed track still has no
                            // picture flowing, never hand over a dead stream --
                            // drop the pair and give the page the direct track.
                            setTimeout(function(){
                                if(gave)return;
                                if(rt.muted===true||rt.readyState==='ended'){
                                    gave=true;
                                    try{rt.removeEventListener('unmute',give);}catch(x4){}
                                    try{pc1.close();pc2.close();}catch(x5){}
                                    clearRelay(s,pc1);
                                    resolve(disguiseCanvasTrack(src));
                                    return;
                                }
                                give();
                            },900);
                        }).catch(function(){
                            try{pc1.close();pc2.close();}catch(x3){}
                            clearRelay(s,pc1);
                            prewarmPair();
                            resolve(disguiseCanvasTrack(src));
                        });
                    }else{
                        prewarmPair();
                        resolve(disguiseCanvasTrack(src));
                    }
                }catch(e){fslErr('warmswap',e);resolve(disguiseCanvasTrack(src));}
                return;
            }
            var pcA=null,pcB=null,done=false;
            var settle=function(track){
                if(done)return;done=true;
                if(!track||track===src){try{if(pcA)pcA.close();if(pcB)pcB.close();}catch(e){}}
                resolve(track||disguiseCanvasTrack(src));
            };
            try{
                pcA=new PC();
                pcB=new PC();
                holdRelay(s,pcA,pcB);
                pcA.onicecandidate=function(e){if(e.candidate){try{pcB.addIceCandidate(e.candidate);}catch(x){}}};
                pcB.onicecandidate=function(e){if(e.candidate){try{pcA.addIceCandidate(e.candidate);}catch(x){}}};
                pcB.ontrack=function(e){
                    try{
                        var trt=(e.receiver&&e.receiver.track)||(e.track||null);
                        if(!trt){settle(null);return;}
                        // A remote track only carries picture once it unmutes.
                        // Handing one over sooner is what served a page a frozen
                        // track on real hardware, so the plain canvas track wins
                        // if nothing unmutes in time.
                        if(trt.muted===false){settle(trt);return;}
                        var gave=false;
                        var give=function(){if(gave)return;gave=true;try{trt.removeEventListener('unmute',give);}catch(x){}settle(trt);};
                        try{trt.addEventListener('unmute',give);}catch(x){settle(trt);return;}
                        setTimeout(function(){settle(null);},1500);
                    }catch(x){settle(null);}
                };
                var csender=pcA.addTrack(src,stream);
                lockSenderParams(csender);
                pcA.createOffer().then(function(off){return pcA.setLocalDescription(off);})
                    .then(function(){return pcB.setRemoteDescription(pcA.localDescription);})
                    .then(function(){return pcB.createAnswer();})
                    .then(function(ans){return pcB.setLocalDescription(ans);})
                    .then(function(){return pcA.setRemoteDescription(pcB.localDescription);})
                    .catch(function(){settle(null);});
                setTimeout(function(){settle(null);},2500);
            }catch(e){fslErr('loopback',e);settle(null);}
        });
    }

    // The feed the page receives: the canvas looped through the pair when that
    // works on this device, and the untouched canvas stream when it does not --
    // exactly what a feed was before the pair existed, so no device is ever
    // left holding a track that cannot draw.
    function loopedStream(st,facing){
        return loopbackTrack(st).then(function(t){
            var out=st;
            try{
                if(t&&t!==st.getVideoTracks()[0])out=new MediaStream([t]);
            }catch(e){out=st;}
            var pr=patchTrack(out,facing);
            return Promise.resolve(pr).then(function(fin){
                try{if(fin&&fin.getVideoTracks)pgOwn(fin,st);}catch(e){}
                return fin;
            });
        });
    }

    // The pair is warmed the moment the page loads, before any site script can
    // watch a connection appear.
    prewarmPair();

    // ---- Per-frame timing that reads like a camera -------------------------
    // A site asking for per-frame details gets the fields and value patterns a
    // real iPhone camera gives: presentedFrames counting frames, mediaTime on
    // the media clock advancing at the camera's own rate, expectedDisplayTime
    // one display interval out. Network-only fields (captureTime, receiveTime)
    // are simply never present. Installed up front, decided per call: only a
    // live virtual feed is answered here, everything else still reaches the
    // original implementation untouched.
    var _origRVFC=(window.HTMLVideoElement&&HTMLVideoElement.prototype&&typeof HTMLVideoElement.prototype.requestVideoFrameCallback==='function')?HTMLVideoElement.prototype.requestVideoFrameCallback:null;
    (function patchRVFC(){
        try{
            var VP=window.HTMLVideoElement&&HTMLVideoElement.prototype;
            if(!VP||typeof VP.requestVideoFrameCallback!=='function')return;
            var orig=VP.requestVideoFrameCallback;
            var n=0;
            VP.requestVideoFrameCallback=maskNative(function requestVideoFrameCallback(cb){
                var s=gs();
                if(!s||!s._lv)return orig.call(this,cb);
                var vid=this;
                var wrap=function(){
                    try{
                        var now=nowMs();
                        var lv=s._lv;
                        // Follow the feed itself: the frame counter is the
                        // feed's own count, and the media clock is the real
                        // arrival time of the latest frame on a base that
                        // starts when the feed started, so the two can never
                        // contradict each other.
                        if(lv&&!lv.mt0)lv.mt0=(lv.lastFrameAt||now);
                        var arr=(lv&&lv.lastFrameAt)||now;
                        var base=(lv&&lv.mt0)||now;
                        var vsync=16.667;
                        var nextV=Math.ceil((now+0.5)/vsync)*vsync;
                        var meta={
                            width:(lv&&lv.cnv&&lv.cnv.width)||0,
                            height:(lv&&lv.cnv&&lv.cnv.height)||0,
                            mediaTime:Number((Math.max(0,arr-base)/1000).toFixed(6)),
                            presentedFrames:(lv&&lv.frames)||(++n),
                            expectedDisplayTime:nextV
                        };
                        cb(now,meta);
                    }catch(e){}
                };
                return orig.call(vid,wrap);
            },'requestVideoFrameCallback');
        }catch(e){}
    })();

    function imageStream(requestedFacing,item,imgSrc){
        return new Promise(function(resolve,reject){
            var s=gs();
            var feed=makeFeedCanvas(requestedFacing);
            var cnv=feed.cnv,ctx=feed.ctx;
            var isBack=(requestedFacing==='environment');
            var slot=(item&&typeof item.i==='number')?item.i:0;
            // The prepared copy cut for this very frame when one is ready,
            // otherwise the picture itself with the same centred cover-fit.
            var loadSrc=pickVariant(item,cnv.width,cnv.height)||imgSrc;
            var img=new Image();
            img.crossOrigin='anonymous';
            var loadGen=s._openGen||0;
            img.onload=function(){
                if(loadGen!==(gs()._openGen||0)){
                    reject(new DOMException('Could not start video source','AbortError'));
                    return;
                }
                var cw=cnv.width,ch=cnv.height;
                var p=isBack?(s.bp||s.fp||{}):(s.fp||{});
                var fps=p.frameRate||30;

                // Motion is a wrapper around the existing feed. With s.mo off the
                // capture call and the draw loop are exactly the original ones.
                // The layer object is the same one a later handover fades out, so
                // the movement it is part-way through carries over untouched.
                var lay={k:'i',img:img,rig:null,dw:0,dh:0,src:imgSrc,vsrc:loadSrc,slot:slot,z:1,cw:0,ch:0,facing:requestedFacing};
                keepMoving(lay,cw,ch);

                // Always paint before capturing so the handed-over feed already
                // carries a real frame; a site that measures it at once sees it.
                paintLayer(lay,ctx,cw,ch,{clear:true,alpha:1});

                // The feed owns frame delivery, so a throttled screen clock can
                // slow the movement but can never stall the stream itself.
                var st=cnv.captureStream(fps);
                s._pendingSt=st;

                var interval=1000/(fps||30);
                var now0=nowMs();
                var nextAt=now0+interval;
                s._pendingLv={facing:requestedFacing,cnv:cnv,ctx:ctx,fps:fps,interval:interval,lay:lay,nextAt:nextAt,frames:1,startedAt:now0,lastFrameAt:now0,measuredFps:fps,jitterSec:seedJitter()};
                s._drawFps=fps;
                schedLoop();
                loopedStream(st,requestedFacing).then(resolve);
            };
            img.onerror=function(){
                // A copy that cannot be read falls back to the picture itself
                // rather than failing the camera.
                if(loadSrc!==imgSrc){loadSrc=imgSrc;img.src=imgSrc;return;}
                reject(new DOMException('Could not start video source','NotReadableError'));
            };
            img.src=loadSrc;
        });
    }

    function videoStream(requestedFacing,item,vidUrl){
        return new Promise(function(resolve,reject){
            var s=gs();
            var feed=makeFeedCanvas(requestedFacing);
            var cnv=feed.cnv,ctx=feed.ctx;
            var isBack=(requestedFacing==='environment');
            var slot=(item&&typeof item.i==='number')?item.i:0;
            // The copy encoded for this very frame when one is ready, else the
            // clip itself with the same centred cover-fit.
            var loadSrc=pickVariant(item,cnv.width,cnv.height)||vidUrl;
            var loadVideo=function(src,blob){
                var vid=document.createElement('video');
                vid.setAttribute('playsinline','');
                var advanceOnEnd=(s.adv==='videoend');
                vid.loop=!advanceOnEnd;
                vid.muted=true;
                vid.playsInline=true;
                vid.crossOrigin='anonymous';
                vid.src=src;
                s._pendingVe=vid;
                if(advanceOnEnd){
                    vid.addEventListener('ended',function(){
                        advanceSeq(isBack);
                    });
                }
                var loadGen=s._openGen||0;
                vid.onloadeddata=function(){
                    if(loadGen!==(gs()._openGen||0)){
                        reject(new DOMException('Could not start video source','AbortError'));
                        return;
                    }
                    vid.play().then(function(){
                        var cw=cnv.width,ch=cnv.height;
                        var p=isBack?(s.bp||s.fp||{}):(s.fp||{});
                        var fps=p.frameRate||30;
                        var lay={k:'v',vid:vid,src:vidUrl,vsrc:loadSrc,blob:blob,slot:slot,z:liveZoomFor(isBack),facing:requestedFacing};
                        paintLayer(lay,ctx,cw,ch,{clear:true,alpha:1});
                        var st=cnv.captureStream(fps);
                        s._pendingSt=st;
                        var now0=nowMs();
                        s._pendingLv={
                            facing:requestedFacing,cnv:cnv,ctx:ctx,fps:fps,
                            interval:1000/(fps||30),nextAt:0,
                            lay:lay,frames:1,startedAt:now0,lastFrameAt:now0,measuredFps:fps,jitterSec:seedJitter()
                        };
                        s._drawFps=fps;
                        schedLoop();
                        loopedStream(st,requestedFacing).then(resolve);
                    }).catch(reject);
                };
                vid.onerror=function(){reject(new DOMException('Could not start video source','NotReadableError'));};
            };
            var fetchInto=function(url,fallback){
                fetch(url).then(function(r){
                    if(!r.ok)throw new Error('bad');
                    return r.blob();
                }).then(function(b){
                    var u=URL.createObjectURL(b);
                    loadVideo(u,u);
                }).catch(function(){
                    if(fallback){loadSrc=vidUrl;fetchInto(vidUrl,false);}
                    else loadVideo(url,null);
                });
            };
            fetchInto(loadSrc,loadSrc!==vidUrl);
        });
    }

    // ---- Handover fade (live feed only) -----------------------------------
    // Next used to move the queue and leave a running feed on the old picture
    // until the site asked again. Here the live feed is faded over to the next
    // item on the same canvas and the same captured stream, so a call sees
    // ordinary movement instead of a cut -- a cut forces a full fresh frame out
    // of the encoder and reads as a jump. Files, the photo chooser and the
    // native camera never reach any of this.

    // Long enough to read as a re-point, short enough not to look like an edit.
    function fadeMs(){return 760;}

    function smooth(u){return u*u*(3-2*u);}
    // Zero at both ends, one in the middle: the shape of the softening and dip.
    function bell(u){var v=Math.sin(Math.PI*u);return v*v;}

    function coverSize(w,h,cw,ch){
        var sw=w||cw,sh=h||ch;
        var sc=Math.max(cw/sw,ch/sh);
        return{w:sw*sc,h:sh*sc};
    }

    // Draws one layer of the feed. Images still go through drawMotionFrame, so
    // motion, freeze and the baked look are the single-layer ones exactly.
    function paintLayer(lay,ctx,cw,ch,o){
        if(!lay)return 0;
        if(lay.k==='v'){
            var vid=lay.vid;
            if(!vid)return 0;
            var cs=coverSize(vid.videoWidth,vid.videoHeight,cw,ch);
            // The fade's own zoom, times the user's live zoom. A clip at 1 is
            // the plain cover-fit every video has always been drawn at.
            var z=(o?(o.zoom||1):1)*(lay.z||1);
            var dw=cs.w*z,dh=cs.h*z;
            var ox=o?(o.dx||0):0,oy=o?(o.dy||0):0;
            var al=(o&&o.alpha!==undefined)?o.alpha:1;
            // Zoomed out the clip no longer covers the frame, so the previous
            // frame's pixels must not survive around it.
            if((o&&o.clear)||z<1)ctx.clearRect(0,0,cw,ch);
            if(al!==1){ctx.save();ctx.globalAlpha=al;}
            ctx.drawImage(vid,(cw-dw)*0.5+ox,(ch-dh)*0.5+oy,dw,dh);
            if(al!==1)ctx.restore();
            return 0;
        }
        var opt=o;
        // Below the fit the still no longer covers the frame, so the previous
        // frame's pixels must not survive around it.
        if((lay.z||1)<1){
            opt={dx:(o&&o.dx||0),dy:(o&&o.dy||0),zoom:(o&&o.zoom)||1,clear:true};
            if(o&&o.alpha!==undefined)opt.alpha=o.alpha;
        }
        return drawMotionFrame(lay.rig,ctx,lay.img,cw,ch,lay.dw,lay.dh,opt);
    }

    // The live zoom, the frame and the picture itself can all change while a
    // layer is on screen -- the zoom buttons, a site's applyConstraints, and
    // the living-still hand-off (which swaps this very <img> over to the
    // portrait frame stream) do exactly that -- so a layer is re-measured when
    // the zoom, the frame, or its natural size is no longer the one it was
    // laid out for. A 16:9 framing carried onto a 3:4 stream is the squash a
    // verifier spots instantly.
    function relayoutLayer(lay,cw,ch){
        var s=gs();
        if(!s||!lay)return;
        var lv=s._pendingLv||s._lv;
        var isBack=lay.facing?lay.facing==='environment':!!(lv&&lv.facing==='environment');
        var z=liveZoomFor(isBack);
        if(lay.k==='v'){lay.z=z;return;}
        if(!lay.img)return;
        var iw=lay.img.naturalWidth||0,ih=lay.img.naturalHeight||0;
        if(lay.z===z&&lay.cw===cw&&lay.ch===ch&&lay.lw===iw&&lay.lh===ih)return;
        var cs=coverSize(iw,ih,cw,ch);
        lay.dw=cs.w*z;lay.dh=cs.h*z;
        lay.z=z;lay.cw=cw;lay.ch=ch;lay.lw=iw;lay.lh=ih;
        // The rig bakes the source at one natural size; a new natural size is
        // a new source and the bake must be rebuilt from it.
        if(iw&&ih&&lay.rig&&(lay.rig.iw!==iw||lay.rig.ih!==ih))lay.rig=null;
    }

    // A bake belongs to one lens, one look, one frame and one zoom; a stale one
    // would jump.
    function keepMoving(lay,cw,ch){
        var s=gs();
        if(!lay||lay.k!=='i')return;
        relayoutLayer(lay,cw,ch);
        if(s.mo){
            var lv=s._pendingLv||s._lv;
            var isBack=lay.facing?lay.facing==='environment':!!(lv&&lv.facing==='environment');
            if(!lay.rig||lay.rig.sig!==motionSig(s,lay.z,cw,ch,isBack))lay.rig=makeMotionRig(lay.img,cw,ch,lay.z,isBack);
            if(lay.live&&lay.rig)lay.rig.live=1;
        }else{
            lay.rig=null;
        }
    }

    function disposeLayer(lay){
        if(!lay)return;
        if(lay.k==='v'&&lay.vid){
            try{lay.vid.pause();lay.vid.removeAttribute('src');lay.vid.load();}catch(e){}
            lay.vid=null;
        }
        if(lay.blob){try{URL.revokeObjectURL(lay.blob);}catch(e2){}lay.blob=null;}
        lay.bridge=0;
        lay.bridgeBusy=0;
        if(lay.bridgeTimer){clearTimeout(lay.bridgeTimer);lay.bridgeTimer=null;}
        if(lay.bridgeURL){try{URL.revokeObjectURL(lay.bridgeURL);}catch(e3){}lay.bridgeURL=null;}
        lay.img=null;
        lay.rig=null;
    }

    // Builds the next layer off to the side. Nothing on the live canvas changes
    // until it is genuinely ready, so a slow item cannot stall the feed.
    function loadLayer(item,cw,ch,isBack){
        return new Promise(function(ok,no){
            if(!item||!item.u){no();return;}
            var slot=(typeof item.i==='number')?item.i:0;
            var want=pickVariant(item,cw,ch)||item.u;
            if(item.t==='v'){
                var start=function(src,blob,vsrc){
                    var s=gs();
                    var vid=document.createElement('video');
                    vid.setAttribute('playsinline','');
                    vid.setAttribute('webkit-playsinline','');
                    var advanceOnEnd=(s.adv==='videoend');
                    vid.loop=!advanceOnEnd;
                    vid.muted=true;
                    vid.defaultMuted=true;
                    vid.volume=0;
                    vid.playsInline=true;
                    vid.crossOrigin='anonymous';
                    vid.src=src;
                    if(advanceOnEnd){
                        vid.addEventListener('ended',function(){advanceSeq(isBack);});
                    }
                    var lay={k:'v',vid:vid,src:item.u,vsrc:vsrc,blob:blob,slot:slot,z:liveZoomFor(isBack)};
                    vid.addEventListener('pause',function(){
                        try{
                            var st=gs();
                            if(st&&st.a&&st._lv&&st._lv.lay===lay&&!vid.ended){
                                var pr=vid.play();
                                if(pr&&pr.catch)pr.catch(function(){});
                            }
                        }catch(ep){}
                    });
                    vid.onloadeddata=function(){
                        vid.play().then(function(){ok(lay);}).catch(function(){
                            disposeLayer(lay);no();
                        });
                    };
                    vid.onerror=function(){disposeLayer(lay);no();};
                };
                var fetchInto=function(url,fallback){
                    fetch(url).then(function(r){
                        if(!r.ok)throw new Error('bad');
                        return r.blob();
                    }).then(function(b){
                        var u=URL.createObjectURL(b);
                        start(u,u,url);
                    }).catch(function(){
                        if(fallback)fetchInto(item.u,false);
                        else start(url,null,url);
                    });
                };
                fetchInto(want,want!==item.u);
                return;
            }
            var img=new Image();
            img.crossOrigin='anonymous';
            var loading=want;
            img.onload=function(){
                var lay={k:'i',img:img,rig:null,dw:0,dh:0,src:item.u,vsrc:loading,blob:null,slot:slot,z:1,cw:0,ch:0};
                keepMoving(lay,cw,ch);
                ok(lay);
            };
            img.onerror=function(){
                if(loading!==item.u){loading=item.u;img.src=item.u;return;}
                no();
            };
            img.src=loading;
        });
    }

    function beginFade(s,lv,fx,nl){
        var cw=lv.cnv.width,ch=lv.cnv.height;
        keepMoving(lv.lay,cw,ch);
        // Mostly sideways, like a phone swung round to point at something else.
        var amp=cw*0.036;
        fx.ax=((Math.random()<0.5)?-1:1)*amp;
        fx.ay=(Math.random()*2-1)*amp*0.45;
        // Exactly enough zoom to keep the travel covered, and it unwinds to 1 by
        // the end, so the last frame of the change is the plain steady frame.
        fx.z=Math.max(1+2*Math.abs(fx.ax)/cw,1+2*Math.abs(fx.ay)/ch);
        // Movement already eased off means the phone is struggling: keep the
        // change short and skip the soft focus rather than risk a stutter.
        var eased=!!(lv.lay.k==='i'&&lv.lay.rig&&lv.lay.rig.eased>0);
        fx.soft=!eased;
        fx.dur=eased?400:fadeMs();
        fx.out=lv.lay;
        fx.inc=nl;
        fx.t0=nowMs();
        fx.ph='run';
        schedLoop();
    }

    // One frame of the change. Both layers keep their own movement, and while
    // the picture is soft everything is composed small and scaled back up --
    // that is the softening, and it costs less than the sharp frame it replaces.
    function stepFade(s,lv,fx){
        var cw=lv.cnv.width,ch=lv.cnv.height;
        var ctx=lv.ctx;
        var began=nowMs();
        var u=(began-fx.t0)/fx.dur;
        if(u<0)u=0;
        if(u>1)u=1;
        var e=smooth(u);
        var b=fx.soft?bell(u):0;
        keepMoving(fx.out,cw,ch);
        keepMoving(fx.inc,cw,ch);
        // Both layers travel the same way at the same moment, so the whole frame
        // reads as one sweep rather than two pictures sliding past each other.
        var oo={clear:true,alpha:1,dx:fx.ax*e,dy:fx.ay*e,zoom:1+(fx.z-1)*e};
        var io={clear:false,alpha:e,dx:-fx.ax*(1-e),dy:-fx.ay*(1-e),zoom:1+(fx.z-1)*(1-e)};
        var dim=0.09*b;
        if(b>0.02){
            var f=1/(1+b*4.6);
            var lc=s._fxc;
            if(!lc||lc.width!==cw||lc.height!==ch){
                lc=document.createElement('canvas');
                lc.width=cw;lc.height=ch;
                s._fxc=lc;
                fx.lx=null;
            }
            if(!fx.lx)fx.lx=lc.getContext('2d');
            var lx=fx.lx;
            lx.setTransform(f,0,0,f,0,0);
            paintLayer(fx.out,lx,cw,ch,oo);
            paintLayer(fx.inc,lx,cw,ch,io);
            if(dim>0.004){lx.fillStyle='rgba(3,3,5,'+dim.toFixed(3)+')';lx.fillRect(0,0,cw,ch);}
            lx.setTransform(1,0,0,1,0,0);
            var sw=Math.max(4,Math.round(cw*f)),sh=Math.max(4,Math.round(ch*f));
            ctx.imageSmoothingEnabled=true;
            try{ctx.imageSmoothingQuality='medium';}catch(e2){}
            ctx.drawImage(lc,1,1,sw-2,sh-2,0,0,cw,ch);
        }else{
            paintLayer(fx.out,ctx,cw,ch,oo);
            paintLayer(fx.inc,ctx,cw,ch,io);
            if(dim>0.004){ctx.fillStyle='rgba(3,3,5,'+dim.toFixed(3)+')';ctx.fillRect(0,0,cw,ch);}
        }
        // A change must never be the thing that stutters a feed: if frames start
        // running long, cut it short instead of dragging it out.
        if(lv.interval>0&&(nowMs()-began)>lv.interval*0.9){
            fx.slow++;
            if(fx.slow>=3){
                fx.slow=0;
                fx.soft=false;
                var elapsed=began-fx.t0;
                if(fx.dur-elapsed>140)fx.dur=elapsed+140;
            }
        }else if(fx.slow>0){fx.slow--;}
        if(u>=1)finishFade(s,lv,fx);
    }

    function finishFade(s,lv,fx){
        var cw=lv.cnv.width,ch=lv.cnv.height;
        var inc=fx.inc;
        keepMoving(inc,cw,ch);
        // Land on the plain single-layer frame, as if nothing had happened.
        paintLayer(inc,lv.ctx,cw,ch,{clear:true,alpha:1});
        if(fx.out!==inc)disposeLayer(fx.out);
        lv.lay=inc;
        // The feed is looking at something new now, so it meters again.
        if(inc.rig)inc.rig.reAt=nowMs()-inc.rig.t0;
        lv.nextAt=nowMs()+lv.interval;
        s._ve=(inc.k==='v')?inc.vid:null;
        s._fx=null;
        s._fxc=null;
    }

    // ---- The feed's own clock ---------------------------------------------
    // Delivery used to ride the screen's refresh callback. That had two costs.
    // It stopped dead whenever the page was hidden, scrolled away or throttled,
    // which handed the site a stream with nothing in it -- the black frame. And
    // because the screen only ticks sixty times a second, every delivery landed
    // on one of those ticks, so measured gaps snapped to a ladder of ~16.7 ms
    // steps instead of spreading naturally. No camera delivers on a comb.
    //
    // A timer now owns delivery and keeps running regardless of the screen. The
    // refresh callback is still attached while the page is visible, because it
    // is the smoothest moment to repaint, but it can no longer be the thing
    // that stalls or quantizes the feed.
    function stopLoop(s){
        if(!s)return;
        if(s._ri){try{cancelAnimationFrame(s._ri);}catch(e){}s._ri=null;}
        if(s._pt){try{clearTimeout(s._pt);}catch(e){}s._pt=null;}
        if(s._afp){
            try{if(s._afp.osc)s._afp.osc.stop();}catch(e0){}
            try{if(s._afp.sp)s._afp.sp.onaudioprocess=null;}catch(e1){}
            try{if(s._afp.ac)s._afp.ac.close();}catch(e2){}
            s._afp=null;
        }
        if(s._wkp){
            try{s._wkp.terminate();}catch(e3){}
            s._wkp=null;
        }
    }

    function ensureAudioFramePump(s){
        try{
            if(!s)return;
            if(s._afp){
                if(s._afp.ac&&s._afp.ac.state==='suspended'&&s._afp.ac.resume){
                    try{s._afp.ac.resume().catch(function(){});}catch(eR){}
                }
                return;
            }
            var AC=_OrigAudioCtx||window.AudioContext||window.webkitAudioContext;
            if(!AC)return;
            var ac=new AC();
            if(ac.state==='suspended'&&ac.resume){try{ac.resume().catch(function(){});}catch(e0){}}
            if(!ac.createScriptProcessor)return;
            var sp=ac.createScriptProcessor(1024,1,1);
            var osc=ac.createOscillator?ac.createOscillator():null;
            var g=ac.createGain();
            g.gain.value=0;
            if(osc){osc.frequency.value=1;osc.connect(sp);try{osc.start(0);}catch(eS){}}
            sp.connect(g);
            g.connect(ac.destination);
            sp.onaudioprocess=function(){
                try{
                    var st=gs();
                    if(!st||!st.a||(!st._lv&&!st._pendingLv)){stopLoop(st);return;}
                    var lv=st._lv||st._pendingLv;
                    if(!lv.nextAt||nowMs()>=lv.nextAt-1){liveLoop();}
                }catch(e){}
            };
            s._afp={ac:ac,sp:sp,g:g,osc:osc};
        }catch(e){}
    }

    // A worker's timer keeps its own cadence where the page's timers are
    // throttled. It is one more voice calling the loop when a frame is due;
    // whichever clock lands first wins and the others stand down, exactly as
    // the audio pump and the screen tick already do. Nothing is named and
    // nothing leaves the page: the worker is two lines of scheduler.
    function ensureWorkerPump(s){
        try{
            if(s._wkp)return;
            if(typeof Worker==='undefined'||typeof URL==='undefined'||!URL.createObjectURL)return;
            var w=new Worker(URL.createObjectURL(new Blob(['setInterval(function(){postMessage(1);},33);'],{type:'text/javascript'})));
            w.onmessage=function(){
                try{
                    var st=gs();
                    if(!st||!st.a||(!st._lv&&!st._pendingLv))return;
                    var l=st._lv||st._pendingLv;
                    if(!l.nextAt||nowMs()>=l.nextAt-2){liveLoop();}
                }catch(e1){}
            };
            w.onerror=function(){
                try{var st2=gs();if(st2&&st2._wkp===w)st2._wkp=null;}catch(e2){}
            };
            s._wkp=w;
        }catch(e){}
    }

    function armVideoFramePump(s,lv){
        try{
            if(!s||!lv||!lv.lay||lv.lay.k!=='v'||!lv.lay.vid||!_origRVFC)return;
            var vid=lv.lay.vid;
            if(vid._fslPumped)return;
            vid._fslPumped=true;
            var step=function(){
                try{
                    var st=gs();
                    if(!st||!st.a||!st._lv||st._lv.lay!==lv.lay||!vid){vid._fslPumped=false;return;}
                    if(vid.ended){try{vid.currentTime=0;}catch(eE){}}
                    if(vid.paused){try{var pr=vid.play();if(pr&&pr.catch)pr.catch(function(){});}catch(eP){}}
                    if(!st._lv.nextAt||nowMs()>=st._lv.nextAt-2){liveLoop();}
                    _origRVFC.call(vid,step);
                }catch(e){vid._fslPumped=false;}
            };
            _origRVFC.call(vid,step);
        }catch(e){}
    }

    function schedLoop(){
        var s=gs();
        if(!s||!s.a)return;
        if(s._pt){try{clearTimeout(s._pt);}catch(e){}s._pt=null;}
        if(s._ri){try{cancelAnimationFrame(s._ri);}catch(e){}s._ri=null;}
        var lv=s._lv;
        ensureAudioFramePump(s);
        ensureWorkerPump(s);
        armVideoFramePump(s,lv);
        // Wake a touch before the frame is due so the pump is never the thing
        // that makes a frame late; stepSteady holds the real gap.
        var due=4;
        if(lv&&lv.nextAt){
            due=lv.nextAt-nowMs()-1;
            if(!(due>4))due=4;
            if(due>64)due=64;
        }
        try{s._pt=setTimeout(liveLoop,due);}catch(e){}
        var vis=true;
        try{vis=(document.visibilityState!=='hidden');}catch(e){}
        if(vis){
            try{s._ri=requestAnimationFrame(rafKick);}catch(e){}
        }
    }

    // The screen tick never delivers on its own -- that is what put frames on
    // the 16.7 ms ladder. It only steps in when the timer is clearly overdue
    // (engine stalled it), so a stalled timer can never starve the feed.
    function rafKick(){
        var s=gs();
        if(!s||!s.a)return;
        s._ri=null;
        var lv=s._lv;
        var iv=(lv&&lv.interval)||33.333;
        var late=(lv&&lv.nextAt)?(nowMs()-lv.nextAt):0;
        if(late>iv*0.75){liveLoop();return;}
        if(late>4){liveLoop();return;}
        try{s._ri=requestAnimationFrame(rafKick);}catch(e){}
    }

    // The loop a feed runs on after its first handover. A single layer here is
    // drawn by the same calls, in the same order, as the loop it replaces.
    // Either clock can arrive first; whichever does, the other is cancelled and
    // both are re-armed, so the feed is driven exactly once per frame.
    function liveLoop(){
        var s=gs();
        if(!s||!s.a){reportStatus('',false);return;}
        s._tick=nowMs();
        var lv=s._lv;
        var pending=s._pendingLv;
        if((!lv||!lv.lay)&&(!pending||!pending.lay)){stopLoop(s);return;}
        var fx=s._fx;
        if(lv&&lv.lay){
            if(fx&&fx.ph==='run')stepFade(s,lv,fx);
            else stepSteady(s,lv);
        }
        // The incoming feed animates on its own canvas until handoff.
        if(pending&&pending.lay&&pending!==lv)stepSteady(s,pending);
        schedLoop();
    }

    // A hidden page's timers are throttled hard by the engine, so coming back
    // into view can leave the pump a long way behind. Re-anchoring on the way
    // back keeps it from firing a burst of catch-up frames, which is its own
    // obvious tell.
    try{
        document.addEventListener('visibilitychange',function(){
            var s=gs();
            if(!s||!s.a||!s._lv)return;
            if(document.visibilityState!=='hidden'){
                var n=nowMs();
                if(s._lv.nextAt&&s._lv.nextAt<n-200)s._lv.nextAt=n;
                s._lv.lastFrameAt=n;
            }
            schedLoop();
        },true);
    }catch(e){}

    // A suspended AudioContext only ever resumes from a user gesture. The feed
    // is already on screen when the pump arms, and every touch after that is
    // the gesture the engine is waiting for — so each of the three events that
    // mark one takes a quiet moment to lift the pump back into the cadence.
    try{
        var resumePump=function(){
            var st=gs();
            if(st&&st._afp&&st._afp.ac&&st._afp.ac.state==='suspended'&&st._afp.ac.resume){
                try{st._afp.ac.resume().catch(function(){});}catch(eR1){}
            }
        };
        document.addEventListener('pointerdown',resumePump,true);
        document.addEventListener('touchend',resumePump,true);
        document.addEventListener('click',resumePump,true);
    }catch(e){}

    function noteFrameDelivered(s,lv,atMs){
        if(!lv)return;
        lv.frames=(lv.frames||0)+1;
        if(lv.lastFrameAt>0){
            var dt=atMs-lv.lastFrameAt;
            if(dt>4&&dt<500){
                var inst=1000/dt;
                lv.measuredFps=lv.measuredFps?(lv.measuredFps*0.82+inst*0.18):inst;
                var diffSec=Math.abs(dt-(lv.interval||33.333))/1000;
                lv.jitterSec=lv.jitterSec?(lv.jitterSec*0.85+diffSec*0.15):diffSec;
                if(s)s._drawFps=lv.measuredFps;
            }
        }
        lv.lastFrameAt=atMs;
    }

    // Real capture loses the odd frame and, very rarely, hiccups for a moment.
    // Both come from the seeded per-hardware stream, and both are counted so
    // the connection statistics report exactly what delivery actually did.
    function naturalDrop(lv,n){
        var r=trnd();
        if(r<0.0009){
            var hold=180+Math.round(trnd()*140);
            lv.freezes=(lv.freezes||0)+1;
            lv.freezeMs=(lv.freezeMs||0)+hold;
            lv.nextAt=n+hold;
            lv.dropped=(lv.dropped||0)+1;
            return true;
        }
        if(r<0.0062){
            lv.dropped=(lv.dropped||0)+1;
            return true;
        }
        return false;
    }

    function stepSteady(s,lv){
        var cw=lv.cnv.width,ch=lv.cnv.height;
        var lay=lv.lay,ctx=lv.ctx;
        // Read live, before the motion branch, so a zoom press or a frame
        // change lands on the very next frame even with movement off.
        relayoutLayer(lay,cw,ch);
        // Every layer kind is paced by the feed's own clock now, so stills
        // and moving stills arrive on the same natural cadence as clips.
        var n0=nowMs();
        if(lay.k!=='v'){
            if(lv.nextAt&&n0<lv.nextAt-2)return;
            lv.nextAt=n0+frameGap(lv.interval||33.333);
            if(naturalDrop(lv,n0))return;
        }
        if(lay.k==='v'){
            if(!lay.vid)return;
            if(lay.vid.ended){try{lay.vid.currentTime=0;}catch(eE){}}
            if(lay.vid.paused){try{var pr=lay.vid.play();if(pr&&pr.catch)pr.catch(function(){});}catch(eP){}}
            if(lay.vid.readyState<2)return;
            // Paced delivery: the pump hands a frame to the stream on the
            // track's claimed cadence, not on the screen clock and not on the
            // clip's own rate — so a source that was never normalized still
            // arrives at the rate the track promises.
            var n=nowMs();
            if(lv.nextAt&&n<lv.nextAt-2)return;
            lv.nextAt=n+frameGap(lv.interval);
            if(naturalDrop(lv,n))return;
            paintLayer(lay,ctx,cw,ch,null);
            noteFrameDelivered(s,lv,n);
            return;
        }
        if(!s.mo){
            lay.rig=null;
            if((lay.z||1)<1)ctx.clearRect(0,0,cw,ch);
            ctx.drawImage(lay.img,(cw-lay.dw)/2,(ch-lay.dh)/2,lay.dw,lay.dh);
            noteFrameDelivered(s,lv,nowMs());
            return;
        }
        keepMoving(lay,cw,ch);
        var rig=lay.rig;
        var opt=((lay.z||1)<1)?{clear:true}:null;
        if(s.frz){
            if(rig&&!rig.frozenDrawn){
                drawMotionFrame(rig,ctx,lay.img,cw,ch,lay.dw,lay.dh,opt);
                rig.frozenDrawn=true;
            }
            noteFrameDelivered(s,lv,nowMs());
            return;
        }
        if(rig)rig.frozenDrawn=false;
        var n=nowMs();
        var cost=drawMotionFrame(rig,ctx,lay.img,cw,ch,lay.dw,lay.dh,opt);
        noteFrameDelivered(s,lv,n);
    }

    // 'none' means nothing is live to change, so the caller does the plain queue
    // step it always did. 'busy' means a change is already under way.
    function fadeNext(facing){
        var s=gs();
        if(!s||!s.a)return 'none';
        // A camera open is still handing the next feed over. Changing the
        // picture now would edit the layer that handoff is about to replace.
        if(s._pendingLv||s._endPrevious)return 'busy';
        var lv=s._lv;
        if(!lv||!lv.lay)return 'none';
        if(facing&&lv.facing!==facing)return 'none';
        if(s._fx)return 'busy';
        var isBack=(lv.facing==='environment');
        var seq=isBack?(s.bseq||[]):(s.fseq||[]);
        if(!seq||seq.length<2)return 'none';
        var prev=isBack?(s.bi||0):(s.fi||0);
        var idx=(prev<0||prev>=seq.length)?0:prev;
        // With 'advance at video end' the pointer still sits on what is playing.
        if(seq[idx]&&seq[idx].u===lv.lay.src){
            if(s.onepass){
                if(idx+1>=seq.length)return 'none';
                idx=idx+1;
            }else{
                idx=(idx+1)%seq.length;
            }
        }
        var item=seq[idx];
        if(!item||!item.u)return 'none';
        // The item coming in is the one the pill was calling next, so the pill
        // should already be showing the one after it.
        if(s.onepass){
            var n=idx+1;
            if(n>=seq.length){if(isBack)s.bi=idx; else s.fi=idx;}
            else{if(isBack)s.bi=n; else s.fi=n;}
        }else{
            if(isBack)s.bi=(idx+1)%seq.length; else s.fi=(idx+1)%seq.length;
        }
        reportQueue();
        s._fx={ph:'load',out:null,inc:null,lx:null,t0:0,dur:fadeMs(),ax:0,ay:0,z:1,soft:true,slow:0};
        loadLayer(item,lv.cnv.width,lv.cnv.height,isBack).then(function(nl){
            var st=gs();
            var fx=st?st._fx:null;
            // A fresh request, a switch-off or a reload during the load all win.
            if(!st||!st.a||!fx||fx.ph!=='load'||st._lv!==lv||!lv.lay){
                disposeLayer(nl);
                if(fx&&fx.ph==='load'&&st)st._fx=null;
                return;
            }
            beginFade(st,lv,fx,nl);
        }).catch(function(){
            var st=gs();
            if(!st)return;
            if(st._fx&&st._fx.ph==='load')st._fx=null;
            // The picture never changed, so put the pointer back where it was.
            if(st._lv===lv){
                if(isBack)st.bi=prev; else st.fi=prev;
                reportQueue();
            }
        });
        return 'fade:'+(s.fi||0)+':'+(s.bi||0);
    }

    _s._fadeNext=function(facing){try{return fadeNext(facing);}catch(e){return 'none';}};

    // The draw loop can end without booking another frame: a clip that paused or
    // ended stops its own loop, and a layer that went away mid-frame stops the
    // shared one. Nothing restarts either, which is what leaves a feed frozen on
    // the frame it last painted. Only ever one frame is booked, so asking for
    // another is safe whatever state the loop was in.
    function restartLoop(s){
        if(!s||!s.a)return;
        var lv=s._lv;
        if(!lv||!lv.lay)return;
        var lay=lv.lay;
        if(lay.k==='v'&&lay.vid){
            try{if(lay.vid.ended)lay.vid.currentTime=0;}catch(e){}
            try{var pr=lay.vid.play();if(pr&&pr.catch)pr.catch(function(){});}catch(e2){}
        }
        schedLoop();
    }

    // Drops what the feed is holding and draws the current queue item in again.
    //
    // Three failures this answers, all of which look the same from outside: a
    // handover that never finished, which freezes the picture and blocks Next
    // for good; a loop that stopped booking frames; and a layer built from media
    // the app has since replaced. The queue pointer is deliberately left alone,
    // so this repeats the item that should be showing rather than skipping past
    // it, and the site's own stream is never renegotiated -- the canvas it was
    // handed keeps running throughout.
    function forceReinject(){
        var s=gs();
        if(!s||!s.a)return 'idle';
        if(s._pendingLv||s._endPrevious)return 'busy';
        var lv=s._lv;
        if(!lv||!lv.cnv)return 'idle';
        var isBack=(lv.facing==='environment');
        var seq=isBack?(s.bseq||[]):(s.fseq||[]);

        // A handover stuck part-way is the one failure that also blocks Next,
        // so dropping it is worth doing on its own. Only the incoming layer is
        // ours to destroy: the outgoing one is what is still on screen.
        var cleared=false;
        if(s._fx){
            cleared=true;
            if(s._fx.inc&&s._fx.inc!==lv.lay)disposeLayer(s._fx.inc);
            s._fx=null;
            s._fxc=null;
        }

        var idx=-1;
        var cur=lv.lay;
        var pointer=isBack?(s.bi||0):(s.fi||0);
        // A slot swap leaves the old address in the queue at the other index.
        // The current pointer is the item that should be showing.
        if(cur&&pointer>=0&&pointer<seq.length&&seq[pointer]&&seq[pointer].u&&cur.src!==seq[pointer].u){
            idx=pointer;
        } else if(cur){
            for(var i=0;i<seq.length;i++){if(seq[i]&&seq[i].u===cur.src){idx=i;break;}}
            // Media the app has replaced carries a new address, so the slot the
            // layer was built for is what still identifies it.
            if(idx<0&&typeof cur.slot==='number'){
                for(var j=0;j<seq.length;j++){if(seq[j]&&seq[j].i===cur.slot){idx=j;break;}}
            }
        }
        if(idx<0){
            var p=isBack?(s.bi||0):(s.fi||0);
            idx=(p<0||p>=seq.length)?0:p;
        }
        var item=seq[idx];
        if(!item||!item.u){
            restartLoop(s);
            return cleared?'cleared':'idle';
        }

        s._rin=(s._rin||0)+1;
        var mark=s._rin;
        // Built off to the side, exactly as a handover is, so a slow item can
        // never stall the feed that is running.
        var rw=(s._req&&s._req.w>0)?s._req.w:lv.cnv.width;
        var rh=(s._req&&s._req.h>0)?s._req.h:lv.cnv.height;
        if(lv.cnv.width!==rw||lv.cnv.height!==rh){
            try{resizeLive(rw,rh);}catch(eSize){}
        }
        loadLayer(item,rw,rh,isBack).then(function(nl){
            var st=gs();
            // A newer press, a switch-off, a reload or a handover started since
            // all win over this rebuild.
            if(!st||!st.a||st._lv!==lv||st._rin!==mark||st._fx){disposeLayer(nl);return;}
            var old=lv.lay;
            keepMoving(nl,rw,rh);
            paintLayer(nl,lv.ctx,rw,rh,{clear:false,alpha:1});
            nl.rin=mark;
            lv.lay=nl;
            // The feed is looking at something new now, so it meters again.
            if(nl.rig)nl.rig.reAt=nowMs()-nl.rig.t0;
            lv.nextAt=nowMs()+lv.interval;
            st._ve=(nl.k==='v')?nl.vid:null;
            if(old&&old!==nl)disposeLayer(old);
            restartLoop(st);
        }).catch(function(){
            // The picture never changed, so leave what is on screen alone and
            // just make sure it is still being drawn.
            var st=gs();
            if(st)restartLoop(st);
        });

        // Repairs a stopped loop straight away rather than waiting on the load.
        restartLoop(s);
        return 'live';
    }

    _s._forceReinject=function(){try{return forceReinject();}catch(e){return 'idle';}};

    // ---- Picture guard -------------------------------------------------------
    // The heartbeat only proves the hooks are in place; it never looks at what
    // the site's video box shows. This does. Every stream we hand out is
    // remembered, and about four times a second each video box showing one is
    // checked for real picture: a size, a clock moving forward, and an 8x8
    // brightness sample that is not flat black. Any failure fires the recovery
    // ladder: gentlest step first, ~300 ms to prove itself, then the next.
    // State lives behind the state token; nothing is added to the page.
    var PG_TICK=250,PG_GRACE=1800,PG_STEP=300,PG_DARK=8,PG_FROZEN=4,PG_MAXRUNS=3,PG_COOL=20000;
    var PG_STEPS=['clock','play','reattach','source','route','surface','resend'];
    var _pgOwn=[];
    var _pgCnv=null,_pgCtx=null,_pgIv=null;
    _s._pg={ev:[],ex:0,pref:-1,runs:0,coolUntil:0,busy:0};
    function pgOwn(stream,raw){
        _pgOwn.push({st:stream,raw:raw||null,at:nowMs(),seen:[]});
        if(_pgOwn.length>6)_pgOwn.shift();
        pgStart();
    }

    function pgFind(stream){
        for(var i=0;i<_pgOwn.length;i++)if(_pgOwn[i].st===stream)return _pgOwn[i];
        return null;
    }

    function pgLuma(v){
        try{
            if(!_pgCnv){
                _pgCnv=document.createElement('canvas');
                _pgCnv.width=8;_pgCnv.height=8;
                _pgCtx=_pgCnv.getContext('2d',{willReadFrequently:true});
            }
            _pgCtx.drawImage(v,0,0,8,8);
            var d=_pgCtx.getImageData(0,0,8,8).data;
            var mx=0;
            for(var i=0;i<d.length;i+=4){
                var l=(d[i]*54+d[i+1]*183+d[i+2]*19)>>8;
                if(l>mx)mx=l;
            }
            return mx;
        }catch(e){return -1;}
    }
    var _pgVs=(typeof WeakMap!=='undefined')?new WeakMap():null;

    // One video box's verdict: '' when it shows real picture, otherwise the
    // symptom. The grace after a box first receives our stream covers load-in.
    function pgSymptom(v,rec,now){
        if(!_pgVs)return '';
        var vs=_pgVs.get(v);
        if(!vs){vs={first:now,lastT:-1,still:0,dark:0};_pgVs.set(v,vs);}
        if(now-vs.first<PG_GRACE)return '';
        var trk=null;
        try{trk=rec.st.getVideoTracks()[0]||null;}catch(e){}
        if(!trk||trk.readyState==='ended')return 'ended';
        if(v.paused&&!v.ended&&v.autoplay!==false&&vs.wasPlaying)return 'paused';
        if(!v.paused)vs.wasPlaying=true;
        if(v.readyState<2)return 'nostart';
        if(!(v.videoWidth>0)||!(v.videoHeight>0))return 'empty';
        var t=v.currentTime;
        if(vs.lastT>=0&&t===vs.lastT&&!v.paused)vs.still++; else vs.still=0;
        vs.lastT=t;
        if(vs.still>=PG_FROZEN)return 'frozen';
        var l=pgLuma(v);
        if(l>=0&&l<PG_DARK)vs.dark++; else if(l>=0)vs.dark=0;
        if(vs.dark>=2)return 'black';
        return '';
    }

    // Detached: a box that held our stream lost it while the stream still runs
    // and the box is still on the page.
    function pgDetached(rec){
        var out=[];
        for(var k=0;k<rec.seen.length;k++){
            var v=rec.seen[k];
            if(!v||!v.isConnected)continue;
            if(v.srcObject==null){
                var trk=null;try{trk=rec.st.getVideoTracks()[0];}catch(e){}
                if(trk&&trk.readyState==='live')out.push(v);
            }
        }
        return out;
    }
    function pgPlay(v){
        try{v.setAttribute('playsinline','');}catch(e){}
        try{
            var p=v.play();
            if(p&&p.catch)p.catch(function(){try{v.muted=true;var q=v.play();if(q&&q.catch)q.catch(function(){});}catch(x){}});
        }catch(e){}
    }

    // The ladder. Each step returns quickly; its result is judged by the
    // next guard pass PG_STEP later.
    function pgFire(step,v,rec){
        var s=gs();
        var lv=s&&s._lv;
        switch(step){
        case 'clock':
            if(lv){lv.nextAt=0;try{if(lv.lay)paintLayer(lv.lay,lv.ctx,lv.cnv.width,lv.cnv.height,{clear:true,alpha:1});}catch(e){}}
            restartLoop(s);
            break;
        case 'play':
            if(v)pgPlay(v);
            break;
        case 'reattach':
            if(v){try{v.srcObject=null;v.srcObject=rec.st;}catch(e){}pgPlay(v);}
            break;
        case 'source':
            try{var t=rec.st.getVideoTracks()[0];if(t){t.enabled=false;t.enabled=true;}}catch(e){}
            try{if(rec.raw){var rt=rec.raw.getVideoTracks()[0];if(rt&&rt.requestFrame)rt.requestFrame();}}catch(e){}
            restartLoop(s);
            break;
        case 'route':
            try{
                var snd=(s._pcA&&s._pcA.getSenders)?s._pcA.getSenders()[0]:null;
                var direct=rec.raw?rec.raw.getVideoTracks()[0]:null;
                if(snd&&direct&&snd.replaceTrack){
                    snd.replaceTrack(null).then(function(){return snd.replaceTrack(direct);}).catch(function(){});
                }
            }catch(e){}
            break;
        case 'surface':
            if(lv&&lv.cnv){
                try{var w=lv.cnv.width;lv.cnv.width=w;lv.ctx=lv.cnv.getContext('2d');}catch(e){}
                lv.nextAt=0;
                restartLoop(s);
            }
            break;
        case 'resend':
            try{forceReinject();}catch(e){}
            break;
        }
    }
    function pgOrder(){
        var pg=gs()._pg;
        var o=PG_STEPS.slice();
        if(pg.pref>=0&&pg.pref<o.length){var p=o.splice(pg.pref,1)[0];o.unshift(p);}
        return o;
    }

    function pgLog(ev){
        var pg=gs()._pg;
        pg.seq=(pg.seq||0)+1;
        ev.n=pg.seq;
        pg.ev.push(ev);
        if(pg.ev.length>20)pg.ev.shift();
    }

    function pgVerdict(v,rec){
        if(v&&v.isConnected&&v.srcObject==null)return 'detached';
        return v?pgSymptom(v,rec,nowMs()):'';
    }
    function pgRun(v,rec,sym){
        var pg=gs()._pg;
        var now=nowMs();
        if(pg.busy||now<pg.coolUntil)return;
        pg.busy=1;
        var ev={t:Date.now(),sym:sym,steps:[],ok:'',ms:0};
        var order=pgOrder();
        var i=0,t0=now;
        var next=function(){
            var st=gs();
            if(!st||!st.a){pg.busy=0;return;}
            if(i>0&&!pgVerdict(v,rec)){
                ev.ok=ev.steps[ev.steps.length-1];
                ev.ms=Math.round(nowMs()-t0);
                pg.runs=0;pg.ex=0;
                pgLog(ev);pg.busy=0;
                return;
            }
            if(i>=order.length){
                ev.ms=Math.round(nowMs()-t0);
                pg.runs++;pg.ex=1;
                if(pg.runs>=PG_MAXRUNS)pg.coolUntil=nowMs()+PG_COOL;
                pgLog(ev);pg.busy=0;
                return;
            }
            var step=order[i++];
            ev.steps.push(step);
            try{pgFire(step,v,rec);}catch(e){}
            setTimeout(next,PG_STEP);
        };
        next();
    }
    function pgTick(){
        var s=gs();
        if(!s||!s.a||!_pgOwn.length)return;
        if(s._pg.busy)return;
        try{if(document.visibilityState==='hidden')return;}catch(e){}
        var now=nowMs();
        var vids=document.getElementsByTagName('video');
        for(var i=0;i<vids.length;i++){
            var v=vids[i];
            var rec=pgFind(v.srcObject);
            if(!rec)continue;
            if(rec.seen.indexOf(v)<0){rec.seen.push(v);try{v.setAttribute('playsinline','');}catch(e){}}
            var sym=pgSymptom(v,rec,now);
            if(sym){pgRun(v,rec,sym);return;}
        }
        for(var r=0;r<_pgOwn.length;r++){
            var lost=pgDetached(_pgOwn[r]);
            if(lost.length){pgRun(lost[0],_pgOwn[r],'detached');return;}
        }
    }

    function pgStart(){
        if(_pgIv)return;
        try{_pgIv=setInterval(function(){try{pgTick();}catch(e){}},PG_TICK);}catch(e){}
    }

    _s._pgPeek=function(){
        var pg=_s._pg;
        return {ev:pg.ev.slice(),ex:pg.ex,busy:pg.busy};
    };
    _s._pgAck=function(ids){
        if(!_s._pg||!_s._pg.ev||!ids||!ids.length)return 1;
        var keep=[];
        for(var i=0;i<_s._pg.ev.length;i++){
            var ev=_s._pg.ev[i];
            var drop=false;
            for(var j=0;j<ids.length;j++){if(ev&&ev.n===ids[j]){drop=true;break;}}
            if(!drop)keep.push(ev);
        }
        _s._pg.ev=keep;
        return 1;
    };
    _s._pgRead=function(){
        var out=_s._pgPeek();
        var ids=[];
        for(var i=0;i<out.ev.length;i++){if(out.ev[i]&&out.ev[i].n)ids.push(out.ev[i].n);}
        _s._pgAck(ids);
        return out;
    };


    // Puts a freshly built layer in place of the running one, in the same
    // frame, with no handover: the picture does not change, only the copy it
    // is drawn from. A clip picks up where the old one was.
    function swapLayer(s,lv,nl){
        var old=lv.lay;
        if(old&&old.k==='v'&&nl.k==='v'&&old.vid&&nl.vid){
            try{
                var t=old.vid.currentTime;
                if(t>0&&isFinite(nl.vid.duration)&&t<nl.vid.duration)nl.vid.currentTime=t;
            }catch(e){}
        }
        keepMoving(nl,lv.cnv.width,lv.cnv.height);
        paintLayer(nl,lv.ctx,lv.cnv.width,lv.cnv.height,{clear:true,alpha:1});
        lv.lay=nl;
        if(nl.rig&&old&&old.rig){
            // Same picture, same moment: the movement carries straight over.
            nl.rig.t0=old.rig.t0;nl.rig.sd=old.rig.sd;nl.rig.reAt=old.rig.reAt;
        }
        s._ve=(nl.k==='v')?nl.vid:null;
        if(old&&old!==nl)disposeLayer(old);
    }

    // Re-fits the running feed to its frame: when a better prepared copy has
    // landed since the layer was built, or the frame itself has changed, the
    // right copy is loaded off to the side and swapped in. Nothing happens
    // when the layer is already drawn from the copy the frame calls for.
    function refitLive(){
        var s=gs();
        if(!s||!s.a)return 'idle';
        var lv=s._lv;
        if(!lv||!lv.cnv||!lv.lay)return 'idle';
        if(lv.lay.live)return 'same';
        if(s._fx)return 'busy';
        var isBack=(lv.facing==='environment');
        var item=itemForLayer(lv.lay,isBack);
        if(!item||!item.u)return 'idle';
        var cw=lv.cnv.width,ch=lv.cnv.height;
        var want=pickVariant(item,cw,ch)||item.u;
        if(want===lv.lay.vsrc)return 'same';
        s._rfn=(s._rfn||0)+1;
        var mark=s._rfn;
        loadLayer(item,cw,ch,isBack).then(function(nl){
            var st=gs();
            // A newer refit, a switch-off, a reload, a handover or a
            // re-inject started since all win over this one.
            if(!st||!st.a||st._lv!==lv||st._rfn!==mark||st._fx||!lv.lay){disposeLayer(nl);return;}
            if(nl.vsrc===lv.lay.vsrc){disposeLayer(nl);return;}
            swapLayer(st,lv,nl);
            restartLoop(st);
        }).catch(function(){});
        return 'refit';
    }

    _s._refit=function(){try{return refitLive();}catch(e){return 'idle';}};

    // Changes the frame a running feed draws into, as a site's applyConstraints
    // asks for. The canvas is resized in place -- the captured stream simply
    // starts carrying the new size, the way a real camera reconfigures without
    // ending its track -- the layer is laid out again for the new frame, and
    // the prepared copy cut for that frame is swapped in behind it.
    function resizeLive(w,h){
        var s=gs();
        if(!s)return false;
        if(s._pendingLv||s._endPrevious)return false;
        var lv=s._lv;
        if(!lv||!lv.cnv||!(w>0)||!(h>0))return false;
        w=Math.round(w);h=Math.round(h);
        if(lv.cnv.width===w&&lv.cnv.height===h)return false;
        // A handover in flight belongs to the old frame.
        if(s._fx){
            if(s._fx.inc&&s._fx.inc!==lv.lay)disposeLayer(s._fx.inc);
            s._fx=null;s._fxc=null;
        }
        var held=document.createElement('canvas');
        held.width=lv.cnv.width;held.height=lv.cnv.height;
        try{held.getContext('2d').drawImage(lv.cnv,0,0);}catch(eHold){}
        lv.cnv.width=w;lv.cnv.height=h;
        // A resize resets the context, so the filter is set again.
        tuneContext(lv.ctx);
        try{lv.ctx.drawImage(held,0,0,w,h);}catch(eHold2){}
        var lay=lv.lay;
        if(lay){
            lay.cw=0;lay.ch=0;
            keepMoving(lay,w,h);
            paintLayer(lay,lv.ctx,w,h,{clear:false,alpha:1});
            if(lay.rig)lay.rig.reAt=nowMs()-lay.rig.t0;
        }
        try{refitLive();}catch(e){}
        try{reportStatus(lv.facing,true,!!(s._st&&s._st.getAudioTracks&&s._st.getAudioTracks().length));}catch(e2){}
        return true;
    }

    function getVirtStream(requestedFacing){
        var s=gs();
        var isBack=(requestedFacing==='environment');
        // If an un-faced / opposite-facing probe stream opened less than 1.2s
        // ago and is immediately being replaced (e.g. an initial 1080p probe
        // followed 47ms later by the real facingMode stream), roll back the
        // probe side's queue pointer so slot 0 is not burned unseen.
        if(s._lastOpen&&(nowMs()-s._lastOpen.at)<1200&&s._lastOpen.isBack!==isBack){
            if(s._lastOpen.isBack)s.bi=s._lastOpen.prevIdx;
            else s.fi=s._lastOpen.prevIdx;
            s._lastOpen=null;
            reportQueue();
        }
        s._openGen=(s._openGen||0)+1;
        var openGen=s._openGen;
        // Leave the previous canvas painted until the new layer is ready.
        // cleanup still runs before the new stream is built, but the canvas
        // pixels are copied forward by initCanvas.
        var heldFrame=null;
        try{
            if(s._c){
                heldFrame=document.createElement('canvas');
                heldFrame.width=s._c.width;heldFrame.height=s._c.height;
                heldFrame.getContext('2d').drawImage(s._c,0,0);
            }
        }catch(eHold){heldFrame=null;}
        var previousStream=s._st;
        var previousPcA=s._pcA,previousPcB=s._pcB;
        var previousLive=s._lv,previousVideo=s._ve,previousAudio=s._ac;
        var previousFade=s._fx;
        var previousGen=s._streamGen||0;
        cleanup();
        if(heldFrame)s._heldFrame=heldFrame;
        var endPrevious=function(){
            if(previousStream){
                try{previousStream.getTracks().forEach(function(t){t.stop();});}catch(ePrev){}
                previousStream=null;
            }
            var st=gs();
            if(previousFade){
                try{disposeLayer(previousFade.out);disposeLayer(previousFade.inc);}catch(eFade){}
                if(st&&st._fx===previousFade)st._fx=null;
                previousFade=null;
            }
            if(previousLive){
                try{disposeLayer(previousLive.lay);}catch(eLay){}
                if(st&&st._lv===previousLive)st._lv=null;
                previousLive=null;
            }
            if(previousVideo){
                try{previousVideo.pause();previousVideo.removeAttribute('src');previousVideo.load();}catch(eVid){}
                if(st&&st._ve===previousVideo)st._ve=null;
            }
            previousVideo=null;
            if(previousAudio){
                try{previousAudio.close();}catch(eAud){}
                if(st&&st._ac===previousAudio)st._ac=null;
            }
            previousAudio=null;
            if(st&&st._pcA===previousPcA){st._pcA=null;st._pcB=null;}
            try{if(previousPcA)previousPcA.close();}catch(ePcA){}
            try{if(previousPcB)previousPcB.close();}catch(ePcB){}
            previousPcA=null;previousPcB=null;
        };
        s._endPrevious=endPrevious;
        var prevIdx=isBack?(s.bi||0):(s.fi||0);
        var itemSide=isBack;
        var item=currentSeqItem(isBack);
        if(!item){item=currentSeqItem(!isBack);if(item)itemSide=!isBack;}
        var imgSrc=null,vidSrc=null;
        if(item){
            if(item.t==='v')vidSrc=item.u;
            else imgSrc=item.u;
        }else{
            imgSrc=isBack?(s.bis||s.fis||s.is):(s.fis||s.bis||s.is);
            vidSrc=isBack?(s.bvs||s.fvs||s.vs):(s.fvs||s.bvs||s.vs);
        }
        var p;
        if(imgSrc)p=imageStream(requestedFacing,item,imgSrc);
        else if(vidSrc)p=videoStream(requestedFacing,item,vidSrc);
        else{
            // Nothing new to show. Put the previous feed back in charge.
            s._st=previousStream;
            s._lv=previousLive;
            s._ve=previousVideo;
            s._ac=previousAudio;
            s._pcA=previousPcA;
            s._pcB=previousPcB;
            s._streamGen=previousGen;
            s._endPrevious=null;
            try{schedLoop();}catch(eLoop){}
            return Promise.reject(new DOMException('Could not start video source','NotFoundError'));
        }
        return p.then(function(st){
            if(openGen!==s._openGen){
                try{st.getTracks().forEach(function(t){t.stop();});}catch(eStop){}
                return Promise.reject(new DOMException('Could not start video source','AbortError'));
            }
            // Native learns which slot is live only after handoff commits _lv.
            var servedIdx=itemSide?(s.bi||0):(s.fi||0);
            if(item&&typeof item.i==='number')servedIdx=item.i;
            s._pendingServe={
                isBack:itemSide,
                slot:servedIdx,
                prevIdx:prevIdx,
                advance:true,
                itemT:(item&&item.t)?item.t:''
            };
            return st;
        },function(err){
            var st=gs();
            if(st){
                if(st._pendingVe){
                    try{st._pendingVe.pause();st._pendingVe.removeAttribute('src');st._pendingVe.load();}catch(eBad){}
                }
                if(st._ve&&st._ve!==previousVideo){
                    try{st._ve.pause();st._ve.removeAttribute('src');st._ve.load();}catch(eBad2){}
                }
                st._st=previousStream;
                st._lv=previousLive;
                st._ve=previousVideo;
                st._ac=previousAudio;
                st._pcA=previousPcA;
                st._pcB=previousPcB;
                st._streamGen=previousGen;
                if(st._pendingSt){
                    try{st._pendingSt.getTracks().forEach(function(t){t.stop();});}catch(ePendSt){}
                }
                if(st._pendingLv){
                    try{disposeLayer(st._pendingLv.lay);}catch(ePendLay){}
                }
                st._pendingLv=null;
                st._pendingSt=null;
                st._pendingVe=null;
                try{if(st._pendingPcA)st._pendingPcA.close();}catch(ePendA){}
                try{if(st._pendingPcB)st._pendingPcB.close();}catch(ePendB){}
                st._pendingPcA=null;
                st._pendingPcB=null;
                st._endPrevious=null;
            }
            try{schedLoop();}catch(eLoop){}
            return Promise.reject(err);
        });
    }

    function addSilentAudio(stream){
        try{
            var s=gs();
            var AC=_OrigAudioCtx||window.AudioContext||window.webkitAudioContext;
            if(!AC)return stream;
            var ac=new AC();
            if(s){
                if(s._ac){try{s._ac.close();}catch(_ac0){}}
                s._ac=ac;
            }
            var dest=ac.createMediaStreamDestination();
            var osc=ac.createOscillator();
            var gain=ac.createGain();
            gain.gain.value=0;
            osc.connect(gain);
            gain.connect(dest);
            osc.start();
            stream.addTrack(dest.stream.getAudioTracks()[0]);
            patchAudioTrack(stream);
        }catch(e){}
        return stream;
    }

    // The serializer lives once on the shared prototype, exactly where a real
    // one lives — a per-instance own property would be readable by inspection
    // and no real device carries one.
    var _miProtoDone=false;
    function ensureDeviceInfoProto(){
        if(_miProtoDone)return;
        _miProtoDone=true;
        try{
            var MIP=(window.MediaDeviceInfo&&MediaDeviceInfo.prototype)||null;
            if(!MIP)return;
            Object.defineProperty(MIP,'toJSON',{
                value:maskNative(function toJSON(){
                    return {deviceId:this.deviceId,groupId:this.groupId,kind:this.kind,label:this.label};
                },'toJSON'),
                writable:true,configurable:true,enumerable:false
            });
        }catch(e){}
    }

    function makeDeviceInfo(deviceId,groupId,kind,label){
        var info=Object.create(MediaDeviceInfo.prototype);
        Object.defineProperties(info,{
            deviceId:{value:deviceId,writable:false,enumerable:true,configurable:true},
            groupId:{value:groupId,writable:false,enumerable:true,configurable:true},
            kind:{value:kind,writable:false,enumerable:true,configurable:true},
            label:{value:label,writable:false,enumerable:true,configurable:true}
        });
        ensureDeviceInfoProto();
        return info;
    }

    function extractFacing(vidC){
        if(!vidC||typeof vidC!=='object')return null;
        var fm=vidC.facingMode;
        if(!fm)return null;
        if(typeof fm==='string')return fm;
        if(typeof fm==='object'){
            if(fm.exact)return typeof fm.exact==='string'?fm.exact:(Array.isArray(fm.exact)?fm.exact[0]:null);
            if(fm.ideal)return typeof fm.ideal==='string'?fm.ideal:(Array.isArray(fm.ideal)?fm.ideal[0]:null);
        }
        return null;
    }

    function extractDeviceId(vidC){
        if(!vidC||typeof vidC!=='object')return null;
        var did=vidC.deviceId;
        if(!did)return null;
        if(typeof did==='string')return did;
        if(typeof did==='object'){
            if(did.exact)return typeof did.exact==='string'?did.exact:(Array.isArray(did.exact)?did.exact[0]:null);
            if(did.ideal)return typeof did.ideal==='string'?did.ideal:(Array.isArray(did.ideal)?did.ideal[0]:null);
        }
        return null;
    }

    // ---- Keeping the permission answer and the device list in step ---------
    // A named device list sitting beside a "prompt" permission answer is a
    // contradiction no real phone produces, so the two are driven by one flag.
    // Installed on first real use only, so with the audited list off it is
    // never installed at all.
    var _permInfo=new WeakMap();
    var _permProtoDone=false;
    var _permQueryDone=false;

    function ensurePermProto(){
        if(_permProtoDone)return;
        _permProtoDone=true;
        try{
            var PP=window.PermissionStatus&&PermissionStatus.prototype;
            if(!PP)return;
            var d=Object.getOwnPropertyDescriptor(PP,'state');
            if(!d||!d.get)return;
            var orig=d.get;
            Object.defineProperty(PP,'state',{
                get:maskNative(function(){
                    try{
                        var v=_permInfo.get(this);
                        if(typeof v==='string')return v;
                    }catch(e){}
                    return orig.call(this);
                },'get state'),
                set:undefined,configurable:true,enumerable:true
            });
        }catch(e){}
    }

    function ensurePermissionAnswer(){
        if(_permQueryDone)return;
        _permQueryDone=true;
        try{
            if(!navigator.permissions||!navigator.permissions.query)return;
            var origQ=navigator.permissions.query;
            navigator.permissions.query=maskNative(function query(desc){
                var p=origQ.apply(this,arguments);
                try{
                    var s=gs();
                    var n=desc&&desc.name;
                    if(!s||!s.auditList||!s.auditList.length)return p;
                    if(n!=='camera'&&n!=='microphone')return p;
                    if(!p||typeof p.then!=='function')return p;
                    ensurePermProto();
                    return p.then(function(st){
                        try{
                            // Held off to the side, because a real answer keeps
                            // its state on the shared prototype, not on itself.
                            // Camera and microphone answer separately, from their
                            // own grants.
                            _permInfo.set(st,((n==='microphone')?s.grm:s.gr)?'granted':'prompt');
                        }catch(e){}
                        return st;
                    });
                }catch(e2){}
                return p;
            },'query');
        }catch(e){}
    }

    // Pipeline health, read by the app's own heartbeat through the state
    // accessor. Every answer is a plain comparison against references this
    // script captured itself, and the reader lives behind the state token,
    // so page code has no way in. Nothing here installs or wraps anything.
    _s._gumw=MediaDevices.prototype.getUserMedia;
    _s._enuw=MediaDevices.prototype.enumerateDevices;
    _s._health=function(){
        var out={a:_s.a?1:0,gum:0,enu:0,clk:1,live:_s._lv?1:0,frz:_s.frz?1:0,tick:0,hard:_s.hard?1:0,fps:(_s._lv&&_s._lv.measuredFps)?Math.round(_s._lv.measuredFps*10)/10:0};
        try{out.gum=(_s._gumw&&MediaDevices.prototype.getUserMedia===_s._gumw)?1:0;}catch(e){}
        try{out.enu=(_s._enuw&&MediaDevices.prototype.enumerateDevices===_s._enuw)?1:0;}catch(e){}
        try{if(_s._clk)out.clk=(HTMLInputElement.prototype.click===_s._clk)?1:0;}catch(e){}
        try{out.tick=_s._tick?Math.max(0,Math.round(nowMs()-_s._tick)):0;}catch(e){}
        return out;
    };

    // The file path is untouched: same bytes, same name, same photo details.
    // The two optional arguments only pick WHICH of the user's own items goes
    // out — they never alter the item itself.
    function fslApplyFileNow(input,ovFacing,ovSlot){
        var s=gs();
        if(!s||!s.a)return false;
        if(!hasAnyMedia(s))return false;
        var cap=(input.getAttribute('capture')||'').toLowerCase();
        var isBack=false;
        if(ovFacing==='environment')isBack=true;
        else if(ovFacing==='user')isBack=false;
        else if(cap==='environment')isBack=true;
        else if(cap==='user')isBack=false;
        else isBack=(s.defFacing==='environment');
        var item=currentSeqItem(isBack);
        if(typeof ovSlot==='number'){
            var oseq=isBack?(s.bseq||[]):(s.fseq||[]);
            for(var oi=0;oi<oseq.length;oi++){
                if(oseq[oi]&&oseq[oi].i===ovSlot){
                    item=oseq[oi];
                    // Move the queue to the chosen item so the advance below steps
                    // on from here, not from wherever the queue happened to sit.
                    if(isBack)s.bi=oi; else s.fi=oi;
                    break;
                }
            }
        }
        var imgSrc=null,vidSrc=null;
        if(item){
            if(item.t==='v')vidSrc=item.u; else imgSrc=item.u;
        }else{
            imgSrc=isBack?(s.bis||s.fis||s.is):(s.fis||s.bis||s.is);
            vidSrc=isBack?(s.bvs||s.fvs||s.vs):(s.fvs||s.bvs||s.vs);
        }
        var ac=(input.getAttribute('accept')||'').toLowerCase();
        var wv=ac.indexOf('video')>=0&&ac.indexOf('image')<0;
        var ts=Date.now();
        // A real phone counts up from wherever it last was. Per page the
        // counter starts anywhere and only rises, so names neither repeat nor
        // run backwards.
        if(!s.imgSeq)s.imgSeq=1000+Math.floor(Math.random()*8999);
        var seqNum=s.imgSeq;
        s.imgSeq=(s.imgSeq+1>9999)?1000:(s.imgSeq+1);
        var imgName='IMG_'+seqNum+'.JPG';
        var vidName='IMG_'+seqNum+'.MOV';
        var p;
        // Prefer the media item's real slot index (i) over queue position,
        // so Take Photo hits the correct source when sequences are sparse.
        var seqIdx=(item&&typeof item.i==='number')?item.i:(isBack?(s.bi||0):(s.fi||0));
        if(seqIdx<0||seqIdx>1)seqIdx=0;
        var exifImgUrl=(isBack?'fslimage://back':'fslimage://front')+'?i='+seqIdx+'&t='+ts;
        if(!wv){
            p=fetch(exifImgUrl).then(function(r){
                if(!r.ok)throw new Error('no exif image');
                return r.blob();
            }).then(function(b){
                return new File([b],imgName,{type:'image/jpeg',lastModified:ts});
            }).catch(function(){
                if(imgSrc){
                    return fetch(imgSrc).then(function(r){return r.blob();}).then(function(b){
                        return new File([b],imgName,{type:'image/jpeg',lastModified:ts});
                    });
                }else if(s._c){
                    return new Promise(function(ok){
                        var done=false;
                        var finish=function(f){if(done)return;done=true;ok(f||null);};
                        try{
                            s._c.toBlob(function(b){
                                finish(b?new File([b],imgName,{type:'image/jpeg',lastModified:ts}):null);
                            },'image/jpeg',0.92);
                        }catch(e){finish(null);}
                        // A failed encode must resolve eventually, never wait
                        // forever with no file and no error.
                        setTimeout(function(){finish(null);},4000);
                    });
                }
                return null;
            });
        }else{
            if(vidSrc){
                p=fetch(vidSrc).then(function(r){return r.blob();}).then(function(b){
                    var m=b.type||'video/quicktime';
                    return new File([b],vidName,{type:m,lastModified:ts});
                });
            }else{
                p=fetch(exifImgUrl).then(function(r){
                    if(!r.ok)throw new Error('no exif image');
                    return r.blob();
                }).then(function(b){
                    return new File([b],imgName,{type:'image/jpeg',lastModified:ts});
                }).catch(function(){
                    if(imgSrc){
                        return fetch(imgSrc).then(function(r){return r.blob();}).then(function(b){
                            return new File([b],imgName,{type:'image/jpeg',lastModified:ts});
                        });
                    }
                    return null;
                });
            }
        }
        p.then(function(f){
            if(!f)return;
            try{
                var dt=new DataTransfer();
                dt.items.add(f);
                input.files=dt.files;
            }catch(ex){
                // A non-native own `files` accessor on the input is a hard flag
                // on trust scanners. If the genuine setter path failed, the
                // input stays empty — never leave a wrapped accessor behind.
                fslErr('file',ex);
                return;
            }
            advanceSeq(isBack);
            input.dispatchEvent(new Event('input',{bubbles:true}));
            input.dispatchEvent(new Event('change',{bubbles:true}));
        }).catch(function(){});
        return true;
    }

    // With the file prompt off this is one boolean check then the original path.
    // A per-input cooldown swallows the echo a page creates by re-opening the
    // dialog from inside its own change handler — that used to re-inject
    // forever. It also folds the touchend+click double-fire of one tap into a
    // single injection, which a native dialog would too.
    var _lastFileOpen=new WeakMap();
    function fslApplyFile(input){
        var s=gs();
        if(!s||!s.a)return false;
        if(!hasAnyMedia(s))return false;
        var _now=Date.now();
        var _prev=_lastFileOpen.get(input)||0;
        if(_now-_prev<500)return true;
        _lastFileOpen.set(input,_now);
        if(!s.prf)return fslApplyFileNow(input,null,null);
        var cap=(input.getAttribute('capture')||'').toLowerCase();
        var facing=(cap==='environment')?'environment':((cap==='user')?'user':(s.defFacing==='environment'?'environment':'user'));
        askNative('file',{facing:facing,accept:(input.getAttribute('accept')||'')}).then(function(d){
            if(d&&d.cancel)return;
            fslApplyFileNow(input,(d&&d.facing)?d.facing:null,(d&&typeof d.slot==='number')?d.slot:null);
        });
        return true;
    }

    // Makes a wrapper report itself as built-in code. The disguise is shared
    // across same-origin frames and itself reads as native, so a checker
    // probing wrapper sources through any frame's toString sees built-in code.
    function maskNative(fn,name){
        var s=gs();
        if(!s||!s.mask)return fn;
        // Routed through the shared disguise so the wrapper carries no own
        // toString of its own -- a real function has none, and an extra one is
        // exactly what a page checking Object.getOwnPropertyNames would find.
        return asNative(fn,name);
    }

    // Decides what to do with a file input the page is about to open.
    // 'ignore'  - not ours, leave the page alone
    // 'inject'  - fill it from the configured media (today's behaviour)
    // 'picker'  - drop `capture` so the real iOS Photos sheet opens
    // 'native'  - fully hands off, the real camera opens
    function capturePolicy(s,input){
        if(!input||input.type!=='file')return 'ignore';
        if(!input.hasAttribute('capture'))return 'ignore';
        if(!s.np)return 'inject';
        if(s.capMode==='picker')return 'picker';
        if(s.capMode==='native')return 'native';
        return 'inject';
    }

    // In picker mode the attribute must be gone before the default action runs,
    // otherwise iOS opens the camera instead of the photo library.
    function relaxCaptureAttribute(input){
        try{
            if(input.hasAttribute('capture'))input.removeAttribute('capture');
        }catch(e){}
    }

    if(!_s.hard){
        var _origIClick=HTMLInputElement.prototype.click;
        HTMLInputElement.prototype.click=maskNative(function click(){
            var s=gs();
            if(s&&this.type==='file'){
                var pol=capturePolicy(s,this);
                if(pol==='picker')relaxCaptureAttribute(this);
                else if(pol==='inject'&&s.a&&fslApplyFile(this))return;
            }
            return _origIClick.apply(this,arguments);
        },'click');
        _s._clk=HTMLInputElement.prototype.click;
    }

    function resolveFileInput(t){
        if(!t)return null;
        if(t.tagName==='INPUT'&&t.type==='file')return t;
        if(t.closest){
            var lb=t.closest('label');
            if(lb){
                var fi=lb.getAttribute('for');
                if(fi){
                    var fe=document.getElementById(fi);
                    if(fe&&fe.tagName==='INPUT'&&fe.type==='file')return fe;
                }
                return lb.querySelector('input[type="file"]');
            }
        }
        return null;
    }

    document.addEventListener('click',function(e){
        var s=gs();
        if(!s)return;
        var inp=resolveFileInput(e.target);
        if(!inp)return;
        var pol=capturePolicy(s,inp);
        if(pol==='picker'){relaxCaptureAttribute(inp);return;}
        if(pol!=='inject'||!s.a)return;
        e.preventDefault();
        e.stopImmediatePropagation();
        fslApplyFile(inp);
    },true);

    document.addEventListener('pointerdown',function(e){
        var s=gs();
        if(!s)return;
        var t=e.target;
        if(t.tagName!=='INPUT'||t.type!=='file')return;
        var pol=capturePolicy(s,t);
        // Strip before the default action so the photo library opens, not the camera.
        if(pol==='picker'){relaxCaptureAttribute(t);return;}
        // Nothing to do here: the touchend and change handlers below own the
        // inject path. A flag written onto the input would be readable by the
        // page and was never read back.
    },true);

    document.addEventListener('touchend',function(e){
        var s=gs();
        if(!s||!s.a)return;
        var t=e.target;
        if(t.tagName!=='INPUT'||t.type!=='file')return;
        if(capturePolicy(s,t)!=='inject')return;
        e.preventDefault();
        fslApplyFile(t);
    },true);

    if(!_s.hard){
        var _origShowPicker=null;
        if(HTMLInputElement.prototype.showPicker){
            _origShowPicker=HTMLInputElement.prototype.showPicker;
            HTMLInputElement.prototype.showPicker=maskNative(function showPicker(){
                var s=gs();
                if(s&&this.type==='file'){
                    var pol=capturePolicy(s,this);
                    if(pol==='picker')relaxCaptureAttribute(this);
                    else if(pol==='inject'&&s.a&&fslApplyFile(this))return;
                }
                return _origShowPicker.apply(this,arguments);
            },'showPicker');
        }
    }

    // The catch is self-contained on purpose: if a failure ever lands before
    // the error helper itself is reachable, the catch must still survive
    // silently rather than turn one swallowed error into a second one.
    }catch(e){try{fslErr('patch',e);}catch(_e){}}
    })();
    """

    /// The header from the recorded report, never one derived from this app.
    ///
    /// An app can only read the OS version it is running on. A browser reports its
    /// own browser version, and those are two different numbers on this device, so
    /// building the header from the OS version announced `Version/18.7` where the
    /// recorded report says `Version/27.0`. That put the very first thing a site
    /// reads in contradiction with every answer the page then gives and with the
    /// photo stamp — the disagreement between values, which is what actually gets
    /// a device noticed.
    ///
    /// Taking it from the reference sheet also means the settable version reaches
    /// the header, the page answers and the stamp from one place.
    static func safariUserAgent(for audit: DeviceAuditProfile) -> String {
        audit.web.userAgent
    }

    /// The header for surfaces that read the plain sheet, reconciled with the
    /// engine's own readings. Surfaces that go through the behavior store get
    /// the reconciled sheet already; this keeps the direct callers on the same
    /// story.
    static var safariUserAgent: String {
        safariUserAgent(for: DeviceAuditProfile.iPhone.reconciled(with: EngineIdentityProbe.latest))
    }

    /// A web-facing identifier is always a 40-hex digest. Any value captured
    /// or defaulted in another shape — a raw AVFoundation unique ID, a UUID —
    /// is re-derived from, so the raw string never reaches the page.
    static func webShapedId(_ raw: String?) -> String? {
        guard let v = raw, !v.isEmpty, !AuditIdentifier.isShaped(v) else { return raw }
        return AuditIdentifier.expand(v)
    }

    private static func buildDeviceProfileJS(dev: CameraDeviceSpec, facingMode: String, realSnapshot: MediaSnapshot?) -> String {
        let realSettings = realSnapshot?.trackSettings
        let realCaps = realSnapshot?.trackCapabilities
        let realVideoDevice = realSnapshot?.devices.first { $0.kind == "videoinput" }

        let shapedWebDid = AuditIdentifier.isShaped(dev.webDeviceId) ? dev.webDeviceId : nil
        let shapedWebGid = AuditIdentifier.isShaped(dev.webGroupId) ? dev.webGroupId : nil
        let deviceId = shapedWebDid
            ?? (facingMode == "user" ? webShapedId(realSettings?.deviceId) : nil)
            ?? webShapedId(realVideoDevice?.deviceId)
            ?? AuditIdentifier.expand(dev.uniqueID)
        let groupId = shapedWebGid
            ?? (facingMode == "user" ? webShapedId(realSettings?.groupId) : nil)
            ?? webShapedId(realVideoDevice?.groupId)
            ?? AuditIdentifier.expand(dev.uniqueID, salt: 0x9E37)
        // Safari-style web names (not AVFoundation / CanvasCapture names).
        let label = facingMode == "user" ? "Front Camera" : "Back Camera"
        let width = (facingMode == "user" ? realSettings?.width : nil) ?? dev.activeWidth
        let height = (facingMode == "user" ? realSettings?.height : nil) ?? dev.activeHeight
        let fps = (facingMode == "user" ? realSettings.map { Int($0.frameRate) } : nil) ?? Int(dev.activeFrameRate)
        let trackLabel = label

        let maxWidth = (facingMode == "user" ? realCaps?.widthMax : nil) ?? dev.maxWidth
        let maxHeight = (facingMode == "user" ? realCaps?.heightMax : nil) ?? dev.maxHeight
        let minWidth = (facingMode == "user" ? realCaps?.widthMin : nil) ?? 1
        let minHeight = (facingMode == "user" ? realCaps?.heightMin : nil) ?? 1
        let maxFPS = (facingMode == "user" ? realCaps.map { Int($0.frameRateMax) } : nil) ?? Int(dev.maxFrameRate)
        let minFPS = (facingMode == "user" ? realCaps.map { Int($0.frameRateMin) } : nil) ?? Int(dev.minFrameRate)

        let eDid = jsEscaped(deviceId)
        let eGid = jsEscaped(groupId)
        let eHandle = jsEscaped(String(deviceId.prefix(8)).lowercased())
        let eLbl = jsEscaped(label)
        let eTlbl = jsEscaped(trackLabel)

        return """
        {
            h:'\(eHandle)',
            pinDid:'\(eDid)',
            pinGid:'\(eGid)',
            deviceId:'\(eDid)',
            groupId:'\(eGid)',
            label:'\(eLbl)',
            trackLabel:'\(eTlbl)',
            width:\(width),
            height:\(height),
            frameRate:\(fps),
            facingMode:'\(facingMode)',
            maxWidth:\(maxWidth),
            maxHeight:\(maxHeight),
            minWidth:\(minWidth),
            minHeight:\(minHeight),
            maxFrameRate:\(maxFPS),
            minFrameRate:\(minFPS),
            capFacingModes:['\(facingMode)'],
            capResizeModes:['none','crop-and-scale']
        }
        """
    }

    private static func buildMicProfileJS(mic: MicrophoneDeviceSpec, realSnapshot: MediaSnapshot?) -> String {
        let realAudioDevice = realSnapshot?.devices.first { $0.kind == "audioinput" }

        let deviceId = webShapedId(realAudioDevice?.deviceId) ?? mic.webDeviceId
        let groupId = webShapedId(realAudioDevice?.groupId) ?? mic.webGroupId
        let label = "iPhone Microphone"
        let sampleRate = mic.testSampleRate ?? mic.sampleRate
        let channelCount = mic.testChannelCount ?? mic.channelCount

        let eDid = jsEscaped(deviceId)
        let eGid = jsEscaped(groupId)
        let eHandle = jsEscaped(String(deviceId.prefix(8)).lowercased())
        let eGroupHandle = jsEscaped(String(groupId.prefix(8)).lowercased())
        let eLbl = jsEscaped(label)

        return """
        {
            h:'\(eHandle)',
            gh:'\(eGroupHandle)',
            pinDid:'\(eDid)',
            pinGid:'\(eGid)',
            deviceId:'\(eDid)',
            groupId:'\(eGid)',
            label:'\(eLbl)',
            sampleRate:\(Int(sampleRate)),
            channelCount:\(channelCount),
            maxSampleRate:\(Int(sampleRate)),
            maxChannelCount:\(channelCount),
            latency:0.01
        }
        """
    }

    static func profileApplyScript(
        from profile: DeviceProfile,
        skipEnvironmentLocks: Bool = false,
        realSnapshot: MediaSnapshot? = nil
    ) -> String {
        let realSnapshot = realSnapshot ?? profile.mediaTestResult?.realSnapshot
        let scannedFrontWebCam = profile.webKitCameras?.first(where: { $0.label == "Front Camera" })
            ?? profile.webKitCameras?.first(where: { $0.facingMode == "user" })
        let scannedBackWebCam = profile.webKitCameras?.first(where: { $0.label == "Back Camera" })
            ?? profile.webKitCameras?.first(where: { $0.facingMode == "environment" })
        let scannedWebMic = profile.webKitMicrophones?.first

        guard let frontDev = profile.frontCamera ?? profile.cameras.first else {
            return ""
        }

        var frontSpec = frontDev
        if let scannedFrontWebCam {
            frontSpec.webDeviceId = scannedFrontWebCam.deviceId
            frontSpec.webGroupId = scannedFrontWebCam.groupId
        }
        let frontProfileJS = buildDeviceProfileJS(dev: frontSpec, facingMode: "user", realSnapshot: realSnapshot)

        var backProfileJS = "null"
        if var backDev = profile.backCamera {
            if let scannedBackWebCam {
                backDev.webDeviceId = scannedBackWebCam.deviceId
                backDev.webGroupId = scannedBackWebCam.groupId
            }
            backProfileJS = buildDeviceProfileJS(dev: backDev, facingMode: "environment", realSnapshot: nil)
        }

        var micProfileJS = "null"
        if var mic = profile.primaryMicrophone {
            if let scannedWebMic {
                mic.webDeviceId = scannedWebMic.deviceId
                mic.webGroupId = scannedWebMic.groupId
            }
            micProfileJS = buildMicProfileJS(mic: mic, realSnapshot: realSnapshot)
        }

        let fingerprintJS = buildFingerprintStabilizationJS(
            from: profile,
            skipEnvironmentLocks: skipEnvironmentLocks
        )

        return """
        (function(){
        var s=\(StyleSheetProvider.fslStateAccessorJS);
        if(!s)return;
        s.fp=\(frontProfileJS);
        s.bp=\(backProfileJS);
        s.mp=\(micProfileJS);
        if(s._siteIds)s._siteIds();
        })();
        \(fingerprintJS)
        """
    }

    // MARK: - Fingerprint Stabilization

    static func buildFingerprintStabilizationJS(
        from profile: DeviceProfile,
        skipEnvironmentLocks: Bool = false
    ) -> String {
        // Genuine hardware screen, viewport, CPU core count, audio, canvas, and
        // WebGL responses are left untouched on the physical iPhone so there is
        // never any mismatch between `screen.width`/`screen.height`, the live
        // viewport (`window.innerWidth`), CSS media queries, or WebGL 1/2
        // contexts.
        _ = profile
        _ = skipEnvironmentLocks
        return ""
    }

    // MARK: - Constraint Logging JS

    static var constraintLoggingScript: String {
        return """
        (function(){
        'use strict';
        try{
        var s=\(StyleSheetProvider.fslStateAccessorJS);
        if(!s)return;
        if(!s._constraintLog)s._constraintLog=[];
        var _origGUM=MediaDevices.prototype.getUserMedia;
        var _wrappedGUM=MediaDevices.prototype.getUserMedia;
        if(s._gumWrapped)return;
        s._gumWrapped=true;
        var _realGUM=_origGUM;
        var _seq=0;
        // Masked through the shared disguise, so the logging wrapper's source
        // never reads as visible script.
        MediaDevices.prototype.getUserMedia=(s._asNative||function(f){return f;})(function getUserMedia(constraints){
            var t0=Date.now();
            var entry={
                id:'c'+t0+'-'+(++_seq),
                timestamp:t0,
                url:window.location.href,
                frame:(window.top===window)?'main':'sub',
                constraints:JSON.stringify(constraints||{}),
                result:'pending',
                fallbackReason:null,
                done:false
            };
            s._constraintLog.push(entry);
            if(s._constraintLog.length>100)s._constraintLog.shift();
            s._route=null;
            var p;
            try{p=_realGUM.call(this,constraints);}
            catch(sync){p=Promise.reject(sync);}
            // The route is read where it settles: the served answer is what
            // names the device the track really carries, and that lands during
            // the open, not before it. The synchronous read stays as the
            // fallback for an ask that never resolves.
            var grabRoute=function(){
                try{if(s._route)entry.route=JSON.stringify(s._route);}catch(_r2){}
            };
            grabRoute();
            return p.then(function(stream){
                grabRoute();
                var vt=stream.getVideoTracks()[0];
                if(vt&&vt.getSettings){
                    entry.result=JSON.stringify(vt.getSettings());
                    try{entry.track=vt.label||'';}catch(_l){}
                }else{
                    entry.result='no-video-track';
                }
                entry.wasSuccessful=true;
                entry.ms=Date.now()-t0;
                entry.done=true;
                return stream;
            },function(err){
                grabRoute();
                entry.result='error: '+((err&&err.name)||'unknown');
                entry.fallbackReason=((err&&err.message)||'')+((err&&err.constraint)?(' ['+err.constraint+']'):'');
                entry.wasSuccessful=false;
                entry.ms=Date.now()-t0;
                entry.done=true;
                throw err;
            });
        },'getUserMedia');
        // The logger wraps on top of the patch's own hook, so the health
        // reader's reference has to follow the final value.
        if(s)s._gumw=MediaDevices.prototype.getUserMedia;
        }catch(e){}
        })();
        """
    }

    static var constraintLogReadScript: String {
        constraintLogDrainScript
    }

    /// Copies finished rows without dropping them. A timed-out native read
    /// must not lose the page log; drain runs only after the copy is in.
    static var constraintLogPeekScript: String {
        constraintLogScript(drain: false)
    }

    static var constraintLogDrainScript: String {
        constraintLogScript(drain: true)
    }

    /// Drops only the rows already copied into the app, and only while they
    /// still match the peeked result. A row that finishes between peek and
    /// drain stays for the next harvest.
    static func constraintLogDrainScript(rows: [(timestamp: Double, result: String, done: Bool, stalled: Bool)]) -> String {
        let encoded = rows.map { row in
            let result = row.result
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "{t:\(row.timestamp),r:'\(result)',d:\(row.done ? "true" : "false"),s:\(row.stalled ? "true" : "false")}"
        }.joined(separator: ",")
        return """
        (function(){
        var s=\(fslStateAccessorJS);
        if(!s||!s._constraintLog)return '[]';
        var rows=[\(encoded)];
        var keep=[];
        for(var i=0;i<s._constraintLog.length;i++){
            var e=s._constraintLog[i];
            var drop=false;
            for(var j=0;j<rows.length;j++){
                if(e.timestamp!==rows[j].t)continue;
                if(rows[j].s&&!e.done){drop=true;break;}
                if((e.result||'')===rows[j].r&&!!e.done===rows[j].d){drop=true;break;}
            }
            if(!drop)keep.push(e);
        }
        s._constraintLog=keep;
        return JSON.stringify(keep.length);
        })();
        """
    }

    private static func constraintLogScript(drain: Bool) -> String {
        let drainJS = drain ? "s._constraintLog=keep;" : ""
        return """
        (function(){
        var s=\(StyleSheetProvider.fslStateAccessorJS);
        if(!s||!s._constraintLog)return '[]';
        // Hand back finished entries. Drain drops them only after native has
        // the copy. Pending ones stay until they resolve, or are reported
        // once as stalled after the prompt timeout window has elapsed.
        var stallMs=(((s&&s.prsec)||20)*1000)+3000;
        if(stallMs<15000)stallMs=15000;
        var now=Date.now(),out=[],keep=[];
        for(var i=0;i<s._constraintLog.length;i++){
            var e=s._constraintLog[i];
            if(e.done){out.push(e);}
            else if(now-e.timestamp>stallMs){
                var stalled={};
                for(var k in e){stalled[k]=e[k];}
                stalled.result='stalled: no answer after '+(now-e.timestamp)+'ms';
                stalled.wasSuccessful=false;
                stalled.done=true;
                out.push(stalled);
                if(\(drain ? "true" : "false")){e.result=stalled.result;e.wasSuccessful=false;e.done=true;}
                else keep.push(e);
            }
            else keep.push(e);
        }
        \(drainJS)
        return JSON.stringify(out);
        })();
        """
    }

    static var constraintLogClearScript: String {
        return """
        (function(){
        var s=\(StyleSheetProvider.fslStateAccessorJS);
        if(s)s._constraintLog=[];
        })();
        """
    }
}
