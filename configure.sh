#!/usr/bin/env bash
# Interactive entry point: pick a device, tick what you want, and this runs the matching scripts.
#
# Usage: ./configure.sh
#   Keys: Up/Down (or k/j) move, Space (or 1-9) toggles, Enter continues, q quits.
#
# It only builds and runs the commands of the scripts/glinet-*.sh scripts (shown before anything
# runs), so everything they document applies: device IPs come from .env, --dry-run previews, --restore undoes.
# Works with the bash 3.2 that ships with macOS.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

if [ ! -t 0 ] || [ ! -t 1 ]; then
  echo "configure.sh is interactive; run it in a terminal, or call the scripts/glinet-*.sh scripts directly." >&2
  exit 1
fi

B=$'\033[1m' D=$'\033[2m' G=$'\033[32m' Y=$'\033[33m' C=$'\033[36m' R=$'\033[0m'
cleanup() { tput cnorm 2>/dev/null; stty echo 2>/dev/null; }
trap cleanup EXIT
trap 'cleanup; echo; exit 130' INT

quit() { cleanup; printf '\n%s\n' "No changes were made."; exit 0; }

read_key() {   # sets KEY to: up down space enter q or the character
  local k rest
  IFS= read -rsn1 k
  case "$k" in
    $'\033') IFS= read -rsn2 -t 1 rest || true
             case "$rest" in '[A'|'OA') KEY=up ;; '[B'|'OB') KEY=down ;; *) KEY=other ;; esac ;;
    ' ') KEY=space ;;
    '') KEY=enter ;;
    k) KEY=up ;; j) KEY=down ;;
    *) KEY="$k" ;;
  esac
}

header() {
  printf '\033[H\033[J'
  printf '%s\n' "${B}GL.iNet scripts${R}${D} - configure${R}"
  [ -n "${CRUMB:-}" ] && printf '%s\n' "${D}$CRUMB${R}"
  echo
}

# menu "question" item...        -> MENU (index of the chosen item)
menu() {
  local q=$1; shift
  local items=("$@") cur=0 i n=$#
  tput civis 2>/dev/null
  while :; do
    header
    printf '%s\n%s\n\n' "${B}$q${R}" "${D}Up/Down to move, Enter to choose, q to quit${R}"
    for ((i = 0; i < n; i++)); do
      if [ $i -eq $cur ]; then printf '  %s\n' "${C}> ${items[$i]}${R}"; else printf '    %s\n' "${items[$i]}"; fi
    done
    read_key
    case "$KEY" in
      up) cur=$(( (cur + n - 1) % n )) ;;
      down) cur=$(( (cur + 1) % n )) ;;
      enter) break ;;
      q) quit ;;
      [1-9]) [ "$KEY" -le "$n" ] && { cur=$((KEY - 1)); break; } ;;
    esac
  done
  tput cnorm 2>/dev/null
  MENU=$cur
}

# checklist "question" -- uses arrays CL_LABEL, CL_ON (0/1), CL_NOTE (help text per item, may be empty)
checklist() {
  local q=$1 cur=0 i n=${#CL_LABEL[@]} box
  tput civis 2>/dev/null
  while :; do
    header
    printf '%s\n%s\n\n' "${B}$q${R}" "${D}Up/Down to move, Space to tick/untick, Enter to continue, q to quit${R}"
    for ((i = 0; i < n; i++)); do
      if [ "${CL_ON[$i]}" = 1 ]; then box="${G}[x]${R}"; else box="[ ]"; fi
      if [ $i -eq $cur ]; then printf '  %s %s %s\n' "${C}>${R}" "$box" "${C}${CL_LABEL[$i]}${R}"
      else printf '    %s %s\n' "$box" "${CL_LABEL[$i]}"; fi
    done
    [ -n "${CL_NOTE[$cur]}" ] && printf '\n%s\n' "${D}${CL_NOTE[$cur]}${R}"
    read_key
    case "$KEY" in
      up) cur=$(( (cur + n - 1) % n )) ;;
      down) cur=$(( (cur + 1) % n )) ;;
      space) CL_ON[$cur]=$(( 1 - CL_ON[$cur] )) ;;
      [1-9]) [ "$KEY" -le "$n" ] && { cur=$((KEY - 1)); CL_ON[$cur]=$(( 1 - CL_ON[$cur] )); } ;;
      enter) break ;;
      q) quit ;;
    esac
  done
  tput cnorm 2>/dev/null
}

ask() {   # ask "prompt" "default" -> ANSWER
  local a
  printf '%s' "$1${2:+ [$2]}: "
  IFS= read -r a
  ANSWER="${a:-$2}"
}

yesno() { # yesno "question" (default yes) -> 0 = yes
  local a
  printf '%s' "$1 [Y/n] "; IFS= read -r a
  case "$a" in [nN]*) return 1 ;; *) return 0 ;; esac
}

env_ip() {   # read $1 (e.g. RMQ1_IP) from .env without executing it
  local var=$1 line val=""
  [ -f .env ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in "$var="*|"export $var="*) ;; *) continue ;; esac
    val="${line#*=}"; val="${val%%[[:space:]]#*}"; val="${val%"${val##*[![:space:]]}"}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
  done < .env
  printf '%s' "$val"
}

# ------------------------------------------------------------------ 1. device
CRUMB=""
menu "Which device?" \
  "Mudi 7 (GL-E5800) travel router" \
  "Comet PoE KVM (GL-RM4PE)" \
  "Comet KVM with touchscreen (RMQ1)"
case $MENU in
  0) DEV=mudi7; DEVNAME="Mudi 7"; IPVAR=MUDI7_IP ;;
  1) DEV=rm4pe; DEVNAME="Comet RM4PE"; IPVAR=RM4PE_IP ;;
  2) DEV=rmq1; DEVNAME="Comet RMQ1"; IPVAR=RMQ1_IP ;;
esac
CRUMB="$DEVNAME"

# ------------------------------------------------------------------ 2. action
case $DEV in
  mudi7) ACTION=apply ;;
  rm4pe) menu "What do you want to do?" "Change the device (over SSH)" "Undo earlier changes on the device"
         ACTIONS=(apply restore); ACTION=${ACTIONS[$MENU]} ;;
  rmq1)  menu "What do you want to do?" "Change the device (over SSH)" "Build a modified firmware image (Docker, no device needed)" "Undo earlier changes on the device"
         ACTIONS=(apply build restore); ACTION=${ACTIONS[$MENU]} ;;
esac
case $ACTION in apply) CRUMB="$CRUMB > change device" ;; build) CRUMB="$CRUMB > build firmware" ;; restore) CRUMB="$CRUMB > undo" ;; esac

# ------------------------------------------------------------------ 3. what
CMDS=()   # each entry: one command line, built with printf %q
add() { local s="" a; for a in "$@"; do s="$s $(printf '%q' "$a")"; done; CMDS+=("${s# }"); }

N_CLOUD="Disables GoodCloud / AstroWarp / rtty and hides the Cloud button or page in the web UI."
N_KB="Adds a 'Display Keyboard' button to the web UI header and your saved shortcuts to the keyboard toolbar."
N_SCREEN="Hides the Cloud icon and the Settings Cloud tile on the KVM's own screen (firmware V1.8.7 only)."
N_VPN="Disables this VPN app and hides its card in the Apps Center (all ticked: the whole Apps Center). Unticked apps are left as they are."

app_label() { case $1 in tailscale) echo Tailscale ;; zerotier) echo ZeroTier ;; netbird) echo NetBird ;;
  openvpn-server) echo "OpenVPN server" ;; wireguard-server) echo "WireGuard server" ;;
  openvpn-client) echo "OpenVPN client" ;; wireguard-client) echo "WireGuard client" ;; esac; }

case "$DEV:$ACTION" in
  mudi7:apply)
    VPN_ALL="openvpn-server wireguard-server openvpn-client wireguard-client tailscale"
    CL_LABEL=("Remove GL.iNet cloud services (GoodCloud, AstroWarp ...)"); CL_ON=(1)
    CL_NOTE=("Removes the cloud packages and the Cloud Services menu (opkg). VPNs are handled by the items below.")
    for a in $VPN_ALL; do
      CL_LABEL+=("Remove $(app_label $a)"); CL_ON+=(0)
      CL_NOTE+=("Uninstalls it with opkg, with its web page; configs are backed up on the router first. Unticked ones stay.")
    done
    checklist "What should be removed from the Mudi 7?"
    [ "${CL_ON[0]}" = 1 ] && add ./scripts/glinet-mudi7-remove-cloud.sh @IP@
    i=1; F=()
    for a in $VPN_ALL; do [ "${CL_ON[$i]}" = 1 ] && F+=("--$a"); i=$((i + 1)); done
    [ ${#F[@]} -gt 0 ] && add ./scripts/glinet-mudi7-remove-vpn.sh @IP@ "${F[@]}"
    ;;

  rm4pe:apply|rmq1:apply|rmq1:build)
    if [ $DEV = rm4pe ] || [ $ACTION = build ]; then VPN_ALL="tailscale zerotier netbird"; else VPN_ALL="tailscale zerotier"; fi
    CL_LABEL=(); CL_ON=(); CL_NOTE=()
    if [ $ACTION = build ]; then
      CL_LABEL+=("Remove GL.iNet cloud services (always included in a build)"); CL_ON+=(1); CL_NOTE+=("$N_CLOUD")
    else
      CL_LABEL+=("Remove GL.iNet cloud services"); CL_ON+=(1); CL_NOTE+=("$N_CLOUD")
    fi
    for a in $VPN_ALL; do CL_LABEL+=("Remove $(app_label $a)"); CL_ON+=(0); CL_NOTE+=("$N_VPN"); done
    CL_LABEL+=("Add the Display Keyboard button + toolbar shortcuts"); CL_ON+=(1); CL_NOTE+=("$N_KB")
    if [ $DEV = rmq1 ]; then CL_LABEL+=("Hide Cloud on the touchscreen"); CL_ON+=(1); CL_NOTE+=("$N_SCREEN"); fi
    checklist "What should be $( [ $ACTION = build ] && echo "built into the firmware" || echo "changed on the $DEVNAME" )?"
    [ $ACTION = build ] && CL_ON[0]=1
    i=1; VPNF=()
    for a in $VPN_ALL; do [ "${CL_ON[$i]}" = 1 ] && VPNF+=("--$a"); i=$((i + 1)); done
    KB=${CL_ON[$i]}; SCREEN=${CL_ON[$((i + 1))]:-0}
    if [ $ACTION = build ]; then
      printf '\n'
      ask "Firmware version (Enter = newest release)" ""
      VER=$ANSWER
      F=(./scripts/glinet-rmq1-build-firmware.sh)
      [ -n "$VER" ] && F+=(--version "$VER")
      F+=(${VPNF[@]+"${VPNF[@]}"})
      [ "$KB" = 1 ] || F+=(--no-keyboard)
      [ "$SCREEN" = 1 ] || F+=(--no-screen)
      add "${F[@]}"
    else
      [ "${CL_ON[0]}" = 1 ] && add ./scripts/glinet-$DEV-remove-cloud.sh @IP@
      [ ${#VPNF[@]} -gt 0 ] && add ./scripts/glinet-$DEV-remove-vpn.sh @IP@ "${VPNF[@]}"
      [ "$KB" = 1 ] && add ./scripts/glinet-$DEV-add-keyboard-button.sh @IP@
      [ "$SCREEN" = 1 ] && add ./scripts/glinet-rmq1-hide-screen-cloud.sh @IP@
    fi
    ;;

  rm4pe:restore|rmq1:restore)
    if [ $DEV = rm4pe ]; then VPN_ALL="tailscale zerotier netbird"; else VPN_ALL="tailscale zerotier"; fi
    CL_LABEL=("Cloud services (turn back on, show the web Cloud button/page again)"); CL_ON=(0)
    CL_NOTE=("Runs glinet-$DEV-remove-cloud.sh --restore. Cloud starts again after a reboot, if enabled.")
    for a in $VPN_ALL; do
      CL_LABEL+=("$(app_label $a) (turn back on, show it in the Apps Center)"); CL_ON+=(0)
      CL_NOTE+=("Runs glinet-$DEV-remove-vpn.sh --restore --$a. It only runs if it's switched on in the web UI.")
    done
    CL_LABEL+=("Display Keyboard button + toolbar shortcuts (remove)"); CL_ON+=(0); CL_NOTE+=("Runs glinet-$DEV-add-keyboard-button.sh --restore.")
    if [ $DEV = rmq1 ]; then
      CL_LABEL+=("Touchscreen (put the original screen app back)"); CL_ON+=(0); CL_NOTE+=("Runs glinet-rmq1-hide-screen-cloud.sh --restore.")
    fi
    checklist "What should be undone on the $DEVNAME?"
    [ "${CL_ON[0]}" = 1 ] && add ./scripts/glinet-$DEV-remove-cloud.sh @IP@ --restore
    i=1; F=()
    for a in $VPN_ALL; do [ "${CL_ON[$i]}" = 1 ] && F+=("--$a"); i=$((i + 1)); done
    [ ${#F[@]} -gt 0 ] && add ./scripts/glinet-$DEV-remove-vpn.sh @IP@ --restore "${F[@]}"
    [ "${CL_ON[$i]}" = 1 ] && add ./scripts/glinet-$DEV-add-keyboard-button.sh @IP@ --restore
    [ "${CL_ON[$((i + 1))]:-0}" = 1 ] && add ./scripts/glinet-rmq1-hide-screen-cloud.sh @IP@ --restore
    ;;
esac

header
if [ ${#CMDS[@]} -eq 0 ]; then echo "Nothing ticked."; quit; fi

# ------------------------------------------------------------------ 4. device address
if [ $ACTION != build ]; then
  DEF=$(env_ip "$IPVAR")
  while :; do
    ask "${B}$DEVNAME address${R} (IP or SSH host)" "$DEF"
    IP=$ANSWER
    case "$IP" in ''|*[!A-Za-z0-9._:-]*|-*) echo "${Y}Enter an IP address or host name.${R}" ;; *) break ;; esac
  done
  if [ "$IP" != "$(env_ip "$IPVAR")" ] && [ -f .env ] && grep -q "^$IPVAR=" .env; then
    if yesno "Save $IP as $IPVAR in .env for next time?"; then
      sed -i.bak "s|^$IPVAR=[^ #]*|$IPVAR=$IP|" .env && rm -f .env.bak
    fi
  fi
  QIP=$(printf '%q' "$IP")
  for i in "${!CMDS[@]}"; do CMDS[$i]="${CMDS[$i]/@IP@/$QIP}"; done
fi

# ------------------------------------------------------------------ 5. confirm and run
header
echo "${B}These commands will run:${R}"
for c in "${CMDS[@]}"; do echo "  ${C}$c${R}"; done
echo
if [ $ACTION = apply ]; then
  menu "How?" "Preview first (dry run), then ask before changing anything" "Apply now" "Only preview (dry run)" "Cancel"
  HOW=$MENU
elif [ $ACTION = build ]; then
  menu "Start the build?" "Build" "Cancel"; [ $MENU = 0 ] && HOW=1 || HOW=3
else
  menu "Undo these changes on the $DEVNAME?" "Undo now" "Cancel"; [ $MENU = 0 ] && HOW=1 || HOW=3
fi
[ $HOW = 3 ] && quit
header

run_all() {   # $1 = extra flag (--dry-run or empty)
  local c rc=0
  for c in "${CMDS[@]}"; do
    echo "${B}\$ $c${1:+ $1}${R}"
    eval "$c${1:+ $1}" || { rc=$?; echo "${Y}!! exited with $rc${R}"; }
    echo
  done
  return $rc
}

if [ $HOW = 0 ] || [ $HOW = 2 ]; then
  run_all --dry-run; prc=$?
  [ $HOW = 2 ] && exit $prc
  [ $prc = 0 ] || echo "${Y}The preview reported a problem (see above).${R}"
  yesno "Apply these changes to the $DEVNAME now?" || quit
  echo
fi
run_all ""
rc=$?
[ $rc = 0 ] && echo "${G}Done.${R}" || echo "${Y}Finished with errors (see above).${R}"
exit $rc
