# K-00 measured findings (partial paste)

Source: stock Safari capture from `https://safari-baseline.apps.grok.bot` at `2026-12-18T15:46:00.318Z` (2026-12-19 02:46 AEDT).

**Status:** incomplete. Chat paste ended mid-token inside `gum.perDeviceExact[0].tracks[0].capabilities.deviceId`. Do **not** treat this as the committed baseline until the full JSON is received and saved as `baselines/baseline-ios27.3-iphone17.json`.

The findings below use only fields that arrived intact.

## Capture authenticity

| Check | Result |
|---|---|
| `browser.isSafari` | true |
| `secureContext` | true |
| `origin` | safari-baseline.apps.grok.bot |
| `gum.primary.error` | null |
| Pre-permission enumerate | empty labels/ids (Safari behaviour) |
| Post-permission video list | 5 named cameras |

## Measured stock (this phone)

| Property | Measured | Super-plan / bundle assumption |
|---|---|---|
| User-Agent | `CPU iPhone OS 18_7` + `Version/27.3` | Plan RC-18 claimed stock would be `OS 27_3` + `Version/27.0` — **false on this phone** |
| `hardwareConcurrency` | **4** | App profile / tests lock **6**. RC-24: keep stock **4** |
| `deviceMemory` | `null` | matches |
| `maxTouchPoints` | 5 | matches |
| `navigator.vendor` | Apple Computer, Inc. | matches |
| Language | `en-US` / `["en-US"]` | App lock is `en-AU` — **mismatch vs this Safari** |
| Timezone | `Australia/Melbourne` | matches |
| `screen` | **414×896** | Plan / DeviceAuditProfile lock **402×874** — **mismatch** |
| `window.innerWidth` | **402** | closer to iPhone 17 CSS width; still not a 402×874 screen report |
| DPR | 3 | matches |
| WebGL | Apple Inc. / Apple GPU / WebGL 2.0 / GLSL ES 3.00 | matches |
| `{video:true}` default | **Front Ultra Wide Camera**, `facingMode: user`, 640×480 @ 30 | RC-10 assumed back on selfie flows; **stock default is front** |
| `facingMode: user` settings | **480×640**, aspect 0.75 | RC-20 / K-52 “never width < height” — **false** |
| `facingMode: environment` | Back Dual Wide, 640×480, torch in settings | environment stays landscape default |
| `getSettings` keys (front) | aspectRatio, backgroundBlur, deviceId, facingMode, frameRate, groupId, height, powerEfficient, whiteBalanceMode, width, zoom | RC-19 / K-51 said Safari never emits blur/power/WB/zoom — **false**. App’s 11-key builder **matches** |
| Extra env keys | `torch: false` on rear settings | K-51 must keep torch on environment |
| `deviceId` format | 40 uppercase hex | K-53 sketch said 64 hex — **use 40** |
| Audio after video-only grant | audioinput still empty id/label | Safari does not reveal mic until audio permission |
| Camera labels | Front Ultra Wide, Back Dual Wide, Back Ultra Wide, Back Camera, Front Camera | 5 videoinputs |

## Ticket rewrites (do not implement until full file is committed)

- **K-50:** UA must stay byte-identical to this capture (`18_7` + `Version/27.3`). Do not “fix” to `OS 27_3`.
- **K-51:** Safari key set is the 11 keys above (+ `torch` on rear). Do **not** strip Chromium-looking keys.
- **K-52:** Report what stock reports. Portrait facing can be 480×640. Do not force landscape-only settings.
- **K-32:** `{video:true}` on this phone opened **front**. Match that unless a later recapture disagrees.
- **K-56:** `hardwareConcurrency` = **4**.
- **K-53:** Salt Safari’s 40-hex ids; do not change length.
- Display / language: do not keep 402×874 or `en-AU` unless a confirmed iPhone 17 recapture shows them. Ask which phone this was.

## Still missing from the paste

- Remainder of `perDeviceExact` for all five cameras
- `derived.*`
- `notes.*`
- Closing braces

Ask the user to Share/AirDrop the full JSON file.
