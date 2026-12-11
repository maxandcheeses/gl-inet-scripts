#!/usr/bin/env bash
# GL.iNet Comet PoE KVM (GL-RM4PE): remove GL.iNet cloud services (GoodCloud / AstroWarp / rtty / P2P)
# and hide the "Cloud" page in the web GUI. Tailscale/ZeroTier/NetBird are handled by
# glinet-rm4pe-remove-vpn.sh.
#
# Usage: ./scripts/glinet-rm4pe-remove-cloud.sh [<kvm-ip>] [--dry-run | --restore]
#   The IP defaults to RM4PE_IP from .env.
#   Last tested: firmware V1.10.3 release1, 2026-12-11 (dry run; applied 2026-11-25). See README.md.
#
#   --dry-run   show what would be done, change nothing
#   --restore   undo what this script did (cloud only; the VPN and keyboard patches stay)
#
# Notes:
# - Comet firmware is Buildroot (no package manager), so services are disabled
#   (init scripts moved to /etc/init.d/disabled-cloud/, binaries chmod a-x) rather
#   than uninstalled. Originals remain in the read-only /rom image.
# - Leaves gl-pion (WebRTC engine used by kvmd) and the Cloudflare tunnel untouched.
# - A firmware upgrade restores everything; re-run afterwards.

set -euo pipefail

# Device IP: first argument if given, else $RM4PE_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] [--dry-run | --restore]  (default ip: RM4PE_IP from .env)" >&2; }
env_ip() {  # read $RM4PE_IP from .env without executing it
  local file line val
  file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.env"   # .env is in the repo root
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?RM4PE_IP=(.*)$ ]] || continue
    val="${BASH_REMATCH[2]}"
    val="${val%%[[:space:]]#*}"; val="${val%"${val##*[![:space:]]}"}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
  done < "$file"
  printf '%s' "${val:-}"
}
IP=""
if [[ -n "${1:-}" && "$1" != -* ]]; then IP="$1"; shift; fi
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
IP="${IP:-${RM4PE_IP:-$(env_ip)}}"
if [[ -z "$IP" ]]; then
  echo "!! No device IP: pass it as the first argument or set RM4PE_IP in .env" >&2
  usage; exit 1
fi

MODE="apply"
for arg in "$@"; do
  case "$arg" in
    --dry-run) MODE="dry-run" ;;
    --restore) MODE="restore" ;;
    --vpn|--keep-*) echo "!! $arg moved to glinet-rm4pe-remove-vpn.sh (e.g. --all, or --tailscale --zerotier)" >&2; exit 1 ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done

echo ">> Connecting to root@$IP (mode: $MODE)"

ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "MODE=$MODE sh -s" <<'REMOTE'
set -u

INITD=/etc/init.d
DISABLED_DIR=/etc/init.d/disabled-cloud
BACKUP_DIR=/userdata/cloud-removal-backup
WEB_ASSETS=/usr/share/kvmd/glweb/assets
CLOUD_CONF=/etc/glinet/gl-cloud.conf

CLOUD_INIT="S99gl-cloud S99rtty"
CLOUD_BIN="/usr/bin/gl-cloud /usr/bin/rtty /usr/bin/gl-p2p-daemon /usr/bin/gl_aw /usr/bin/check_cloud_status.sh /usr/bin/check_rtty_status.sh"
CLOUD_PROCS="gl-p2p-daemon rtty check_cloud_status.sh check_rtty_status.sh"

# GUI patch (BRE). Match on string keys; minified identifiers change between builds.
# Settings-menu entry, e.g.  ,new Vi(4,"settings.cloud","gl-kvm-cloud-solid")
CLOUD_MENU_RE=',new [A-Za-z_$][A-Za-z0-9_$]*([0-9]*,"settings\.cloud","[^"]*")'
CLOUD_MENU_CHECK='new [A-Za-z_$][A-Za-z0-9_$]*([0-9]*,"settings\.cloud"'

run() { if [ "$MODE" = "dry-run" ]; then echo "   [dry-run] $*"; else sh -c "$*"; fi; }
has_exec_bit() { [ -n "$(find "$1" -perm -001 -o -perm -010 -o -perm -100 2>/dev/null)" ]; }

MODEL=$(sed -n 's/^RK_MODEL=//p' /etc/version 2>/dev/null)
FW=$(sed -n 's/^RK_VERSION=//p' /etc/version 2>/dev/null)
echo ">> Device: ${MODEL:-unknown}  Firmware: ${FW:-unknown}"

[ -d "$WEB_ASSETS" ] || { echo "!! $WEB_ASSETS not found - is this a GL.iNet Comet KVM?"; exit 1; }
BUNDLE=$(ls $WEB_ASSETS/index-*.js 2>/dev/null | head -n1)
BUNDLE_BAK="$BACKUP_DIR/$(basename "${BUNDLE:-none}")"

reload_gui() {
  echo ">> Reloading web server"
  run "$INITD/S99kvmd-nginx restart >/dev/null 2>&1"
}

# ------------------------------------------------------------------ restore
if [ "$MODE" = "restore" ]; then
  for s in $CLOUD_INIT; do
    if [ -f "$DISABLED_DIR/$s" ]; then
      echo ">> Re-enabling $s"
      mv "$DISABLED_DIR/$s" "$INITD/"
    fi
  done
  rmdir "$DISABLED_DIR" 2>/dev/null
  for b in $CLOUD_BIN; do [ -f "$b" ] && chmod 755 "$b"; done
  # Put the Settings > Cloud entry back where it was, taken from the original bundle. Only that
  # entry is re-inserted, so the VPN and keyboard patches in the same bundle stay.
  if [ -n "$BUNDLE" ] && ! grep -q "$CLOUD_MENU_CHECK" "$BUNDLE"; then
    if [ -f "$BUNDLE_BAK" ]; then
      echo ">> Putting the Cloud entry back in the GUI Settings menu"
      python3 - "$BUNDLE_BAK" "$BUNDLE" <<'PY' && rm -f "$BUNDLE.gz"
import re, sys
bak = open(sys.argv[1], encoding="utf-8").read()
cur = open(sys.argv[2], encoding="utf-8").read()
m = re.search(r'(new [A-Za-z_$][\w$]*\(\d*,"settings\.[\w.]+","[^"]*"\))(,new [A-Za-z_$][\w$]*\(\d*,"settings\.cloud","[^"]*"\))', bak)
if not m or cur.count(m.group(1)) != 1:
    sys.exit("!! could not find where the Cloud entry belongs; GUI left as it is")
open(sys.argv[2], "w", encoding="utf-8").write(cur.replace(m.group(1), m.group(1) + m.group(2)))
PY
    else
      echo "!! No original bundle in $BACKUP_DIR - Cloud entry not put back"
    fi
  fi
  [ -f "$BACKUP_DIR/gl-cloud.conf" ] && cp -p "$BACKUP_DIR/gl-cloud.conf" "$CLOUD_CONF"
  reload_gui
  echo ">> Restored. Reboot to start the cloud services again (they only run if enabled in their config)."
  exit 0
fi

# ------------------------------------------------------------------ apply / dry-run
run "mkdir -p $BACKUP_DIR"

stop_and_disable() {   # $1=init scripts  $2=process names  $3=binaries
  for s in $1; do
    if [ -f "$INITD/$s" ]; then
      echo ">> Stopping $s"
      run "$INITD/$s stop >/dev/null 2>&1"
    fi
  done
  for p in $2; do
    pgrep -f "$p" >/dev/null 2>&1 && { echo ">> Killing $p"; run "pkill -f $p"; }
  done
  for s in $1; do
    if [ -f "$INITD/$s" ]; then
      echo ">> Disabling autostart: $s"
      run "mkdir -p $DISABLED_DIR && mv $INITD/$s $DISABLED_DIR/$s"
    fi
  done
  for b in $3; do
    if [ -f "$b" ] && has_exec_bit "$b"; then
      echo ">> chmod a-x $b"
      run "chmod a-x $b"
    fi
  done
}

echo ">> --- GL.iNet cloud services"
if [ -f "$CLOUD_CONF" ]; then
  [ -f "$BACKUP_DIR/gl-cloud.conf" ] || run "cp -p $CLOUD_CONF $BACKUP_DIR/gl-cloud.conf"
  if ! grep -q '"enable": *false' "$CLOUD_CONF"; then
    echo ">> Setting enable=false in $CLOUD_CONF"
    run "echo '{\"enable\": false, \"log_level\": \"INFO\"}' > $CLOUD_CONF"
  fi
fi
if [ -f /usr/bin/gl_aw ] && has_exec_bit /usr/bin/gl_aw; then
  echo ">> Stopping AstroWarp tunnel"
  run "/usr/bin/gl_aw stop >/dev/null 2>&1"
fi
stop_and_disable "$CLOUD_INIT" "$CLOUD_PROCS" "$CLOUD_BIN"

if [ -z "$BUNDLE" ]; then
  echo "!! GUI bundle not found in $WEB_ASSETS - skipping GUI changes"
elif grep -q "$CLOUD_MENU_CHECK" "$BUNDLE"; then
  echo ">> Removing Cloud entry from GUI Settings menu ($(basename "$BUNDLE"))"
  [ -f "$BUNDLE_BAK" ] || run "cp -p $BUNDLE $BACKUP_DIR/"
  run "sed -i 's/$CLOUD_MENU_RE//' $BUNDLE && rm -f $BUNDLE.gz"
  reload_gui
else
  echo ">> GUI Cloud menu entry already removed"
fi

# ---- Verify
if [ "$MODE" = "apply" ]; then
  sleep 2
  echo ">> Verification"
  for p in gl-cloud gl-p2p-daemon rtty; do
    pgrep -f "/usr/bin/$p|^$p" >/dev/null 2>&1 && echo "   STILL RUNNING: $p" || echo "   not running: $p"
  done
  for s in $CLOUD_INIT; do [ -f "$INITD/$s" ] && echo "   WARNING: $s still in $INITD"; done
  grep -q "$CLOUD_MENU_CHECK" "$BUNDLE" && echo "   WARNING: Cloud menu entry still in GUI bundle" \
    || echo "   Cloud menu entry removed from GUI"
  code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1/ 2>/dev/null)
  case "$code" in 200|301|302|401) echo "   Web UI responding (HTTP $code)";; *) echo "   WARNING: web UI returned HTTP $code";; esac
  echo ">> Backups in $BACKUP_DIR"
fi

echo ">> Done. Hard-refresh the browser (Cmd+Shift+R) to see GUI changes."
REMOTE
