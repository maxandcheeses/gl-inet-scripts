#!/usr/bin/env bash
# GL.iNet Comet PoE KVM (GL-RM4PE): add a "Display Keyboard" button to the top menu of the web GUI
# (next to "Toolbox") that shows/hides the on-screen virtual keyboard, and put all saved keyboard
# shortcuts as buttons in the virtual keyboard's toolbar (between Fix/Float and Close).
#
# Usage: ./scripts/glinet-rm4pe-add-keyboard-button.sh [<kvm-ip>] [--dry-run | --restore]
#   The IP defaults to RM4PE_IP from .env.
#   Last tested: firmware V1.10.3 release1, 2026-12-06. See README.md.
#
#   --dry-run   patch a copy in /tmp on the device and report, change nothing
#   --restore   remove the button and shortcuts again (surgical: other GUI patches are kept)
#
# Notes:
# - Patches the minified GUI bundle /usr/share/kvmd/glweb/assets/index-<hash>.js with python3
#   (on the device). Identifiers are captured by regex from the existing Toolbox button and the
#   Settings > Keyboard "Show virtual keyboard" switch, so it does not depend on minified names.
#   The button does exactly what that switch does (fixed keyboard; floating in fullscreen).
# - The toolbar shortcuts are the ones saved in Toolbox > Shortcut (all of them, not just the first
#   four), read live from the same setting, so adding/removing shortcuts there updates the toolbar.
#   They stay on one line; what doesn't fit goes behind a "..." button that opens a panel.
#   A click sends the shortcut exactly like the Toolbox button does.
# - The injected code is wrapped in /*glkb-start*/ ... /*glkb-end*/ (button) and
#   /*glsc-start*/ ... /*glsc-end*/ (shortcuts) markers. Each is applied if missing, and replaced
#   if it is an older version (TAGS in the patcher), so re-running upgrades an existing install.
# - glinet-rm4pe-remove-cloud.sh --restore copies back the pristine bundle and so also removes
#   these patches; re-run this script afterwards. A firmware upgrade also removes it.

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
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

echo ">> Connecting to root@$IP (mode: $MODE)"

ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "MODE=$MODE sh -s" <<'REMOTE'
set -u

WEB_ASSETS=/usr/share/kvmd/glweb/assets
BACKUP_DIR=/userdata/keyboard-button-backup
PATCHER=/tmp/glkb-patch.py

[ -d "$WEB_ASSETS" ] || { echo "!! $WEB_ASSETS not found - is this a GL.iNet Comet KVM?"; exit 1; }
command -v python3 >/dev/null || { echo "!! python3 not found on device"; exit 1; }
BUNDLE=$(ls $WEB_ASSETS/index-*.js 2>/dev/null | head -n1)
[ -n "$BUNDLE" ] || { echo "!! GUI bundle not found in $WEB_ASSETS"; exit 1; }
echo ">> Firmware: $(grep RK_VERSION= /etc/version 2>/dev/null | cut -d= -f2), bundle: $(basename "$BUNDLE")"

cat > "$PATCHER" <<'PY'
import re, sys

# usage: patch.py apply|remove|check <in> <out>
# Two independent patches, each wrapped in its own markers:
#   glkb: "Display Keyboard" button in the header (next to Toolbox)
#   glsc: saved shortcuts as buttons in the virtual keyboard toolbar (between Fix/Float and Close)
mode, src, dst = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src, encoding="utf-8").read()
ID = r"[A-Za-z_$][\w$]*"
PATCHES = ("glkb", "glsc")
# bump a tag when a piece's injected code changes: an older copy on the device is replaced on apply
TAGS = {"glkb": "", "glsc": "/*v3*/"}

def mark(p):
    return "/*%s-start*/" % p, "/*%s-end*/" % p, "__" + p

def has(t, p):
    return mark(p)[0] in t

def current(t, p):
    return (mark(p)[0] + TAGS[p]) in t

def die(msg):
    print("!! " + msg); sys.exit(2)

def save(t):
    open(dst, "w", encoding="utf-8").write(t)

def unpatch(t, p):
    start, end, var = mark(p)
    t = re.sub(re.escape(start) + ".*?" + re.escape(end), "", t, flags=re.S)
    t = re.sub(r"(?<![\w$])%s\(%s\)," % (ID, re.escape(var)), "", t)
    if var in t: die("leftover %s after removal" % var)
    return t

if mode == "check":
    if not any(has(s, p) for p in PATCHES): print("clean")
    elif all(current(s, p) for p in PATCHES): print("patched")
    elif any(has(s, p) and not current(s, p) for p in PATCHES): print("outdated")
    else: print("partial")
    sys.exit(0)

if mode == "remove":
    t = s
    for p in PATCHES:
        t = unpatch(t, p)
    if t == s:
        print("not patched"); sys.exit(0)
    save(t); print("removed"); sys.exit(0)

def patch_button(s):
    start, end, var = mark("glkb")
    # 1. Toolbox button: featureItem component + helpers, and where to insert after it
    m = re.search(
        r'(?<![\w$])(?P<yc>%(i)s)=(?P<yl>%(i)s)\((?P<le>%(i)s)\(\{__name:"headerToolBox",setup\(e\)\{'
        r'const t=%(i)s\(\),\{closeDrawer:a\}=(?P<pe>%(i)s)\((?P<jn>%(i)s)\).*?'
        r'return\(e,a\)=>\((?P<re>%(i)s)\(\),(?P<te>%(i)s)\((?P<mc>%(i)s),\{open:(?P<se>%(i)s)\(t\)'
        r'.*?\[\["__scopeId","data-v-[0-9a-f]+"\]\]\)' % {"i": ID}, s)
    if not m: die("headerToolBox component not found (unsupported firmware build?)")
    g = m.groupdict()

    # 2. keyboard state logic, copied from the Settings > Keyboard "show virtual keyboard" switch
    k = re.search(
        r'__name:"keyboardSettings",setup\(e\)\{const t=(?P<vk>%(i)s)\(\),a=(?P<cfg>%(i)s)\(\),'
        r'[^;]*?o=(?P<usb>%(i)s)\(\),s=(?P<q>%(i)s)\(\{get:\(\)=>o\.enableKeyboard&&t\.virtualKeyboardFixed\|\|'
        r't\.virtualKeyboardFloat,set\(e\)\{e\?a\.state\.fullScreenOn\?t\.setVirtualKeyboardStatus\((?P<si>%(i)s)\.FLOAT\)'
        % {"i": ID}, s)
    if not k: die("keyboardSettings logic not found (unsupported firmware build?)")
    g.update(k.groupdict())

    comp = (
        ',{v}={le}({{__name:"headerVirtualKeyboard",setup(e){{'
        'const t={vk}(),a={cfg}(),o={usb}(),{{closeDrawer:c}}={pe}({jn}),'
        's={q}(()=>o.enableKeyboard&&t.virtualKeyboardFixed||t.virtualKeyboardFloat),'
        'i=()=>{{c(),s.value?t.setVirtualKeyboardStatus({si}.CLOSED):'
        'a.state.fullScreenOn?t.setVirtualKeyboardStatus({si}.FLOAT):t.setVirtualKeyboardStatus({si}.FIXED)}};'
        'return(e,a)=>({re}(),{te}({mc},{{open:s.value,onClick:i,icon:"gl-kvm-keyboard",'
        'title:"Display Keyboard"}},null,8,["open"]))}}}})'
    ).format(v=var, **g)
    t = s[:m.end()] + start + comp + end + s[m.end():]

    # 3. render it right after the Toolbox button in the header (desktop bar + mobile drawer)
    h = re.search(r'__name:"headerFeatures",setup\(.*?(?=__name:")', t, flags=re.S)
    if not h: die("headerFeatures component not found")
    body, n = re.subn(r"(?<![\w$])(%s)\(%s\)," % (ID, re.escape(g["yc"])),
                      lambda x: "%s(%s),%s(%s)," % (x.group(1), g["yc"], x.group(1), var), h.group(0))
    if n != 2: die("expected 2 Toolbox slots in headerFeatures, found %d" % n)
    return t[:h.start()] + body + t[h.end():]

def patch_shortcuts(s):
    start, end, var = mark("glsc")
    # 1. how the Toolbox "Shortcut" box reads and sends the saved shortcuts
    b = re.search(
        r'__name:"shortcutBox",setup\(e\)\{.*?\{value:o,getting:s\}=(?P<ps>%(i)s)\((?P<xn>%(i)s)\.SHORTCUTS\)'
        r'.*?\{title:%(i)s\((?P<ni>%(i)s)\)\(e\)\}.*?void (?P<ns>%(i)s)\.sendShortcutKey\(a\.keys\)'
        % {"i": ID}, s, flags=re.S)
    if not b: die("shortcutBox logic not found (unsupported firmware build?)")
    g = b.groupdict()

    # 2. the virtual keyboard toolbar: [Fix/Float] <default slot> [Close]
    h = re.search(
        r'(?<![\w$])%(i)s=%(i)s\((?P<le>%(i)s)\(\{__name:"virtualKeyboardHeader",.*?'
        r'const d=(?P<me>%(i)s)\("BaseButton"\).*?\[\["__scopeId","data-v-[0-9a-f]+"\]\]\)' % {"i": ID}, s)
    if not h: die("virtualKeyboardHeader component not found (unsupported firmware build?)")
    g.update(h.groupdict())
    hb = h.group(0)
    u = re.search(r'(?<![\w$])(%s)\(d,\{onClick:l\}' % ID, hb)
    if not u: die("Close button not found in virtualKeyboardHeader")
    g["ue"] = u.group(1)

    # 3. Vue ref/onMounted/onUnmounted (from shortcutBox and the drag helper used by the floating keyboard)
    r = re.search(r'__name:"shortcutBox",setup\(e\)\{const t=(?P<ref>%(i)s)\(\),a=(?P=ref)\(\)' % {"i": ID}, s)
    o = re.search(
        r'(?P<om>%(i)s)\(\(\(\)=>\{n\.elementSize=\{width:e\.value\.clientWidth[^;]*?addEventListener\("mousedown",r\)\}\)\),'
        r'(?P<ou>%(i)s)\(\(\(\)=>\{document\.removeEventListener\("mouse' % {"i": ID}, s)
    if not (r and o): die("Vue lifecycle helpers not found (unsupported firmware build?)")
    g.update(r.groupdict()); g.update(o.groupdict())

    # One row of shortcut buttons; the ones that don't fit go behind a "..." button that opens a panel.
    # A hidden copy of all buttons is measured (ResizeObserver) to work out how many fit.
    # Plain vnodes (no blocks/patch flags), so Vue does a full diff and nothing can go stale.
    # mousedown is cancelled so the keyboard keeps focus, and it (plus touchstart) does not
    # bubble to the floating keyboard's drag handle. Clicking outside closes the panel.
    comp = (
        ',@v@=@le@({__name:"vkShortcuts",setup(){'
        'const{value:glL}=@ps@(@xn@.SHORTCUTS),glN=@ref@(999),glO=@ref@(!1),'
        'glS=e=>{e.preventDefault(),e.stopPropagation()},glT=e=>e.stopPropagation(),'
        'glFit=()=>{if(!glR||!glM)return;const k=Array.from(glM.children),cw=glR.clientWidth,g=6,'
        'mw=k.length?k[k.length-1].offsetWidth:0,ws=k.slice(0,-1).map(x=>x.offsetWidth);'
        'if(ws.reduce((a,b)=>a+b+g,-g)<=cw){glN.value=ws.length;return}'
        'let n=0,u=mw;for(;n<ws.length&&u+g+ws[n]<=cw;)u+=g+ws[n],n++;glN.value=n},'
        'glRO=new ResizeObserver(glFit),'
        'glObs=(old,el)=>{old&&glRO.unobserve(old),el&&glRO.observe(el);return el},'
        'glRefR=e=>{e!==glR&&(glR=glObs(glR,e))},glRefM=e=>{e!==glM&&(glM=glObs(glM,e))},'
        'glOut=e=>{glO.value&&glR&&!glR.contains(e.target)&&(glO.value=!1)};'
        'let glR=null,glM=null;'
        '@om@((()=>{document.addEventListener("mousedown",glOut,!0),document.addEventListener("touchstart",glOut,!0)})),'
        '@ou@((()=>{glRO.disconnect(),document.removeEventListener("mousedown",glOut,!0),'
        'document.removeEventListener("touchstart",glOut,!0)}));'
        'return()=>{const B=@me@("BaseButton"),L=glL.value||[],n=Math.min(glN.value,L.length),more=n<L.length,'
        'btn=(x,i,c)=>@ue@("span",{key:x.label+"#"+i,onMousedown:glS,onTouchstart:glT},'
        '[@ue@(B,{size:"small",shape:"default",title:@ni@(x),onClick:()=>{c&&(glO.value=!1),@ns@.sendShortcutKey(x.keys)}},'
        '{default:()=>[@ni@(x)]})]);'
        'return L.length?@ue@("div",{class:"glsc-shortcuts",ref:glRefR,style:{position:"relative",display:"flex",'
        'flexWrap:"nowrap",justifyContent:"center",alignItems:"center",gap:"6px",flex:"1 1 0",minWidth:0,margin:"0 8px"}},['
        '@ue@("div",{key:"glsc-measure","aria-hidden":"true",style:{position:"absolute",left:0,top:0,width:0,height:0,'
        'overflow:"hidden",visibility:"hidden",pointerEvents:"none"}},[@ue@("div",{ref:glRefM,style:{display:"flex",'
        'width:"max-content",gap:"6px"}},[...L.map(((x,i)=>@ue@("span",{key:i},[@ue@(B,{size:"small",shape:"default"},'
        '{default:()=>[@ni@(x)]})]))),@ue@("span",{key:"more"},[@ue@(B,{size:"small",shape:"default"},{default:()=>["..."]})])])]),'
        '...L.slice(0,n).map(((x,i)=>btn(x,i,!1))),'
        'more?@ue@("span",{key:"glsc-more",onMousedown:glS,onTouchstart:glT},[@ue@(B,{size:"small",shape:"default",'
        'title:"More shortcuts",onClick:()=>{glO.value=!glO.value}},{default:()=>["..."]})]):null,'
        'more&&glO.value?@ue@("div",{key:"glsc-panel",class:"bordered bg-surface1",onMousedown:glS,onTouchstart:glT,'
        'style:{position:"absolute",top:"calc(100% + 6px)",right:0,zIndex:1050,display:"flex",flexWrap:"wrap",'
        'gap:"6px",padding:"8px",width:"max-content",maxWidth:"min(480px, 90vw)",maxHeight:"240px",overflowY:"auto",'
        'borderRadius:"6px",boxShadow:"0 6px 16px rgba(0,0,0,.2)"}},L.slice(n).map(((x,i)=>btn(x,n+i,!0)))):null'
        ']):null}}})'
    )
    g["v"] = var
    comp = re.sub(r"@(\w+)@", lambda x: g[x.group(1)], comp)

    slot = re.search(r'(?<![\w$])%s\(e\.\$slots,"default",\{\},void 0,!0\)' % ID, hb)
    if not slot: die("toolbar slot not found in virtualKeyboardHeader")
    hb = hb[:slot.start()] + "%s(%s)," % (g["ue"], var) + hb[slot.start():]
    return s[:h.start()] + hb + start + TAGS["glsc"] + comp + end + s[h.end():]

t = s
done = []
for p, fn in (("glkb", patch_button), ("glsc", patch_shortcuts)):
    if not current(t, p):
        if has(t, p): t = unpatch(t, p)   # older version of this piece: replace it
        t = fn(t); done.append(p)
if not done:
    print("already patched"); sys.exit(0)
save(t); print("patched: " + " ".join(done))
PY

TMP=/tmp/glkb-$(basename "$BUNDLE")
cleanup() { rm -f "$PATCHER" "$TMP"; }
trap cleanup EXIT

STATE=$(python3 "$PATCHER" check "$BUNDLE" /dev/null)
echo ">> Current state: $STATE"

case "$MODE" in
  restore)
    if [ "$STATE" = clean ]; then
      echo ">> Patches not present - nothing to do"
    else
      python3 "$PATCHER" remove "$BUNDLE" "$TMP" || exit 1
      cat "$TMP" > "$BUNDLE" && rm -f "$BUNDLE.gz"
      echo ">> Button and shortcuts removed"
    fi
    ;;
  dry-run)
    if [ "$STATE" = patched ]; then
      echo ">> Button and shortcuts already present - nothing to do"
    else
      echo ">> Test-patching a copy in $TMP"
      python3 "$PATCHER" apply "$BUNDLE" "$TMP" || exit 1
      echo "   [dry-run] would back up $BUNDLE to $BACKUP_DIR/ (if no backup yet)"
      echo "   [dry-run] would install the patched bundle ($(wc -c < "$TMP") bytes, was $(wc -c < "$BUNDLE"))"
    fi
    ;;
  apply)
    if [ "$STATE" = patched ]; then
      echo ">> Button and shortcuts already present - nothing to do"
    else
      python3 "$PATCHER" apply "$BUNDLE" "$TMP" || exit 1
      mkdir -p "$BACKUP_DIR"
      [ -f "$BACKUP_DIR/$(basename "$BUNDLE")" ] || cp -p "$BUNDLE" "$BACKUP_DIR/"
      cat "$TMP" > "$BUNDLE" && rm -f "$BUNDLE.gz"   # cat keeps owner/mode of the live file
      echo ">> Patched (backup: $BACKUP_DIR/$(basename "$BUNDLE"))"
    fi
    ;;
esac

echo ">> Verification"
echo "   bundle: $(python3 "$PATCHER" check "$BUNDLE" /dev/null)"
CODE=$(wget -q -S --spider --no-check-certificate https://127.0.0.1/ 2>&1 | awk '/HTTP\//{c=$2} END{print c}')
echo "   web UI: HTTP ${CODE:-unknown}"
[ "$MODE" = dry-run ] || echo ">> Reload the web GUI in your browser to see the change"
REMOTE
