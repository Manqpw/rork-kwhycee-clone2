# Epic plan — Kwhycee / FaceSwapLiveAppV3

Single plan of record. Baseline facts stay in `docs/k00-measured-findings.md`
and `baselines/baseline-ios27.3-iphone17.json`. Do not invent fingerprint values.

**Definition of injected** — all five must be true:
1. gate PASS and still on feed
2. bridge bound and frames served
3. `ownedBoxes >= 1`
4. realms patched = expected
5. canary delta ≤ 3

**Load-bearing order:** Refactor (behavior frozen) → Gate → Arbitration →
Permission → Bridge → Injection → Fingerprint → Liveness → Harden → Hygiene
→ Release gates.

Status: `[x]` done and proven · `[~]` coded, not device-proven · `[ ]` not started.

Shipping target: `ios/FaceSwapLiveAppV3`. `ios/FaceSwapLiveApp` is the old V1
tree and is not the repair target.

This Linux agent cannot run `xcodebuild` or the iPhone UI. A file may be
graded at most **90** until the matching device proof is recorded. **99**
means: the file’s contract matches the baseline, a unit test locks that
contract, and the device proof for its tickets is written in this file.
No file is 99 today.

Verified against the tree on `cursor/safari-baseline-bugbot-0ee7` at `ea9653b`
and against `baselines/baseline-ios27.3-iphone17.json`. The grades below were
written against `4ad415e` and are stale where the ledger at the end of this
file says the code has moved. The ledger is the list of every pre-existing
issue found in the reviews from 2026-12-14 through 2026-12-28, and the fix
for each one that is still open.

---

## Grade rules

| Score | Meaning |
|------:|---------|
| 99 | Contract locked by test and device proof |
| 90 | Code and tests match the baseline; device proof still open |
| 70–89 | Works for the current path; a named gap remains |
| 40–69 | Wrong baseline answer, missing module, or brittle hot path |
| 0–39 | Not started, stub, or blocked |

Previous review corrections, re-checked in the JSON:

- `{video:true}` opened **Front Ultra Wide**, **640×480** (JSON L148–164).
- `facingMode: user` opened **Front Ultra Wide**, **480×640** (JSON L274–289).
- `facingMode: environment` opened **Back Dual Wide**, **640×480**, settings include `torch: false` (JSON L402–418).
- A pinned `deviceId` open of Front Ultra Wide, Back Dual Wide, Back Ultra Wide, Back Camera, and Front Camera each returned **640×480** (JSON L525–548, L614–638, L707–731, L800–824, L900–916).
- Every camera `defaultMode` in `DeviceAuditProfile.iPhone` is `portraitDefault` **480×640** (`DeviceAuditProfile.swift` L862, L877, L892, L908, L923, L939), and `cameraEntryJS` emits that as `def` (`MediaBehaviorScripts.swift` L187). `resolveMode` uses `cam.def` when the request has no size (`StyleSheetProvider.swift` L1723–1740). So `{video:true}` and every environment ask currently size from 480×640. The baseline answers those with 640×480. Fixing the camera label alone does not fix the size.
- Rear capability `torch: true` is on Back Dual Wide, Back Ultra Wide, and Back Camera (JSON L449, L761, L854). The sheet sets `hasTorch: true` only on Back Dual Wide (`DeviceAuditProfile.swift` L899, L914, L930).
- Front Ultra Wide capabilities: `focusDistance.min` 0.2, height max 4032, `powerEfficient: [false]`, no torch (JSON L178–191). Rear: `focusDistance.min` 0.02 on Dual Wide (JSON L433–448), height max 3024, `powerEfficient: [false, true]`.
- `buildCaps` emits `resizeMode` (`StyleSheetProvider.swift` L2855) and does not emit `focusDistance`. Baseline capability objects have no `resizeMode`.
- `buildSettings` never writes `torch` (L2825–2843).
- Stored sheet UA inputs are Safari **26.5** / iOS **26.5.2** and screen **402×874** (`DeviceAuditProfile.swift` L988–995). Baseline UA is `CPU iPhone OS 18_7` + `Version/27.3`, screen **414×896** (JSON L12, L31–32). Do not “correct” the UA to `OS 27_3`.
- Health trace reports `owned` from `_pgOwn.length` (`StyleSheetProvider.swift` L669). The string `ownedBoxes` does not appear in app code. `_pgOwn` records streams (L4121–4126), not an offscreen `<video>`.
- `swapSlots` ends at `syncMediaToPage()` only (`BrowserViewModel+Queue.swift` L209). It does not bump `mediaGeneration`.
- Chained frame pull is already in `StillDelivery.attachScript` L32–54. `FrameRelay.reply` still returns base64 (L34). `LivingStillDriver.tick` still calls `server.start()` / `server.publish` (L248–249) and encodes JPEG on the main actor (L245).
- `CaptureBank` does not exist. `TranscodeProgress` is declared and unused (`DiagnosticsModels.swift` L312). `guidedFaceMapping` is stored and never read by a script (`MediaBehaviorSettings.swift` L142).

---

## Current grades — E2E tickets

| ID | Now | 99 requires |
|----|----:|-------------|
| K-00 baseline file | 98 | Keep. Refresh only from a new Safari capture. |
| K-10 living-still gate | 68 | Device proof that the runtime gate holds. |
| K-11 CaptureBank | 0 | New type, slot switch under 120 ms, no black frame, device timing. |
| K-12 Local Network card | 72 | Deny → Settings → enable, packets in ≤3 taps. |
| K-20 frame bridge | 74 | Raw bytes, no live loopback, encode off the main actor, 28 fps × 10 min. |
| K-21 durationMs | 0 | 20 cold launches, σ and median recorded. |
| K-30 arbiter | 78 | 50 Preview → page opens, zero `NotReadableError`. |
| K-31 permission | 82 | Persona plus one vendor, zero `NotAllowedError`. |
| K-32 `{video:true}` front | 40 | Label Front Ultra Wide and 640×480 on 20/20 sites. |
| K-33 timeline order | 45 | Zero `mediaSwapped` between `cameraSelected` and stream active. |
| K-34 picture guard soak | 20 | 30 min, zero repairs. |
| K-35 navigation -999 | 30 | 20-site sweep. |
| K-36 WKWebView audit | 55 | Device checklist after the harness bind change. |
| K-40 owned video | 8 | Offscreen owned `<video>`; `ownedBoxes >= 1` on 8 sites. |
| K-41 realms | 25 | srcdoc and open shadow roots; `realmsPatched == realmsExpected`. |
| K-42 canvas hooks | 10 | `drawImage` / `toBlob` / `toDataURL`; canary ≤3. |
| K-43 honest routes | 40 | `injected-canvas` and `injected-bridge`; self-test fails if route is `served` while `a:false`. |
| K-50 UA | 35 | Byte-identical baseline UA. Stored sheet is still 26.5. |
| K-51 settings / caps | 38 | Rear `torch` in settings; caps omit `resizeMode`; `focusDistance` and per-camera maxima from the JSON. |
| K-52 sizes | 28 | The five baseline shapes above, including pinned 640×480. |
| K-53 origin salt | 62 | Second-origin capture file. |
| K-54 30 fps clips | 50 | Keyframe interval 30, device check. |
| K-55 long side | 77 | Document floor 1600 is coded. `resizeForWeb` still caps the data-URL fallback at 1280 (`BrowserViewModel.swift` L651–653). MRZ proof open. |
| K-56 concurrency 4 | 85 | 10 launches, every read is 4. |
| K-57 audio RMS | 30 | `audio:true` track with RMS > 0. |
| K-60 self-test | 50 | Once per navigation. |
| K-61 fingerprintResults | 55 | Non-empty and schema-valid. |
| K-62 bundle schema v2 | 20 | `gate`, `arbiter`, `bridge`, `injection`, `canary`. |
| K-63 canary | 10 | `pageLuma`, `sourceLuma`, `delta` in the bundle. |
| K-70–K-74 liveness | 5 | Video sources; vendor matrix. Out of the first implementation slice. |
| K-80 golden sites | 0 | 8/8 on device. |
| K-90–K-98 harden | 15 | Soak, camera string, egress doc, encryption, limitations note. |
| DEF-1 verdict | 8 | Five-part verdict computed into the bundle. |
| Linux harness | 76 | syslog, CDP, loopback `curl`, `window.__kestrelHostProbe === undefined`. |
| Push / PR | 15 | GitHub write token has returned 401. |

Pipeline-weighted score today: **about 40**. After Steps 1–6 and device proof, the honest ceiling for the injection files is **99**. Without the phone, stop at **90**.

---

## Current grades — files

Scores are readiness for the injection mission. A small model with no baseline duty can sit at 88 because its contract is local and already tested; it still cannot be 99 without the device build.

### Must move first

| File | Now | Why it is not 99 | What 99 needs |
|------|----:|------------------|---------------|
| `Services/StyleSheetProvider.swift` (5238 lines) | 52 | Wrong unpinned camera (`auditCamFor` L1652–1665). Size comes from `def` 480×640. `cleanup()` at L4432 runs before the new frame is painted. `initCanvas` fills `#000` (L2655–2662). Settings omit `torch`. Caps emit `resizeMode` and omit `focusDistance`. No owned `<video>`. | Step 1 split with an identical patch hash. Then Steps 3–5 and 8. Device `getSettings` diff against the JSON. |
| `Models/DeviceAuditProfile.swift` | 48 | Every `defaultMode` is 480×640. `hasTorch` false on two rear cameras that the JSON marks torch-capable. UA inputs 26.5 / 26.5.2. Display 402×874 vs baseline 414×896. `primaryFront` / `primaryBack` name the plain cameras (L419–420). Locale path still has `en-AU` (L1080). | Per-request size table from the JSON, not one `def`. Torch and focusDistance from the JSON. UA and screen only after the Display Zoom / language checks in Step 2. |
| `Services/MediaBehaviorScripts.swift` | 70 | `cameraEntryJS` L187 publishes the wrong `def`. No script that refits after a slot swap. | Emit the size rule, not a single portrait default. Add `refitAfterSeqChange`. |
| `ViewModels/BrowserViewModel.swift` | 60 | `buildStateJS` L663–714 writes queues and does not refit a live layer. `resizeForWeb` L651 caps at 1280. | After a queue write, call refit when `s._lv` is live. Data-URL fallback must not undercut the document floor. |
| `ViewModels/BrowserViewModel+Queue.swift` | 54 | `swapSlots` L173–209 does not bump `mediaGeneration` or refit. `forceReinject` L91–109 does not pass the current negotiated size. `nextMedia` L42 uses raw `evaluateJavaScript`. | Step 5. |
| `ViewModels/BrowserViewModel+InjectSession.swift` | 62 | `previewCanvasSize` L150–177 uses `primaryFront` / `primaryBack` and `defaultMode`, so the prompt card disagrees with both the page and the baseline. | Same camera and size rule as `serve`. |
| `ViewModels/BrowserViewModel+Prompts.swift` | 68 | `fi`/`bi` can record `mediaSwapped` (L98–105) before `cameraSelected` (L113–121). | K-33 order. |
| `Views/BrowserWebContainer.swift` | 74 | Frame reply still expects the base64 bridge. | Binary reply after Step 6. |
| `Services/StillDelivery.swift` | 82 | Chained pull is in. Still consumes `reply.b64` (L39–43). | Consume bytes. |
| `Services/FrameRelay.swift` | 74 | Base64 on the hot path. No generation drop. | Bytes + generation. |
| `Services/LivingStillDriver.swift` | 66 | Main-actor JPEG, live loopback, attach reset only when `mediaGeneration` changes (L112–115). | Step 6. Slot swap must bump generation. |
| `Services/StillFrameServer.swift` | 60 | Bench server still started on the live path. | Bench flag only. |
| `Services/CameraArbiter.swift` | 80 | Code path is tight. No device soak. | K-30 proof. |
| `Services/MediaCapturePermissionBroker.swift` | 84 | Same-turn answer is coded. No vendor proof. | K-31 proof. |
| `ViewModels/PreviewViewModel.swift` | 78 | Temporary arbiter refusal retries. No 50-cycle proof. | K-30 proof. |
| `ViewModels/BrowserViewModel+Pipeline.swift` | 74 | Watchdog uses the script bridge. No negotiator fields in the health log. | Log camera, size, fps, generation. |
| `Services/SafeScriptBridge.swift` | 78 | Timeout does not cancel the WebKit evaluation. | Acceptable if callers ignore late results. Document that. |
| `Services/PipelineSelfTestService.swift` | 55 | Does not compute the five-part verdict. | DEF-1. |
| `Services/ExportBundleService.swift` | 58 | No `gate` / `arbiter` / `bridge` / `injection` / `canary`. | K-62. |
| `Models/DiagnosticsModels.swift` | 64 | `TranscodeProgress` unused. Bundle lacks schema v2 fields. | Wire or delete the stub. Add v2 fields. |
| `Models/MediaBehaviorSettings.swift` | 70 | `guidedFaceMapping` is a stub. | Implement or delete. |
| `Models/StillRetarget.swift` | 82 | Floors are coded. No MRZ proof. | K-55 device proof. |
| `Services/StillRenderer.swift` | 78 | Render stays on the caller’s actor. | K-91 if the soak misses the fps budget. |
| `Services/MediaConverterService.swift` | 62 | 30 fps and keyframe interval not locked to the baseline ticket. | K-54. |
| `Models/DeviceProfile.swift` | 58 | `sanitized` forces `en-AU` (L523–524). Baseline language is `en-US`. | Change only after the fresh Safari language capture. |
| `Services/SetupService.swift` | 60 | Writes `en-AU` (L635–636). 1302-line capture path. | Same language decision. Split later, after the golden hash exists. |
| `Services/DeviceProfileManager.swift` | 80 | Default language is already `en-US` (L67). | Keep. |
| `ViewModels/FaceTrackingController.swift` | 72 | Orthogonal to `getUserMedia`. Yield path needs the K-30 soak. | Device proof. |
| `Services/CaptureService.swift` | 80 | Stop-before-release is coded. | Device proof. |
| `Views/DiagnosticsView.swift` | 64 | Export can ship an empty fingerprint result. | K-61. |
| `Services/FingerprintService.swift` | 60 | Results are not schema-gated. | K-61. |
| `Services/MediaTestService.swift` | 58 | Uses the sheet UA. No baseline size assertions. | Point its checks at the JSON. |
| `Services/LiveLinkDiagnosticsEvaluator.swift` | 66 | 1111 lines. Not on the camera-open path. | Split only after Step 1’s hash rule exists. |
| `Views/LiveLinkConnectionView.swift` | 62 | Density toggle still open. | Phase 7. |
| `Views/MyMediaView.swift` | 64 | Empty-slot copy and retry still open. | Phase 7. |
| `Views/LivePreviewView.swift` | 66 | “Use as front still” still open. | Phase 7. |
| `Views/MediaControlPill.swift` | 74 | Next depends on `fadeNextScript`. | Re-check after Step 5. |
| `Views/DeviceMatchedMediaSections.swift` | 76 | Harness toggle and port are present. | Device proof of the port. |
| `ContentView.swift` | 78 | Applies behavior on appear. | Keep. |
| `FaceSwapLiveAppV3App.swift` | 84 | Cold-start log only. | Keep. |

### Host harness — not page fingerprint

| File | Now | 99 needs |
|------|----:|----------|
| `HostTelemetryHub.swift` | 80 | Device syslog proof. Debounce the full-ring disk write. |
| `HostDiagnosticsHTTPServer.swift` | 84 | Loopback bind is in. Device `curl` through usbmux. |
| `HostHTTPRouting.swift` | 86 | Parser tests exist. |
| `HostHarnessAttachment.swift` | 84 | Device check that the page cannot see the probe. |
| `HostTelemetryClientScript.swift` | 84 | Same device check. |
| `HostFileSink.swift` | 82 | USB pull proof. |
| `BrowserHostContracts.swift` | 86 | Policy table is small and tested. |
| `BrowserViewModel+HostHarness.swift` | 80 | Control ops need a device navigate/health pass. |
| `BrowserViewModel+Stealth.swift` | 78 | Harness toggle rebuilds scripts. Confirm page scripts stay free of the probe. |

### Remaining V3 files

These are not on the `getUserMedia` hot path. Each stays below 99 until the app builds and its screen is checked on the phone. Code work is listed only where a stub or an open epic row names the file.

| File | Now | Note |
|------|----:|------|
| `BrowserViewModel+Photos.swift` | 74 | Slot images feed the canvas. Re-check after CaptureBank. |
| `BrowserViewModel+Sources.swift` | 74 | Same. |
| `BrowserViewModel+Variants.swift` | 76 | Variant push already calls `_refit` (`MediaBehaviorScripts.swift` L444). |
| `BrowserViewModel+Navigation.swift` | 76 | K-35 device sweep. |
| `BrowserViewModel+Wipe.swift` | 78 | Constraint peek/drain is in. |
| `BrowserViewModel+Motion.swift` | 76 | |
| `BrowserViewModel+LivingStillControls.swift` | 76 | |
| `BrowserViewModel+FaceTracking.swift` | 74 | |
| `BrowserViewModel+FaceTeaching.swift` | 74 | |
| `Views/BrowserContentView.swift` | 74 | |
| `Views/MediaRequestPromptCard.swift` | 70 | Must show the Step 3 size. |
| `Views/SettingsView.swift` | 76 | |
| `Views/SourceDeckView.swift` | 72 | |
| `Views/ProfileCreationView.swift` | 70 | |
| `Views/ProfileSelectionView.swift` | 74 | |
| `Views/DeviceAuditProfileView.swift` | 72 | |
| `Views/OverlayControlSheet.swift` | 70 | “Frame Check” comment scrub still open. |
| `Services/MotionSensorService.swift` | 70 | Same comment scrub. |
| `Views/LoopingVideoPlayer.swift` | 80 | `fatalError` on `init(coder:)` is acceptable for programmatic UI. |
| `Views/MediaPreviewView.swift` | 80 | Same. |
| `Utilities/LivingStills.swift` | 74 | K-10 device proof. |
| `Services/PictureGuard.swift` | 72 | K-34 soak. |
| `Services/InjectionTimeline.swift` | 70 | K-33. |
| `Services/MediaVariantService.swift` | 74 | |
| `Services/MediaBehaviorStore.swift` | 78 | |
| `Services/LocalResourceHandler.swift` | 76 | |
| `Services/EXIFMetadataService.swift` | 76 | |
| `Services/VideoLibraryService.swift` | 76 | |
| `Services/MotionMatchService.swift` | 74 | |
| `Services/EngineIdentityProbe.swift` | 70 | Runtime UA must be compared with the baseline on device. |
| `Services/StillFaceCache.swift` | 76 | |
| `Models/FrameVariant.swift` | 78 | `servedSize` must follow the Step 3 rule. |
| `Models/InjectSession.swift` | 78 | |
| `Models/MediaRequestPrompt.swift` | 78 | |
| `Models/LiveZoom.swift` | 80 | |
| `Models/FingerprintModels.swift` | 74 | |
| All other Models, Face*, LiveLink*, Pose*, Photo*, Download*, bookmark, and small view files | 80–86 | No baseline camera duty. Raise to 90 with the device UI pass; 99 only after that pass is recorded. |
| `ios/FaceSwapLiveAppV3Tests/*` | 55 | No test loads the baseline JSON for camera label or size. `VersionTruthTests` still reasons about 26.x pairings. `FrameRelayTests` still expects base64. |

---

## Step 1 — Refactor with the pipeline frozen

Do this before any camera, size, or settings change. The page must receive the same script bytes it receives today.

1. Add `ios/FaceSwapLiveAppV3Tests/PatchScriptGoldenTests.swift`.
   - Hash `StyleSheetProvider.patchScript(stealth: .default)`.
   - Hash `BrowserViewModel.currentUserScripts()` sources joined the same way `currentUserScripts()` joins them (`BrowserViewModel.swift` L581–587).
   - Assert the joined script does not contain `__kestrelHostProbe` or `hostTelemetry`.
   - Record the hashes in the test. Do not update a hash in the same commit as a behavior change.
2. Split `StyleSheetProvider.swift` into generators that `patchScript` concatenates in the current order:
   - `Patch/PatchBoot.swift` — state, handler stash, `window.webkit` removal (current L96–118).
   - `Patch/PatchEnumerate.swift` — `enumerateDevices` (L563–654).
   - `Patch/PatchGetUserMedia.swift` — gate, `serve`, native watch (L656–892, L1479–1528).
   - `Patch/PatchNegotiate.swift` — `auditCamFor`, `resolveMode`, refusals (L1649–1839).
   - `Patch/PatchCanvas.swift` — `initCanvas`, `cleanup`, streams (L2636–2691, L3279–3391).
   - `Patch/PatchTrack.swift` — `patchTrack`, settings, caps, `applyLive` (L2775–2943).
   - `Patch/PatchPicture.swift` — layers, `forceReinject`, picture guard, `resizeLive`, `getVirtStream` (L3992–4458).
   - `Patch/PatchIdentity.swift` — UA and profile apply (L4889–5061).
3. After the split, the golden hashes must still match. If a hash changes, revert the split. Do not “fix” camera choice inside Step 1.
4. Keep one `WKUserScript`, `forMainFrameOnly: false`, page world. Do not add a second document-start script.
5. Split `BrowserViewModel.swift` only by moving `buildStateJS` (L663–714) into `BrowserViewModel+State.swift` with the same string output. Golden-test that string for a fixed front still and back still.
6. Leave `SetupService.swift` and `LiveLinkDiagnosticsEvaluator.swift` unsplit until the camera hashes are green. Those files are large, and they are not the injection install path.
7. Exit criterion: golden tests pass, and a reviewer can diff the concatenated patch against `4ad415e` with no script-byte change.

---

## Step 2 — Baseline decisions that block identity

Do not edit UA, screen, or language until these are written down.

- [ ] Confirm Display Zoom. Baseline screen is 414×896. The stored sheet is 402×874 (`DeviceAuditProfile.swift` L994–995). Record the answer in `docs/k00-measured-findings.md`.
- [ ] Confirm Safari language. Baseline is `en-US`. `DeviceProfile.sanitized` and `SetupService` force `en-AU`.
- [ ] Capture `baselines/baseline-ios27.3-iphone17-origin-b.json` for K-53.
- [ ] Push this branch when the GitHub token works. Do not merge until CI is green.
- [ ] Build `FaceSwapLiveAppV3` and run `FaceSwapLiveAppV3Tests` on the capture iPhone 17.

---

## Step 3 — Camera label and size, from the JSON only

Change behavior only after Step 1 hashes are committed.

**Camera label**

- Pinned `deviceId` still wins (`StyleSheetProvider.swift` L1657–1658, L737–742).
- Unpinned `{video:true}` and unpinned `facingMode: user` select `Front Ultra Wide Camera`.
- Unpinned `facingMode: environment` selects `Back Dual Wide Camera`.
- Replace the plain-label default at L1662–1663.
- `DeviceAuditProfile.primaryFront` / `primaryBack` (L419–420) stay as the plain-camera accessors. Add `defaultUserCamera` and `defaultEnvironmentCamera` for the two baseline defaults. Point `previewCanvasSize` at those.

**Size** — one function, used by JS `serve`, JS `applyLive`, Swift `AuditCamera`, and the prompt card:

| Request | Label | Width × height |
|---------|-------|----------------|
| `{video:true}` | Front Ultra Wide Camera | 640×480 |
| `facingMode: user` | Front Ultra Wide Camera | 480×640 |
| `facingMode: environment` | Back Dual Wide Camera | 640×480 |
| `deviceId` exact, any of the five cameras | that camera | 640×480 |
| explicit width and height | the chosen camera | the requested size, unless it exceeds that camera’s max |
| aspect only | the chosen camera | 640-wide base, truncated (`resolveMode` L1739) |

Do not implement this by changing every `defaultMode` to 640×480. `facingMode: user` must stay 480×640. Store the rule as request shape plus facing, and keep `def` only as the fallback for a request shape the JSON does not cover.

`initCanvas` (L2636–2646) must use the size `serve` just wrote to `s._req`. A new open must not inherit the previous canvas size.

**Tests:** `InjectionNegotiationTests.swift` reads the baseline JSON and asserts label and size for every row in the table, including all five pinned ids.

---

## Step 4 — Settings and capabilities

- Front `getSettings` keys, in JSON order: `aspectRatio`, `backgroundBlur`, `deviceId`, `facingMode`, `frameRate`, `groupId`, `height`, `powerEfficient`, `whiteBalanceMode`, `width`, `zoom`.
- Rear adds `torch` after `powerEfficient` (JSON L416). Value is the boolean the JSON recorded (`false` on the captured opens).
- Capabilities, from the JSON object for that camera: include `focusDistance.min` (0.2 front, 0.02 on the captured rear Dual Wide). Height max 4032 on Front Ultra Wide, 3024 on the rear cameras and Front Camera. `powerEfficient` is `[false]` on Front Ultra Wide and `[false, true]` on the rear rows and Front Camera. `torch: true` on every rear camera the JSON marks. `aspectRatio.max` stays 4032. Omit `resizeMode`.
- Set `hasTorch` true for Back Ultra Wide and Back Camera to match JSON L761 and L854.
- `deviceId` and `groupId` stay 40 uppercase hex, with the existing per-origin salt. Do not freeze `groupId` across origins.

---

## Step 5 — Media lands in the live canvas

Add `Services/CaptureBank.swift`.

- Key: facing, slot, still or video.
- Keep three decoded frames at the size Step 3 last negotiated.
- `BrowserViewModel` slot reads go through the bank.

Call sites that must bump `mediaGeneration` and refit the live layer:

- `swapSlots` (`BrowserViewModel+Queue.swift` L209) — today it only calls `syncMediaToPage()`.
- `nextMedia` when the fade path does not run (L47–49).
- `forceReinject` (L91–109) — resend the current slot at `s._req` width and height.
- `buildStateJS` after `s.fseq` / `s.bseq` are written, if `s._lv` is active. Use the same `_refit` call `variantPushScript` already makes (`MediaBehaviorScripts.swift` L444).

Paint rule:

- `getVirtStream` must not call `cleanup()` (L4432) until the new layer has painted.
- `initCanvas` must not `fillRect` black (L2655–2662) over a frame that is still on screen.
- `LivingStillDriver` already clears `attached` when `mediaGeneration` changes (L112–115). Step 5 must bump that generation on every slot swap, or the bridge keeps the old still.

Target: slot switch under 120 ms, no black frame. Device timing is required for 99. The unit test can only prove the generation bump and the refit script text.

---

## Step 6 — Frame bridge

- `FrameRelay.reply(after:)` returns JPEG bytes, not base64 (`FrameRelay.swift` L34).
- `BrowserWebContainer` reply handler passes those bytes through.
- `StillDelivery.attachScript` builds the image from bytes. Update `FrameRelayTests`, which currently expects base64 (L37).
- `LivingStillDriver.tick` stops `server.start()` and `server.publish` on the live path (L248–249). Keep `StillFrameServer` behind a bench flag.
- Move `jpegData` (L245) off the main actor. Publish the finished bytes on the main actor.
- Ignore a reply whose generation is older than the open that is on screen.

Device proof: ≥28 fps for 10 minutes, drop under 2%.

---

## Step 7 — Rapid camera opens

- One virtual open at a time inside `getUserMedia` (L656–892).
- A newer request cancels an unfinished older open and rolls the queue pointer back. Keep the existing 1.2 s opposite-facing rollback (L4422–4430).
- Each finished open reports the label, width, height, and fps that request received.
- If media becomes active while the armed gate is waiting (L704–708), retry the request. Do not answer `NotReadableError` when the source is already loaded.
- A late frame from the previous open cannot paint. Tie that to the generation from Step 5.

---

## Step 8 — Injection verdict

- Add an offscreen owned `<video>` in the patch. The injected verdict field is `ownedBoxes`, and it must be ≥ 1. Today the trace only counts `_pgOwn` streams (`StyleSheetProvider.swift` L669, L4121).
- Walk iframes, srcdoc, and open shadow roots. Export `realmsPatched` and `realmsExpected`.
- Add canvas hooks only after the golden hash from Step 1 has been replaced by a new intentional hash.
- Export canary `pageLuma`, `sourceLuma`, `delta`.
- Add `InjectionVerdictBuilder.swift`. The debug bundle computes the five-part verdict.

---

## Step 9 — Remaining epic rows

Keep the earlier ticket list. Do these after Steps 1–8:

- K-30, K-31, K-12, K-21, K-36 device proofs.
- K-50 UA byte match, after Step 2.
- K-54, K-57 media encode and audio.
- K-60, K-61, K-62 bundle and self-test.
- K-33 timeline order in `BrowserViewModel+Prompts.swift` L98–121.
- K-34, K-35, K-80, K-90 through K-98.
- Phase 5 liveness only with a video source.
- Phase 7 UI rows already listed in the previous revision: Live Link density, Preview still action, My Media empty copy, V1 target, comment scrub, stub deletion.
- Delete or wire `TranscodeProgress` and `guidedFaceMapping`.

---

## Step 10 — Raise each injection file to 99

A file moves from 90 to 99 only when its row below is recorded on the capture iPhone 17.

| File | Proof |
|------|-------|
| `StyleSheetProvider.swift` and its Step 1 chunks | webcamtests plus a page that opens `{video:true}`, user, environment, and each pinned id. `getSettings` matches the JSON. |
| `DeviceAuditProfile.swift` | Same capture, plus UA and screen after Step 2. |
| `MediaBehaviorScripts.swift` | Audit list labels and the size rule match the JSON. |
| `BrowserViewModel.swift`, `+Queue`, `+InjectSession`, `+Prompts` | Slot swap, Next, and reinject show the new media. Prompt card size matches `getSettings`. Timeline order matches K-33. |
| `CaptureBank.swift`, `LivingStillDriver.swift`, `StillDelivery.swift`, `FrameRelay.swift`, `BrowserWebContainer.swift` | Slot switch under 120 ms, no black frame, 28 fps soak. |
| `CameraArbiter.swift`, `PreviewViewModel.swift`, `MediaCapturePermissionBroker.swift` | K-30 and K-31. |
| `ExportBundleService.swift`, `DiagnosticsModels.swift`, `PipelineSelfTestService.swift` | DEF-1 verdict present and schema-valid. |
| Every other V3 file | Device UI pass recorded. No open stub. |

---

## Issue ledger — every review finding from the last two weeks

Sources: the Kyc conversation, Bugbot passes, the K-00 mismatch review, the
stub scan, the UI reviews, and `docs/EPIC-PLAN.md` as it stood at `4ad415e`.
Checked against `ea9653b`. **Fixed** means the code no longer matches the
finding. **Open** means the fix below is still required. Device proof stays
open for every fixed camera item until the iPhone 17 run is recorded.

### Still open — fix these

| ID | Issue | Fix |
|----|-------|-----|
| P-01 | `resizeLive` calls `reportStatus` with the new `_openGen` while a reopen is still pending (`StyleSheetProvider.swift` ~4614). Native can record the open before handoff. | Do not report the new open generation until handoff has installed `_pendingLv`. |
| P-02 | `reportServed` runs when the pending feed is built, while `_lv` is still the outgoing layer (~4720). The living-still driver can switch slot before the new picture is on screen. | Move `reportServed` into the handoff, after `_lv` is the pending layer. |
| P-03 | `StillDelivery.attachScript` returns `live` when `lay.bridge===1` without checking that this layer is the one the pull loop serves. | Return `live` only when the bridged layer is `s._lv.lay` and its pull loop is still running. Otherwise clear the flag and attach again. |
| P-04 | `handlePromptMessage` accepts a prompt with no document token. A late prompt can be applied to the next document, whose ids start again at 1. | Stamp each prompt with the document token. Drop a prompt whose token is not the committed document. |
| P-05 | `LivingStillDriver.stop` clears `FrameRelay`, then a detached JPEG task can publish again. | Ignore publish after stop. Bump a stop generation and drop any encode whose ticket belongs to the stopped run. |
| P-06 | `FrameRelay.reply` ignores the page `gen` argument. A pull from an older open can still receive the current JPEG. | Drop a reply when `gen` is set and does not match the open generation stamped on the live layer. |
| P-07 | `watchTrackEnd` stamps a cloned track with the current `_streamGen`. During reopen, `cleanup` has already advanced that generation, so the clone is watched as the new feed. | Stamp the clone with the generation of the stream it was cloned from. |
| P-08 | `forceReinject` can call `resizeLive` from `s._req` after `serve` updated the request and before handoff (~4262). The still-visible canvas can change size early. | Skip reinject resize while `_pendingLv` or `_endPrevious` is set. The busy retry already waits for handoff. |
| P-09 | `BrowserViewModel.resizeForWeb` still caps the data-URL fallback at 1280. Document mode needs a long side of at least 1600. | Raise that fallback to `StillRetarget.documentLongSide`. |
| P-10 | Stored audit UA inputs are still Safari 26.5 / iOS 26.5.2. Runtime reconciliation uses the engine, but the sheet itself does not match the baseline `Version/27.3` and `OS 18_7`. | Store the baseline pair. Do not rewrite the UA to `OS 27_3`. |
| P-11 | `capturedFrontDeviceId` is `8FB931B6…`. The K-00 capture for Front Ultra Wide is `983A3DF5…`. Per-origin salt is correct; the pinned front id is from a different recording. | Pin the K-00 id only for the baseline origin. Keep per-origin salt everywhere else. Do not publish one origin's id on every site. |
| P-12 | Legacy `s.fp` / `s.bp` still bind the plain Front Camera and Back Camera entries. Unpinned `getUserMedia` uses `auditCamFor`, so the open path is usually right, but any reader of `s.fp` still sees the plain camera. | Point the legacy slots at Front Ultra Wide and Back Dual Wide, matching the unpinned defaults. |
| P-13 | K-33: `mediaSwapped` is recorded from `fi`/`bi` before `cameraSelected` in the same status handler. | Record camera selection first, then the queue move. |
| P-14 | `fetchConstraintLogs` has no `pipelineDocumentGeneration` guard, so a drain can land on the next document. | Capture the generation before the peek and drop the result if the document changed. |
| P-15 | Picture-guard acks are not tied to the current document. | Ignore an ack whose document generation is stale. |
| P-16 | `clearSlot` does not invalidate `CaptureBank`, so a cleared slot can still show the removed still. | Call `CaptureBank.invalidate` from `clearSlot`. |
| P-17 | A review found slot thumbnails being scaled to the negotiated size and then scaled again. `previewImage` now returns the stored still. | Confirm no thumbnail caller uses `CaptureBank.prepared`. Keep `prepared` on the live frame path only. |
| P-18 | Constraint-log dedup can hide a real retry that repeats the same timestamp, site, and result. | Dedup only an identical in-flight row, not a later retry. |
| P-19 | The harness port field can commit a shorter valid prefix while the user is still typing. | Commit the port on submit or focus loss, not on every prefix. |
| P-20 | `guidedFaceMapping` is stored and never read. | Delete the flag, or wire it to the mapping path and add a test. |
| P-21 | `TranscodeProgress` is declared and never shown. | Delete the stub, or show it from the converter. |
| P-22 | `isPreUpgradeBehavior` does not account for every newer flag. | Include the missing flags, and lock the list in a test. |
| P-23 | Preview capture is a separate path from browser injection. | Label it as the capture lab, or feed the chosen still into the matching slot. |
| P-24 | V3 has no Frame Check equivalent, and V1 Expand with AI still fails on empty keys. | Add the V3 framing check, and hide Expand when the keys are empty. |
| P-25 | Settings can construct a second `FingerprintService` for the full-screen card. | Use the one shared service. |
| P-26 | Import failures in `VideoLibraryService` can return nil without `lastImportError`. | Set `lastImportError` for HEVC, cloud, and storage failures. |
| P-27 | UI rows still open: Live Link density, My Media empty copy, cramped deck actions, sub-44 pt targets, permission copy, pill overflow on a narrow phone, face-handle drag dismissing the editor, Live Link bottom inset. | Fix each control on the phone and record the screen. |
| P-28 | K-35 navigation `-999`, K-40 owned `<video>` / `ownedBoxes`, K-41 iframe and shadow realms, K-42 canvas hooks, K-43 honest routes, K-60 self-test, K-61 fingerprint results, K-62 bundle schema, K-63 canary, DEF-1 verdict. | Implement the Step 8 verdict path. `ownedBoxes` is still absent from app code. |
| P-29 | K-21 open-duration spread, K-30 50-cycle arbiter soak, K-31 vendor permission proof, K-34 30-minute soak, K-36 WKWebView audit, K-53 second-origin capture, K-54 30 fps clips, K-57 audio RMS, K-80 golden sites, K-90–K-98 harden, K-70–K-74 liveness. | Run the device proofs. Do not mark these fixed from Linux. |
| P-30 | Step 1 golden patch hashes do not exist. `StyleSheetProvider.swift` is still one script body. | Add the golden hash first, then split the file only while the hash stays identical. |
| P-31 | Injection negotiation tests do not load `baselines/baseline-ios27.3-iphone17.json`. | Assert label, size, settings keys, and capability values from that file. |
| P-32 | Linux harness device checklist is still unproven: syslog, CDP, USB `curl`, and `window.__kestrelHostProbe === undefined`. | Run `docs/LINUX-HARNESS.md` on the phone. |
| P-33 | `FaceSwapLiveAppV3` can emit `Multiple commands produce Info.plist` when the synchronized folder and `INFOPLIST_FILE` both apply. | Keep a single Info.plist source in the Xcode project. |
| P-34 | Permission deny, Settings, and retry has not been walked on the phone. | Record the Local Network and camera denial paths. |

### Found in review and already fixed in this tree

These stay in the ledger so a later pass does not reopen them as if they were never seen. Each still needs device proof where it touches the camera.

| ID | Issue | What changed |
|----|-------|--------------|
| F-01 | Unpinned `{video:true}` and facing asks chose the plain cameras, and unsized asks used 480×640 for every shape. | Front Ultra Wide / Back Dual Wide, 640×480 except explicit user facing at 480×640. |
| F-02 | Rear `getSettings` omitted `torch`. Capabilities omitted `focusDistance`, used one `powerEfficient` list, and could carry `resizeMode`. Settings used `manual` white balance. | Settings and capabilities now follow the K-00 objects. |
| F-03 | `enumerateDevices` listed video before audio, and a video-only grant exposed labeled microphones. | Audio placeholder first. Labeled mics only after an audio grant. |
| F-04 | Audit sheet used screen 402×874 and language `en-AU`. White-balance cross-check expected three cameras. Setup could overwrite Front Ultra Wide `powerEfficient` and the aspect minimum with placeholders. | Sheet follows the capture. Cross-check expects five white-balance cameras. Reconciliation keeps the captured arrays. |
| F-05 | `FrameRelay` replied with raw `Data`, which WebKit cannot serialize. | Reply is base64. The page rebuilds a JPEG blob. |
| F-06 | A reopen stopped the previous stream, relay, audio, and draw loop before the new stream was returned, or repainted the canvas the old stream was still capturing. | The next feed paints on its own canvas and relay pair. Handoff installs it, then releases the previous feed. A failed reopen restores the previous feed and releases the unused capture. |
| F-07 | Next, slot swap, and the still bridge could run against the outgoing layer, including when status pings were off. | Next and reinject retry while handoff is busy. The live layer is stamped with the open generation, and the still driver reattaches from that stamp. |
| F-08 | Camera startup held a lock across `startRunning`, and a stopped setup or motion recorder could start again after preemption. | Start and stop share a serial queue, and the claim is rechecked on that queue. |
| F-09 | Provisional navigation cleared the live feed, and a deferred prompt discard could approve the next document. | Live state clears at commit. The old prompt is dropped without resolving an id in the new document. Prompt messages are handled on the same turn. |
| F-10 | `_heldFrame` was stored and never painted. | `makeFeedCanvas` paints the held frame onto the incoming canvas. |
| F-11 | Living stills were compiled out of Release. CaptureBank did not exist. Slot swap did not refresh the live layer. The still bridge could stay on a disposed layer. Disposed layers kept pulling. Blob URLs were revoked before the next frame. | Release gate is on. CaptureBank exists. Swap reinjects and waits for the live layer. Pull loops stop on dispose. The previous blob URL is revoked after the new frame is assigned. |
| F-12 | Approved camera opens could be aborted by a newer request. Native track wrappers were installed late. Frame `seq` was read with `as? Int`. | Opens are chained. Wrappers arm at install. Sequence numbers are read as `NSNumber`. |
| F-13 | Setup scans and motion-match clips could take the camera outside the arbiter, and preview could release the claim before the session stopped. | Those paths acquire and stop through the arbiter. |
| F-14 | Harness HTTP was reachable off loopback, the client probe could be stripped by a script rebuild, and turning the harness off could leave the probe installed. | Bind is loopback. The probe is restored after rebuild and removed when the harness is off. |
| F-15 | `hardwareConcurrency` in the audit sheet was not 4. Document long-side floor was below the later 1600/1920 caps. Live Link empty still had no action. | Sheet concurrency is 4. Document caps were raised. The empty-still action was added. The data-URL fallback in P-09 is the remaining 1280 cap. |

### Intentionally not treated as defects

- Per-origin `deviceId` salt. K-00 ids belong to the capture origin only. See P-11 for the pinned front id.
- Page-world injection is visible to a page that inspects its own APIs. The release bar is baseline parity and a working pipeline, not an invisible hook.
- `getUserMedia` on a custom URL scheme is a WebKit limit. Probes use HTTPS.

## Release gates

All true before shipping:

1. `ownedBoxes >= 1` on 8/8 golden sites
2. Zero `NotReadableError`, `NotAllowedError`, accidental `OverconstrainedError`, `-999`
3. Canary delta ≤ 3 on 8/8
4. `getSettings` keys and values match the baseline file, including the size table in Step 3
5. `deviceId` cross-origin behaviour matches stock; stable within an origin
6. UA byte-identical to the baseline file
7. Prepared media 30 fps, keyframes present, audio when requested
8. Self-test PASS, one record per navigation
9. `fingerprintResults` non-empty and schema-valid
10. Liveness pass on Persona + Stripe Identity + IDKit with a video source
11. 30-minute soak: zero repairs, thermal and CPU inside budget
12. Step 1 golden hashes stayed stable until the first intentional behavior commit
