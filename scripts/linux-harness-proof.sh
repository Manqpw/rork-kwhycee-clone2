#!/usr/bin/env bash
# Host-side proof for the FaceSwapLive Linux harness. Requires a trusted,
# unlocked iPhone and the in-app harness toggle on.
set -euo pipefail

PORT="${KESTREL_HARNESS_PORT:-8765}"
BUNDLE="app.rork.kwhyceelive"

echo "== usbmux =="
pymobiledevice3 usbmux list

echo "== syslog sample (5s) =="
timeout 5 pymobiledevice3 syslog live --filter "subsystem == \"${BUNDLE}\"" || true

echo "== webinspector pages =="
pymobiledevice3 webinspector pages || true

echo "== USB HTTP =="
pymobiledevice3 usbmux forward "${PORT}" "${PORT}" &
FWD_PID=$!
sleep 1
curl -fsS "http://127.0.0.1:${PORT}/health"
curl -fsS "http://127.0.0.1:${PORT}/v1/status"
kill "${FWD_PID}" 2>/dev/null || true

echo "== Documents pull =="
mkdir -p ./kestrel-host
pymobiledevice3 apps pull "${BUNDLE}" Documents/kestrel-host ./kestrel-host || true
