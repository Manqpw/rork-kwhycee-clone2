#!/usr/bin/env node
'use strict';
/* Injection harness: runs the app's REAL extracted scripts (gen/patch.js,
 * gen/constraint.js) in a sandboxed realm with browser stubs, plus a
 * buildStateJS-equivalent state write, and asserts the pipeline answers
 * camera requests with injected media — never the real camera. */
const fs = require('fs');
const vm = require('vm');
const path = require('path');

const GEN = path.join(__dirname, 'gen');
const KEY = process.env.KEY || '0123456789abcdef';
const TOKEN = process.env.TOKEN || 't0123456789abcdef012345';
const ACCESSOR = `window[Symbol.for('fsl${KEY}')]('${TOKEN}')`;
const PATCH = fs.readFileSync(path.join(GEN, 'patch.js'), 'utf8');
const PATCH_HARD = fs.readFileSync(path.join(GEN, 'patch_hard.js'), 'utf8');
const CONSTRAINT = fs.readFileSync(path.join(GEN, 'constraint.js'), 'utf8');

let failures = 0;
function assert(cond, name, why) {
  if (cond) { console.log('PASS ' + name); return; }
  failures++;
  console.log('FAIL ' + name + (why ? ' :: ' + why : ''));
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function b64(kb) { return Buffer.alloc(kb * 1024, 7).toString('base64').slice(0, kb * 1024); }

function stateJS(opts) {
  opts = opts || {};
  const b = opts.b64 || b64(2);
  const front = "{t:'i',u:'data:image/jpeg;base64," + b + "',i:0}";
  const lines = [
    '(function(){',
    'var wins=[window];',
    "try{for(var q=0;q<window.frames.length;q++)wins.push(window.frames[q]);}catch(e){}",
    "try{var more=[];for(var q=0;q<wins.length;q++){var w=wins[q];try{for(var r=0;r<w.frames.length;r++)more.push(w.frames[r]);}catch(e){}}wins=wins.concat(more);}catch(e){}",
    "function st(w){try{return w[Symbol.for('fsl" + KEY + "')]('" + TOKEN + "');}catch(e){return null;}}",
    'for(var q=0;q<wins.length;q++){',
    'var s=st(wins[q]);',
    'if(!s)continue;',
    's.a=true;',
    's.arm=true;',
    (opts.ra === false ? 's.ra=false;' : 's.ra=true;'),
    "s.adv='request';",
    "s.defFacing='user';",
    's.np=false;',
    "s.capMode='auto';",
    opts.pr ? 's.pr=true;' : '',
    's.is=null;s.vs=null;',
    's.fis=null;s.fvs=null;',
    's.bis=null;s.bvs=null;',
    's.fseq=[' + front + '];',
    's.bseq=[];',
    "if(typeof s.fi!=='number')s.fi=0;",
    "if(typeof s.bi!=='number')s.bi=0;",
    'if(s.fi>=s.fseq.length)s.fi=0;',
    'if(s.bi>=s.bseq.length)s.bi=0;',
    "s.fis='data:image/jpeg;base64," + b + "';",
    '}',
    "try{navigator.mediaDevices.dispatchEvent(new Event('devicechange'));}catch(e){}",
    '})();'
  ];
  return lines.filter(Boolean).join('\n');
}

function makeRealm(opts) {
  opts = opts || {};
  const captured = { prompts: [], statuses: [], realGUMCalls: [] };

  function makeTrack(label) {
    const ls = {};
    return {
      kind: 'video', label: label, id: 'trk-' + label, muted: true, enabled: true, readyState: 'live',
      stop() {},
      getSettings() { return { width: 640, height: 480, frameRate: 30 }; },
      addEventListener(t, f) { (ls[t] = ls[t] || []).push(f); },
      removeEventListener(t, f) { ls[t] = (ls[t] || []).filter((x) => x !== f); },
      _emit(t, ev) { (ls[t] || []).slice().forEach((f) => { try { f(ev); } catch (e) {} }); }
    };
  }
  function makeStream(label) {
    const track = makeTrack(label);
    return {
      _label: label, _track: track,
      getVideoTracks() { return [track]; },
      getAudioTracks() { return []; },
      getTracks() { return [track]; },
      addTrack() {}
    };
  }

  const realGUM = function (constraints) {
    captured.realGUMCalls.push(constraints || null);
    return Promise.resolve().then(() => makeStream('realcam'));
  };
  const realEnum = function () {
    return Promise.resolve([{ deviceId: 'real1', kind: 'videoinput', label: 'Real Cam', groupId: 'g1' }]);
  };

  const MediaDevices = function MediaDevices() {};
  MediaDevices.prototype.getUserMedia = realGUM;
  MediaDevices.prototype.enumerateDevices = realEnum;

  const md = Object.create(MediaDevices.prototype);
  const evls = {};
  md.addEventListener = function (t, f) { (evls[t] = evls[t] || []).push(f); };
  md.removeEventListener = function (t, f) { evls[t] = (evls[t] || []).filter((x) => x !== f); };
  md.dispatchEvent = function (ev) {
    (evls[(ev && ev.type) || ''] || []).slice().forEach((f) => { try { f(ev); } catch (e) {} });
    return true;
  };

  const navigatorStub = {
    mediaDevices: md,
    userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1',
    hardwareConcurrency: 8, language: 'en-US', languages: ['en-US'], platform: 'iPhone', vendor: '',
    permissions: { query: () => Promise.resolve({ state: 'granted', addEventListener() {}, removeEventListener() {} }) }
  };

  const ctxStub = {
    drawImage() {}, clearRect() {}, save() {}, restore() {}, fillRect() {},
    getImageData() { return { data: new Uint8ClampedArray(4) }; },
    putImageData() {}
  };
  let canvasSeq = 0;
  function makeCanvas() {
    return {
      width: 1280, height: 720, style: {},
      getContext() { return ctxStub; },
      captureStream() { return makeStream('canvas-' + (++canvasSeq)); },
      toDataURL() { return 'data:image/png;base64,x'; }
    };
  }

  class ImageStub {
    constructor() { this.crossOrigin = null; }
    set src(v) {
      this._src = v;
      const img = this;
      setTimeout(() => {
        img.naturalWidth = 1280; img.naturalHeight = 720; img.width = 1280; img.height = 720;
        if (img.onload) img.onload();
      }, 5);
    }
    get src() { return this._src; }
    addEventListener() {} removeEventListener() {}
  }

  class MediaStreamStub {
    constructor(tracks) { this._tracks = (tracks || []).slice(); }
    getVideoTracks() { return this._tracks.filter((t) => t.kind === 'video'); }
    getAudioTracks() { return this._tracks.filter((t) => t.kind === 'audio'); }
    getTracks() { return this._tracks.slice(); }
    addTrack(t) { this._tracks.push(t); }
  }
  class DOMExceptionStub { constructor(m, n) { this.message = m || ''; this.name = n || 'Error'; } }
  class EventStub { constructor(t) { this.type = t; } }

  const documentStub = {
    hidden: false, visibilityState: 'visible',
    addEventListener() {}, removeEventListener() {},
    createElement(tag) {
      tag = String(tag || '').toLowerCase();
      if (tag === 'canvas') return makeCanvas();
      if (tag === 'video') {
        return {
          style: {}, paused: true, ended: false,
          play() { this.paused = false; return Promise.resolve(); },
          pause() { this.paused = true; },
          setAttribute() {}, getAttribute() { return null; }, removeAttribute() {},
          addEventListener() {}, removeEventListener() {}
        };
      }
      return { style: {}, setAttribute() {}, getAttribute() { return null; }, addEventListener() {}, removeEventListener() {} };
    },
    getElementById() { return null; },
    querySelector() { return null; }, querySelectorAll() { return []; },
    body: { appendChild() {}, removeChild() {} },
    documentElement: { style: {} },
    head: { appendChild() {} },
    createEvent() { return { initEvent() {} }; }
  };

  const sandbox = {
    console: { log() {}, warn() {}, error() {}, info() {} },
    setTimeout, clearTimeout, setInterval, clearInterval,
    performance: { now: () => Date.now() },
    navigator: navigatorStub,
    MediaDevices,
    MediaStream: MediaStreamStub,
    MediaStreamTrack: function () {},
    MediaDeviceInfo: function MediaDeviceInfo() {},
    RTCPeerConnection: opts.withPC,
    Image: ImageStub,
    Event: EventStub,
    CustomEvent: EventStub,
    DOMException: DOMExceptionStub,
    DataTransfer: class { constructor() { this.items = { add() {} }; this.files = []; } },
    File: class { constructor() {} },
    document: documentStub,
    HTMLInputElement: function HTMLInputElement() {},
    HTMLCanvasElement: function HTMLCanvasElement() {},
    HTMLVideoElement: function HTMLVideoElement() {},
    location: { href: 'https://example.test/cam', protocol: 'https:', host: 'example.test', hostname: 'example.test' },
    screen: { width: 390, height: 844, availWidth: 390, availHeight: 844, colorDepth: 24, pixelDepth: 24 },
    requestAnimationFrame: (fn) => setTimeout(() => { try { fn(Date.now()); } catch (e) {} }, 16),
    cancelAnimationFrame: (id) => clearTimeout(id),
    webkit: { messageHandlers: {
      fslPrompt: { postMessage(m) { captured.prompts.push(m); } },
      fslStatus: { postMessage(m) { captured.statuses.push(m); } }
    } }
  };
  sandbox.HTMLInputElement.prototype.click = function () { return 'realclick'; };
  sandbox.window = sandbox;
  sandbox.self = sandbox;
  sandbox.top = sandbox;
  sandbox.parent = sandbox;
  sandbox.frames = [];
  sandbox.globalThis = sandbox;

  const ctx = vm.createContext(sandbox);
  return { ctx, sandbox, captured };
}

function run(ctx, name, source) { vm.runInContext(source, ctx, { filename: name }); }
function pageErrors(captured) { return captured.statuses.filter((m) => m && m.err); }
function gum(ctx, expr) { return vm.runInContext(expr || 'navigator.mediaDevices.getUserMedia({video:true})', ctx); }

async function S1_docStartInjects() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({}));
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 0, 'S1 real camera untouched', JSON.stringify(captured.realGUMCalls));
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S1 injected track served', track && track.label);
  assert(pageErrors(captured).length === 0, 'S1 no page errors', JSON.stringify(pageErrors(captured)));
}

async function S2_armGateHolds() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  // The app arms the gate in its own write (mediaGateScript) before the full
  // state lands; mirror that order exactly.
  run(ctx, 'gate.js', '(function(){var s=' + ACCESSOR + ';if(s)s.arm=true;})();');
  const p = gum(ctx);
  let settled = false;
  p.then(() => { settled = true; }, () => { settled = true; });
  await sleep(80);
  assert(!settled, 'S2 request held while state in flight', 'settled early');
  assert(captured.realGUMCalls.length === 0, 'S2 no pass-through while armed', '');
  run(ctx, 'state.js', stateJS({}));
  await p;
  assert(captured.realGUMCalls.length === 0, 'S2 injected after state lands', '');
}

async function S3_mediaOffPassesThrough() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 1, 'S3 media-off reaches real camera by design', '');
  assert(stream._label === 'realcam', 'S3 real stream returned', stream._label);
}

async function S5_brokenLoopbackFallsBack() {
  function BrokenPC() { this.onicecandidate = null; this.ontrack = null; }
  BrokenPC.prototype.addTrack = function () {};
  BrokenPC.prototype.createOffer = function () { return new Promise(function () {}); };
  BrokenPC.prototype.setLocalDescription = function () { return Promise.resolve(); };
  BrokenPC.prototype.setRemoteDescription = function () { return Promise.resolve(); };
  BrokenPC.prototype.createAnswer = function () { return new Promise(function () {}); };
  BrokenPC.prototype.close = function () {};
  const { ctx, captured } = makeRealm({ withPC: BrokenPC });
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({}));
  const t0 = Date.now();
  const stream = await gum(ctx);
  const dt = Date.now() - t0;
  assert(captured.realGUMCalls.length === 0, 'S5 no real camera when loopback stalls', '');
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S5 canvas fallback served', track && track.label);
  assert(dt >= 2400, 'S5 fallback waited for the pair', 'fell back at ' + dt + 'ms');
  assert(pageErrors(captured).length === 0, 'S5 no page errors', JSON.stringify(pageErrors(captured)));
}

async function S6_hardModeAndMask() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch_hard.js', PATCH_HARD);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({}));
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 0, 'S6 hard mode injects', '');
  const guardInfo = vm.runInContext(
    "(function(){var k=Symbol.for('fsl" + KEY + "');return [typeof window[k], window[k]('wrong'), typeof window[k]('" + TOKEN + "')];})()",
    ctx
  );
  assert(guardInfo[0] === 'function' && guardInfo[1] === null && guardInfo[2] === 'object', 'S6 guard token semantics', JSON.stringify(guardInfo));
  const src = vm.runInContext('Function.prototype.toString.call(navigator.mediaDevices.getUserMedia)', ctx);
  assert(/\[native code\]/.test(src), 'S6 wrapper masked as native', src.slice(0, 60));
}

async function S7_promptFlow() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({ pr: true }));
  const p = gum(ctx);
  await sleep(60);
  assert(captured.prompts.length === 1, 'S7 prompt posted to app', JSON.stringify(captured.prompts));
  const id = captured.prompts[0] && captured.prompts[0].id;
  run(ctx, 'resolve.js',
    '(function(){try{var s=' + ACCESSOR + ";if(s&&s._resolvePrompt)s._resolvePrompt(" + id + ",{cancel:false,facing:'user'});}catch(e){}})();");
  const stream = await p;
  assert(captured.realGUMCalls.length === 0, 'S7 injected after proceed', '');
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S7 injected track served', track && track.label);
}

async function S8_bigStatePayload() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({ b64: b64(1600) }));
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 0, 'S8 big state injects', '');
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S8 injected track served', track && track.label);
}

async function S9_addDeviceClaimsPinnedForeignId() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  // Add Device mode: the picker keeps other devices, but the gate still owns
  // the camera. The page pins an id it learned from a list the app itself
  // showed — exactly what webcamtests.com did against the granted device
  // list. Regression: this used to fall through to the real camera and the
  // native promise never settled, so the request stayed 'pending' forever.
  run(ctx, 'state.js', stateJS({ ra: false }));
  const stream = await gum(ctx,
    "navigator.mediaDevices.getUserMedia({video:{deviceId:{exact:'com.apple.avfoundation.avcapturedevice.built-in_video:0'}},audio:false})");
  assert(captured.realGUMCalls.length === 0, 'S9 pinned foreign id never reaches the real camera', JSON.stringify(captured.realGUMCalls));
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S9 injected track served', track && track.label);
  assert(pageErrors(captured).length === 0, 'S9 no page errors', JSON.stringify(pageErrors(captured)));
}

async function S10b_lateDeathKeepsInjection() {
  // The two media hooks install right after the disguise machinery now, so a
  // throw anywhere later (health reader, file hooks, force-reinject) can never
  // take them down. Regression: the hooks used to install at the very end of
  // one giant try/catch, so a single device-side throw silently handed every
  // page the real camera.
  const brokenPatch = PATCH.replace(
    "    _s._gumw=MediaDevices.prototype.getUserMedia;",
    "    throw new Error('simulated late section death');\n    _s._gumw=MediaDevices.prototype.getUserMedia;"
  );
  assert(brokenPatch !== PATCH, 'S10b throw anchor present in patch', '');
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch_broken.js', brokenPatch);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({}));
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 0, 'S10b late death never reaches the real camera', JSON.stringify(captured.realGUMCalls));
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S10b injection survives late death', track && track.label);
}

async function S10_addDeviceClaimsGenericRequest() {
  const { ctx, captured } = makeRealm({});
  run(ctx, 'patch.js', PATCH);
  run(ctx, 'constraint.js', CONSTRAINT);
  run(ctx, 'state.js', stateJS({ ra: false }));
  const stream = await gum(ctx);
  assert(captured.realGUMCalls.length === 0, 'S10 generic request never reaches the real camera', JSON.stringify(captured.realGUMCalls));
  const track = stream.getVideoTracks()[0];
  assert(!!track && track.label !== 'realcam', 'S10 injected track served', track && track.label);
  assert(pageErrors(captured).length === 0, 'S10 no page errors', JSON.stringify(pageErrors(captured)));
}

(async function main() {
  const scenarios = [
    ['S1_docStartInjects', S1_docStartInjects],
    ['S2_armGateHolds', S2_armGateHolds],
    ['S3_mediaOffPassesThrough', S3_mediaOffPassesThrough],
    ['S5_brokenLoopbackFallsBack', S5_brokenLoopbackFallsBack],
    ['S6_hardModeAndMask', S6_hardModeAndMask],
    ['S7_promptFlow', S7_promptFlow],
    ['S8_bigStatePayload', S8_bigStatePayload],
    ['S9_addDeviceClaimsPinnedForeignId', S9_addDeviceClaimsPinnedForeignId],
    ['S10_addDeviceClaimsGenericRequest', S10_addDeviceClaimsGenericRequest],
    ['S10b_lateDeathKeepsInjection', S10b_lateDeathKeepsInjection]
  ];
  for (const [name, fn] of scenarios) {
    try {
      await fn();
    } catch (e) {
      failures++;
      console.log('FAIL ' + name + ' :: threw: ' + ((e && e.message) || e));
    }
  }
  console.log(failures ? '\n' + failures + ' FAILURE(S)' : '\nALL PASS');
  process.exit(failures ? 1 : 0);
})();
