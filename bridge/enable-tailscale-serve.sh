#!/usr/bin/env bash
set -euo pipefail

# Configure strictly private Tailscale Serve (tailnet-only HTTPS reverse proxy -> 127.0.0.1:18790).
# NEVER enables `tailscale funnel` (public internet). Requires Tailscale app logged in on this Mac.

BRIDGE_PORT="${VISION_BRIDGE_PORT:-18790}"
SHOW_PAIR_LINK=false

for arg in "$@"; do
  case "$arg" in
    --show-pair-link) SHOW_PAIR_LINK=true ;;
    --help|-h)
      echo "Usage: $0 [--show-pair-link]"
      echo "Exposes local Vision Bridge (127.0.0.1:${BRIDGE_PORT}) over PRIVATE Tailscale HTTPS only."
      exit 0
      ;;
  esac
done

TS_BIN="$(command -v tailscale || true)"
if [[ -z "${TS_BIN}" && -x "/Applications/Tailscale.app/Contents/MacOS/Tailscale" ]]; then
  TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
fi

if [[ -z "${TS_BIN}" ]]; then
  echo "ERROR: Tailscale CLI not found. Install Tailscale from the Mac App Store or https://tailscale.com/download"
  exit 1
fi

echo "==> Checking Tailscale login status..."
if ! "${TS_BIN}" status >/dev/null 2>&1; then
  echo "ERROR: Tailscale is not connected/logged in. Open Tailscale.app and sign in first."
  exit 1
fi

echo "==> Verifying local Vision Bridge health on 127.0.0.1:${BRIDGE_PORT}..."
if ! curl -fsS "http://127.0.0.1:${BRIDGE_PORT}/health" >/dev/null 2>&1; then
  echo "WARNING: Vision Bridge is not responding on 127.0.0.1:${BRIDGE_PORT} right now."
fi

echo "==> Ensuring Tailscale Funnel (public internet) is OFF..."
"${TS_BIN}" funnel --https=443 off >/dev/null 2>&1 || true

echo "==> Enabling private tailnet-only HTTPS proxy -> http://127.0.0.1:${BRIDGE_PORT}..."
"${TS_BIN}" serve --bg "http://127.0.0.1:${BRIDGE_PORT}"

TS_DNS="$("${TS_BIN}" status --json 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
dns = (d.get("Self") or {}).get("DNSName", "").rstrip(".")
print(dns)
' 2>/dev/null || true)"

echo ""
echo "================================================================"
echo "  Vision Bridge Tailscale Private HTTPS Active!"
echo "================================================================"
if [[ -n "${TS_DNS}" ]]; then
  echo "  iPhone Settings -> Host:  ${TS_DNS}"
  echo "  iPhone Settings -> Port:  443"
  echo "  iPhone Settings -> HTTPS: ON (auto-enabled for *.ts.net)"
  echo "  Verify from iPhone/Mac:   https://${TS_DNS}/health"
  if [[ "${SHOW_PAIR_LINK}" == "true" && -f "$HOME/.config/vision-bridge/token" ]]; then
    TOK="$(tr -d '[:space:]' < "$HOME/.config/vision-bridge/token")"
    echo ""
    echo "  1-Tap iPhone Pairing Link (KEEP SECRET):"
    echo "  visionbridge://pair?host=${TS_DNS}&port=443&https=1&token=${TOK}"
  else
    echo ""
    echo "  Tip: run '$0 --show-pair-link' locally to print your 1-tap iPhone pairing URI."
  fi
fi
echo ""
echo "  Current tailscale serve status:"
"${TS_BIN}" serve status || true
echo ""
echo "  Optional extra hardening once iPhone connects via Tailscale:"
echo "  Bind Vision Bridge strictly to 127.0.0.1 by adding '--host 127.0.0.1'"
echo "  to ~/Library/LaunchAgents/com.<username>.vision-bridge.plist and reloading it."
