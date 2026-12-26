# Linux host harness (FaceSwapLiveAppV3)

Tether an iPhone running `app.rork.kwhyceelive` to a Linux PC with USB. Enable
**Settings → Media → Linux host harness (experimental)** on the phone.

## Phone prerequisites

- Developer Mode on, device unlocked and trusted
- Settings → Apps → Safari → Advanced → **Web Inspector** on
- Local Network permission granted (Bonjour `_kestrelhost._tcp` when HTTP export is on)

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

## LAN HTTP export (harness on, same Wi‑Fi as phone)

Default port **8765**:

```bash
curl -s "http://<iphone-lan-ip>:8765/health"
curl -s "http://<iphone-lan-ip>:8765/v1/status" | jq .
curl -s "http://<iphone-lan-ip>:8765/v1/events.jsonl"
```

## Per-process packet capture

```bash
pymobiledevice3 developer dvt pcap capture --process FaceSwapLiveAppV3 --output trace.pcapng
```

## Limits (Apple platform)

- Screen mirroring via CoreDevice **`serve-web`** fails while the app holds camera or microphone
- TestFlight builds cannot use `xctrace` attach; use syslog + MetricKit + this harness
- Only one Web Inspector session per WKWebView page