import Foundation

/// How a warped picture reaches the page without new names or face numbers.
///
/// The page already holds the still and draws it every frame. These scripts
/// only retarget that existing picture. They never name a face channel.
nonisolated enum StillDelivery {
    static let forbiddenPageWords = [
        "jawOpen", "LiveLink", "blendShape", "FaceTracking", "Face points", "couldntMap"
    ]

    /// Points the picture the page is already drawing at a local stream.
    static func attachScript(port: UInt16) -> String {
        let accessor = StyleSheetProvider.fslStateAccessorJS
        return """
        (function(){
        try{
        var s=\(accessor);
        var lay=s&&s._lv&&s._lv.lay;
        var img=lay&&lay.img;
        if(!img)return 'idle';
        if(lay.bridge===1)return 'live';
        if(img.src&&img.src.indexOf('127.0.0.1:')>=0)return 'live';
        img.onload=null;
        img.onerror=null;
        var handler=(s&&s._kf)||(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.kestrelFrame);
        if(handler&&handler.postMessage){
            lay.live=1;
            if(lay.rig)lay.rig.live=1;
            lay.bridge=1;
            lay.bridgeSeq=0;
            lay.openGen=(s._lv&&s._lv.openGen)||0;
            var pull=function(){
                if(lay.bridge!==1||lay.bridgeBusy)return;
                if(lay!==(s._lv&&s._lv.lay))return;
                lay.bridgeBusy=1;
                var want=lay.bridgeSeq||0;
                var pullGen=(s._lv&&s._lv.openGen)||lay.openGen||0;
                lay.openGen=pullGen;
                handler.postMessage({seq:want,gen:pullGen}).then(function(reply){
                    lay.bridgeBusy=0;
                    if(lay.bridge!==1)return;
                    if(reply&&(reply.bytes||reply.b64)){
                        var seq=reply.seq||0;
                        if(seq>=want){
                            lay.bridgeSeq=seq;
                            var u8=null;
                            if(reply.bytes){
                                var raw=reply.bytes;
                                u8=raw instanceof Uint8Array?raw:(raw instanceof ArrayBuffer?new Uint8Array(raw):new Uint8Array(raw));
                            }else if(reply.b64){
                                var bin=atob(reply.b64);
                                u8=new Uint8Array(bin.length);
                                for(var bi=0;bi<bin.length;bi++)u8[bi]=bin.charCodeAt(bi);
                            }
                            if(u8){
                                var blob=new Blob([u8],{type:'image/jpeg'});
                                var previous=lay.bridgeURL;
                                lay.bridgeURL=URL.createObjectURL(blob);
                                img.src=lay.bridgeURL;
                                if(previous)try{URL.revokeObjectURL(previous);}catch(eUrl){}
                            }
                        }
                    }
                    lay.bridgeTimer=setTimeout(pull,33);
                }).catch(function(){
                    lay.bridgeBusy=0;
                    if(lay.bridge===1)lay.bridgeTimer=setTimeout(pull,33);
                });
            };
            if(lay.bridgeTimer){clearInterval(lay.bridgeTimer);clearTimeout(lay.bridgeTimer);}
            lay.bridgeBusy=0;
            pull();
            return 'armed';
        }
        if(!\(port))return 'idle';
        lay.live=1;
        if(lay.rig)lay.rig.live=1;
        img.src='http://127.0.0.1:\(port)/s.jpg';
        return 'armed';
        }catch(e){return 'idle';}
        })();
        """
    }

    /// Puts the original still back. Zoom and framing stay where they were.
    static func restoreScript() -> String {
        let accessor = StyleSheetProvider.fslStateAccessorJS
        return """
        (function(){
        try{
        var s=\(accessor);
        var lay=s&&s._lv&&s._lv.lay;
        var img=lay&&lay.img;
        if(!img||!lay.src)return 'idle';
        lay.live=0;
        lay.bridge=0;
        if(lay.bridgeTimer){clearInterval(lay.bridgeTimer);clearTimeout(lay.bridgeTimer);lay.bridgeTimer=null;}
        lay.bridgeBusy=0;
        if(lay.rig)lay.rig.live=0;
        if(img.src===lay.src)return 'still';
        img.onload=null;
        img.onerror=null;
        img.src=lay.src;
        lay.rig=null;
        return 'still';
        }catch(e){return 'idle';}
        })();
        """
    }

    /// Reads the still the page is already drawing. No new names.
    static func feedScript() -> String {
        let accessor = StyleSheetProvider.fslStateAccessorJS
        return """
        (function(){
        try{
        var s=\(accessor);
        if(!s||!s.a||!s._lv||!s._lv.lay)return 'idle';
        var lay=s._lv.lay;
        if(lay.k!=='i')return 'other';
        var facing=s._lv.facing==='environment'?'b':'f';
        var owned=0;
        try{owned=(s._route&&s._route.owned)||0;}catch(e){}
        return facing+':'+(lay.slot||0)+':'+(lay.live?1:0)+':'+owned+':'+(s._lv.openGen||0);
        }catch(e){return 'idle';}
        })();
        """
    }

    static func mentionsFaceData(_ script: String) -> Bool {
        forbiddenPageWords.contains { script.contains($0) }
    }
}

/// Which still the page is drawing, when the pill is hidden.
struct LivingFeedSignal: Equatable, Sendable {
    var facing: BrowserViewModel.CameraFacing
    var slot: Int
}
