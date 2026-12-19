# K-00 measured findings

**Canonical file:** `baselines/baseline-ios27.3-iphone17.json`  
Captured in stock Safari at `2026-12-19T01:47:52.662Z` (2026-12-19 12:47 AEDT) from `https://safari-baseline.apps.grok.bot`.

K-00 acceptance: file committed; `isSafari` true; secure context; primary `getUserMedia` succeeded; five cameras probed by `deviceId.exact`.

A first paste (`2026-12-18T15:46:00.318Z`) was truncated. Its intact fields match this file except `groupId` values and `window.innerHeight`. `deviceId` values were identical across the two visits to the same origin.

## Authenticity

| Check | Result |
|---|---|
| Safari / secure | true / true |
| Primary error | null (1087 ms) |
| facing user / environment | both succeeded |
| perDeviceExact | 5/5, no errors |
| Pre-permission enumerate | empty ids and labels |

## Locked stock values (this phone)

| Property | Value |
|---|---|
| User-Agent | `Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.3 Mobile/15E148 Safari/604.1` |
| platform / vendor | `iPhone` / `Apple Computer, Inc.` |
| hardwareConcurrency | **4** |
| deviceMemory | null |
| maxTouchPoints | 5 |
| language / languages | `en-US` / `["en-US"]` |
| timeZone | `Australia/Melbourne` |
| screen | **414×896**, colorDepth 24 |
| window | inner 402×754, DPR 3 |
| WebGL | Apple Inc. / Apple GPU / WebGL 2.0 / GLSL ES 3.00 |
| `{video:true}` | Front Ultra Wide Camera, facingMode `user`, 640×480 @ 30 |
| facingMode user | Front Ultra Wide, **480×640**, aspect 0.75 |
| facingMode environment | Back Dual Wide Camera, 640×480, torch false |
| Front getSettings keys | aspectRatio, backgroundBlur, deviceId, facingMode, frameRate, groupId, height, powerEfficient, whiteBalanceMode, width, zoom |
| Rear getSettings keys | same plus `torch` |
| deviceId / groupId | 40 uppercase hex |
| Mic after video-only | audioinput still empty |

## Per-camera capabilities (exact open)

| Label | facing | zoom min | focusDistance min | height max | torch | powerEfficient |
|---|---|---|---|---|---|---|
| Front Ultra Wide | user | 1 | 0.2 | 4032 | no | [false] |
| Back Dual Wide | environment | **0.5** | 0.02 | 3024 | yes | [false, true] |
| Back Ultra Wide | environment | 1 | 0.02 | 3024 | yes | [false, true] |
| Back Camera | environment | 1 | 0.15 | 3024 | yes | [false, true] |
| Front Camera | user | 1 | 0.2 | 3024 | no | [false, true] |

Only Back Dual Wide reports zoom min 0.5. Safari’s `getCapabilities().aspectRatio.max` is 4032 on every camera — match stock, do not “correct” it.

## Overturned plan claims

- **RC-18 / K-50:** Stock UA is `OS 18_7` + `Version/27.3`. Do not change it to `OS 27_3`.
- **RC-19 / K-51:** Safari emits backgroundBlur, powerEfficient, whiteBalanceMode, zoom. Do not strip them. Rear also emits torch.
- **RC-20 / K-52:** facingMode user reports width < height. Do not force landscape-only settings.
- **RC-10 / K-32:** `{video:true}` opened the **front** camera on this phone.
- **RC-24 / K-56:** concurrency is 4, not 6.
- **K-53:** ids are 40 hex. Across two same-origin visits, `deviceId` stayed stable and `groupId` changed. Do not assume groupId is session-stable until a controlled recapture.

## Still open

- `screen` 414×896 vs plan lock 402×874. `window.innerWidth` is 402. Confirm this is the iPhone 17 from the debug bundles (Display Zoom / model).
- Language is `en-US`; app currently locks `en-AU`.
- Second-origin recapture still needed to prove K-53 salt.
- Optional: audio+video grant so mic ids appear.

Fingerprint tickets must read this JSON. Do not invent values.
