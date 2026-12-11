#!/usr/bin/env bash
# GL.iNet Mudi 7 (GL-E5800): remove the VPN servers and clients you pick (OpenVPN server, WireGuard
# server, OpenVPN client, WireGuard client, Tailscale) with opkg, including their web GUI pages.
# Cloud services are handled by glinet-mudi7-remove-cloud.sh.
#
# Usage: ./scripts/glinet-mudi7-remove-vpn.sh [<router-ip>] (--openvpn-server | --wireguard-server |
#                                     --openvpn-client | --wireguard-client | --tailscale ... | --all) [--dry-run]
#   The IP defaults to MUDI7_IP from .env.
#   Last tested: firmware 4.10.4 (OpenWrt 23.05.4), 2026-12-11 (dry run). See README.md.
#   e.g. ./scripts/glinet-mudi7-remove-vpn.sh --openvpn-server --wireguard-server
#
#   --openvpn-server    gl-sdk4-ui-ovpnserver, gl-sdk4-ovpn-server     (VPN > OpenVPN Server)
#   --wireguard-server  gl-sdk4-ui-wgserver, gl-sdk4-wg-server         (VPN > WireGuard Server)
#   --openvpn-client    gl-sdk4-ovpn-client                            (OpenVPN in VPN > VPN Client)
#   --wireguard-client  gl-sdk4-wg-client                              (WireGuard in VPN > VPN Client)
#   --tailscale         gl-sdk4-ui-tailscaleview, gl-sdk4-tailscale, tailscale  (Applications > Tailscale)
#   --all               all of the above
#   --dry-run           show what would be done, change nothing
#
# Notes:
# - Pieces you don't name stay. Running it again with others adds to what was removed.
# - Once both clients are gone, the VPN Client page (gl-sdk4-ui-vpn-client) goes too; once both servers and
#   both clients are gone, the VPN Dashboard (gl-sdk4-ui-vpndashboard). openvpn-openssl and wireguard-tools
#   are removed when nothing depends on them any more. Kernel modules and gl-sdk4-vpn-client (route
#   policy, VPN DNS, shared by all of them) stay.
# - OpenVPN client TAP mode runs /usr/bin/setup_tap_s2s, which ships in the OpenVPN server package. If the
#   server is removed while the OpenVPN client stays, that one file is kept.
# - Configs (including keys and Tailscale's node state) are backed up to /root/vpn-backup-<date>.tgz on the
#   router, then deleted. To undo: opkg update && opkg install <the packages the script lists>, then
#   restore the configs from the backup. A firmware upgrade or reset also brings everything back.

set -euo pipefail

# Device IP: first argument if given, else $MUDI7_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] (--openvpn-server|--wireguard-server|--openvpn-client|--wireguard-client|--tailscale ... | --all) [--dry-run]  (default ip: MUDI7_IP from .env)" >&2; }
env_ip() {  # read $MUDI7_IP from .env without executing it
  local file line val
  file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.env"   # .env is in the repo root
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?MUDI7_IP=(.*)$ ]] || continue
    val="${BASH_REMATCH[2]}"
    val="${val%%[[:space:]]#*}"; val="${val%"${val##*[![:space:]]}"}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
  done < "$file"
  printf '%s' "${val:-}"
}
IP=""
if [[ -n "${1:-}" && "$1" != -* ]]; then IP="$1"; shift; fi
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
IP="${IP:-${MUDI7_IP:-$(env_ip)}}"
if [[ -z "$IP" ]]; then
  echo "!! No device IP: pass it as the first argument or set MUDI7_IP in .env" >&2
  usage; exit 1
fi

# Each piece has a one-letter code, so that the remote command line never contains a process name.
DRY_RUN=0
CODE=""
add() { [[ "$CODE" == *"$1"* ]] || CODE="$CODE$1"; }
for arg in "$@"; do
  case "$arg" in
    --dry-run)          DRY_RUN=1 ;;
    --openvpn-server)   add S ;;
    --wireguard-server) add W ;;
    --openvpn-client)   add o ;;
    --wireguard-client) add w ;;
    --tailscale)        add t ;;
    --all)              CODE="SWowt" ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done
[[ -n "$CODE" ]] || { echo "!! Name what to remove (or --all)" >&2; usage; exit 1; }

echo ">> Connecting to root@$IP (dry run: $DRY_RUN)"

ssh -o ConnectTimeout=10 "root@$IP" "DRY_RUN=$DRY_RUN CODE=$CODE sh -s" <<'REMOTE'
set -u

# per piece: label | packages (leaf first) | network interfaces (prefix match) | configs
label() { case "$1" in S) echo "OpenVPN server";; W) echo "WireGuard server";; o) echo "OpenVPN client";; w) echo "WireGuard client";; t) echo "Tailscale";; esac; }
pkgs()  { case "$1" in
  S) echo "gl-sdk4-ui-ovpnserver gl-sdk4-ovpn-server";;
  W) echo "gl-sdk4-ui-wgserver gl-sdk4-wg-server";;
  o) echo "gl-sdk4-ovpn-client";;
  w) echo "gl-sdk4-wg-client";;
  t) echo "gl-sdk4-ui-tailscaleview gl-sdk4-tailscale tailscale";;
esac; }
ifaces() { case "$1" in S) echo ovpnserver;; W) echo wgserver;; o) echo ovpnclient;; w) echo wgclient;; esac; }
confs() { case "$1" in
  S) echo "/etc/config/ovpnserver";;
  W) echo "/etc/config/wireguard_server";;
  o) echo "/etc/config/ovpnclient";;
  w) echo "/etc/config/wireguard";;
  t) echo "/etc/config/tailscale /etc/tailscale";;
esac; }

run() { if [ "$DRY_RUN" = 1 ]; then echo "   [dry-run] $*"; else eval "$@"; fi; }

echo ">> Firmware: $(cat /etc/glversion 2>/dev/null || echo unknown)  Model: $(cat /tmp/sysinfo/model 2>/dev/null || echo unknown)"

INSTALLED=$(opkg list-installed | cut -d' ' -f1)
is_installed() { echo "$INSTALLED" | grep -qx "$1"; }
picked() { case "$CODE" in *"$1"*) return 0;; esac; return 1; }
# installed after this run: installed now and not being removed
stays() { for p in $(pkgs "$1"); do is_installed "$p" && ! picked "$1" && return 0; done; return 1; }

TO_REMOVE="" PICKED="" CONFIGS=""
for c in S W o w t; do
  picked "$c" || continue
  found=""
  for p in $(pkgs "$c"); do is_installed "$p" && found="$found $p"; done
  if [ -z "$found" ]; then echo ">> $(label "$c"): not installed"; continue; fi
  echo ">> $(label "$c"):$found"
  TO_REMOVE="$TO_REMOVE$found" PICKED="$PICKED$c"
  for f in $(confs "$c"); do [ -e "$f" ] && CONFIGS="$CONFIGS $f"; done
done

# Shared pieces that are only useful while something still uses them
EXTRA=""
if ! stays o && ! stays w; then
  is_installed gl-sdk4-ui-vpn-client && EXTRA="$EXTRA gl-sdk4-ui-vpn-client"
  if ! stays S && ! stays W; then is_installed gl-sdk4-ui-vpndashboard && EXTRA="$EXTRA gl-sdk4-ui-vpndashboard"; fi
fi
if ! stays S && ! stays o && is_installed openvpn-openssl; then EXTRA="$EXTRA openvpn-openssl"; fi
if ! stays W && ! stays w && is_installed wireguard-tools; then EXTRA="$EXTRA wireguard-tools"; fi

if [ -z "$TO_REMOVE" ]; then
  echo ">> Nothing to remove."
  [ -n "$EXTRA" ] && echo "   (left over and unused:$EXTRA - name a piece that is still installed, or remove them by hand)"
  exit 0
fi
TO_REMOVE="$TO_REMOVE$EXTRA"
echo ">> Will remove:$TO_REMOVE"

# Keep setup_tap_s2s for the OpenVPN client's TAP mode if only the server goes
KEEP_TAP=0
if picked S && stays o && [ -f /usr/bin/setup_tap_s2s ]; then
  KEEP_TAP=1
  echo ">> Keeping /usr/bin/setup_tap_s2s (from the OpenVPN server package; the OpenVPN client's TAP mode uses it)"
fi

# Back up configs (VPN keys and certificates live in /etc/openvpn and /etc/wireguard)
case "$PICKED" in *S*|*o*) [ -d /etc/openvpn ] && CONFIGS="$CONFIGS /etc/openvpn";; esac
case "$PICKED" in *W*|*w*) [ -d /etc/wireguard ] && CONFIGS="$CONFIGS /etc/wireguard";; esac
CONFIGS="$CONFIGS /etc/config/route_policy /etc/config/firewall /etc/config/network"
BACKUP="/root/vpn-backup-$(date +%Y%m%d-%H%M%S).tgz"
echo ">> Backing up configs to $BACKUP"
run "tar czf $BACKUP $CONFIGS 2>/dev/null"

# Stop what is running
for c in $(echo "$PICKED" | sed 's/./& /g'); do
  for pre in $(ifaces "$c"); do
    for i in $(ubus list 'network.interface.*' 2>/dev/null | sed -n "s/^network\.interface\.\($pre[A-Za-z0-9_]*\)$/\1/p"); do
      echo ">> Bringing down interface $i"
      run "ifdown $i"
    done
  done
done
if picked t && [ -x /etc/init.d/tailscale ]; then
  echo ">> Stopping/disabling tailscale"
  run "/etc/init.d/tailscale stop >/dev/null 2>&1; /etc/init.d/tailscale disable >/dev/null 2>&1"
fi

[ "$KEEP_TAP" = 1 ] && run "cp -p /usr/bin/setup_tap_s2s /tmp/setup_tap_s2s.keep"

# opkg removes only leaves per pass, so remove one package at a time, leaf first
echo ">> Removing packages"
for p in $TO_REMOVE; do
  run "opkg remove $p 2>&1 | grep -v -e 'ubus call service delete' -e '^\[!\] Section' | sed 's/^/   /'"
done

[ "$KEEP_TAP" = 1 ] && run "cp -p /tmp/setup_tap_s2s.keep /usr/bin/setup_tap_s2s && rm -f /tmp/setup_tap_s2s.keep"

# opkg leaves modified conffiles behind (they're in the backup)
echo ">> Removing leftover configs"
for c in $(echo "$PICKED" | sed 's/./& /g'); do
  for f in $(confs "$c"); do [ -e "$f" ] && run "rm -rf $f"; done
done

# Reload web UI
echo ">> Reloading web UI"
run "rm -rf /tmp/oui-cache* /tmp/luci-* 2>/dev/null"
run "/etc/init.d/rpcd reload >/dev/null 2>&1"
run "/etc/init.d/nginx reload >/dev/null 2>&1"
run "/etc/init.d/gl-ngx-session restart >/dev/null 2>&1"

# Verify
if [ "$DRY_RUN" = 0 ]; then
  sleep 2
  echo ">> Verification"
  INSTALLED=$(opkg list-installed | cut -d' ' -f1)
  LEFT=""
  for p in $TO_REMOVE; do is_installed "$p" && LEFT="$LEFT $p"; done
  [ -n "$LEFT" ] && echo "   STILL INSTALLED:$LEFT" || echo "   All targeted packages removed"
  picked t && { pgrep -x tailscaled >/dev/null 2>&1 && echo "   STILL RUNNING: tailscaled" || echo "   tailscaled not running"; }
  [ "$KEEP_TAP" = 1 ] && { [ -x /usr/bin/setup_tap_s2s ] && echo "   setup_tap_s2s kept" || echo "   WARNING: setup_tap_s2s missing"; }
  echo "   VPN menu entries left: $(grep -lE '"parent"[[:space:]]*:[[:space:]]*"vpn"' /usr/share/oui/menu.d/*.json 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')"
  if wget -qO /dev/null --no-check-certificate https://127.0.0.1/ 2>/dev/null; then
    echo "   Web UI responding"
  else
    echo "   WARNING: web UI not responding on https://127.0.0.1/"
  fi
  echo ">> Backup: $BACKUP"
fi
echo ">> To undo: opkg update && opkg install$TO_REMOVE   (then restore configs from the backup)"
echo ">> Done. Hard-refresh the browser (Cmd+Shift+R) to see the menu changes."
REMOTE
