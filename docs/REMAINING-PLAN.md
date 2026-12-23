# Remaining plan — reviewed, validated, verified

This is the working plan after an end-to-end review of:

- the V3 code/UI audit
- the closed RC register (RC-01…RC-24)
- the Kestrel super plan
- the committed stock-Safari baseline (`baselines/baseline-ios27.3-iphone17.json`)
- Sprint 1 code on `cursor/sprint1-unblock-0ee7`
- `main` after PR #1 (`163d361`)

**Rules that still hold**

1. Load-bearing order: Gate → Camera arbitration → Permission → Bridge → Injection → Fingerprint → Liveness.
2. No ticket without its acceptance criterion and a test.
3. Fingerprint values come only from the baseline JSON. Do not invent them.
4. A session is **injected** only if all five are true: gate PASS + still on feed; bridge bound and frames served; `ownedBoxes ≥ 1`; realms patched = expected; canary delta ≤ 3.

A session is **not** injected just because media is “on”. The three debug bundles failed all five criteria.

---

## 1. What is already done

| Item | Status | Evidence |
|---|---|---|
| K-00 stock Safari baseline | **Done, on `main`** | `baselines/baseline-ios27.3-iphone17.json` |
| Measured findings | **Done** | `docs/k00-measured-findings.md` |
| Sprint 1 code (K-36, K-12, K-31, K-30, K-10, K-21 note) | **Written, not device-verified** | PR #2 branch; iOS tests not run in this environment |
| Sprint 1 leftover: SetupService under arbiter | **Coded** | `acquireSetup()` on preset probe and clip record |
| Sprint 2 bridge + long side | **Coded, not device-verified** | `FrameRelay` + `kestrelFrame`; face 1280 / doc 1920 |
| Sprint 3 route honesty | **Partial** | injected vs served; feed poll carries live + owned |
| Sprint 4 concurrency | **Coded from baseline** | `hardwareConcurrency` 4. Language/screen still unconfirmed |
| Sprint 6 hygiene | **Partial** | unused Config / LivingStillPreview / DebugOverlay removed; pre-upgrade flags extended |
| Merge of `main` into Sprint 1 | **Done locally** | one simple add/add on `docs/KESTREL-PLAN.md` |

### Baseline locks (use these, not the old guesses)

| Field | Stock on the capture phone |
|---|---|
| UA | `CPU iPhone OS 18_7` + `Version/27.3` |
| `hardwareConcurrency` | 4 |
| `{video:true}` | Front Ultra Wide, facing `user`, 640×480 @ 30 |
| facingMode `user` | 480×640 (portrait settings are real) |
| Front `getSettings` keys | aspectRatio, backgroundBlur, deviceId, facingMode, frameRate, groupId, height, powerEfficient, whiteBalanceMode, width, zoom |
| Rear `getSettings` keys | those 11 plus `torch` |
| deviceId / groupId | 40 uppercase hex |
| language | `en-US` |
| timezone | `Australia/Melbourne` |
| screen | 414×896; `window.innerWidth` 402; DPR 3 |

### Overturned tickets (do not implement the old AC)

| Ticket | Old AC | Correct AC after baseline |
|---|---|---|
| K-50 | UA must become `OS 27_3` | Byte-identical to baseline UA (`18_7` + `Version/27.3`) |
| K-51 | Strip blur/power/WB/zoom | Match Safari’s 11 keys; rear also `torch` |
| K-52 | Never `width < height` | Match stock: default 640×480; facing `user` may be 480×640 |
| K-32 | Assume `{video:true}` is back | Match stock: this phone opened **front** |
| K-56 | Resolve 4 vs 6 later | Keep **4** |
| K-53 | 64-hex ids | 40-hex; `deviceId` stable same-origin; `groupId` changed between two visits — remeasure before locking groupId stability |

---

## 2. Still open before more feature work

These block a trustworthy Sprint 1 exit. Do them first.

| ID | Step | Why | Done when |
|---|---|---|---|
| R-01 | Push Sprint 1 + merge commit; land PR #2 | Local branch is ahead of origin; remote push failed on auth | PR #2 contains Sprint 1 + merge, CI green |
| R-02 | Build V3 on the capture iPhone (not Simulator) | Sprint 1 exit gate is device-only (K-81) | App launches; Live Link controls are not compile-disabled |
| R-03 | Coinport / real-camera open with Preview used first | RC-08 NotReadableError | 50 open/close cycles, zero NotReadableError in the page log |
| R-04 | Persona (and one other KYC) permission path | RC-09 NotAllowedError | Zero NotAllowedError; grant/deny/prompt answered on the same turn |
| R-05 | Second-phone Live Link with Local Network denied, then allowed | RC-04 | Denied card → Settings → return → Try again; packets can arrive in ≤ 3 taps after enable |
| R-06 | Confirm phone identity | Baseline `screen` is 414×896; plan lock was 402×874 | Written answer: same iPhone 17 as the debug bundles, or Display Zoom / different model |
| R-07 | Confirm Safari language | Baseline is `en-US`; app locks `en-AU` | Locale locks follow the baseline unless a recapture shows otherwise |
| R-08 | Second-origin Safari recapture | K-53 salt not proven | `baseline-…-origin-b.json` committed; deviceIds differ across origins |

Until R-02…R-05 pass, do **not** start fingerprint work.

---

## 3. Sprint 1 leftovers found in the e2e code review

Sprint 1 opened the compile gate and wired the main camera owners. These gaps remain:

| Gap | Where | Remaining work |
|---|---|---|
| Setup still opens cameras outside the arbiter | `SetupService` creates `AVCaptureSession` / `AVCaptureDeviceInput` directly | Acquire `.testClip` or a setup owner; release on finish. Otherwise profile scan can still cause NotReadableError |
| Arbiter is not a 50-cycle device test yet | `CameraArbiterTests` are unit-only | On-device loop after R-02 |
| Permission broker is unit-tested only | `Sprint1UnblockTests` | Device AC on Persona/Stripe |
| K-21 not remeasured | Bundle clustered at 1150 / 2417 ms | After Sprint 1 build, export a new debug bundle and check `durationMs` σ |
| Living Stills compile gate is open, runtime gate is not | `stillOnActiveFeed` still required | Correct. Do not bypass the runtime gate to “make it run” |
| Loopback / `fslvideo` / `StillFrameServer` still the delivery path | Sprint 2 has not started | Expected. Do not rip it out until FrameBridge exists |

Sprint 1 exit gate (all must be true):

- zero `NotReadableError` on coinport-style open
- zero `NotAllowedError` on Persona
- Local Network recovery works
- Release build can enable tracking when a still is on a live feed

---

## 4. Remaining sprints (corrected)

Do not reorder. Fingerprint before injection repeats the bundle failure.

### Sprint 2 — Deliver frames

| Ticket | Remaining work | Corrected AC |
|---|---|---|
| K-20 | Add `WKScriptMessageHandlerWithReply` frame bridge as the **primary** path. Keep loopback only for bench | ≥ 28 fps for 10 min; JS long tasks < 5/min; drop < 2%; `framesServedToPage > 0` |
| K-11 | Capture bank: per-camera still **or** video, predecoded ring | Slot switch < 120 ms; no black frame |
| K-55 | Raise `StillRetarget.maxLongSide` / renderer cap | Face 1280; document ≥ 1600 long side |
| K-92 | Enforce face 720p30 / document 1080p15 | Caps visible in telemetry |

Exit: `framesServedToPage > 0` on a live page.

### Sprint 3 — Land in the page

| Ticket | Remaining work | AC |
|---|---|---|
| K-40 | Own an offscreen `<video>` and any page video; report `ownedBoxes` from that set | `ownedBoxes ≥ 1` on webcamtests, didww, Persona, Stripe, idkit, coinport |
| K-41 | Inject into every frame (`forMainFrameOnly: false`) + shadow roots | `realmsPatched == realmsExpected` |
| K-42 | Canvas `drawImage` / `toBlob` path | idpass/didww canary ≤ 6 until Sprint 3 tightens to ≤ 3 |
| K-43 | Honest route markers (`native` / `served` / `injected` / `injected-canvas` / `injected-bridge`) | `served` with `a:false` fails self-test |
| K-63 | Always measure page luma | `pageLuma ≥ 0` while a stream is live |

Exit: five injection criteria pass on the golden sites.

### Sprint 4 — Fingerprint (baseline only)

| Ticket | Remaining work | Corrected AC |
|---|---|---|
| K-50 | Keep UA byte-identical to baseline | Exact string in the JSON |
| K-51 | Emit Safari keys, including blur/power/WB/zoom; rear `torch` | Key set matches baseline, not the old 7-key list |
| K-52 | Report stock dimensions | Default 640×480; facing user may be 480×640 |
| K-53 | Per-origin salt, 40 hex | Different across origins; `deviceId` stable within origin. groupId stability only after R-08 |
| K-54 | 30 fps, keyframe interval, real encode metadata | Not 24 fps / mov / silent |
| K-56 | `hardwareConcurrency` 4 | Matches baseline 10/10 |
| K-57 | Real audio track when the site asks | Track count matches; RMS > 0 |
| K-32 | facingMode / `{video:true}` = stock front default | 20/20 vs baseline behaviour |
| Locale / screen | After R-06 and R-07 | Do not keep 402×874 or `en-AU` unless confirmed |

Also rewrite any VersionTruthTests that still assert overturned values. UA `18_7` + `Version/27.3` stays.

Exit: injected page answers match the baseline file.

### Sprint 5 — KYC / liveness

| Ticket | Remaining work | AC |
|---|---|---|
| K-70 | Video clips as first-class sources for liveness; stills only for non-liveness | 15 s green-channel peak 0.7–3 Hz; SNR ≥ 3 dB |
| K-71 | Never emit two identical frames; jittered cadence | 60 unique hashes; rVFC σ ≥ 0.6 ms |
| K-73 | Document mode: rear, ≥ 1600 long side, torch, no silent downscale | MRZ readable on 3 SDKs |
| K-74 | Vendor matrix | P0: Persona, Stripe, IDKit, idpass, Coinport |

Exit: Persona + Stripe + IDKit liveness pass with a **video** source.

### Sprint 6 — Harden

| Ticket | Remaining work |
|---|---|
| K-33 | No mid-stream `mediaSwapped` |
| K-34 | Frame-guard on pause/stall/visibility; 30 min webcamtests, zero repairs |
| K-35 | Zero navigation `-999` in a 20-site sweep |
| K-60 | Self-test once per navigation; no silent inconclusive |
| K-61 | Non-empty `fingerprintResults` |
| K-62 | Debug bundle schema v2 |
| K-72 | Challenge readiness with video sources |
| K-80 | Golden-site suite 8/8 on device |
| K-81 | Device farm; no Simulator-only arbitration claims |
| K-90…K-93 | CPU / thermal / VT encode / suspend unused pump |
| K-95…K-98 | Honest usage string, on-device frames, encrypted bank, known-limitations note |

Hygiene after the P0 path (do not jump the queue):

| ID | Work |
|---|---|
| K-H1 | Remove unused `LivingStillPreview` / `DebugOverlayView` or rewire overlay |
| K-H2 | `guidedFaceMapping` implement or delete; fix `isPreUpgradeBehavior` |
| K-H3 | Wire or delete `TranscodeProgress` |
| K-H4 | Live Link empty-still CTA; Preview vs inject copy |
| K-H5 | Chrome diet; Live Link Simple / Engineer |
| K-H6 | Import error surfaces |
| K-H7 | Retire V1 / Frame Expand, or port Frame Check |
| K-H8 | Delete unused V3 `Config.swift`; scrub Frame Check comments |

---

## 5. Release gates (unchanged intent, corrected fingerprint gates)

1. `ownedBoxes ≥ 1` on 8/8 golden sites  
2. Zero `NotReadableError`, `NotAllowedError`, accidental `OverconstrainedError`, `-999`  
3. Canary `|pageLuma − sourceLuma| ≤ 3` on 8/8  
4. `getSettings` keys **match the baseline** (11 keys; rear + `torch`)  
5. `deviceId` differs across origins; stable within an origin  
6. UA byte-identical to `baselines/baseline-ios27.3-iphone17.json`  
7. `mediaMetadata` fps 30, keyframeInterval > 0, hasAudio true  
8. Self-test 3/3 PASS, one record per navigation  
9. `fingerprintResults` non-empty and schema-valid  
10. Liveness pass on Persona + Stripe Identity + IDKit with a video source  
11. 30-minute soak: zero repairs; thermal ≤ +3 °C; CPU ≤ 12%

Golden sites: webcamtests · identity.didww · Persona · Stripe Identity · IDKit · idpass · coinport · CommBank IDV.

---

## 6. Execution order from here

1. R-01 push / land Sprint 1  
2. R-02…R-05 device-verify Sprint 1  
3. Close Sprint 1 leftovers (SetupService arbiter, K-21 remeasure)  
4. R-06…R-08 confirms + second-origin capture  
5. Sprint 2 frames  
6. Sprint 3 injection  
7. Sprint 4 fingerprint from the baseline  
8. Sprint 5 KYC  
9. Sprint 6 harden + hygiene  

Stop and remeasure if a device run contradicts the baseline. The baseline wins over memory and over the original super-plan guesses.
