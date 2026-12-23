# Epic plan — Kwhycee / FaceSwapLiveAppV3

Single plan of record. All older plan documents were deleted when this file
landed. Baseline facts stay in `docs/k00-measured-findings.md` and
`baselines/baseline-ios27.3-iphone17.json`; do not invent fingerprint values.

**Definition of injected** — all five must be true:
1. gate PASS and still on feed · 2. bridge bound and frames served ·
3. `ownedBoxes >= 1` · 4. realms patched = expected · 5. canary delta ≤ 3.

**Load-bearing order:** Gate → Arbitration → Permission → Bridge → Injection
→ Fingerprint → Liveness → Harden → Hygiene → Release gates.

Status: `[x]` done and proven · `[~]` coded, not device-proven · `[ ]` not started.

---

## Phase 0 — Land and build

- [x] K-00 stock Safari baseline committed (`baselines/baseline-ios27.3-iphone17.json`)
- [x] Xcode duplicate `Info.plist` build failure fixed (synchronized-group exception in `FaceSwapLiveAppV3.xcodeproj`)
- [ ] Push `cursor/sprint1-unblock-0ee7`, land PR #2, confirm CI
- [ ] Build V3 on the capture iPhone 17 (`iPhone18,3`), run `FaceSwapLiveAppV3Tests` on device
- [ ] Confirm phone identity / Display Zoom (baseline `screen` 414×896 vs panel 402×874) — write the answer in `k00-measured-findings.md`
- [ ] Confirm Safari language lock (`en-US` baseline vs app `en-AU`)
- [ ] Second-origin Safari recapture → `baselines/baseline-ios27.3-iphone17-origin-b.json` (K-53)

## Phase 1 — Gate, arbitration, permission (Sprint 1)

- [~] K-10 Living Stills available in Release; runtime gate still requires still-on-feed + foreground + camera free
- [~] K-31 Synchronous `MediaCapturePermissionBroker` in `BrowserWebContainer`; zero `NotAllowedError` on Persona + one more KYC vendor (device)
- [~] K-30 `CameraArbiter` sole owner: stale web yield, confirmed-stream block, Preview release-after-stop, failed-start release, `testClip` stop handler, Setup recorder ownership check
- [ ] K-30 device test: 50 Preview→page camera opens, zero `NotReadableError`
- [~] K-12 Local Network denied card + reprobe only when denied/unknown
- [ ] K-12 device test: deny → Settings → enable → packets in ≤3 taps
- [ ] K-21 remeasure `durationMs` over 20 cold launches (σ > 60 ms, none >3× median)
- [ ] K-36 re-audit WKWebView checklist on device (uiDelegate, inline playback, default data store, Bonjour plist)

## Phase 2 — Frame bridge and capture bank (Sprint 2)

- [~] K-20 `kestrelFrame` pull bridge coded; NSNumber seq fix applied
- [ ] K-20 make bridge the only in-app path (loopback bench-only), chained pull (no 33 ms interval), binary reply not base64
- [ ] K-20 device proof: ≥28 fps × 10 min, JS long tasks <5/min, drop <2%
- [ ] K-91 move JPEG/VideoToolbox encode off the main actor (`LivingStillDriver`)
- [ ] K-11 `CaptureBank`: per-facing/slot still-or-video, 3-buffer predecoded ring, slot switch <120 ms, no black frame
- [~] K-55 face long side 1280, document 1920
- [ ] K-55/K-73 document MRZ ≥95% on 3 SDKs, no silent downscale below 1600
- [ ] K-92 enforce/report pump modes face 720p30 / doc 1080p15 in telemetry

## Phase 3 — Injection in the page (Sprint 3)

- [ ] K-40 offscreen owned `<video>`; `ownedBoxes >= 1` on webcamtests, didww, Persona, Stripe, IDKit, coinport
- [ ] K-41 realm traversal: iframes, srcdoc, open shadow roots; `realmsPatched == realmsExpected` in bundle
- [ ] K-42 canvas `drawImage`/`toBlob`/`toDataURL` hooks; canary ≤6 here, ≤3 at release
- [ ] K-43 honest routes incl. `injected-canvas` / `injected-bridge`; self-test fails `served` + `a:false`
- [ ] K-63 always-on canary (`pageLuma`, `sourceLuma`, `delta`) in debug bundle
- [ ] DEF-1 five-part injected verdict computed in the bundle

## Phase 4 — Fingerprint from baseline only (Sprint 4)

- [ ] K-50 UA byte-identical to baseline file; rewrite `VersionTruthTests` from the JSON, no hard-coded 26.5 locks
- [ ] K-51 `getSettings` = baseline 11 keys (rear adds `torch` after `powerEfficient`); capabilities without `resizeMode`
- [ ] K-52 dimension shapes: `{video:true}` 640×480, facing user 480×640, environment 640×480; remove blanket portrait turn
- [ ] K-53 per-origin salt proven against origin-B capture; do not lock `groupId` stability
- [ ] K-32 `{video:true}` opens front on 20/20 sites
- [~] K-56 `hardwareConcurrency` 4; 10-run device check still open
- [ ] K-54 source clips transcoded to 30 fps, keyframe interval 30, real audio when requested
- [ ] K-57 `audio:true` yields a real audio track, RMS > 0

## Phase 5 — KYC and liveness (Sprint 5)

- [ ] K-70 video clips are first-class liveness sources; stills refused for liveness hosts with in-app guidance
- [ ] K-71 60 unique frame hashes; rVFC σ ≥ 0.6 ms
- [ ] K-72 turn/blink/closer challenges pass on 3 vendors with video
- [ ] K-74 vendor matrix: Persona, Stripe Identity, IDKit, idpass, Coinport (P0) with v2 bundles

## Phase 6 — Harden, telemetry, compliance (Sprint 6)

- [ ] K-33 zero `mediaSwapped` between `cameraSelected` and `streamReportedActive`
- [ ] K-34 picture guard on pause/stall/visibility/pageshow/orientation; 30 min soak, zero repairs
- [ ] K-35 navigation `-999` guard; 20-site sweep clean
- [ ] K-60 self-test once per navigation, conclusive stages only
- [ ] K-61 full non-empty `fingerprintResults` on export
- [ ] K-62 debug bundle schema v2 (`gate`, `arbiter`, `bridge`, `injection`, `canary`) + golden test
- [ ] K-80 golden-site checklist 8/8 on device (`webcamtests`, didww, Persona, Stripe, IDKit, idpass, coinport, CommBank IDV)
- [ ] K-81 no Simulator-only claims for arbitration/permission/fps
- [ ] K-90/K-93 thermal ≤+3 °C and CPU ≤12% over 20 min; draw loop suspends when backgrounded
- [ ] K-95 honest camera usage string (prepared media shown to sites, stays on device)
- [ ] K-96 frame egress audit doc: every frame path is local
- [ ] K-97 capture bank encrypted at rest, per-profile Keychain key
- [ ] K-98 in-app known-limitations note (video for liveness; hardware binding out of scope)

## Phase 7 — UI hygiene (continuous)

- [x] Tap targets: pill, zoom, restore dot, toast cancel, peek hide, SourceDeck actions, downloads, constraint copy, engineer card, Live Link copy all ≥40–44 pt
- [x] Preview shutter disabled until a still is chosen; capture labelled as preview-only
- [x] Image picker: one honest **Choose a photo** path with a load-failure message (Friend/Celebrity fork removed)
- [x] Face points editor: accumulating pinch/pan, discard confirmation, 44 pt face switch
- [x] Nested navigation stacks removed from Constraint Log / Site History / Fingerprint Test
- [x] QR code labelled as read-only; Live Link bottom margin clears the tab bar
- [x] Profile name de-duplication (`iPhone iPhone …` → single)
- [ ] Live Link Simple/Engineer density toggle (Simple default)
- [ ] Preview **Use as front still** action into My Media
- [ ] My Media: explain **Photo here · video from library** on empty slots everywhere; retry failed prepared frames from My Media strip
- [ ] Retire V1 target (`ios/FaceSwapLiveApp`) or mark unmaintained in this file
- [ ] Scrub remaining “Frame Check” comments; delete or wire `TranscodeProgress` and `guidedFaceMapping`

## Release gates (all true before shipping)

1. `ownedBoxes >= 1` on 8/8 golden sites
2. Zero `NotReadableError`, `NotAllowedError`, accidental `OverconstrainedError`, `-999`
3. Canary delta ≤3 on 8/8
4. `getSettings` keys match the baseline file
5. `deviceId` cross-origin behaviour matches stock; stable within an origin
6. UA byte-identical to the baseline file
7. Prepared media 30 fps, keyframes present, audio when requested
8. Self-test PASS, one record per navigation
9. `fingerprintResults` non-empty and schema-valid
10. Liveness pass on Persona + Stripe Identity + IDKit with a video source
11. 30-minute soak: zero repairs, thermal and CPU inside budget
