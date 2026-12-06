#!/usr/bin/env bash
# GL.iNet Comet KVM with touchscreen (RMQ1): add a "Display Keyboard" button to the top menu of the
# web GUI (next to "Toolbox") that shows/hides the on-screen virtual keyboard, and put all saved
# keyboard shortcuts as buttons in the virtual keyboard's toolbar (between Fix/Float and Close).
#
# Usage: ./scripts/glinet-rmq1-add-keyboard-button.sh [<kvm-ip>] [--dry-run | --restore]
#   The IP defaults to RMQ1_IP from .env.
#   Last tested: firmware V1.8.7 release1, 2026-12-06. See README.md.
#
#   --dry-run   patch copies in /tmp on the device and report, change nothing
#   --restore   remove the button and shortcuts again (surgical: other GUI patches are kept)
#
# Notes:
# - Same features as glinet-rm4pe-add-keyboard-button.sh, but this firmware splits the GUI into
#   lazy-loaded chunks: the header (Toolbox button) is in assets/kvmPlayer-<hash>.js and the keyboard
#   code (settings switch, saved shortcuts, keyboard toolbar) in assets/kvmPage-<hash>.js. The patcher
#   (python3, on the device) finds the files by component name and patches each one it needs.
# - The button imports the keyboard store, config store and keyboard-status enum from
#   index-<hash>.js (both chunks already import from it), and does what Settings > Keyboard >
#   "Show virtual keyboard" does (fixed keyboard; floating in fullscreen).
# - The toolbar shortcuts are the ones saved in Toolbox > Shortcut (all of them), read live from the
#   same setting. They stay on one line; what doesn't fit goes behind a "..." button with a panel.
# - Injected code is wrapped in /*glkb-start*/ ... /*glkb-end*/ (button) and /*glsc-start*/ ...
#   /*glsc-end*/ (shortcuts). Each is applied if missing and replaced if outdated (TAGS).
# - glinet-rmq1-remove-cloud.sh --restore copies back its own backups of kvmPlayer and may so also
#   remove the button; re-run this script afterwards. A firmware upgrade also removes both patches.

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

ssh -o ConnectTimeout=15 -o ServerAliveInterval=10 "root@$IP" "MODE=$MODE sh -s" <<'REMOTE'
set -u

WEB_ASSETS=/usr/share/kvmd/glweb/assets
BACKUP_DIR=/userdata/keyboard-button-backup
PATCHER=/tmp/glkb-patch.py
OUT=/tmp/glkb-out

[ -d "$WEB_ASSETS" ] || { echo "!! $WEB_ASSETS not found - is this a GL.iNet Comet KVM?"; exit 1; }
command -v python3 >/dev/null || { echo "!! python3 not found on device"; exit 1; }
echo ">> Device: $(sed -n 's/^RK_MODEL=//p' /etc/version 2>/dev/null)  Firmware: $(sed -n 's/^RK_VERSION=//p' /etc/version 2>/dev/null)"

cat > "$PATCHER" <<'PY'
import os, re, sys

# usage: patch.py apply|remove|check <asset dir> <out dir>
# Changed files are written to <out dir> under their own names (and listed on stdout as "file: ...").
# Two independent patches, each wrapped in its own markers:
#   glkb: "Display Keyboard" button in the header (next to Toolbox)            -> header chunk
#   glsc: saved shortcuts as buttons in the virtual keyboard toolbar           -> keyboard chunk
mode, adir, odir = sys.argv[1], sys.argv[2], sys.argv[3]
ID = r"[A-Za-z_$][\w$]*"
PATCHES = ("glkb", "glsc")
# bump a tag when a piece's injected code changes: an older copy on the device is replaced on apply
TAGS = {"glkb": "/*v1*/", "glsc": "/*v1*/"}

files = {f: open(os.path.join(adir, f), encoding="utf-8").read()
         for f in sorted(os.listdir(adir)) if f.endswith(".js")}
orig = dict(files)

def die(msg):
    print("!! " + msg); sys.exit(2)

def mark(p):
    return "/*%s-start*/" % p, "/*%s-end*/" % p, "__" + p

def has(p):
    return any(mark(p)[0] in t for t in files.values())

def current(p):
    return any((mark(p)[0] + TAGS[p]) in t for t in files.values())

def unpatch(p):
    start, end, var = mark(p)
    for f, t in files.items():
        if start not in t: continue
        t = re.sub(re.escape(start) + ".*?" + re.escape(end), "", t, flags=re.S)
        t = re.sub(r"(?<![\w$])%s\(%s\)," % (ID, re.escape(var)), "", t)
        if var in t: die("leftover %s in %s after removal" % (var, f))
        files[f] = t

def holder(name):
    hits = [f for f, t in files.items() if '__name:"%s"' % name in t]
    if len(hits) != 1: die('component "%s" found in %d files (unsupported firmware build?)' % (name, len(hits)))
    return hits[0]

def imports_from_index(t):
    """{export: local} for the chunk's  import{...}from"./index-<hash>.js"  plus its match object."""
    m = re.search(r'import\{([^}]*)\}from"\./index-[\w-]+\.js"', t)
    if not m: return None, {}
    out = {}
    for item in m.group(1).split(","):
        parts = item.strip().split(" as ")
        out[parts[0]] = parts[-1]
    return m, out

def patch_button():
    start, end, var = mark("glkb")
    P, K = holder("headerToolBox"), holder("keyboardSettings")
    p, k = files[P], files[K]
    # 1. Toolbox button: featureItem component + helpers, and where to insert after it
    m = re.search(
        r'(?<![\w$])(?P<yc>%(i)s)=(?P<yl>%(i)s)\((?P<le>%(i)s)\(\{__name:"headerToolBox",setup\(e\)\{'
        r'const t=%(i)s\(\),\{closeDrawer:a\}=(?P<pe>%(i)s)\((?P<jn>%(i)s)\).*?'
        r'return\(e,a\)=>\((?P<re>%(i)s)\(\),(?P<te>%(i)s)\((?P<mc>%(i)s),\{open:%(i)s\(t\)'
        r'.*?\[\["__scopeId","data-v-[0-9a-f]+"\]\]\)' % {"i": ID}, p)
    if not m: die("headerToolBox component not understood (unsupported firmware build?)")
    g = m.groupdict()
    # 2. keyboard store / config store / status enum, as used by Settings > Keyboard's switch
    ks = re.search(
        r'__name:"keyboardSettings",setup\(e\)\{const (?P<tv>%(i)s)=(?P<vk>%(i)s)\(\),(?P<lv>%(i)s)=(?P<cfg>%(i)s)\(\),'
        r'[^;]*?get:\(\)=>(?P=tv)\.virtualKeyboardFixed\|\|(?P=tv)\.virtualKeyboardFloat,'
        r'set\(e\)\{e\?(?P=lv)\.state\.fullScreenOn\?(?P=tv)\.setVirtualKeyboardStatus\((?P<si>%(i)s)\.FLOAT\)'
        % {"i": ID}, k)
    if not ks: die("keyboardSettings logic not understood (unsupported firmware build?)")
    # 3. those are imports from index-<hash>.js in the keyboard chunk: import the same exports in the header chunk
    _, kimp = imports_from_index(k)
    rev = {local: exp for exp, local in kimp.items()}
    pm, pimp = imports_from_index(p)
    if not pm: die("header chunk does not import from index-*.js")
    added, n = [], 0
    for key in ("vk", "cfg", "si"):
        exp = rev.get(ks.group(key))
        if not exp: die("%s is not imported from index-*.js in %s" % (ks.group(key), K))
        if exp in pimp:
            g[key] = pimp[exp]
        else:
            n += 1; g[key] = "%s_%d" % (var, n); added.append("%s as %s" % (exp, g[key]))
    # all locals are gl-prefixed: minified names (i, n, o, ...) are captured above and must not be shadowed
    comp = (
        ',@v@=@le@({__name:"headerVirtualKeyboard",setup(){'
        'const glT=@vk@(),glA=@cfg@(),{closeDrawer:glC}=@pe@(@jn@),'
        'glOn=()=>glT.virtualKeyboardFixed||glT.virtualKeyboardFloat,'
        'glClick=()=>{glC(),glOn()?glT.setVirtualKeyboardStatus(@si@.CLOSED):'
        'glA.state.fullScreenOn?glT.setVirtualKeyboardStatus(@si@.FLOAT):glT.setVirtualKeyboardStatus(@si@.FIXED)};'
        'return()=>(@re@(),@te@(@mc@,{open:glOn(),onClick:glClick,'
        'icon:"gl-kvm-keyboard",title:"Display Keyboard"},null,8,["open"]))}})'
    )
    if any(str(x).startswith("gl") for x in g.values()): die("a captured identifier starts with gl (clashes with injected locals)")
    g["v"] = var
    comp = re.sub(r"@(\w+)@", lambda x: g[x.group(1)], comp)
    t = p[:m.end()] + start + TAGS["glkb"] + comp + end + p[m.end():]
    # 4. render it right after the Toolbox button in the header (desktop bar + mobile drawer)
    h = re.search(r'__name:"headerFeatures",setup\(.*?(?=__name:")', t, flags=re.S)
    if not h: die("headerFeatures component not found")
    body, cnt = re.subn(r"(?<![\w$])(%s)\(%s\)," % (ID, re.escape(g["yc"])),
                        lambda x: "%s(%s),%s(%s)," % (x.group(1), g["yc"], x.group(1), var), h.group(0))
    if cnt != 2: die("expected 2 Toolbox slots in headerFeatures, found %d" % cnt)
    t = t[:h.start()] + body + t[h.end():]
    # 5. extra imports go inside the same markers, just before the closing } of the index import
    if added:
        pm2, _ = imports_from_index(t)
        close = pm2.start() + pm2.group(0).index("}from")
        t = t[:close] + start + "," + ",".join(added) + end + t[close:]
    files[P] = t

def patch_shortcuts():
    start, end, var = mark("glsc")
    K = holder("shortcutBox")
    if holder("virtualKeyboardHeader") != K: die("shortcutBox and virtualKeyboardHeader are in different files")
    s = files[K]
    # 1. how the Toolbox "Shortcut" box reads and sends the saved shortcuts
    b = re.search(
        r'__name:"shortcutBox",setup\(e\)\{const %(i)s=(?P<ref>%(i)s)\(\),%(i)s=(?P=ref)\(\),.*?'
        r'\{value:%(i)s,getting:%(i)s\}=(?P<ps>%(i)s)\((?P<xn>%(i)s)\.SHORTCUTS\)'
        r'.*?\{title:%(i)s\((?P<ni>%(i)s)\)\(e\)\}.*?void (?P<ns>%(i)s)\.sendShortcutKey\(%(i)s\.keys\)'
        % {"i": ID}, s, flags=re.S)
    if not b: die("shortcutBox logic not understood (unsupported firmware build?)")
    g = b.groupdict()
    # 2. the virtual keyboard toolbar: [Fix/Float] <default slot> [Close]
    h = re.search(
        r'(?<![\w$])%(i)s=%(i)s\((?P<le>%(i)s)\(\{__name:"virtualKeyboardHeader",.*?'
        r'const (?P<bb>%(i)s)=(?P<me>%(i)s)\("BaseButton"\).*?\[\["__scopeId","data-v-[0-9a-f]+"\]\]\)' % {"i": ID}, s)
    if not h: die("virtualKeyboardHeader component not understood (unsupported firmware build?)")
    g.update(h.groupdict())
    hb = h.group(0)
    u = re.search(r'(?<![\w$])(%s)\(%s,\{onClick:%s\},\{default:' % (ID, re.escape(g["bb"]), ID), hb)
    if not u: die("Close button not found in virtualKeyboardHeader")
    g["ue"] = u.group(1)

    # One row of shortcut buttons; the ones that don't fit go behind a "..." button that opens a panel.
    # A hidden copy of all buttons is measured (ResizeObserver) to work out how many fit.
    # Plain vnodes (no blocks/patch flags), so Vue does a full diff and nothing can go stale.
    # mousedown is cancelled so the keyboard keeps focus, and it (plus touchstart) does not bubble to
    # the floating keyboard's drag handle. Clicking outside closes the panel. Listeners/observers are
    # tied to the container's ref callback (set on mount, null on unmount), so no lifecycle hooks are needed.
    comp = (
        ',@v@=@le@({__name:"vkShortcuts",setup(){'
        'const{value:glL}=@ps@(@xn@.SHORTCUTS),glN=@ref@(999),glO=@ref@(!1),'
        'glS=glE=>{glE.preventDefault(),glE.stopPropagation()},glT=glE=>glE.stopPropagation(),'
        'glFit=()=>{if(!glR||!glM)return;const glK=Array.from(glM.children),glCw=glR.clientWidth,glG=6,'
        'glMw=glK.length?glK[glK.length-1].offsetWidth:0,glWs=glK.slice(0,-1).map(glX=>glX.offsetWidth);'
        'if(glWs.reduce((glP,glQ)=>glP+glQ+glG,-glG)<=glCw){glN.value=glWs.length;return}'
        'let glJ=0,glU=glMw;for(;glJ<glWs.length&&glU+glG+glWs[glJ]<=glCw;)glU+=glG+glWs[glJ],glJ++;glN.value=glJ},'
        'glRO=new ResizeObserver(glFit),'
        'glOut=glE=>{glO.value&&glR&&!glR.contains(glE.target)&&(glO.value=!1)},'
        'glRefR=glE=>{if(glE===glR)return;glR&&(glRO.unobserve(glR),document.removeEventListener("mousedown",glOut,!0),'
        'document.removeEventListener("touchstart",glOut,!0));glR=glE;glE&&(glRO.observe(glE),'
        'document.addEventListener("mousedown",glOut,!0),document.addEventListener("touchstart",glOut,!0))},'
        'glRefM=glE=>{glE!==glM&&(glM&&glRO.unobserve(glM),glM=glE,glE&&glRO.observe(glE))};'
        'let glR=null,glM=null;'
        'return()=>{const glB=@me@("BaseButton"),glLs=glL.value||[],glNv=Math.min(glN.value,glLs.length),glMore=glNv<glLs.length,'
        'glBtn=(glX,glI,glC)=>@ue@("span",{key:glX.label+"#"+glI,onMousedown:glS,onTouchstart:glT},'
        '[@ue@(glB,{size:"small",shape:"default",title:@ni@(glX),onClick:()=>{glC&&(glO.value=!1),@ns@.sendShortcutKey(glX.keys)}},'
        '{default:()=>[@ni@(glX)]})]);'
        'return glLs.length?@ue@("div",{class:"glsc-shortcuts",ref:glRefR,style:{position:"relative",display:"flex",'
        'flexWrap:"nowrap",justifyContent:"center",alignItems:"center",gap:"6px",flex:"1 1 0",minWidth:0,margin:"0 8px"}},['
        '@ue@("div",{key:"glsc-measure","aria-hidden":"true",style:{position:"absolute",left:0,top:0,width:0,height:0,'
        'overflow:"hidden",visibility:"hidden",pointerEvents:"none"}},[@ue@("div",{ref:glRefM,style:{display:"flex",'
        'width:"max-content",gap:"6px"}},[...glLs.map(((glX,glI)=>@ue@("span",{key:glI},[@ue@(glB,{size:"small",shape:"default"},'
        '{default:()=>[@ni@(glX)]})]))),@ue@("span",{key:"more"},[@ue@(glB,{size:"small",shape:"default"},{default:()=>["..."]})])])]),'
        '...glLs.slice(0,glNv).map(((glX,glI)=>glBtn(glX,glI,!1))),'
        'glMore?@ue@("span",{key:"glsc-more",onMousedown:glS,onTouchstart:glT},[@ue@(glB,{size:"small",shape:"default",'
        'title:"More shortcuts",onClick:()=>{glO.value=!glO.value}},{default:()=>["..."]})]):null,'
        'glMore&&glO.value?@ue@("div",{key:"glsc-panel",class:"bordered bg-surface1",onMousedown:glS,onTouchstart:glT,'
        'style:{position:"absolute",top:"calc(100% + 6px)",right:0,zIndex:1050,display:"flex",flexWrap:"wrap",'
        'gap:"6px",padding:"8px",width:"max-content",maxWidth:"min(480px, 90vw)",maxHeight:"240px",overflowY:"auto",'
        'borderRadius:"6px",boxShadow:"0 6px 16px rgba(0,0,0,.2)"}},glLs.slice(glNv).map(((glX,glI)=>glBtn(glX,glNv+glI,!0)))):null'
        ']):null}}})'
    )
    if any(str(x).startswith("gl") for x in g.values()): die("a captured identifier starts with gl (clashes with injected locals)")
    g["v"] = var
    comp = re.sub(r"@(\w+)@", lambda x: g[x.group(1)], comp)
    slot = re.search(r'(?<![\w$])%s\(e\.\$slots,"default",\{\},void 0,!0\)' % ID, hb)
    if not slot: die("toolbar slot not found in virtualKeyboardHeader")
    hb = hb[:slot.start()] + "%s(%s)," % (g["ue"], var) + hb[slot.start():]
    files[K] = s[:h.start()] + hb + start + TAGS["glsc"] + comp + end + s[h.end():]

def write_changed():
    changed = [f for f in files if files[f] != orig[f]]
    os.makedirs(odir, exist_ok=True)
    for f in changed:
        open(os.path.join(odir, f), "w", encoding="utf-8").write(files[f])
        print("file: " + f)
    return changed

if mode == "check":
    if not any(has(p) for p in PATCHES): print("clean")
    elif all(current(p) for p in PATCHES): print("patched")
    elif any(has(p) and not current(p) for p in PATCHES): print("outdated")
    else: print("partial")
    sys.exit(0)

if mode == "remove":
    for p in PATCHES: unpatch(p)
    print("removed" if write_changed() else "not patched"); sys.exit(0)

done = []
for p, fn in (("glkb", patch_button), ("glsc", patch_shortcuts)):
    if not current(p):
        if has(p): unpatch(p)   # older version of this piece: replace it
        fn(); done.append(p)
if not done:
    print("already patched"); sys.exit(0)
write_changed(); print("patched: " + " ".join(done))
PY

cleanup() { rm -rf "$PATCHER" "$OUT"; }
trap cleanup EXIT
rm -rf "$OUT"

install_out() {   # copy every file the patcher wrote into the live assets (backing up originals once)
  for f in "$OUT"/*.js; do
    [ -f "$f" ] || continue
    n=$(basename "$f")
    mkdir -p "$BACKUP_DIR"
    [ -f "$BACKUP_DIR/$n" ] || cp -p "$WEB_ASSETS/$n" "$BACKUP_DIR/"
    cat "$f" > "$WEB_ASSETS/$n" && rm -f "$WEB_ASSETS/$n.gz"   # cat keeps owner/mode of the live file
    echo "   installed $n"
  done
}

STATE=$(python3 "$PATCHER" check "$WEB_ASSETS" "$OUT")
echo ">> Current state: $STATE"

case "$MODE" in
  restore)
    if [ "$STATE" = clean ]; then
      echo ">> Patches not present - nothing to do"
    else
      python3 "$PATCHER" remove "$WEB_ASSETS" "$OUT" || exit 1
      install_out
      echo ">> Button and shortcuts removed"
    fi
    ;;
  dry-run)
    if [ "$STATE" = patched ]; then
      echo ">> Button and shortcuts already present - nothing to do"
    else
      echo ">> Test-patching copies in $OUT"
      python3 "$PATCHER" apply "$WEB_ASSETS" "$OUT" || exit 1
      for f in "$OUT"/*.js; do
        [ -f "$f" ] && echo "   [dry-run] would install $(basename "$f") ($(wc -c < "$f") bytes, was $(wc -c < "$WEB_ASSETS/$(basename "$f")")), backup in $BACKUP_DIR/"
      done
    fi
    ;;
  apply)
    if [ "$STATE" = patched ]; then
      echo ">> Button and shortcuts already present - nothing to do"
    else
      python3 "$PATCHER" apply "$WEB_ASSETS" "$OUT" || exit 1
      install_out
      echo ">> Patched (backups: $BACKUP_DIR/)"
    fi
    ;;
esac

echo ">> Verification"
echo "   assets: $(python3 "$PATCHER" check "$WEB_ASSETS" /dev/null)"
CODE=$(python3 -c 'import ssl,urllib.request as u
try: print(u.urlopen("https://127.0.0.1/",context=ssl._create_unverified_context(),timeout=10).status)
except Exception as e: print(getattr(e,"code","error"))' 2>/dev/null)
echo "   web UI: HTTP ${CODE:-unknown}"
[ "$MODE" = dry-run ] || echo ">> Reload the web GUI in your browser to see the change"
REMOTE
