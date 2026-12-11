#!/usr/bin/env bash
# GL.iNet Comet KVM with touchscreen (RMQ1): remove the VPN apps you pick (Tailscale, ZeroTier; NetBird
# if the firmware has it) and hide them in the web GUI's Apps Center. Cloud services are handled by
# glinet-rmq1-remove-cloud.sh.
#
# Usage: ./scripts/glinet-rmq1-remove-vpn.sh [<kvm-ip>] (--tailscale | --zerotier | --netbird ... | --all)
#                                    [--dry-run] [--restore]
#   The IP defaults to RMQ1_IP from .env.
#   Last tested: firmware V1.8.7 release1, 2026-12-11 (local tests only; device offline). See README.md.
#   e.g. ./scripts/glinet-rmq1-remove-vpn.sh --zerotier
#
#   --tailscale / --zerotier / --netbird   the apps to remove (combine as you like)
#   --all       all of them (V1.8.7 ships Tailscale and ZeroTier only)
#   --dry-run   show what would be done, change nothing
#   --restore   turn the named apps back on (all of them if none is named)
#
# Notes:
# - Apps you don't name are left as they are. Running it again with other apps adds to what was removed.
# - Buildroot (no package manager): an app is disabled, not uninstalled. Its init script is moved to
#   /etc/init.d/disabled-vpn/ and its binaries get chmod a-x, so kvmd's API can't start it again.
#   Originals stay in /rom. Each app only ever ran if it was switched on in the web UI.
# - Web GUI: if every VPN app is removed, the whole Apps Center button is hidden; otherwise only the
#   removed apps' cards (<app>Control) are. Hidden components (in assets/kvmPlayer-*.js) get
#   /*glcl*/return()=>null; at the start of setup, the same marker glinet-rmq1-remove-cloud.sh uses.
# - Before this script existed, glinet-rmq1-remove-cloud.sh --vpn put the init scripts in
#   /etc/init.d/disabled-cloud/. They are found there too, and moved to disabled-vpn/.
# - A firmware upgrade restores everything; re-run afterwards.

set -euo pipefail

# Device IP: first argument if given, else $RMQ1_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] (--tailscale|--zerotier|--netbird ... | --all) [--dry-run] [--restore]  (default ip: RMQ1_IP from .env)" >&2; }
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

ALL_APPS="tailscale zerotier netbird"
ACTION="remove"
DRY=0
APPS=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --restore) ACTION="restore" ;;
    --all)     APPS="$ALL_APPS" ;;
    --tailscale|--zerotier|--netbird)
      case " $APPS " in *" ${arg#--} "*) ;; *) APPS="$APPS ${arg#--}" ;; esac ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done
APPS="${APPS# }"
if [[ -z "$APPS" ]]; then
  if [[ "$ACTION" == "restore" ]]; then APPS="$ALL_APPS"
  else echo "!! Name the apps to remove: --tailscale, --zerotier, --netbird, or --all" >&2; usage; exit 1; fi
fi

echo ">> Connecting to root@$IP ($ACTION: $APPS$([[ $DRY == 1 ]] && echo ', dry run'))"

# App names are passed as a code (t/z/n) so that the remote command line never contains a process
# name that pgrep/pkill could match.
CODE=""
for a in $APPS; do CODE="$CODE${a:0:1}"; done

ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "ACTION=$ACTION DRY=$DRY CODE=$CODE sh -s" <<'REMOTE'
set -u

INITD=/etc/init.d
DIS=/etc/init.d/disabled-vpn
OLD_DIS=/etc/init.d/disabled-cloud     # where remove-cloud.sh --vpn used to put them
BACKUP_DIR=/userdata/vpn-removal-backup
WEB_ASSETS=/usr/share/kvmd/glweb/assets
ALL_APPS="tailscale zerotier netbird"

APPS=""
case "$CODE" in *t*) APPS="$APPS tailscale";; esac
case "$CODE" in *z*) APPS="$APPS zerotier";; esac
case "$CODE" in *n*) APPS="$APPS netbird";; esac

# per app: binaries | process name | interface. The init script is S99<app>, the web card <app>Control.
app_bin()  { case "$1" in tailscale) echo "/usr/bin/tailscale /usr/bin/tailscaled";; zerotier) echo /usr/bin/zerotier-one;; netbird) echo /usr/bin/netbird;; esac; }
app_proc() { case "$1" in tailscale) echo tailscaled;; zerotier) echo zerotier-one;; netbird) echo netbird;; esac; }
app_if()   { case "$1" in tailscale) echo tailscale0;; zerotier) echo zt0;; netbird) echo wt0;; esac; }

# GUI: a hidden component has this right after "setup(x){" (BRE for grep/sed, and the sed replacement)
HIDDEN_RE='/\*glcl\*/return()=>null;'
HIDE_INS='/\*glcl\*/return()=>null;'

run() { if [ "$DRY" = 1 ]; then echo "   [dry-run] $*"; else sh -c "$*"; fi; }
has_exec_bit() { [ -n "$(find "$1" -perm -001 -o -perm -010 -o -perm -100 2>/dev/null)" ]; }

MODEL=$(sed -n 's/^RK_MODEL=//p' /etc/version 2>/dev/null)
FW=$(sed -n 's/^RK_VERSION=//p' /etc/version 2>/dev/null)
echo ">> Device: ${MODEL:-unknown}  Firmware: ${FW:-unknown}"
[ -d "$WEB_ASSETS" ] || { echo "!! $WEB_ASSETS not found - is this a GL.iNet Comet KVM?"; exit 1; }

disabled_file() { for d in "$DIS" "$OLD_DIS"; do [ -f "$d/S99$1" ] && { echo "$d/S99$1"; return; }; done; }
in_firmware() { [ -f "$INITD/S99$1" ] || [ -n "$(disabled_file "$1")" ]; }
PLAN_OFF=" " PLAN_ON=" "      # what this run did (or would do, in a dry run)
is_off() {
  case "$PLAN_OFF" in *" $1 "*) return 0;; esac
  case "$PLAN_ON" in *" $1 "*) return 1;; esac
  [ ! -f "$INITD/S99$1" ]
}

comp_file() { grep -l "__name:\"$1\",setup(" "$WEB_ASSETS"/*.js 2>/dev/null | head -n1; }
comp_hidden() { grep -q "__name:\"$1\",setup([a-z]*){$HIDDEN_RE" "$2"; }
hide_comp() {   # $1=component  $2=label
  f=$(comp_file "$1")
  if [ -z "$f" ]; then echo "   (no $1 in this firmware)"
  elif comp_hidden "$1" "$f"; then echo ">> GUI: $2 already hidden"
  else
    echo ">> GUI: hiding $2 ($(basename "$f"))"
    [ -f "$BACKUP_DIR/$(basename "$f")" ] || run "mkdir -p $BACKUP_DIR && cp -p $f $BACKUP_DIR/"
    run "sed -i 's#__name:\"$1\",setup(\([a-z]*\)){#&$HIDE_INS#' $f && rm -f $f.gz"
    GUI_CHANGED=1
  fi
}
unhide_comp() { # $1=component  $2=label
  f=$(comp_file "$1")
  if [ -n "$f" ] && comp_hidden "$1" "$f"; then
    echo ">> GUI: showing $2 again ($(basename "$f"))"
    [ -f "$BACKUP_DIR/$(basename "$f")" ] || run "mkdir -p $BACKUP_DIR && cp -p $f $BACKUP_DIR/"
    run "sed -i 's#\(__name:\"$1\",setup([a-z]*){\)$HIDDEN_RE#\1#' $f && rm -f $f.gz"
    GUI_CHANGED=1
  fi
}

http_code() {
  python3 -c 'import ssl,urllib.request as u
try: print(u.urlopen("https://127.0.0.1/",context=ssl._create_unverified_context(),timeout=10).status)
except Exception as e: print(getattr(e,"code","error"))' 2>/dev/null
}

remove_app() {
  a=$1; s=S99$1; changed=0
  if ! in_firmware "$a"; then echo "   ($a is not in this firmware)"; return; fi
  echo ">> --- $a"
  if [ -f "$INITD/$s" ]; then
    echo ">> Stopping $s"; run "$INITD/$s stop >/dev/null 2>&1"; changed=1
  fi
  p=$(app_proc "$a")
  pgrep -x "$p" >/dev/null 2>&1 && { echo ">> Killing $p"; run "pkill -x $p"; changed=1; }
  if [ -f "$INITD/$s" ]; then
    echo ">> Disabling autostart: $s"; run "mkdir -p $DIS && mv $INITD/$s $DIS/$s"
  fi
  for b in $(app_bin "$a"); do
    if [ -f "$b" ] && has_exec_bit "$b"; then echo ">> chmod a-x $b"; run "chmod a-x $b"; changed=1; fi
  done
  i=$(app_if "$a"); ip link show "$i" >/dev/null 2>&1 && { echo ">> Removing interface $i"; run "ip link delete $i"; changed=1; }
  [ "$changed" = 1 ] || echo ">> $a already removed"
  PLAN_OFF="$PLAN_OFF$a "
}

restore_app() {
  a=$1; s=S99$1; changed=0
  if ! in_firmware "$a"; then echo "   ($a is not in this firmware)"; return; fi
  echo ">> --- $a"
  f=$(disabled_file "$a")
  if [ ! -f "$INITD/$s" ] && [ -n "$f" ]; then
    echo ">> Re-enabling autostart: $s"; run "mv $f $INITD/$s"; changed=1
  fi
  for b in $(app_bin "$a"); do
    if [ -f "$b" ] && ! has_exec_bit "$b"; then echo ">> chmod 755 $b"; run "chmod 755 $b"; changed=1; fi
  done
  if [ "$changed" = 1 ]; then
    echo ">> Starting $s (it only runs if switched on in the web UI)"; run "$INITD/$s start >/dev/null 2>&1"
  else
    echo ">> $a already enabled"
  fi
  PLAN_ON="$PLAN_ON$a "
}

# Init scripts parked by the old remove-cloud.sh --vpn move to disabled-vpn/ (not on restore: they go back to init.d)
if [ "$ACTION" = remove ]; then
  for a in $ALL_APPS; do
    if [ -f "$OLD_DIS/S99$a" ]; then
      echo ">> Moving S99$a from disabled-cloud/ to disabled-vpn/"
      run "mkdir -p $DIS && mv $OLD_DIS/S99$a $DIS/"
    fi
  done
fi

for a in $APPS; do
  if [ "$ACTION" = remove ]; then remove_app "$a"; else restore_app "$a"; fi
done
[ "$DRY" = 1 ] || rmdir "$DIS" 2>/dev/null

# ---- Web GUI: follow what is now disabled (including apps removed by earlier runs)
echo ">> --- Web GUI"
ANY=0; ALL_OFF=1
for a in $ALL_APPS; do in_firmware "$a" || continue; ANY=1; is_off "$a" || ALL_OFF=0; done
if [ "$ANY" = 0 ]; then
  echo "   (no VPN apps in this firmware)"
elif [ "$ALL_OFF" = 1 ]; then
  hide_comp headerAppsCenter "Apps Center (every VPN app is removed)"
  for a in $ALL_APPS; do unhide_comp "${a}Control" "$a card"; done
else
  unhide_comp headerAppsCenter "Apps Center"
  for a in $ALL_APPS; do
    if in_firmware "$a" && is_off "$a"; then hide_comp "${a}Control" "$a card"; else unhide_comp "${a}Control" "$a card"; fi
  done
fi
[ "${GUI_CHANGED:-0}" = 1 ] || echo ">> GUI already matches"
if [ "${GUI_CHANGED:-0}" = 1 ]; then
  echo ">> Reloading web server"
  run "$INITD/S99kvmd-nginx restart >/dev/null 2>&1"
fi

# ---- Verify
if [ "$DRY" = 0 ]; then
  sleep 2
  echo ">> Verification"
  for a in $ALL_APPS; do
    in_firmware "$a" || continue
    if [ -f "$INITD/S99$a" ]; then st="enabled"; else st="removed"; fi
    pgrep -x "$(app_proc "$a")" >/dev/null 2>&1 && run_st=", running" || run_st=""
    [ "$st" = removed ] && [ -n "$run_st" ] && run_st=", STILL RUNNING"
    echo "   $a: $st$run_st"
  done
  f=$(comp_file headerAppsCenter)
  if [ -n "$f" ]; then
    if comp_hidden headerAppsCenter "$f"; then echo "   Apps Center: hidden"
    else
      line="   Apps Center: shown, cards:"
      for a in $ALL_APPS; do
        g=$(comp_file "${a}Control"); [ -n "$g" ] || continue
        comp_hidden "${a}Control" "$g" && line="$line $a=hidden" || line="$line $a=shown"
      done
      echo "$line"
    fi
  fi
  code=$(http_code)
  case "$code" in 200|301|302|401) echo "   Web UI responding (HTTP $code)";; *) echo "   WARNING: web UI returned HTTP $code";; esac
fi

echo ">> Done. Reload the web GUI to see GUI changes."
REMOTE
