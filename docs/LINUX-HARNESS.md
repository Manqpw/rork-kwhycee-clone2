# Linux host harness (FaceSwapLiveAppV3)

Tether an iPhone running `app.rork.kwhyceelive` to a Linux PC with USB. Enable
**Settings → Media → Linux host harness (experimental)** on the phone.

The harness is host-side only. The page-world document-start set is unchanged.
The probe script and `hostTelemetry` handler live in `WKContentWorld.defaultClient`.

## Phone prerequisites

- Developer Mode on, device unlocked and trusted
- Settings → Apps → Safari → Advanced → **Web Inspector** on
- USB trust is enough for the harness. Diagnostics HTTP binds to the phone loopback and is reached with `usbmux forward`. It does not advertise Bonjour.

## Install on Linux

```bash
python3 -m pip install 'pymobiledevice3==11.83.2'
sudo apt install usbmuxd libusb-1.0-0 openssl   # Debian/Ubuntu example
pymobiledevice3 usbmux list
pymobiledevice3 mounter auto-mount
```

## Unified log (always useful)

Filter the subsystem the app emits (TestFlight-safe):

```bash
pymobiledevice3 syslog live --filter 'subsystem == "app.rork.kwhyceelive"'
```

Event categories: `lifecycle`, `camera`, `web`, `bridge`, `native`, `metric`, `harness`.

## CDP / Web Inspector (harness on)

```bash
pymobiledevice3 webinspector cdp --port 9222
```

Open Chrome at `http://127.0.0.1:9222/` or attach Playwright:

```javascript
const browser = await chromium.connectOverCDP('http://127.0.0.1:9222');
```

## USB HTTP (preferred on Linux)

Default port **8765** (change it in Settings while the harness is on):

```bash
pymobiledevice3 usbmux forward 8765 8765
curl -s "http://127.0.0.1:8765/health"
curl -s "http://127.0.0.1:8765/v1/status" | jq .
curl -s "http://127.0.0.1:8765/v1/snapshot" | jq .
curl -s "http://127.0.0.1:8765/v1/events.jsonl?limit=50"
```

QA control (harness on only):

```bash
curl -s -X POST "http://127.0.0.1:8765/v1/control" \
  -H 'Content-Type: application/json' \
  -d '{"op":"reload"}'
curl -s -X POST "http://127.0.0.1:8765/v1/control" \
  -H 'Content-Type: application/json' \
  -d '{"op":"navigate","url":"https://example.com"}'
curl -s -X POST "http://127.0.0.1:8765/v1/control" \
  -H 'Content-Type: application/json' \
  -d '{"op":"health"}'
```

Ops: `reload`, `back`, `forward`, `navigate`, `health`, `status`.

## USB file pull (no LAN)

```bash
pymobiledevice3 apps pull app.rork.kwhyceelive Documents/kestrel-host ./kestrel-host
```

Files: `events.jsonl`, `status.json`, MetricKit `mx-*.json`.

## LAN HTTP

The listener binds to loopback only. Use the USB forward above. A Wi-Fi
peer cannot reach `/v1/control`.

## Per-process packet capture

```bash
pymobiledevice3 developer dvt pcap capture --process FaceSwapLiveAppV3 --output trace.pcapng
```

## Device proof checklist

1. `pymobiledevice3 syslog live --filter 'subsystem == "app.rork.kwhyceelive"'` shows `cold_start` / `policy`.
2. Harness on → `pymobiledevice3 webinspector pages` lists the WKWebView.
3. `usbmux forward` + `curl /v1/status` returns camera owner and URL fields.
4. Open a fingerprint test page and confirm `window.__kestrelHostProbe` is `undefined`.

## Limits (Apple platform)

- Screen mirroring via CoreDevice **`serve-web`** fails while the app holds camera or microphone
- TestFlight builds cannot use `xctrace` attach; use syslog + MetricKit + this harness
- Only one Web Inspector session per WKWebView page
