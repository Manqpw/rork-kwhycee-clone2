# K-00 — Stock Safari baseline capture (iPhone 17)

**Goal:** commit `baseline-ios27.3-iphone17.json` captured in **stock Safari** on the same iPhone 17 (`iPhone18,3`). Every fingerprint ticket (K-50…K-56) must derive values from this file — never from memory or from the Kwhycee app.

## Rules

1. Use **Safari only** (not Chrome, Firefox, Edge, or the Kwhycee in-app browser).
2. The page must be served over **HTTPS** (`getUserMedia` needs a secure context). `file://` will not work for camera.
3. Hold the phone **upright (portrait)** for the whole run.
4. Do not capture inside FaceSwapLiveApp — that page is already shimmed.

## Fastest path (probe already in this repo)

1. Open the published **K-00 baseline probe** URL in Safari on the iPhone 17  
   (or open `baseline-probe/index.html` from any HTTPS host after this PR lands).
2. Confirm the green pill: `Safari · secure context · ready`.
3. Leave the constraint on `{"video": true} only`.
4. Tap **Run full capture** → Allow Camera (and Mic if the audio option is used).
5. Tap **Share…** or **Copy JSON**.
6. AirDrop / Messages the JSON to your Mac.
7. Save as `ios/baselines/baseline-ios27.3-iphone17.json` (or repo root `baselines/…`) and commit.

## What the probe records

| Field | Why |
|---|---|
| `device.userAgent` | K-50 — must be byte-identical in the app |
| `device.hardwareConcurrency` | K-56 — resolve 4 vs 6 |
| `screen` + `window.devicePixelRatio` | Lock display facts |
| `intl.timeZone` / `languages` | Locale surface |
| `webgl` vendor/renderer | WebGL fingerprint |
| `enumeratePrePermission` / `Post` | Labels empty before grant |
| `gum.primary` with `{video:true}` | K-32 — which camera Safari picks by default |
| `gum.facingUser` / `facingEnvironment` | Front/back settings + key sets |
| `settingsKeys` | K-51 — Safari key set (no Chromium-only keys) |
| `settings.width/height` | K-52 — expect landscape (width ≥ height) |

## Second-origin pass (K-53)

Re-open the same probe on a **different origin** (e.g. published app URL vs a CodePen mirror). Compare `deviceId` / `groupId` for the same physical camera:

- Same origin, two visits → IDs **stable**
- Different origins → IDs **different** (Safari salts)

Save the second file as `baseline-ios27.3-iphone17-origin-b.json`.

## Acceptance (K-00)

- [ ] File exists in the repo
- [ ] `browser.isSafari === true`
- [ ] `secureContext === true`
- [ ] `gum.primary.error` is null
- [ ] At least one video track with non-empty `settingsKeys`
- [ ] Filename / path referenced by fingerprint tickets and VersionTruthTests rewrite notes
