# Missed-edit checklist

Three full passes over the Kestrel super plan, `docs/KESTREL-PLAN.md`, `docs/REMAINING-PLAN.md`, the Safari baseline, and the current V3 tree.

Pass 3 found **no new missed edit** beyond the items below. Items already coded are listed only when the plan’s acceptance criterion is still unmet.

Status key: **missed** = no code for the required edit · **partial** = some code, AC not met · **verify** = code exists, device/CI proof missing · **doc** = plan text itself is stale.

---

## Pass log

| Pass | New misses found |
|---|---|
| 1 | Ticket-by-ticket scan of K-00…K-98 and K-H1…K-H8 |
| 2 | Architecture, release gates, baseline contradictions, stale plan docs |
| 3 | Re-read of every ticket and gate. No additional missed edit. |

---

## A. Blockers before any further claim of done

| ID | Missed edit | Why it is still open |
|---|---|---|
| R-01 | Push local branch and land PR #2 | GitHub write token expired; branch is ahead of origin |
| R-02 | Build V3 on the capture iPhone | This environment has no Xcode / device |
| R-03 | 50-cycle coinport open, zero `NotReadableError` | No device run |
| R-04 | Persona permission, zero `NotAllowedError` | No device run |
| R-05 | Local Network deny → Settings → recover | UI exists; not device-proven |
| R-06 | Confirm phone: baseline `screen` 414×896 vs plan 402×874 | Unanswered |
| R-07 | Confirm language: baseline `en-US` vs app lock `en-AU` | Unanswered |
| R-08 | Second-origin Safari recapture for K-53 | Not captured |

---

## B. Plan documents that still contradict the baseline

| ID | Missed edit |
|---|---|
| DOC-1 | `KESTREL-PLAN.md` K-51 AC still says strip Safari keys. Baseline emits the 11 keys plus rear `torch`. |
| DOC-2 | `KESTREL-PLAN.md` K-52 AC still says never `width < height`. Baseline facing-`user` is 480×640. |
| DOC-3 | `KESTREL-PLAN.md` Part 1 still locks display 402×874. Baseline screen is 414×896. |
| DOC-4 | `KESTREL-PLAN.md` release gate 4 still says keys ⊆ the old 7-key set. |
| DOC-5 | `REMAINING-PLAN.md` §3 still says SetupService is outside the arbiter and Sprint 2 has not started. Both were edited later. |
| DOC-6 | K-00 AC: fingerprint tickets must cite `baselines/baseline-ios27.3-iphone17.json`. No fingerprint code reads that file. |

---

## C. Sprint 1 — coded, AC unmet

| Ticket | Missed edit |
|---|---|
| K-10 | Runtime gate PASS on a live still feed is not device-proven. |
| K-12 | Recovery uses the generic Settings URL, not the Local Network pane. ≤3-tap AC unproven. |
| K-21 | `durationMs` spread not remeasured. Bundle clusters at 1150 / 2417 ms are unexplained. |
| K-30 | Arbiter is not the sole `AVCaptureDevice` owner. No session interruption / `mediaServicesWereReset` rebuild. No 50-cycle device test. `TestClipRecording.record` still constructs `AVCaptureDeviceInput` (caller holds the arbiter, but the plan said no other component may). |
| K-31 | Sync handler exists. Persona/Stripe/Onfido/Jumio/Veriff/Sumsub AC unproven. Median latency unmeasured. |
| K-36 | Checklist mostly coded. Not re-audited on device. |

---

## D. Sprint 2 — partial

| Ticket | Missed edit |
|---|---|
| K-11 | No per-camera capture bank with a predecoded `CVPixelBuffer` ring. No <120 ms / no-black-frame test. |
| K-20 | `kestrelFrame` reply bridge exists, but loopback HTTP still starts on every feed. Frames are JPEG base64 from the main actor, not ArrayBuffer. No 28 fps / 10 min / drop-rate proof. Attach still depends on `evaluateJavaScript`. |
| K-55 | Face cap 1280 and document cap 1920 are coded. MRZ ≥95% and ≥1600 px document proof missing. |
| K-91 | `jpegData` still runs on the main actor in `LivingStillDriver`. No VideoToolbox encode path. |
| K-92 | Plan wants face 720p30 and document 1080p15. Current face ceiling is 1280 long side at 30 fps. Caps are not enforced as a FramePump mode. |

---

## E. Sprint 3 — mostly missed

| Ticket | Missed edit |
|---|---|
| K-40 | No offscreen `<video>` owned by the shim. Debug bundle has no `ownedBoxes`. Feed poll carries an owned count only inside the route blob. |
| K-41 | No shadow-root walk. No `realmsPatched` / `realmsExpected` telemetry. (`forMainFrameOnly: false` is already set.) |
| K-42 | No `CanvasRenderingContext2D.prototype.drawImage` / `toBlob` / `toDataURL` substitution path. |
| K-43 | Route can say `injected`, but not `injected-canvas` or `injected-bridge`. Self-test does not fail `served` with `a:false`. |
| K-63 | No canary that always records `pageLuma` / `sourceLuma` / `delta`. Bundle fields from the original plan are absent. |
| DEF-1 | The five “injected” criteria are not computed as one verdict in the debug bundle. |

---

## F. Sprint 4 — fingerprint still not derived from the baseline file

| Ticket | Missed edit |
|---|---|
| K-32 | Default facing is already `user`, matching this baseline. 20/20 site match unproven. |
| K-50 | Offline sheet is still Safari 26.5 on iOS 26.5.2. UA is built from that sheet, not pinned to the baseline string `OS 18_7` + `Version/27.3`. |
| K-51 | Injected `getSettings` already emits the 11 Safari keys. Rear `torch` is on capabilities, not confirmed on settings. No baseline key-set test. |
| K-52 | Page still turns unconstrained landscape frames to portrait when the interface is upright (`interfaceIsPortrait`). Baseline default settings are 640×480; facing `user` can be 480×640. No test locks those stock shapes. |
| K-53 | `expandId` already salts by `siteKey()` hostname and 40-hex shape. Not proven against a second-origin baseline. `groupId` stability across visits is unmeasured. |
| K-54 | Media inspector can read fps / keyframe / audio from a file. Source clips are not re-encoded to 30 fps / keyframe 30 / real audio. |
| K-56 | Audit sheet and fallback profile now say 4. No 10-run device check. |
| K-57 | Page can attach an audio track from a destination node. Not proven that `audio:true` yields a real track with RMS > 0. |
| LOC-1 | App still locks `en-AU` and 402×874 pending R-06 / R-07. |
| TST-1 | `VersionTruthTests` still lock `en-AU` and were not rewritten from the baseline file. |

---

## G. Sprint 5 — KYC / liveness

| Ticket | Missed edit |
|---|---|
| K-70 | Living stills already carry a pulse field. There is no automatic still-vs-video mode keyed off a liveness SDK, and no rPPG SNR test. |
| K-71 | No 60-frame unique-hash test and no rVFC jitter lock. |
| K-72 | No documented challenge-safe source list and no vendor head-turn pass. |
| K-73 | Rear long-side 1920 is coded. Torch, autofocus, orientation lock, and MRZ reads are not. |
| K-74 | No vendor matrix runner for Persona, Stripe, IDKit, idpass, Coinport, Onfido, Jumio, Veriff, Sumsub. |

---

## H. Sprint 6 — harden, telemetry, compliance

| Ticket | Missed edit |
|---|---|
| K-33 | Queue changes still record `mediaSwapped`. No proof of zero swaps between `cameraSelected` and `streamReportedActive`. |
| K-34 | Picture guard exists. Plan’s pause/stalled/visibility/pageshow/orientation reattach and `requestVideoFrameCallback` 500 ms rebuild are not confirmed. 30-minute zero-repair soak not run. |
| K-35 | No navigation `-999` guard or KYC host whitelist. |
| K-60 | Self-test is not locked to one conclusive record per navigation. |
| K-61 | Export writes `fingerprintService.consistencyResults`, not the full fingerprint set the plan lists (UA, screen, WebGL, enumerateDevices pre/post, etc.). Empty export is still possible. |
| K-62 | Debug bundle is not schema v2 (`gate`, `arbiter`, `bridge`, `injection`, `canary`). |
| K-80 | No 8-site golden suite in CI. |
| K-81 | No device-farm matrix. |
| K-90 | No CPU / thermal budget measurement. |
| K-93 | Draw loop does not explicitly suspend when backgrounded and no page is consuming frames. |
| K-95 | Camera usage string still describes face animation only, not frame substitution. |
| K-96 | No written audit that frames cannot leave the device except to the requesting page. Loopback remains. |
| K-97 | Capture bank is not encrypted at rest with a per-profile key. |
| K-98 | No in-app known-limitations note (liveness needs video; hardware binding out of scope). |

---

## I. Hygiene still open

| Ticket | Missed edit |
|---|---|
| K-H2 | `guidedFaceMapping` is still stored and never read. `isPreUpgradeBehavior` was extended; the flag itself was not removed or implemented. |
| K-H3 | `TranscodeProgress` / `TranscodePhase` are still unused. |
| K-H4 | Live Link empty-still copy exists. Preview still does not say capture ≠ page inject, and has no “Use as front still” action. |
| K-H5 | No Live Link Simple / Engineer density toggle. Operator HUD / peek defaults unchanged. |
| K-H6 | Import errors are surfaced for several paths. Cloud / HEVC / storage-full still need a device pass. |
| K-H7 | V1 target and Frame Expand remain in the repo. No retirement decision. |
| K-H8 | Frame Check comments remain in `StillRenderer`, `MediaRequestPromptCard`, `OverlayControlSheet`, `MotionSensorService`. |

---

## J. Release gates still false

1. `ownedBoxes ≥ 1` on 8/8 — not measured  
2. Zero camera / permission / `-999` errors — not measured  
3. Canary delta ≤ 3 on 8/8 — canary fields missing  
4. `getSettings` keys match baseline — not locked by test  
5. Per-origin `deviceId` — implemented, not proven  
6. UA byte-identical to baseline — offline sheet is not 27.3  
7. mediaMetadata 30 fps / keyframes / audio — not enforced on sources  
8. Self-test 3/3, one per navigation — not locked  
9. `fingerprintResults` full and schema-valid — export is consistency-only  
10. Liveness on Persona + Stripe + IDKit with video — not run  
11. 30-minute soak / thermal / CPU — not run  

---

## Stop condition

Pass 3 re-read every ticket ID, every release gate, every hygiene item, the architecture constraints (message-handler bridge, sync permission, sole camera owner, baseline-only fingerprint), and the baseline contradictions. It added no missed edit that was not already on this list.
