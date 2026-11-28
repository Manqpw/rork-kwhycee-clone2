# Kwhycee v1.1 — UI Audit & Release Tracker

Scope: full pass over the five tabs (Preview, Browser, My Media, Live Link, Settings)
plus Constraint Log, written from the shipping source (`ios/FaceSwapLiveApp`, 37k lines).
Items verified from code reading are marked **[code]**; items that need a physical
iPhone session (device behaviours, performance, VoiceOver runtime results) are marked
**[device]** — they are queued for the on-device pass and not claimed as verified.

Severity: **P1** breaks a flow or loses user trust · **P2** confuses or degrades ·
**P3** polish.

---

## Findings — Browser & Live Link (the support driver)

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| B1 | **P1** | When the feed to a page stops, the only signal in the whole browser is a 9-pt dot turning red (`MediaControlPill` / `LivePeekView` via `pipelineIndicator`). No words, no recovery, and the red dot persists only while the watchdog notices. **Fixed this release:** `FeedDropBanner` — a pinned banner under the URL bar with a human diagnosis ("The feed went quiet" vs "The feed to this page stopped") and a one-tap **Reconnect** that calls `forceReinject()` and logs the manual repair. It shows only while media is active but the page reports the feed lost, so it can't lie in either direction. | ✅ shipped |
| B2 | **P1** | Watchdog heartbeat ran every 3 s forever, even with no media active — battery drain with the app idle in a pocket. **Fixed:** full cadence (3 s) only while media is live and the app is foreground; backs off to 12 s otherwise. | ✅ shipped |
| B3 | **P1** | Camera handoff latency 4–11 s, occasional ~14 s no-answer rows in the Constraint Log. Root cause path: the handoff waits for a perfect variant match instead of serving the best ready 1920×1080@30 track. Fix plan: warm the source pipeline at page load, hard 600 ms budget, and a build-failing test for any handoff > 1 s. **Shipped batch 2:** the six frames are pre-rendered on import, so the best-ready copy is served at ask time with no wait for a perfect match; the page's emulated camera-open span is capped at 950 ms under the 1 s hard cap (`HandoffBudget.servedSpanMs`, mirrored into the script); the page's own negotiation timer now lands as `durationMs` on every fetched row (stalled rows read "not timed"); build-failing guards in `VersionTruthTests`. | ✅ shipped |
| B4 | **P2** | Camera/mic permission double-prompt path exists (`pendingCameraPermission` with Safari-identical wording **[code]**); deny-then-retry behaviour needs a device session to confirm the page doesn't see a stuck `prompt` state. | [device] |
| B5 | **P2** | Cookie/session persistence: data store is per-WKProcessPool; confirm the same pool is reused across launches so logged-in sites survive restarts. Ticket history suggests state loss on restart. **Verified batch 2:** the browser web view uses the default configuration — the default persistent website data store, shared with the burn path; no ephemeral store or custom pool exists anywhere in the app. Pinned with a comment at the configuration site so it cannot drift. A relaunch soak test stays [device]. | ✅ verified + pinned |
| B6 | **P2** | During source handoff the page gets no feedback (black frame until first frames). The banner (B1) covers drops; the handoff wait needs its own "connecting" state in batch 2. **Shipped batch 2:** the banner shows a calm amber "Connecting the feed…" state with a spinner while the page holds the camera but frames have not started, and it disappears the moment the feed flows. | ✅ shipped |
| B7 | **P2** | Navigate-away / rotate / lock mid-stream: watchdog skips ticks while backgrounded (`applicationState == .active` guard **[code]**), so repairs resume on foreground. Live Link Face stream reconnect after background is the [device] half. | [device] |
| B8 | **P3** | Address bar keeps the full URL on navigation; progress bar is 2-pt and animation-clip. Fine. Back/forward stack on deep links follows WKBackForwardList — no manual truncation found **[code]**. | no action |
| B9 | **P2** | Live Link tab had no path to the still it animates: the chosen front image was reachable only through the Browser tab's Face Tracking sheet, and that sheet hid the photo controls whenever the face map had not been read yet. **Fixed:** a Front Still card on the Live Link tab shows the chosen front image (or the slot the page is pulling), its face-map status, strength, and a direct Adjust Face Points entry; the sheet now starts the face read itself and shows "Reading the face…" / the no-face note instead of vanishing. The Symmetry tool in the points editor was averaging a mirrored pair without flipping it, so both sides nudged the same screen direction — fixed and pinned with tests. | ✅ shipped |

## Live Link smoothness & correlation pass (build 21)

Follow-up to B9, focused on how the animating still *feels* and how the rest
pose stays honest across photo swaps:

- **Rest pose follows its photo.** The neutral baseline is correlated with the
  chosen front image every tick (`PhotoBaselineCorrelation`): swapping the front
  photo swaps the rest pose with it — loading the new photo's stored
  calibration, or clearing when it has none — so one photo's calibrated rest
  face can never steer another's motion. A calibration finished with the sheet
  closed (the Live Link tab's engineer card) now lands in the photo's memory,
  and a clear from there clears it. Pinned by
  `FaceRigTests/theRestPoseFollowsItsPhoto`.
- **Smoother glide.** The blend now carries its own blended output forward
  (exponential ~3-frame glide) instead of re-blending against the last raw
  drive, so small tracking noise melts instead of stepping. The blend state is
  reset on image change so meshes from different photos never blend into each
  other; pulse and colour-drift fields stay unsmoothed so the heartbeat keeps
  its snap.
- **Orientation freshness.** The interface-orientation read (which head-turn
  angles are measured against) now refreshes every 10 ticks (~⅓ s) instead of
  30, and again the moment the session resumes — a phone turn mid-stream can
  no longer leave head angles measured against a stale up.
- **Test target healed.** Three pre-existing compile breakages in the test
  target were fixed (a `GyroTrack.feed(keep:)` call, a renamed script-provider
  type, two `HandoffBudget` Int/Double mismatches) so the locked
  `VersionTruthTests` compile again.

## Findings — My Media

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| M1 | **P1** | (Previous release) Frame pills crushed into tall blobs; action-row buttons mismatched; cards visible through the tab bar. Shipped in build 17: two-row pill layout with fixed 20-pt heights, uniform 32-pt action buttons, list fade above the tab bar. | ✅ shipped |
| M2 | **P2** | Delete vs remove-from-list: `deleteVideo` (library + prepared) vs `clearSource` (slot only) — the wording "Remove" vs "Delete" is not explained. Add a confirm detail line to Delete. **Verified batch 2:** the Delete confirm already carries the detail line ("permanently remove … and its prepared version"). | ✅ shipped |
| M3 | **P2** | Mismatch warnings: clip resolution/fps vs page request exists as `MediaConformanceScore` and slot detail, but never explains what the app does about it (serve best ready + log fallback). Add one plain sentence to the slot detail. **Shipped batch 2:** the clip detail sheet carries the sentence ("nearest prepared frame is served — a centred crop, never a stretch or an upscale — and the swap is written to the request log"); the prompt card explains a turned/substituted size in one sentence at the moment it happens. | ✅ shipped |
| M4 | **P2** | hevc/mp4/mov import parity, long filenames, cloud-provider pickers, storage-full: `VideoLibraryService` rejects undecodable imports silently in some paths **[code]** — needs explicit error surfaces. | [device] queue |
| M5 | **P3** | Thumbnail generation is lazy per card; big-library scroll speed untested. | [device] queue |

## Findings — Preview

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| P1 | **P2** | Resolution readout: pages asking 1920×1080 get the closest prepared variant, never an upscale. The readout should say so — "serving 1080p (native), no upscaling" — this is the straight answer users asked for. Wire into `MediaPreviewView`. **Shipped batch 2:** the live preview shows the camera's real frame size with "camera native · never upscaled"; the motion preview carries the same promise with the served size. | ✅ shipped |
| P2 | **P2** | Per-facing source memory (front vs back last source) is kept in slots **[code]**; confirm scrubber updates the poster frame the page will receive on a device session. | [device] |
| P3 | **P3** | Big-file import (2 GB) shows a progress card with percent; confirm no silent hang on device. | [device] |

## Findings — Settings & Constraint Log

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| S1 | **P2** | Constraint Log timestamps were relative ("2 minutes ago") while exports were UTC — the exact confusion support kept tripping on. **Fixed:** the log view now shows local wall-clock with the offset suffix (`2026-10-23 14:32:05 +1100`), copied text carries both local and UTC lines, exports stay UTC. | ✅ shipped |
| S2 | **P2** | **Fixed:** duration column with green ≤600 ms / yellow ≤1 s / red beyond (the handoff budget, now visible per row); tap-to-expand raw requested/negotiated JSON with text selection; per-row copy button; All/Passed/Failed filter. `durationMs` is an optional field on the entry; wiring the in-page negotiation timer into it is batch 2 (rows without a timing read "not timed", never a guess). **Timer wired batch 2** — the capsule now reads the shared `HandoffBudget`. | ✅ shipped |
| S3 | **P2** | **Fixed:** battery badge in Settings next to the active device — level, charge state, red under 20%, VoiceOver label. | ✅ shipped |
| S4 | **P3** | Debug export double-tap guard: `isExporting` gates re-entry **[code]**; share sheet path verified on device in the export pass. | [device] |
| S5 | **P3** | Per-site permission reset and storage readout live in Diagnostics **[code]** — surface both in Settings root in batch 2. **Shipped batch 2:** a Site Permissions section on the Settings root lists every host holding a grant with Camera/Mic chips, a one-tap forget (clears grants and silences), and a storage readout (library bytes · sites stored). | ✅ shipped |

## Findings — General sweep

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| G1 | **P2** | VoiceOver: frame pills and action buttons carry labels; the new banner, battery badge, constraint rows and copy buttons all have labels/hints. Full five-tab VoiceOver sweep still needs a device session. | [device] |
| G2 | **P2** | Dynamic type: slot cards use caption/footnote with `minimumScaleFactor`; verify at XXL on device. | [device] |
| G3 | **P3** | Light mode: Settings and Constraint Log pin `.preferredColorScheme(.dark)`; Preview/Browser follow system. Decision needed: keep the dark-pinned diagnostics surfaces (they read like console) or go fully adaptive. | open question |
| G4 | **P3** | Localisation: user-visible strings are inline in code app-wide. Extraction to a strings file is a mechanical but large pass — queued as its own batch. | 🔜 batch 3 |

---

## v1.1 backlog status

| Item | Status |
|------|--------|
| Handoff ≤600 ms + ready-track warm pipeline + failing test | ✅ **shipped batch 2** (see B3) |
| **Portrait-first serving (user ask), explicitness-aware (build 22)** | ✅ **shipped batch 2, refined build 22** — held upright, the page answers a *loose* 1920×1080 ask (plain number, ideal, or the default) with the tall 1080×1920 frame (settings and picture together), exactly as a real engine turns a sensor frame it is free to shape. An ask pinned with a hard constraint (`exact` / `min`) is now answered **verbatim, not turned** — the turn follows how explicit the ask is, matching real iPhone behaviour. The pinned flag travels from the page script to the app, the prompt-card readout turns with it (window scene), and a small inline notice on the live preview names asked → served whenever they differ (turned or substituted). Locked by `servedSize` tests including a pinned-verbatim lock and a script-shape test |
| Device list: 3 entries like stock Safari, empty labels pre-grant, `devicechange` | ✅ already in (`DeviceAuditProfile` primaryFront/Back + dispatched events) — parity diff vs stock capture queued |
| UUID deviceIds/groupIds, per-site persistence, raw AVFoundation strings internal | ✅ already in (`AuditIdentifier.expand` hashing) — per-site persistence tests queued |
| Track settings shape (drop `aspectRatio`/`resizeMode` from the page surface) | ✅ **shipped batch 2** — `getSettings()` now answers only width/height/frameRate/facingMode/deviceId/groupId (the engine's own shape); capabilities keep aspectRatio/resizeMode as a real engine's capabilities do; locked by test |
| processorCount 6 not 4 | ✅ **fixed this release** (`DeviceAuditProfile` hardcoded 4 → 6) |
| WebGL 2.0 + GLSL ES 3.00 | ✅ already in |
| `deviceMemory` undefined | ✅ already in |
| en-AU / `["en-AU","en"]` / Melbourne | ✅ already in (pinned by `VersionTruthTests`) |
| Proxy wrapping preserving name/length/native toString + double-wrap sentinel | 🔜 batch 3 |
| Frame nudge so consecutive frames never byte-identical + RTC integration test | 🔜 batch 3 |
| "iPhone iPhone" placeholder | not found in current source — placeholder names already render as "iPhone"; verify on fresh install [device] |
| Self-checks run before every debug export (populate mediaMetadata/sessionDiagnostics) | ✅ **shipped batch 2** — export now refreshes the audio-route and drift reports, inspects the active slot media when no manual pick exists, and waits for the freshest constraint-log rows before bundling |
| Watchdog idle polling reduced | ✅ **fixed this release** (3 s active → 12 s idle) |
| JSON schema validation on export | 🔜 batch 3 |
| Battery badge | ✅ **shipped** |
| Constraint Log polish | ✅ **shipped** (S1/S2) |
| pipelineTraces key for QA | below |
| SwiftUI previews for tab views / SwiftLint | 🔜 batch 3 |

## Sensor, lens and expression pass (this release)

| Item | Status |
| --- | --- |
| Grain follows the sensor model (shot noise over a read floor), not a linear fade | ✅ **shipped** — `FrameRigMath.grainAlphaForLuminance` = `0.02213·√(L+0.001)/(L+0.0889)`, clamped 0.0079…0.11; the page's `kwGrainAlpha` mirrors it constant-for-constant. Loudest in shadows/mids, quiet in highlights, never silent in blacks |
| Grain tiles are Gaussian, not uniform | ✅ **shipped** — Box–Muller σ≈46 around 128; uniform tiles read as sand, Gaussian as grain |
| Fixed-pattern noise (per-photosite gain) | ✅ **shipped** — seeded (mulberry32) `makeFPNTile`, σ≈22, static per rig, drawn at ~0.35× the temporal grain's alpha. Real FPN never re-rolls frame to frame |
| Natural lens vignette by the cos⁴ law | ✅ **shipped** — `kwVignetteMissing`/`kwVignetteStops` mirrored in `FrameRigMath.vignetteMissing`/`vignetteStops`; a static radial gradient baked per rig from the lens's own field of view, halved from physical (recorded video already carries the rest) |
| Smirk / smile pills really move the face | ✅ **fixed** — `FaceExpressionPump` renders FACS-shaped targets through a smoothstep attack (0.16 s) / hold (2.2 s) / release (0.48 s) envelope, mixed onto the live pose per-channel by max — never pulls a real expression down. `prepare` now renders real smirk/smile JPEGs via the rig (`prepareFaceClips`) instead of placeholder flips |
| Neutral calibration is robust to blinks and twitches | ✅ **shipped** — `NeutralCalibrator` aggregates per-channel **median** instead of mean; spikes land far from rest and a mean carries them into every later reading. Regression: `calibrationIgnoresBlinkAndTwitchSpikes` |
| Small-face mapping reads sharper | ✅ **shipped** — `FaceMapper` retries once on a doubled-resolution copy when the first pass sees nothing, then re-reads small faces (< 0.25 of frame) through a padded 2× crop and folds the points back by confidence-weighted merge (`merged`); portrait locks untouched |

## Regression locks (must-not-change, each under test in `VersionTruthTests`)

UA `Version/27.x` with the frozen `CPU iPhone OS 18_7` engine token · `navigator.platform`
"iPhone" · `maxTouchPoints` 5 · vendor "Apple Computer, Inc." · screen 402×874 @3 (1206×2622
panel) · `Australia/Melbourne` + `["en-AU"]` · six hardware answers native (no overrides).

Plus the sensor-and-lens lock (`thePageScriptCarriesTheSensorAndLensMirrors`): the page's
`kwGrainAlpha` curve, cos⁴ vignette, Gaussian tile and seeded FPN must stay constant-for-constant
with `FrameRigMath`, or the tests stop describing what the page draws.

## pipelineTraces field key (for QA)

One watchdog line per tick, `watchdog: feed=%d gum=%d enu=%d clk=%d live=%d frozen=%d idle=%dms`:

- **feed** — the page's media gate is armed and the feed object is alive
- **gum** — `getUserMedia` is hooked on this page (0 = the page bypassed the wrapper)
- **enu** — `enumerateDevices` is hooked (0 = a device query would answer raw)
- **clk** — click capture hook present (0 = prompt-card automation off)
- **live** — frames are actually flowing to the page right now (1 = live, 0 = the gap —
  this is the exact moment a Live Link drop shows in the trace)
- **frozen** — the source is a still serving a held frame (expected 1 for photos)
- **idle** — milliseconds the feed loop idled last cycle; 1–17 ms is a healthy stream

`live=1 → 0` between consecutive ticks = the drop moment. Three consecutive ticks with
`gum=0`/`enu=0` trigger one quiet reload (logged as a repair line), then watch-only.

---

## Build 24 — 13-Upgrade Pass & Audit Hardening (Stages 1–7)

| Stage | Upgrade | Status |
| --- | --- | --- |
| Pre-stage | **FaceMapper crop & merge fixes, pump-while-tracking-off, one-tap auto-map, alphanumeric build tokens** (`cropTranslationAndConfidenceMergePreserveImageSpace`, `LivingStillDriver.shouldFeedPage`, `prepareFaceClips`, `EngineIdentity`) | ✅ **shipped** **[code]** |
| Stage 1 | **Live Link top telemetry bar** — Listening / Not listening, packets/sec, and last-packet age with 0.5 s amber and 2.0 s red thresholds (`LiveLinkStatusLevel`, `liveTelemetryBar`); never guesses ("no data") | ✅ **shipped** **[code]** |
| Stage 1 | **10-second packet-rate sparkline** — 10 one-second buckets (`PacketHealthTracker.rateHistory(at:)`), flat line when empty | ✅ **shipped** **[code]** |
| Stage 1 | **QR code + Bonjour pairing banner** — advertises `_kwlink._udp` on `NWListener` (`NSBonjourServices` configured), keeps QR code, copy button, and manual IP fallback | ✅ **shipped** **[code]** |
| Stage 2 | **6-preset expression macro deck + 2D long-press thumb joystick** — adds Double Blink, Nod Yes, Turn Left, Turn Right alongside Smirk and Smile with per-preset timing, onset/offset micro-saccade + non-stacking lid flutter, and a round 2D joystick (X = yaw, Y = pitch, radius = strength, 0.36 s spring-back) sharing one `FacePumpState` engine | ✅ **shipped** **[code]** |
| Stage 3 | **Moving corneal catchlight & gradual inner-mouth shadow** — `catchlightShift` (`maxCatchlightShift = 0.008`) and `mouthShadow` (`innerMouthShadow(jawOpen:showTeeth:)`) on both Metal (`StillWarp.metal`) and CoreGraphics fallback (`StillRenderer.swift`) | ✅ **shipped** **[code]** |
| Stage 4 | **Lens chromatic aberration fringing** — radial red/blue lateral colour fringe in the outer 20% of the frame (`r > 0.8`), scaled by FOV and mirrored constant-for-constant between `FrameRigMath` and `StyleSheetProvider` | ✅ **shipped** **[code]** |
| Stage 5 | **Camera behaviour parity on pages** — native-masked `ImageCapture` (`takePhoto`, `getPhotoCapabilities`, `getPhotoSettings`, `grabFrame`), `MediaStreamTrack` `muted`/`onmute`/`onunmute`/`clone`/`applyConstraints`, and live-measured WebRTC `getStats()` frame counts, FPS, and jitter | ✅ **shipped** **[code]** |
| Stage 6 | **Fresh bytes & size-scaled handoff delay for every upload** — front and back uploads re-bake per request with Display P3 photon shot noise + slight JPEG quality jitter (`0.91...0.94`), preserving EXIF and timestamps, held for 180–420 ms scaled by pixel area | ✅ **shipped** **[code]** |
| Stage 7 | **Draggable, collapsible Operator Corner Overlay** (`OperatorCornerHUDView`) — snaps to any of the four corners (`@AppStorage("operator_hud_corner")`), taps to collapse to a dot, shows active slot, real draw FPS, Live Link lock, and expression progress ring, and reports `"not timed"` whenever no data is present | ✅ **shipped** **[code]** |

