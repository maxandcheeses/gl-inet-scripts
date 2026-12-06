#!/usr/bin/env bash
# GL.iNet Comet PoE KVM (GL-RM4PE): remove GL.iNet cloud services (GoodCloud / AstroWarp / rtty / P2P)
# and hide the "Cloud" page in the web GUI. Optionally (--vpn) also remove Tailscale, ZeroTier and
# NetBird and hide the "Apps Center" in the GUI header.
#
# Usage: ./scripts/glinet-rm4pe-remove-cloud.sh [<kvm-ip>] [--vpn] [--keep-tailscale] [--keep-zerotier] [--keep-netbird]
#                                       [--dry-run | --restore]
#   The IP defaults to RM4PE_IP from .env.
#   Last tested: firmware V1.10.3 release1, 2026-11-25. See README.md.
#   e.g. ./scripts/glinet-rm4pe-remove-cloud.sh --vpn
#
#   --vpn       also remove Tailscale, ZeroTier, NetBird (+ Apps Center button in the GUI)
#   --keep-tailscale / --keep-zerotier / --keep-netbird
#               with --vpn (implied): keep that app (re-enabled if an earlier --vpn run disabled it). The
#               Apps Center then stays and only the removed apps' cards are hidden.
#   --dry-run   show what would be done, change nothing
#   --restore   undo everything this script did (cloud and VPN)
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
usage() { echo "Usage: $0 [<ip>] [--vpn] [--keep-tailscale|--keep-zerotier|--keep-netbird ...] [--dry-run | --restore]  (default ip: RM4PE_IP from .env)" >&2; }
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
VPN=0
KEEP=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) MODE="dry-run" ;;
    --restore) MODE="restore" ;;
    --vpn)     VPN=1 ;;
    --keep-tailscale|--keep-zerotier|--keep-netbird) VPN=1; KEEP="$KEEP ${arg#--keep-}" ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

KEEP="${KEEP# }"
echo ">> Connecting to root@$IP (mode: $MODE, vpn: $VPN${KEEP:+, keep: $KEEP})"

ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "MODE=$MODE VPN=$VPN KEEP='$KEEP' sh -s" <<'REMOTE'
set -u

INITD=/etc/init.d
DISABLED_DIR=/etc/init.d/disabled-cloud
BACKUP_DIR=/userdata/cloud-removal-backup
WEB_ASSETS=/usr/share/kvmd/glweb/assets
CLOUD_CONF=/etc/glinet/gl-cloud.conf

CLOUD_INIT="S99gl-cloud S99rtty"
CLOUD_BIN="/usr/bin/gl-cloud /usr/bin/rtty /usr/bin/gl-p2p-daemon /usr/bin/gl_aw /usr/bin/check_cloud_status.sh /usr/bin/check_rtty_status.sh"
CLOUD_PROCS="gl-p2p-daemon rtty check_cloud_status.sh check_rtty_status.sh"

VPN_INIT="S99tailscale S99zerotier S99netbird"
VPN_BIN="/usr/bin/tailscale /usr/bin/tailscaled /usr/bin/zerotier-one /usr/bin/netbird"
VPN_PROCS="tailscaled zerotier-one netbird"

ALL_BIN="$CLOUD_BIN $VPN_BIN"

# per VPN app: init script | binaries | process | interface | web card component
VPN_APPS="tailscale zerotier netbird"
app_init() { echo "S99$1"; }
app_bin()  { case "$1" in tailscale) echo "/usr/bin/tailscale /usr/bin/tailscaled";; zerotier) echo /usr/bin/zerotier-one;; netbird) echo /usr/bin/netbird;; esac; }
app_proc() { case "$1" in tailscale) echo tailscaled;; zerotier) echo zerotier-one;; netbird) echo netbird;; esac; }
app_if()   { case "$1" in tailscale) echo tailscale0;; zerotier) echo zt0;; netbird) echo wt0;; esac; }
kept() { case " $KEEP " in *" $1 "*) return 0;; esac; return 1; }

# GUI patches (BRE). Match on string keys; minified identifiers change between builds.
# Settings-menu entry, e.g.  ,new Vi(4,"settings.cloud","gl-kvm-cloud-solid")
CLOUD_MENU_RE=',new [A-Za-z_$][A-Za-z0-9_$]*([0-9]*,"settings\.cloud","[^"]*")'
CLOUD_MENU_CHECK='new [A-Za-z_$][A-Za-z0-9_$]*([0-9]*,"settings\.cloud"'
# Apps Center header button: make its component render nothing.
APPS_RE='__name:"headerAppsCenter",setup(\([a-z]*\)){'
APPS_DONE_CHECK='__name:"headerAppsCenter",setup([a-z]*){return()=>null;'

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
  if [ -d "$DISABLED_DIR" ]; then
    for f in "$DISABLED_DIR"/*; do
      [ -f "$f" ] || continue
      echo ">> Re-enabling $(basename "$f")"
      mv "$f" "$INITD/"
    done
    rmdir "$DISABLED_DIR" 2>/dev/null
  fi
  for b in $ALL_BIN; do [ -f "$b" ] && chmod 755 "$b"; done
  if [ -n "$BUNDLE" ] && [ -f "$BUNDLE_BAK" ]; then
    echo ">> Restoring original GUI bundle"
    cp -p "$BUNDLE_BAK" "$BUNDLE"
  fi
  [ -f "$BACKUP_DIR/gl-cloud.conf" ] && cp -p "$BACKUP_DIR/gl-cloud.conf" "$CLOUD_CONF"
  reload_gui
  echo ">> Restored. Reboot to start re-enabled services (they only run if enabled in their configs)."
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

backup_bundle() {
  [ -f "$BUNDLE_BAK" ] || run "cp -p $BUNDLE $BACKUP_DIR/"
}

# Components are hidden by inserting return()=>null; at the start of their setup (as for the Apps Center).
comp_exists() { grep -q "__name:\"$1\",setup(" "$BUNDLE"; }
comp_hidden() { grep -q "__name:\"$1\",setup([a-z]*){return()=>null;" "$BUNDLE"; }
hide_comp() {   # $1=component  $2=label
  if ! comp_exists "$1"; then echo "   (no $1 in this firmware)"
  elif comp_hidden "$1"; then echo ">> GUI $2 already hidden"
  else
    echo ">> Hiding $2 in the GUI"; backup_bundle
    run "sed -i 's/__name:\"$1\",setup(\([a-z]*\)){/&return()=>null;/' $BUNDLE"; GUI_CHANGED=1
  fi
}
unhide_comp() { # $1=component
  if comp_exists "$1" && comp_hidden "$1"; then
    echo ">> Showing $1 in the GUI again"; backup_bundle
    run "sed -i 's/\(__name:\"$1\",setup([a-z]*){\)return()=>null;/\1/' $BUNDLE"; GUI_CHANGED=1
  fi
}

enable_app() {   # undo an earlier --vpn for one app
  s=$(app_init "$1"); changed=0
  if [ ! -f "$INITD/$s" ] && [ -f "$DISABLED_DIR/$s" ]; then
    echo ">> Re-enabling autostart: $s"; run "mv $DISABLED_DIR/$s $INITD/$s"; changed=1
  fi
  for b in $(app_bin "$1"); do
    if [ -f "$b" ] && ! has_exec_bit "$b"; then echo ">> chmod 755 $b"; run "chmod 755 $b"; changed=1; fi
  done
  if [ "$changed" = 1 ]; then
    echo ">> Starting $s (it only runs if enabled in the web UI)"; run "$INITD/$s start >/dev/null 2>&1"
  else
    echo ">> $1 kept (already enabled)"
  fi
}

# ---- Cloud services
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
  backup_bundle
  run "sed -i 's/$CLOUD_MENU_RE//' $BUNDLE"
  GUI_CHANGED=1
else
  echo ">> GUI Cloud menu entry already removed"
fi

# ---- VPN apps (opt-in)
if [ "$VPN" = 1 ]; then
  echo ">> --- Tailscale / ZeroTier / NetBird${KEEP:+ (keeping: $KEEP)}"
  REMOVED=""
  for a in $VPN_APPS; do
    if kept "$a"; then enable_app "$a"; continue; fi
    REMOVED="$REMOVED $a"
    stop_and_disable "$(app_init "$a")" "$(app_proc "$a")" "$(app_bin "$a")"
    i=$(app_if "$a"); ip link show "$i" >/dev/null 2>&1 && { echo ">> Removing interface $i"; run "ip link delete $i"; }
  done
  if [ -n "$BUNDLE" ]; then
    if [ -z "$KEEP" ]; then
      hide_comp headerAppsCenter "Apps Center (Tailscale/ZeroTier/NetBird)"
      for a in $VPN_APPS; do unhide_comp "${a}Control"; done
    else
      unhide_comp headerAppsCenter
      for a in $VPN_APPS; do
        if kept "$a"; then unhide_comp "${a}Control"; else hide_comp "${a}Control" "$a card"; fi
      done
    fi
  fi
fi

if [ "${GUI_CHANGED:-0}" = 1 ]; then
  run "rm -f $BUNDLE.gz"
  reload_gui
fi

# ---- Verify
if [ "$MODE" = "apply" ]; then
  sleep 2
  echo ">> Verification"
  CHECK="gl-cloud gl-p2p-daemon rtty"
  for a in ${REMOVED:-}; do CHECK="$CHECK $(app_proc "$a")"; done
  for p in $CHECK; do
    pgrep -f "/usr/bin/$p|^$p" >/dev/null 2>&1 && echo "   STILL RUNNING: $p" || echo "   not running: $p"
  done
  grep -q "$CLOUD_MENU_CHECK" "$BUNDLE" && echo "   WARNING: Cloud menu entry still in GUI bundle" \
    || echo "   Cloud menu entry removed from GUI"
  if [ "$VPN" = 1 ] && [ -z "$KEEP" ]; then
    grep -q "$APPS_DONE_CHECK" "$BUNDLE" && echo "   Apps Center hidden in GUI" \
      || echo "   WARNING: Apps Center still visible in GUI"
  elif [ "$VPN" = 1 ]; then
    for a in $VPN_APPS; do
      comp_exists "${a}Control" || continue
      if comp_hidden "${a}Control"; then st=hidden; else st=shown; fi
      kept "$a" && want=shown || want=hidden
      [ "$st" = "$want" ] && echo "   $a card $st in the Apps Center" || echo "   WARNING: $a card is $st"
    done
    for a in $KEEP; do [ -f "$INITD/$(app_init "$a")" ] && echo "   $a autostart enabled" || echo "   WARNING: $(app_init "$a") missing from $INITD"; done
  fi
  code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1/ 2>/dev/null)
  case "$code" in 200|301|302|401) echo "   Web UI responding (HTTP $code)";; *) echo "   WARNING: web UI returned HTTP $code";; esac
  echo ">> Backups in $BACKUP_DIR"
fi

echo ">> Done. Hard-refresh the browser (Cmd+Shift+R) to see GUI changes."
REMOTE
