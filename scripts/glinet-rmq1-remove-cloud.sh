#!/usr/bin/env bash
# GL.iNet Comet KVM with touchscreen (RMQ1): remove GL.iNet cloud services (GoodCloud / AstroWarp /
# rtty) and hide the Cloud button in the web GUI header. Optionally (--vpn) also remove Tailscale and
# ZeroTier and hide the "Apps Center" in the GUI header.
#
# Usage: ./scripts/glinet-rmq1-remove-cloud.sh [<kvm-ip>] [--vpn] [--keep-tailscale] [--keep-zerotier] [--keep-netbird]
#                                      [--dry-run | --restore]
#   The IP defaults to RMQ1_IP from .env.
#   Last tested: firmware V1.8.7 release1, 2026-12-06. See README.md.
#
#   --vpn       also remove Tailscale, ZeroTier, NetBird (+ Apps Center button in the GUI)
#   --keep-tailscale / --keep-zerotier / --keep-netbird
#               with --vpn (implied): keep that app (re-enabled if an earlier --vpn run disabled it). The
#               Apps Center then stays and only the removed apps' cards are hidden.
#   --dry-run   show what would be done, change nothing
#   --restore   undo everything this script did (cloud and VPN)
#
# Notes:
# - Buildroot (no package manager), like the RM4PE: services are disabled (init scripts moved to
#   /etc/init.d/disabled-cloud/, binaries chmod a-x) rather than uninstalled. Originals stay in /rom.
#   Both kvmd's cloud API and the touchscreen's Remote Access setting start cloud via
#   /etc/init.d/S99gl-cloud, so moving it keeps cloud from being switched back on.
# - The GUI is split into lazy-loaded chunks; the header buttons (components "cloudControl" and
#   "headerAppsCenter") are found by name and made to render nothing by inserting
#   /*glcl*/return()=>null; at the start of their setup. --restore removes exactly that, so it is safe
#   alongside glinet-rmq1-add-keyboard-button.sh, which patches the same file.
# - Leaves gl-pion, Cloudflare tunnel, the touchscreen app and Manual Approval settings untouched.
# - A firmware upgrade restores everything; re-run afterwards.

set -euo pipefail

# Device IP: first argument if given, else $RMQ1_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] [--vpn] [--keep-tailscale|--keep-zerotier|--keep-netbird ...] [--dry-run | --restore]  (default ip: RMQ1_IP from .env)" >&2; }
env_ip() {  # read $RMQ1_IP from .env without executing it
  local file line val
  file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.env"   # .env is in the repo root
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?RMQ1_IP=(.*)$ ]] || continue
    val="${BASH_REMATCH[2]}"
    val="${val%%[[:space:]]#*}"; val="${val%"${val##*[![:space:]]}"}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
  done < "$file"
  printf '%s' "${val:-}"
}
IP=""
if [[ -n "${1:-}" && "$1" != -* ]]; then IP="$1"; shift; fi
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
IP="${IP:-${RMQ1_IP:-$(env_ip)}}"
if [[ -z "$IP" ]]; then
  echo "!! No device IP: pass it as the first argument or set RMQ1_IP in .env" >&2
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
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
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
CLOUD_PROCS="gl-p2p-daemon rtty check_cloud_status.sh check_rtty_status.sh /usr/bin/gl-cloud"

VPN_INIT="S99tailscale S99zerotier S99netbird"
VPN_BIN="/usr/bin/tailscale /usr/bin/tailscaled /usr/bin/zerotier-one /usr/bin/netbird"
VPN_PROCS="tailscaled zerotier-one netbird"
# per VPN app: init script | binaries | process | interface | web card component
VPN_APPS="tailscale zerotier netbird"
app_init() { echo "S99$1"; }
app_bin()  { case "$1" in tailscale) echo "/usr/bin/tailscale /usr/bin/tailscaled";; zerotier) echo /usr/bin/zerotier-one;; netbird) echo /usr/bin/netbird;; esac; }
app_proc() { case "$1" in tailscale) echo tailscaled;; zerotier) echo zerotier-one;; netbird) echo netbird;; esac; }
app_if()   { case "$1" in tailscale) echo tailscale0;; zerotier) echo zt0;; netbird) echo wt0;; esac; }
app_card() { echo "$1Control"; }
kept() { case " $KEEP " in *" $1 "*) return 0;; esac; return 1; }

ALL_BIN="$CLOUD_BIN $VPN_BIN"

# GUI patches: header components that are made to render nothing (inserted text is marked /*glcl*/)
HIDE='/*glcl*/return()=>null;'
CLOUD_COMP=cloudControl
APPS_COMP=headerAppsCenter

run() { if [ "$MODE" = "dry-run" ]; then echo "   [dry-run] $*"; else sh -c "$*"; fi; }
has_exec_bit() { [ -n "$(find "$1" -perm -001 -o -perm -010 -o -perm -100 2>/dev/null)" ]; }

MODEL=$(sed -n 's/^RK_MODEL=//p' /etc/version 2>/dev/null)
FW=$(sed -n 's/^RK_VERSION=//p' /etc/version 2>/dev/null)
echo ">> Device: ${MODEL:-unknown}  Firmware: ${FW:-unknown}"
[ -d "$WEB_ASSETS" ] || { echo "!! $WEB_ASSETS not found - is this a GL.iNet Comet KVM?"; exit 1; }

comp_file() { grep -l "__name:\"$1\",setup(" "$WEB_ASSETS"/*.js 2>/dev/null | head -n1; }
comp_hidden() { grep -q "__name:\"$1\",setup([a-z]*){/\*glcl\*/return()=>null;" "$2"; }

hide_comp() {   # $1=component name  $2=label
  f=$(comp_file "$1")
  if [ -z "$f" ]; then
    echo "!! $1 component not found in this firmware - GUI not changed"
  elif comp_hidden "$1" "$f"; then
    echo ">> GUI $2 already hidden"
  else
    echo ">> Hiding $2 in GUI header ($(basename "$f"))"
    [ -f "$BACKUP_DIR/$(basename "$f")" ] || run "cp -p $f $BACKUP_DIR/"
    run "sed -i 's#__name:\"$1\",setup(\([a-z]*\)){#&/\*glcl\*/return()=>null;#' $f && rm -f $f.gz"
    GUI_CHANGED=1
  fi
}

hide_card() {   # like hide_comp, but the card may not exist in this firmware
  if [ -z "$(comp_file "$1")" ]; then echo "   (no $1 in this firmware)"; else hide_comp "$1" "$2"; fi
}

unhide_comp() { # $1=component name
  f=$(comp_file "$1")
  if [ -n "$f" ] && comp_hidden "$1" "$f"; then
    echo ">> Showing $1 in GUI header again ($(basename "$f"))"
    run "sed -i 's#\\(__name:\"$1\",setup([a-z]*){\\)/\\*glcl\\*/return()=>null;#\\1#' $f && rm -f $f.gz"
    GUI_CHANGED=1
  fi
}

reload_gui() {
  echo ">> Reloading web server"
  run "$INITD/S99kvmd-nginx restart >/dev/null 2>&1"
}

http_code() {
  python3 -c 'import ssl,urllib.request as u
try: print(u.urlopen("https://127.0.0.1/",context=ssl._create_unverified_context(),timeout=10).status)
except Exception as e: print(getattr(e,"code","error"))' 2>/dev/null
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
  unhide_comp "$CLOUD_COMP"
  unhide_comp "$APPS_COMP"
  for a in $VPN_APPS; do unhide_comp "$(app_card "$a")"; done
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

# ---- Cloud services
echo ">> --- GL.iNet cloud services"
if [ -f "$CLOUD_CONF" ]; then
  [ -f "$BACKUP_DIR/gl-cloud.conf" ] || run "cp -p $CLOUD_CONF $BACKUP_DIR/gl-cloud.conf"
  if ! grep -q '"enable": *false' "$CLOUD_CONF"; then
    echo ">> Setting enable=false in $CLOUD_CONF"
    run "echo '{\"enable\": false, \"log_level\": \"INFO\"}' > $CLOUD_CONF"
  else
    echo ">> Cloud already disabled in $CLOUD_CONF"
  fi
fi
if [ -f /usr/bin/gl_aw ] && has_exec_bit /usr/bin/gl_aw; then
  echo ">> Stopping AstroWarp tunnel"
  run "/usr/bin/gl_aw stop >/dev/null 2>&1"
fi
stop_and_disable "$CLOUD_INIT" "$CLOUD_PROCS" "$CLOUD_BIN"
hide_comp "$CLOUD_COMP" "Cloud button"

# ---- VPN apps (opt-in)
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

if [ "$VPN" = 1 ]; then
  echo ">> --- Tailscale / ZeroTier / NetBird${KEEP:+ (keeping: $KEEP)}"
  REMOVED=""
  for a in $VPN_APPS; do
    if kept "$a"; then enable_app "$a"; continue; fi
    REMOVED="$REMOVED $a"
    stop_and_disable "$(app_init "$a")" "$(app_proc "$a")" "$(app_bin "$a")"
    i=$(app_if "$a"); ip link show "$i" >/dev/null 2>&1 && { echo ">> Removing interface $i"; run "ip link delete $i"; }
  done
  if [ -z "$KEEP" ]; then
    hide_comp "$APPS_COMP" "Apps Center (Tailscale/ZeroTier)"
    for a in $VPN_APPS; do unhide_comp "$(app_card "$a")"; done
  else
    unhide_comp "$APPS_COMP"
    for a in $VPN_APPS; do
      if kept "$a"; then unhide_comp "$(app_card "$a")"; else hide_card "$(app_card "$a")" "$a card"; fi
    done
  fi
fi

[ "${GUI_CHANGED:-0}" = 1 ] && reload_gui

# ---- Verify
if [ "$MODE" = "apply" ]; then
  sleep 2
  echo ">> Verification"
  CHECK="gl-cloud gl-p2p-daemon rtty"
  for a in ${REMOVED:-}; do CHECK="$CHECK $(app_proc "$a")"; done
  for p in $CHECK; do
    pgrep -f "/usr/bin/$p|^$p" >/dev/null 2>&1 && echo "   STILL RUNNING: $p" || echo "   not running: $p"
  done
  for s in $CLOUD_INIT; do [ -f "$INITD/$s" ] && echo "   WARNING: $s still in $INITD"; done
  f=$(comp_file "$CLOUD_COMP")
  [ -n "$f" ] && comp_hidden "$CLOUD_COMP" "$f" && echo "   Cloud button hidden in GUI" || echo "   WARNING: Cloud button still in GUI"
  if [ "$VPN" = 1 ] && [ -z "$KEEP" ]; then
    f=$(comp_file "$APPS_COMP")
    [ -n "$f" ] && comp_hidden "$APPS_COMP" "$f" && echo "   Apps Center hidden in GUI" || echo "   WARNING: Apps Center still visible in GUI"
  elif [ "$VPN" = 1 ]; then
    for a in $VPN_APPS; do
      c=$(app_card "$a"); f=$(comp_file "$c"); [ -n "$f" ] || continue
      if comp_hidden "$c" "$f"; then st=hidden; else st=shown; fi
      kept "$a" && want=shown || want=hidden
      [ "$st" = "$want" ] && echo "   $a card $st in the Apps Center" || echo "   WARNING: $a card is $st"
    done
    for a in $KEEP; do [ -f "$INITD/$(app_init "$a")" ] && echo "   $a autostart enabled" || echo "   WARNING: $(app_init "$a") missing from $INITD"; done
  fi
  code=$(http_code)
  case "$code" in 200|301|302|401) echo "   Web UI responding (HTTP $code)";; *) echo "   WARNING: web UI returned HTTP $code";; esac
  echo ">> Backups in $BACKUP_DIR"
fi

echo ">> Done. Reload the web GUI to see GUI changes."
REMOTE
