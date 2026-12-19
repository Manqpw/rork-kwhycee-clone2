# What you do now — K-00 baseline (iPhone 17)

Do these steps in order. When finished, send the JSON back in this chat (or commit it under `baselines/`).

---

## Before you start

- Use the **iPhone 17** (`iPhone18,3`) that matches the debug bundles.
- Use **Safari only** (not Chrome, not the Kwhycee app).
- Camera needs **HTTPS**. Confirm the **safari-baseline** publish in Grok Build (Publish on this agent chat). Choose **public** so the phone can open it without Cursor sign-in. Accept publishing terms if asked.
- Hold the phone **upright (portrait)** the whole time.

---

## Capture (5 minutes)

1. On the iPhone, open the published probe URL in **Safari**.
2. Confirm the green pill: `Safari · secure context · ready`.  
   If it says wrong browser or not secure — stop; fix that first.
3. Leave the dropdown on **`{"video": true} only`**.
4. Tap **Run full capture**.
5. Tap **Allow** on the camera prompt (and mic only if you switched to the audio+video option — default does not need mic).
6. Wait until status says **Capture OK** (it will briefly open each camera).
7. Tap **Share…** (preferred) or **Copy JSON**.
8. AirDrop / Messages the file or paste to your Mac.
9. Rename to exactly:  
   `baseline-ios27.3-iphone17.json`

### Quick sanity check before you send it

Open the JSON and confirm:

- `"browser": { "isSafari": true }`
- `"secureContext": true`
- `gum.primary.error` is `null`
- `device.userAgent` is a long Safari string (contains `Version/` and `Mobile/`)
- `gum.perDeviceExact` has multiple camera entries
- `derived.primarySettingsKeys` is a non-empty array

If any of those fail, re-run in Safari over HTTPS.

---

## Send it back

Any one of these:

- Paste the JSON into this chat, or  
- Attach / AirDrop the file and say “baseline ready”, or  
- Drop it in the repo as `baselines/baseline-ios27.3-iphone17.json` on a PR

Optional but useful for K-53: open the **same** HTML from a second HTTPS origin (e.g. CodePen), run again, send as `baseline-ios27.3-iphone17-origin-b.json`.

---

## What I will do once I have it

1. Commit the file and mark **K-00 done**.  
2. Diff stock vs app for UA, `hardwareConcurrency`, getSettings keys, default facing, landscape dims.  
3. Start Sprint 1 only: **K-36 → K-12 → K-31 → K-30 → K-10** (plist, Local Network, sync permission, CameraArbiter, open gate).  
4. **Not** start fingerprint/injection until the gate + bridge + ownedBoxes path works.

Full ticket register: [`docs/KESTREL-PLAN.md`](./KESTREL-PLAN.md).

---

## Probe fields → tickets

| Field in JSON | Unlocks |
|---|---|
| `device.userAgent` | K-50 |
| `device.hardwareConcurrency` | K-56 |
| `screen` + `window.devicePixelRatio` | display lock |
| `intl.timeZone` / `device.languages` | locale |
| `webgl` | fingerprint |
| `enumeratePrePermission` / `Post` | device list |
| `gum.primary` `{video:true}` | K-32 default camera |
| `settingsKeys` / dims | K-51, K-52 |
| `gum.perDeviceExact` | every device settings/capabilities |
| second-origin file | K-53 |
