#!/usr/bin/env bash
# GL.iNet Comet KVM with touchscreen (RMQ1): build a modified firmware image (.swu) from the official one,
# with the same changes as glinet-rmq1-remove-cloud.sh, glinet-rmq1-add-keyboard-button.sh and
# glinet-rmq1-hide-screen-cloud.sh already applied. Runs in Docker (firmware-build/), touches no device.
#
# Usage: ./scripts/glinet-rmq1-build-firmware.sh [--version X.Y.Z] [--swu firmware-build/dl/<file>.swu]
#                                        [--vpn] [--keep-tailscale|--keep-zerotier|--keep-netbird ...]
#                                        [--no-keyboard] [--no-screen]
#   Last tested: firmware V1.8.7 release1, 2026-12-06 (built and verified; not flashed). See README.md.
#
#   --version      firmware version to fetch (default: newest RELEASE from GL.iNet's firmware API)
#   --swu          use a .swu already in firmware-build/dl/ instead of downloading
#   --vpn          also disable Tailscale/ZeroTier/NetBird and hide the web Apps Center
#   --keep-tailscale / --keep-zerotier / --keep-netbird
#                  with --vpn (implied): keep that app; only the removed apps' cards are hidden
#   --no-keyboard  skip the "Display Keyboard" button and toolbar shortcuts
#   --no-screen    skip the touchscreen patch (it only fits V1.8.7's gl_kvm_gui; the build refuses otherwise)
#
# Output: firmware-build/out/<official name>-custom[-vpn].swu (+ .sha256). Install it from the KVM's web UI
# (System > Upgrade > local upload). Only the rootfs volume and sha256sums.txt differ from the official
# package; bootloader, kernel, dtb and recovery are the signed originals.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$(dirname "$SELF")/.."   # repo root: firmware-build/ lives there
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { sed -n '2,23p' "$SELF" | sed 's/^# \{0,1\}//'; exit 0; }

ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --swu)   # map a host path inside firmware-build/dl/ to the container's /dl
      f=$(cd "$(dirname "${2:?--swu needs a file}")" && pwd)/$(basename "$2")
      [[ "$f" == "$PWD/firmware-build/dl/"* ]] || { echo "!! --swu file must be in firmware-build/dl/" >&2; exit 1; }
      ARGS+=(--swu "/dl/${f#"$PWD/firmware-build/dl/"}"); shift ;;
    --version) ARGS+=(--version "${2:?}"); shift ;;
    --vpn|--keep-tailscale|--keep-zerotier|--keep-netbird|--no-keyboard|--no-screen) ARGS+=("$1") ;;
    *) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
  esac
  shift
done

command -v docker >/dev/null || { echo "!! docker not found" >&2; exit 1; }
mkdir -p firmware-build/dl firmware-build/out
docker compose -f firmware-build/docker-compose.yml build -q
exec docker compose -f firmware-build/docker-compose.yml run --rm build ${ARGS[@]+"${ARGS[@]}"}
