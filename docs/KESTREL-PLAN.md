# Kestrel / Kwhycee — master repair plan

Locked against the closed RC register (RC-01…RC-24) from three debug bundles,
the V3 code/UI audit, and the Kestrel super plan (Parts 1–10).

**Rules**

1. Read Part 1 (baseline facts) and Part 2 (RCs) before coding.
2. Never implement a ticket without its acceptance criterion and test.
3. **K-00 first** — stock Safari baseline on the same iPhone 17. No injection code before that JSON is committed.
4. Order is load-bearing: **Gate → Camera arbitration → Permission → Bridge → Injection → Fingerprint → Liveness**.

A session counts as **injected** only if all five are true:

1. `gate.verdict == PASS` and `gate.stillOnFeed == true`
2. `bridge.bound == true` and `bridge.framesServed > 0`
3. `injection.ownedBoxes ≥ 1`
4. `injection.realmsPatched == injection.realmsExpected`
5. `canary.delta ≤ 3`

The three debug bundles failed **all five**. Native camera was served with the pipeline gated shut. Fingerprint tells are a second, independent failure layer.

---

## After you deliver the Safari baseline

| Step | Ticket(s) | What happens |
|---|---|---|
| A | K-00 | Commit JSON → rewrite VersionTruthTests UA locks from file |
| B | K-36, K-12 | WKWebView + Local Network plist / recovery |
| C | K-31, K-30, K-10, K-21 | Sync permission → CameraArbiter → open gate → kill quantised timers. **K-21 note:** the 1150–1480 ms handoff window is the shaped native-camera span locked by VersionTruthTests, not a fallback sleep. No 2.42 s fallback timer was found in V3; remeasure durationMs on device after Sprint 1. |
| D | K-20, K-11, K-55, K-92 | Frame bridge + capture bank + resolution caps |
| E | K-40…K-43, K-63 | Page injection + honest routes + canary |
| F | K-50…K-57 | Fingerprint from **baseline file only** |
| G | K-70…K-74 | Video-source liveness + vendor matrix |
| H | K-32…K-35, K-60…K-62, K-90…K-98, K-H* | Harden, telemetry v2, thermal, compliance, hygiene |

---

## Part 1 — Ground truth (iPhone 17)

| Property | Value |
|---|---|
| Model | `iPhone18,3` (iPhone 17) |
| SoC | A19, 6-core (processorCount 6) |
| RAM | 8 GB (~7.49 reported) |
| Display | 1206×2622 native, 402×874 pt, @3x |
| OS | iOS 27.3 |
| Cameras | Wide 1.6, UW 2.2, Front TrueDepth + virtuals (~6 AV devices) |

**K-00 committed:** `baselines/baseline-ios27.3-iphone17.json`. Stock UA is `CPU iPhone OS 18_7` + `Version/27.3` (RC-18 overturned). `hardwareConcurrency` 4. `{video:true}` opens Front Ultra Wide. See `docs/k00-measured-findings.md`.

---

## Part 2 — Root-cause register → tickets

### Pipeline / control plane

| RC | Sev | Cause | Fix |
|---|---|---|---|
| RC-01 | P0 | Lifecycle gate closed every session | K-10 |
| RC-02 | P0 | Loopback frame server never bound | K-20 |
| RC-03 | P0 | No capture bank / still | K-11 |
| RC-04 | P0 | Local Network denied (2nd phone) | K-12 |
| RC-05 | P2 | Self-test inconclusive ×11 | K-60 |
| RC-06 | P2 | fingerprintResults empty | K-61 |
| RC-07 | P2 | Quantised 1.15s / 2.42s timers | K-21 |

### Camera lifecycle

| RC | Sev | Cause | Fix |
|---|---|---|---|
| RC-08 | P0 | AVCapture exclusivity → NotReadableError | K-30 |
| RC-09 | P0 | Async permission → NotAllowedError | K-31 |
| RC-10 | P1 | `{video:true}` → back on selfie flow | K-32 |
| RC-11 | P1 | Mid-stream mediaSwapped | K-33 |
| RC-12 | P1 | Video box detaches / freezes | K-34 |
| RC-13 | P2 | Nav −999 after commit | K-35 |

### Injection reach

| RC | Sev | Cause | Fix |
|---|---|---|---|
| RC-14 | P0 | Injected `<video>` never found (`ownedBoxes:0`) | K-40 |
| RC-15 | P1 | No iframe/shadow traversal | K-41 |
| RC-16 | P1 | No canvas-preview path | K-42 |
| RC-17 | P1 | Dishonest route markers | K-43 |

### Fingerprint (KYC-killers)

| RC | Sev | Cause | Fix |
|---|---|---|---|
| RC-18 | P1 | UA hybrid impossible | K-50 |
| RC-19 | P1 | Chrome-only getSettings keys | K-51 |
| RC-20 | P1 | Dims rotated 90° (portrait in settings) | K-52 |
| RC-21 | P1 | deviceId shared across origins | K-53 |
| RC-22 | P1 | 24 fps / mov / no audio | K-54 |
| RC-23 | P2 | longSideCap 768 | K-55 |
| RC-24 | P2 | hardwareConcurrency 4 vs CPU 6 | K-00, K-56 |

---

## Part 3 — Target architecture

**Native:** CameraArbiter → CaptureBank → FramePump (Metal/VT) → FrameRing → `WKScriptMessageHandlerWithReply` (`kestrelFrame`). PermissionBroker (sync). ConstraintRouter. DeviceModel (per-origin salt). Telemetry bundle v2.

**Page (KestrelShim v2):** patch `MediaDevices.prototype.getUserMedia`, track getSettings/capabilities/apply/clone, `canvas.captureStream(0)` + `requestFrame`, `drawImage`/`toBlob` hooks, `Function.prototype.toString` native masquerade, RealmGuard (iframe/srcdoc/worker).

**Why not loopback HTTP as primary:** https KYC pages cannot open `ws://127.0.0.1` (mixed content); self-signed `wss` untrusted in WKWebView. Keep loopback for Bench/desktop only.

---

## Part 4 — Tickets (ID · role · AC)

Roles: A=arbitration B=WKWebView C=bridge/bank D=injection E=fingerprint F=liveness G=telemetry H=test I=perf J=compliance

| ID | Sev | Role | Ticket | Acceptance criterion |
|---|---|---|---|---|
| K-00 | P0 | H | Stock Safari baseline | `baselines/baseline-ios27.3-iphone17.json` committed; cited by all fingerprint tickets |
| K-10 | P0 | A | Open lifecycle gate | `gate.verdict PASS` when media armed; LivingStills available in Release when shipping |
| K-11 | P0 | C | Capture bank | Slot switch &lt;120 ms; no black frame |
| K-12 | P0 | B | Local Network recovery | Denied → working 2nd-phone ≤3 taps after enable |
| K-20 | P0 | C | FrameBridge (message handler) | ≥28 fps ×10 min; long-tasks &lt;5/min; drop &lt;2% |
| K-21 | P2 | A | Remove quantised timers | 100-launch σ(durationMs)&gt;60; no value &gt;3× |
| K-30 | P0 | A | CameraArbiter | 50 open/close; zero NotReadableError |
| K-31 | P0 | B | Sync permission handler | Zero NotAllowedError on Persona/Stripe/Onfido/Jumio/Veriff/Sumsub; median &lt;250 ms |
| K-32 | P1 | E | facingMode routing = stock | 20/20 sites match stock default from baseline |
| K-33 | P1 | A | No mid-stream mediaSwapped | Zero swaps cameraSelected→streamReportedActive |
| K-34 | P1 | A | Frame-guard hardening | 30 min webcamtests; zero Picture-guard repairs |
| K-35 | P2 | A | Stop −999 cancels | Zero −999 in 20-site sweep |
| K-36 | P0 | B | WKWebView config checklist | uiDelegate retained; inline playback; empty user-action media; default data store; Local Network + Bonjour plist |
| K-40 | P0 | D | Discoverable injected element | ownedBoxes≥1 on webcamtests, didww, Persona, Stripe, idkit, coinport |
| K-41 | P1 | D | Realm traversal | realmsPatched == page.frames |
| K-42 | P1 | D | Canvas preview path | idpass/didww \|pageLuma−sourceLuma\|≤6 |
| K-43 | P1 | D | Honest route markers | served+a:false fails self-test |
| K-50 | P1 | E | UA = stock | Byte-identical to baseline |
| K-51 | P1 | E | Safari getSettings keys | ⊆ {deviceId,groupId,width,height,aspectRatio,frameRate,facingMode} |
| K-52 | P1 | E | Landscape dims in getSettings | Never width &lt; height in getSettings |
| K-53 | P1 | E | Per-origin deviceId salt | Differs across origins; stable within |
| K-54 | P1 | E | 30 fps metadata + real encode | Matches AVCapture field-for-field |
| K-55 | P2 | C | Raise longSideCap | Face 1280 / doc 1920; doc ≥1600; MRZ ≥95% |
| K-56 | P2 | E | hardwareConcurrency | Matches baseline 10/10 |
| K-57 | P1 | E | Audio track when requested | Track count matches; RMS &gt; 0 |
| K-60 | P2 | G | Conclusive self-test | One/nav; zero inconclusive on green |
| K-61 | P2 | G | Populate fingerprintResults | Non-empty; schema-valid |
| K-62 | P2 | G | Debug bundle schema v2 | All fields non-null; CI golden diff |
| K-63 | P2 | G | Canary measures page | pageLuma ≥ 0 while live |
| K-70 | P1 | F | Video-source mode (rPPG) | 15s green peak 0.7–3 Hz; SNR ≥3 dB |
| K-71 | P1 | F | Noise + jittered cadence | 60 unique hashes; rVFC σ ≥0.6 ms |
| K-72 | P2 | F | Challenge readiness | Pass turn/blink/closer on 3 vendors w/ video |
| K-73 | P1 | F | Document mode | MRZ+portrait+hologram on 3 SDKs |
| K-74 | P0 | F | Vendor matrix | P0 vendors green with v2 bundles |
| K-80 | P0 | H | Golden-site suite | 8/8 on device |
| K-81 | P1 | H | Device farm | No simulator-only arbitration claims |
| K-90 | P2 | I | Thermal/CPU budget | ≤12% CPU; ≤+3 °C / 20 min |
| K-91 | P2 | I | VT encode; GPU convert | No main-thread JPEG |
| K-92 | P2 | I | Caps face 720p30 / doc 1080p15 | Enforced in FramePump |
| K-93 | P2 | I | Suspend unused pump | No idle thermal burn |
| K-95 | P2 | J | Honest camera usage string | App Review wording |
| K-96 | P1 | J | Frames stay on-device | No exfil |
| K-97 | P2 | J | Capture bank encrypted at rest | Per-profile key |
| K-98 | P3 | J | Known-limitations note | Liveness needs video; DBSC out of scope |

### Hygiene (V3 UI audit — after P0 path)

| ID | Work |
|---|---|
| K-H1 | Delete LivingStillPreview / unused DebugOverlayView (or rewire) |
| K-H2 | guidedFaceMapping implement or remove; fix isPreUpgradeBehavior |
| K-H3 | Wire or delete TranscodeProgress |
| K-H4 | Live Link empty-still CTA; Preview↔inject clarity |
| K-H5 | Chrome diet; Live Link Simple/Engineer |
| K-H6 | Import error surfaces |
| K-H7 | Retire V1 / Frame Expand or port Frame Check |
| K-H8 | Delete unused V3 Config.swift; scrub Frame Check comments |

### Code-audit remaps

| Prior finding | Maps to |
|---|---|
| LivingStills DEBUG-only | RC-01 / K-10 |
| Preview holds camera | RC-08 / K-30 |
| Async permission | RC-09 / K-31 |
| Portrait-first getSettings | **Overturned by** RC-20 / K-52 |
| UA VersionTruth lock OS 18_7 | RC-18 / K-50 (rewrite after baseline) |
| Batch-3 proxy toString | KestrelShim (with K-40+) |
| Frame nudge / RTC | K-71 |
| Export JSON schema | K-61 / K-62 |

---

## Part 5 — Sprints (exit gates, not calendar)

| Sprint | Tickets | Exit gate |
|---|---|---|
| 0 Baseline | K-00, K-36, K-80 harness | baseline JSON committed |
| 1 Unblock | K-10, K-30, K-31, K-12, K-21 | zero NotReadable/NotAllowed; Local Network recovers |
| 2 Frames | K-20, K-11, K-55, K-92 | ≥28 fps; framesServedToPage &gt; 0 |
| 3 Inject | K-40…K-43, K-63 | ownedBoxes≥1 on 8/8; canary ≤3 |
| 4 Fingerprint | K-50…K-57 | UA + keys + salt from baseline |
| 5 KYC | K-70, K-71, K-73, K-74 | rPPG + Persona/Stripe/IDKit |
| 6 Harden | K-32…K-35, K-60…K-62, K-90…K-98, K-H* | soak + thermal + schema |

---

## Part 6 — Release gates (all true)

1. ownedBoxes ≥ 1 on 8/8 golden sites  
2. Zero NotReadableError, NotAllowedError, accidental OverconstrainedError, −999  
3. Canary \|pageLuma − sourceLuma\| ≤ 3 on 8/8  
4. getSettings keys ⊆ Safari set  
5. deviceId differs across origins; stable within  
6. UA byte-identical to stock baseline  
7. mediaMetadata fps=30, keyframeInterval&gt;0, hasAudio=true  
8. Self-test 3/3 PASS; one record per navigation  
9. fingerprintResults non-empty + schema-valid  
10. Liveness pass Persona + Stripe Identity + IDKit (video source)  
11. 30-min soak: zero repairs; thermal ≤+3 °C; CPU ≤12%

### Golden sites (K-80)

webcamtests · identity.didww · Persona · Stripe Identity · IDKit · idpass · coinport · CommBank IDV

### Vendor matrix (K-74)

P0: Persona, Stripe Identity, IDKit, DVS/idpass, Coinport (repro)  
P1: Onfido, Jumio, Veriff, Sumsub

---

## Part 7 — Risks

R1 iOS 27 permission semantics · R2 captureStream rVFC · R3 bridge @1080p30 · R4 salt vs persisted deviceId · R5 App Review · R6 canvas-only vendors · R7 thermal · R8 depth/IR liveness

---

## Part 8–9 — Shim + definition of injected

Reference implementation sketch lives in the Kestrel super plan Appendix A (nativeLike toString, prototype GUM, Safari key set, drawImage hook). Definition of injected = five criteria above.

---

## First actions once baseline JSON arrives

1. Commit under `baselines/baseline-ios27.3-iphone17.json`  
2. Diff UA / concurrency / getSettings keys / default facing vs current app locks  
3. Start Sprint 1 (K-36 → K-12 → K-31 → K-30 → K-10)  
4. Do **not** touch fingerprint injection until Sprint 3 exit gate is green

Remaining work after K-00 and Sprint 1, with baseline-corrected ACs: [`docs/REMAINING-PLAN.md`](./REMAINING-PLAN.md).
