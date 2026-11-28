        (function(){
        'use strict';
        try{
        var s=window[Symbol.for('fsl0123456789abcdef')]('t0123456789abcdef012345');
        if(!s)return;
        if(!s._constraintLog)s._constraintLog=[];
        var _origGUM=MediaDevices.prototype.getUserMedia;
        var _wrappedGUM=MediaDevices.prototype.getUserMedia;
        if(s._gumWrapped)return;
        s._gumWrapped=true;
        var _realGUM=_origGUM;
        // Masked through the shared disguise, so the logging wrapper's source
        // never reads as visible script.
        MediaDevices.prototype.getUserMedia=(s._asNative||function(f){return f;})(function getUserMedia(constraints){
            var entry={
                timestamp:Date.now(),
                url:window.location.href,
                constraints:JSON.stringify(constraints||{}),
                result:'pending',
                fallbackReason:null
            };
            s._constraintLog.push(entry);
            if(s._constraintLog.length>100)s._constraintLog.shift();
            return _realGUM.call(this,constraints).then(function(stream){
                var vt=stream.getVideoTracks()[0];
                if(vt&&vt.getSettings){
                    entry.result=JSON.stringify(vt.getSettings());
                }else{
                    entry.result='no-video-track';
                }
                entry.wasSuccessful=true;
                return stream;
            }).catch(function(err){
                entry.result='error: '+err.name;
                entry.fallbackReason=err.message;
                entry.wasSuccessful=false;
                throw err;
            });
        },'getUserMedia');
        // The logger wraps on top of the patch's own hook, so the health
        // reader's reference has to follow the final value.
        if(s)s._gumw=MediaDevices.prototype.getUserMedia;
        }catch(e){}
        })();
        