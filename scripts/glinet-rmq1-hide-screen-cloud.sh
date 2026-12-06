#!/usr/bin/env bash
# GL.iNet Comet KVM with touchscreen (RMQ1): hide the Cloud controls on the built-in touchscreen
# (home-screen cloud icon, Settings menu "Cloud" tile) and make the Cloud page's "Cloud Service"
# switch do nothing, by binary-patching /usr/sbin/gl_kvm_gui.
#
# Usage: ./scripts/glinet-rmq1-hide-screen-cloud.sh [<kvm-ip>] [--dry-run | --restore]
#   The IP defaults to RMQ1_IP from .env.
#   Last tested: firmware V1.8.7 release1, 2026-12-06. See README.md.
#
#   --dry-run   show what would be done, change nothing
#   --restore   put the original gl_kvm_gui back
#
# Notes:
# - The patch is four 4-byte changes, built for one exact binary (firmware V1.8.7 release1,
#   sha256 cf524a53...79bcd4f). On any other binary the script refuses and changes nothing.
#   The patch itself is rmq1-screen/gl_kvm_gui_patch.py; the analysis is in rmq1-screen/README.md.
# - The original is backed up once to /userdata/screen-cloud-backup/ and the screen app
#   (S39gl-kvm-gui) is restarted. The web UI and kvmd are not touched.
# - Use together with glinet-rmq1-remove-cloud.sh (which stops cloud from running at all).
# - A firmware upgrade restores the original binary; re-run afterwards (it will refuse if the
#   new firmware ships a different gl_kvm_gui, and the patch has to be redone for it).

set -euo pipefail

# Device IP: first argument if given, else $RMQ1_IP from the environment, else from .env next to
# the repo root. No IP is hardcoded here.
usage() { echo "Usage: $0 [<ip>] [--dry-run | --restore]  (default ip: RMQ1_IP from .env)" >&2; }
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
for arg in "$@"; do
  case "$arg" in
    --dry-run) MODE="dry-run" ;;
    --restore) MODE="restore" ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done

echo ">> Connecting to root@$IP (mode: $MODE)"

PATCH_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/rmq1-screen/gl_kvm_gui_patch.py"
[[ -f "$PATCH_PY" ]] || { echo "!! $PATCH_PY not found" >&2; exit 1; }

# The remote shell gets the patcher as a heredoc, followed by the body below.
{ printf "cat > /tmp/glscl-patch.py <<'GLSCL_PY_EOF'\n"; cat "$PATCH_PY"; printf 'GLSCL_PY_EOF\n'; cat <<'REMOTE'
set -u

BIN=/usr/sbin/gl_kvm_gui
INIT=/etc/init.d/S39gl-kvm-gui
BACKUP_DIR=/userdata/screen-cloud-backup
BACKUP=$BACKUP_DIR/gl_kvm_gui
NEW=$BIN.glnew
PATCHER=/tmp/glscl-patch.py

run() {
  if [ "$MODE" = "dry-run" ]; then echo "   [dry-run] $*"; else sh -c "$*"; fi
}


restart_gui() {
  run "$INIT restart >/dev/null 2>&1"
  if [ "$MODE" != "dry-run" ]; then
    sleep 3
    if pidof gl_kvm_gui >/dev/null; then echo "   screen app running (pid $(pidof gl_kvm_gui))"
    else echo "!! screen app is NOT running. Check $INIT status; undo with --restore"; fi
  fi
}

STATE=$(python3 "$PATCHER" check "$BIN")
echo "== $BIN: $STATE"

case "$MODE" in
  restore)
    if [ "$STATE" = "clean" ]; then echo "   already original, nothing to do"; rm -f "$PATCHER"; exit 0; fi
    if [ ! -f "$BACKUP" ] || [ "$(python3 "$PATCHER" check "$BACKUP")" != "clean" ]; then
      echo "!! no valid backup at $BACKUP; reinstall the firmware to get the original back"; rm -f "$PATCHER"; exit 1
    fi
    run "cat '$BACKUP' > '$NEW' && chmod 755 '$NEW' && mv -f '$NEW' '$BIN'"
    restart_gui
    ;;
  *)
    if [ "$STATE" = "patched" ]; then echo "   already patched, nothing to do"; rm -f "$PATCHER"; exit 0; fi
    if [ "$STATE" != "clean" ]; then
      echo "!! $BIN is not the V1.8.7 binary this patch was made for; nothing changed"; rm -f "$PATCHER"; exit 1
    fi
    echo "== Backup"
    if [ -f "$BACKUP" ]; then echo "   $BACKUP exists, kept"
    else run "mkdir -p '$BACKUP_DIR' && cat '$BIN' > '$BACKUP'"; fi
    echo "== Patch"
    python3 "$PATCHER" apply "$BIN" /tmp/glscl-new || { rm -f "$PATCHER"; exit 1; }
    run "cat /tmp/glscl-new > '$NEW' && chmod 755 '$NEW' && mv -f '$NEW' '$BIN'"
    rm -f /tmp/glscl-new
    echo "== Restart screen app"
    restart_gui
    ;;
esac

if [ "$MODE" != "dry-run" ]; then
  echo "== Verify"
  echo "   $BIN: $(python3 "$PATCHER" check "$BIN")"
fi
rm -f "$PATCHER"
REMOTE
} | ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "MODE=$MODE sh -s"
