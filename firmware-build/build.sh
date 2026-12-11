#!/usr/bin/env bash
# Runs inside the container (see docker-compose.yml); start it via ../scripts/glinet-rmq1-build-firmware.sh.
# Downloads the official RMQ1 firmware, applies the same changes as the device scripts and repacks it:
#   glinet-rmq1-remove-cloud.sh        cloud services disabled, web Cloud button hidden
#   glinet-rmq1-remove-vpn.sh          only the VPN apps named (--tailscale, --zerotier, --netbird, --all-vpn)
#   glinet-rmq1-add-keyboard-button.sh "Display Keyboard" button + toolbar shortcuts
#   glinet-rmq1-hide-screen-cloud.sh   touchscreen Cloud icon/tile hidden, Cloud page switch inert
# One copy of each patch: the keyboard patcher is read out of its script, the touchscreen one is
# rmq1-screen/gl_kvm_gui_patch.py (shared with the device script).
set -euo pipefail

REPO=/repo
FB=$REPO/firmware-build
DL=/dl
OUT=/out
W=/work
API='https://firmware-api.gl-inet.com/cloud-api/kvm?model=RMQ1&type=stable'

VERSION="" SWU="" VPN="" KEYBOARD=1 SCREEN=1
usage() {
  cat >&2 <<'EOF'
Usage: build.sh [--version X.Y.Z] [--swu /dl/<file>.swu] [--tailscale] [--zerotier] [--netbird] [--all-vpn]
                [--no-keyboard] [--no-screen]
  --version   firmware version to fetch (default: newest RELEASE from GL.iNet's firmware API)
  --swu       use an already downloaded .swu (must be inside firmware-build/dl/) instead of fetching
  --tailscale / --zerotier / --netbird
              also disable that VPN app and hide its card in the web Apps Center (combine as you like)
  --all-vpn   all of them; the whole Apps Center is hidden
  --no-keyboard  skip the "Display Keyboard" button / toolbar shortcuts
  --no-screen    skip the touchscreen binary patch (needed for firmware other than V1.8.7)
EOF
}
while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:?}"; shift ;;
    --swu) SWU="${2:?}"; shift ;;
    --tailscale|--zerotier|--netbird) case " $VPN " in *" ${1#--} "*) ;; *) VPN="$VPN ${1#--}" ;; esac ;;
    --all-vpn) VPN="tailscale zerotier netbird" ;;
    --vpn|--keep-*) echo "$1 was replaced: name the VPN apps to remove (--tailscale, --zerotier, --netbird) or --all-vpn" >&2; exit 1 ;;
    --no-keyboard) KEYBOARD=0 ;;
    --no-screen) SCREEN=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

say() { echo ">> $*"; }
die() { echo "!! $*" >&2; exit 1; }
patcher_from() {  # extract the embedded python patcher (cat > "$PATCHER" <<'PY' ... PY) from a script
  sed -n "/^cat > \"\$PATCHER\" <<'PY'\$/,/^PY\$/p" "$1" | sed '1d;$d' > "$2"
  [ -s "$2" ] || die "could not extract the patcher from $1"
}

rm -rf "${W:?}"/* 2>/dev/null || true
mkdir -p "$DL" "$OUT" "$W"

# ---------------------------------------------------------------- 1. get the official firmware
if [ -n "$SWU" ]; then
  [ -f "$SWU" ] || die "$SWU not found (put it in firmware-build/dl/ and pass /dl/<name>)"
  SRC="$SWU"; NAME=$(basename "$SWU")
  say "Using local firmware $NAME (no checksum from GL.iNet to compare against)"
else
  say "Asking GL.iNet's firmware API for ${VERSION:-the newest release}"
  curl -fsS --retry 3 "$API" > "$W/api.json"
  read -r NAME URL SHA < <(python3 -I - "$W/api.json" "$VERSION" <<'PY'
import json, sys
info = json.load(open(sys.argv[1]))["info"]
want = sys.argv[2]
rel = [i for i in info if (i["version"] == want if want else i.get("stage") == "RELEASE")]
if not rel: sys.exit("no %s firmware in the API answer (have: %s)" % (want or "RELEASE", ", ".join(i["version"] + "/" + i["stage"] for i in info)))
for d in rel[0]["download"]:
    if d["name"].endswith(".swu") and d["link"].startswith("https://fw.gl-inet.com/"):
        print(d["name"], d["link"], d["sha256"]); break
else: sys.exit("no .swu download for " + rel[0]["version"])
PY
  )
  [[ "$NAME" =~ ^[A-Za-z0-9._-]+\.swu$ ]] || die "unexpected file name from the API: $NAME"
  SRC="$DL/$NAME"
  if [ -f "$SRC" ] && echo "$SHA  $SRC" | sha256sum -c --status; then
    say "Already downloaded: $NAME"
  else
    say "Downloading $URL"
    curl -fL --retry 3 -o "$SRC.part" "$URL"
    echo "$SHA  $SRC.part" | sha256sum -c --status || { rm -f "$SRC.part"; die "SHA-256 mismatch for $NAME"; }
    mv "$SRC.part" "$SRC"
  fi
  say "SHA-256 OK ($SHA)"
fi

# ---------------------------------------------------------------- 2. unpack
say "Unpacking $NAME"
mkdir -p "$W/swu" && bsdtar -xf "$SRC" -C "$W/swu"
mapfile -t MEMBERS < <(bsdtar -tf "$SRC")
[ "${MEMBERS[0]}" = sw-description ] || die "sw-description is not the first archive member"
( cd "$W/swu" && sha256sum -c --quiet sha256sums.txt ) || die "official package fails its own sha256sums.txt"
[ -f "$W/swu/rootfs_soc_opt.ubi" ] || die "no rootfs_soc_opt.ubi in the package"

python3 -I "$FB/ubi_rootfs.py" selftest "$W/swu/rootfs_soc_opt.ubi"
python3 -I "$FB/ubi_rootfs.py" extract "$W/swu/rootfs_soc_opt.ubi" "$W/rootfs.sqfs"
unsquashfs -s "$W/rootfs.sqfs" | grep -E 'Compression|Block size|Number of ids' | sed 's/^/   /'
unsquashfs -q -n -d "$W/root" "$W/rootfs.sqfs"
R=$W/root
grep -q '^RK_MODEL=RMQ1$' "$R/etc/version" || die "this is not RMQ1 firmware: $(head -n1 "$R/etc/version")"
FWVER=$(sed -n 's/^RK_VERSION=//p' "$R/etc/version")
say "Firmware: RMQ1 $FWVER"
A=$R/usr/share/kvmd/glweb/assets
cp -a "$A" "$W/assets.orig"

# ---------------------------------------------------------------- 3. cloud and VPN (as glinet-rmq1-remove-cloud.sh / -remove-vpn.sh)
disable_init() { d=$1; shift; for s in "$@"; do   # $1 = disabled-cloud or disabled-vpn
  if [ -f "$R/etc/init.d/$s" ]; then mkdir -p "$R/etc/init.d/$d"; mv "$R/etc/init.d/$s" "$R/etc/init.d/$d/"; echo "   init: $s -> $d/"; fi
done; }
noexec() { for b in "$@"; do [ -f "$R$b" ] && { chmod a-x "$R$b"; echo "   chmod a-x $b"; }; done; true; }
hide_comp() {   # same sed as the device script; $2=optional: skip quietly if the component doesn't exist
  f=$(grep -l "__name:\"$1\",setup(" "$A"/*.js | head -n1 || true)
  if [ -z "$f" ]; then [ -n "${2:-}" ] && { echo "   (no $1 in this firmware)"; return 0; }; die "web component $1 not found"; fi
  sed -i "s#__name:\"$1\",setup(\([a-z]*\)){#&/\*glcl\*/return()=>null;#" "$f"; rm -f "$f.gz"
  grep -q "__name:\"$1\",setup([a-z]*){/\*glcl\*/return()=>null;" "$f" || die "hiding $1 failed"
  echo "   web: $1 hidden ($(basename "$f"))"
}
say "Disabling cloud services"
disable_init disabled-cloud S99gl-cloud S99rtty
noexec /usr/bin/gl-cloud /usr/bin/rtty /usr/bin/gl-p2p-daemon /usr/bin/gl_aw /usr/bin/check_cloud_status.sh /usr/bin/check_rtty_status.sh
echo '{"enable": false, "log_level": "INFO"}' > "$R/etc/glinet/gl-cloud.conf"
hide_comp cloudControl
VPN="${VPN# }"
picked() { case " $VPN " in *" $1 "*) return 0;; esac; return 1; }
app_bin() { case "$1" in tailscale) echo "/usr/bin/tailscale /usr/bin/tailscaled";; zerotier) echo /usr/bin/zerotier-one;; netbird) echo /usr/bin/netbird;; esac; }
IN_FW=""; for a in tailscale zerotier netbird; do [ -f "$R/etc/init.d/S99$a" ] && IN_FW="$IN_FW $a"; done
ALL_VPN_OFF=1; for a in $IN_FW; do picked "$a" || ALL_VPN_OFF=0; done   # every VPN app of this firmware removed?
VPN_DONE=""
if [ -n "$VPN" ]; then
  say "Disabling VPN apps: $VPN (this firmware has:$IN_FW)"
  for a in $VPN; do
    case " $IN_FW " in *" $a "*) ;; *) echo "   ($a is not in this firmware)"; continue ;; esac
    disable_init disabled-vpn "S99$a"
    noexec $(app_bin "$a")
    VPN_DONE="$VPN_DONE $a"
  done
  if [ "$ALL_VPN_OFF" = 1 ]; then
    hide_comp headerAppsCenter
  else
    for a in $VPN_DONE; do hide_comp "${a}Control" optional; done
  fi
fi
VPN_DONE="${VPN_DONE# }"

# ---------------------------------------------------------------- 4. keyboard (as glinet-rmq1-add-keyboard-button.sh)
if [ "$KEYBOARD" = 1 ]; then
  say "Adding the Display Keyboard button and toolbar shortcuts"
  patcher_from "$REPO/scripts/glinet-rmq1-add-keyboard-button.sh" "$W/kb.py"
  python3 -I "$W/kb.py" apply "$A" "$W/kb-out" | sed 's/^/   /'
  for f in "$W/kb-out"/*.js; do cat "$f" > "$A/$(basename "$f")"; rm -f "$A/$(basename "$f").gz"; done
  [ "$(python3 -I "$W/kb.py" check "$A" /dev/null)" = patched ] || die "keyboard patch not complete"
fi

# ---------------------------------------------------------------- 5. touchscreen (as glinet-rmq1-hide-screen-cloud.sh)
if [ "$SCREEN" = 1 ]; then
  say "Patching the touchscreen app"
  cp "$REPO/rmq1-screen/gl_kvm_gui_patch.py" "$W/scr.py"
  st=$(python3 -I "$W/scr.py" check "$R/usr/sbin/gl_kvm_gui")
  [ "$st" = clean ] || die "gl_kvm_gui in $FWVER is not the binary the touchscreen patch was made for ($st). Use --no-screen, or redo the analysis (rmq1-screen/README.md)."
  python3 -I "$W/scr.py" apply "$R/usr/sbin/gl_kvm_gui" "$W/gl_kvm_gui"
  cat "$W/gl_kvm_gui" > "$R/usr/sbin/gl_kvm_gui"
  [ "$(python3 -I "$W/scr.py" check "$R/usr/sbin/gl_kvm_gui")" = patched ] || die "touchscreen patch failed"
fi

# ---------------------------------------------------------------- 6. check the edited JS still parses
say "Syntax-checking changed web files"
for f in "$A"/*.js; do
  n=$(basename "$f")
  cmp -s "$f" "$W/assets.orig/$n" && continue
  cp "$f" "$W/check.mjs" && node --check "$W/check.mjs" || die "$n does not parse after patching"
  echo "   ok $n"
done

cat > "$R/etc/glinet-scripts-build.txt" <<EOF
Modified from the official $NAME (RMQ1 $FWVER) by firmware-build/build.sh
  (https://github.com/maxandcheeses/gl-inet-scripts).
cloud disabled: yes   vpn apps disabled: ${VPN_DONE:-none}   keyboard button: $([ $KEYBOARD = 1 ] && echo yes || echo no)   touchscreen cloud hidden: $([ $SCREEN = 1 ] && echo yes || echo no)
EOF

# ---------------------------------------------------------------- 7. repack: squashfs -> UBI -> swu
say "Building squashfs (zstd 19, 256 KiB blocks, as the original)"
mksquashfs "$R" "$W/rootfs.new.sqfs" -comp zstd -Xcompression-level 19 -b 262144 -all-root -noappend -no-progress -quiet
say "Building UBI image"
python3 -I "$FB/ubi_rootfs.py" replace "$W/swu/rootfs_soc_opt.ubi" "$W/rootfs.new.sqfs" "$W/rootfs_soc_opt.ubi" | sed 's/^/   /'
mv "$W/rootfs_soc_opt.ubi" "$W/swu/rootfs_soc_opt.ubi"

say "Building the update package"
NEWSHA=$(sha256sum "$W/swu/rootfs_soc_opt.ubi" | cut -d' ' -f1)
sed -i -E "s/^[0-9a-f]{64}(  rootfs_soc_opt\.ubi)$/$NEWSHA\1/" "$W/swu/sha256sums.txt"
SUFFIX=custom
if [ -n "$VPN_DONE" ]; then
  if [ "$ALL_VPN_OFF" = 1 ]; then SUFFIX=$SUFFIX-novpn; else for a in $VPN_DONE; do SUFFIX=$SUFFIX-no-$a; done; fi
fi
OUTNAME="${NAME%.swu}-$SUFFIX.swu"
( cd "$W/swu" && printf '%s\n' "${MEMBERS[@]}" | cpio -o -H crc -R 0:0 --quiet ) > "$W/$OUTNAME"

# ---------------------------------------------------------------- 8. verify the result from scratch
say "Verifying $OUTNAME"
mkdir -p "$W/v" && bsdtar -xf "$W/$OUTNAME" -C "$W/v"
[ "$(bsdtar -tf "$W/$OUTNAME" | tr '\n' ' ')" = "$(printf '%s ' "${MEMBERS[@]}")" ] || die "archive member order differs"
( cd "$W/v" && sha256sum -c --quiet sha256sums.txt ) || die "sha256sums.txt check failed"
for m in "${MEMBERS[@]}"; do
  [ "$m" = rootfs_soc_opt.ubi ] || [ "$m" = sha256sums.txt ] || cmp -s "$W/v/$m" "$W/swu/$m" || die "$m changed unexpectedly"
  [ "$m" = rootfs_soc_opt.ubi ] || [ "$m" = sha256sums.txt ] || cmp -s "$W/v/$m" <(bsdtar -xOf "$SRC" "$m") || die "$m differs from the official one"
done
python3 -I "$FB/ubi_rootfs.py" verify "$W/v/rootfs_soc_opt.ubi" "$W/rootfs.new.sqfs" | sed 's/^/   /'
unsquashfs -q -n -d "$W/vr" "$W/rootfs.new.sqfs" etc/init.d etc/version usr/sbin/gl_kvm_gui usr/share/kvmd/glweb/assets >/dev/null
[ ! -e "$W/vr/etc/init.d/S99gl-cloud" ] && [ -e "$W/vr/etc/init.d/disabled-cloud/S99gl-cloud" ] || die "cloud init script not moved in the built image"
grep -q 'cloudControl",setup([a-z]*){/\*glcl\*/' "$W/vr/usr/share/kvmd/glweb/assets"/*.js || die "Cloud button not hidden in the built image"
for a in $IN_FW; do
  if picked "$a"; then [ ! -e "$W/vr/etc/init.d/S99$a" ] && [ -e "$W/vr/etc/init.d/disabled-vpn/S99$a" ] || die "$a still enabled in the built image"
  else [ -e "$W/vr/etc/init.d/S99$a" ] || die "$a should be kept but is disabled"; fi
done
if [ -n "$VPN_DONE" ] && [ "$ALL_VPN_OFF" = 1 ]; then
  grep -q 'headerAppsCenter",setup([a-z]*){/\*glcl\*/' "$W/vr/usr/share/kvmd/glweb/assets"/*.js || die "Apps Center not hidden in the built image"
else
  ! grep -q 'headerAppsCenter",setup([a-z]*){/\*glcl\*/' "$W/vr/usr/share/kvmd/glweb/assets"/*.js || die "Apps Center hidden although VPN apps are kept"
fi
[ "$KEYBOARD" = 0 ] || [ "$(python3 -I "$W/kb.py" check "$W/vr/usr/share/kvmd/glweb/assets" /dev/null)" = patched ] || die "keyboard patch missing in the built image"
[ "$SCREEN" = 0 ] || [ "$(python3 -I "$W/scr.py" check "$W/vr/usr/sbin/gl_kvm_gui")" = patched ] || die "touchscreen patch missing in the built image"
echo "   all checks passed"

mv "$W/$OUTNAME" "$OUT/$OUTNAME"
( cd "$OUT" && sha256sum "$OUTNAME" > "$OUTNAME.sha256" )
say "Done: firmware-build/out/$OUTNAME"
echo "   $(cat "$OUT/$OUTNAME.sha256")"
