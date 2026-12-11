#!/usr/bin/env bash
# GL.iNet Mudi 7 (GL-E5800): remove cloud services (GoodCloud / AstroWarp / rtty / s2s / p2p)
# and the "Cloud Services" menu from the web GUI. VPN servers/clients: glinet-mudi7-remove-vpn.sh.
#
# Usage: ./scripts/glinet-mudi7-remove-cloud.sh [<router-ip>] [--dry-run]
#   The IP defaults to MUDI7_IP from .env.
#   Last tested: firmware 4.10.4 (OpenWrt 23.05.4), 2026-12-11 (dry run). See README.md.
#
# Connects as root over SSH. Configs are backed up to /root/cloud-backup-<date>.tgz
# on the router before anything is removed. A firmware upgrade or reset restores
# the packages, so run it again after one.

set -euo pipefail

# Device IP: first argument if given, else $MUDI7_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] [--dry-run]  (default ip: MUDI7_IP from .env)" >&2; }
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

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done

echo ">> Connecting to root@$IP (dry run: $DRY_RUN)"

ssh -o ConnectTimeout=10 "root@$IP" "DRY_RUN=$DRY_RUN sh -s" <<'REMOTE'
set -u

# Known cloud-related packages across GL.iNet 4.x firmware.
CANDIDATES="
gl-sdk4-cloud gl-cloud gl-sdk4-ui-cloud gl-sdk4-ui-goodcloud gl-sdk4-ui-account
aw-s2s gl-sdk4-mpifd gl-sdk4-s2s
gl-sdk4-rtty rtty-openssl rtty-mbedtls rtty-wolfssl rtty-nossl
gl-sdk4-p2p-daemon
"
SERVICES="gl_cloud cloud rtty gl_s2s mptun mpifd"
CONFIGS="/etc/config/gl-cloud /etc/config/rtty /etc/config/mptun /etc/config/gl_s2s /etc/mptun /etc/dnsmasq.conf.mptun"

run() { if [ "$DRY_RUN" = 1 ]; then echo "   [dry-run] $*"; else eval "$@"; fi; }

echo ">> Firmware: $(cat /etc/glversion 2>/dev/null || echo unknown)  Model: $(cat /tmp/sysinfo/model 2>/dev/null || echo unknown)"

INSTALLED=$(opkg list-installed | cut -d' ' -f1)
is_installed() { echo "$INSTALLED" | grep -qx "$1"; }

TO_REMOVE=""
for p in $CANDIDATES; do
  is_installed "$p" && TO_REMOVE="$TO_REMOVE $p"
done

# Also catch any other GUI menu entry under the "cloud" parent, and remove the package that owns it.
for f in /usr/share/oui/menu.d/*.json; do
  [ -f "$f" ] || continue
  if grep -qE '"parent"[[:space:]]*:[[:space:]]*"cloud"' "$f"; then
    owner=$(grep -lx "$f" /usr/lib/opkg/info/*.list 2>/dev/null | head -n1 | xargs -r basename | sed 's/\.list$//')
    if [ -n "$owner" ]; then
      case " $TO_REMOVE " in *" $owner "*) ;; *) TO_REMOVE="$TO_REMOVE $owner";; esac
    else
      echo ">> Orphan cloud menu file (no owning package): $f"
      ORPHAN_MENUS="${ORPHAN_MENUS:-} $f"
    fi
  fi
done

if [ -z "$TO_REMOVE" ] && [ -z "${ORPHAN_MENUS:-}" ]; then
  echo ">> No cloud packages or GUI entries found. Nothing to do."
  exit 0
fi

echo ">> Will remove:${TO_REMOVE:- (none)}"

# Back up configs
BACKUP="/root/cloud-backup-$(date +%Y%m%d-%H%M%S).tgz"
EXISTING=""
for c in $CONFIGS; do [ -e "$c" ] && EXISTING="$EXISTING $c"; done
if [ -n "$EXISTING" ]; then
  echo ">> Backing up configs to $BACKUP"
  run "tar czf $BACKUP $EXISTING 2>/dev/null"
fi

# Stop and disable services
for s in $SERVICES; do
  if [ -x "/etc/init.d/$s" ]; then
    echo ">> Stopping/disabling $s"
    run "/etc/init.d/$s stop >/dev/null 2>&1; /etc/init.d/$s disable >/dev/null 2>&1"
  fi
done
run "killall gl-p2p-daemon rtty >/dev/null 2>&1 || true"

# Remove packages
if [ -n "$TO_REMOVE" ]; then
  echo ">> Removing packages"
  run "opkg remove $TO_REMOVE 2>&1 | grep -v 'ubus call service delete'"
fi

# Remove orphan menu files and leftover configs
[ -n "${ORPHAN_MENUS:-}" ] && run "rm -f $ORPHAN_MENUS"
echo ">> Removing leftover configs"
run "rm -rf $CONFIGS"

# GL's gl_timer builds the crontab from COPIES in /tmp/gl_crontabs/crontabs.d, so a removed package's
# cron job keeps running until reboot. Remove known cloud job copies by name (gl_timer also generates
# jobs that exist only in /tmp, e.g. reboot/led, so never delete /tmp copies wholesale).
for j in aw_arp_scan; do
  if [ -e /tmp/gl_crontabs/crontabs.d/$j ] && [ ! -e /etc/gl_crontabs/crontabs.d/$j ]; then
    echo ">> Removing leftover cron job copy: $j"
    run "rm -f /tmp/gl_crontabs/crontabs.d/$j && /etc/init.d/gl_timer restart >/dev/null 2>&1"
  fi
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
  LEFT=""
  INSTALLED=$(opkg list-installed | cut -d' ' -f1)
  for p in $TO_REMOVE; do is_installed "$p" && LEFT="$LEFT $p"; done
  [ -n "$LEFT" ] && echo "   STILL INSTALLED:$LEFT" || echo "   All targeted packages removed"
  grep -lE '"parent"[[:space:]]*:[[:space:]]*"cloud"' /usr/share/oui/menu.d/*.json 2>/dev/null \
    && echo "   ^ cloud menu entries still present" || echo "   No cloud menu entries in GUI"
  if wget -qO /dev/null --no-check-certificate https://127.0.0.1/ 2>/dev/null; then
    echo "   Web UI responding"
  else
    echo "   WARNING: web UI not responding on https://127.0.0.1/"
  fi
fi

echo ">> Done. Hard-refresh the browser (Cmd+Shift+R) if the Cloud menu is still visible."
REMOTE
