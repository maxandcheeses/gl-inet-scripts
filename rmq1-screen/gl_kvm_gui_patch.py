#!/usr/bin/env python3
"""Touchscreen Cloud patch for the RMQ1's /usr/sbin/gl_kvm_gui (firmware V1.8.7 release1 only).

  gl_kvm_gui_patch.py check <file>          prints clean | patched | unknown
  gl_kvm_gui_patch.py apply <orig> <out>    writes the patched binary (refuses unless <orig> is clean)

Used by ../scripts/glinet-rmq1-hide-screen-cloud.sh (sent to the device over ssh) and ../firmware-build/build.sh.
What each change does: README.md in this folder.
"""
import hashlib, struct, sys
ORIG = "cf524a532f13033b259dbbe3d05015c1b172a40e592ddcbf3896cc44779bcd4f"
# (file offset == vaddr, original word, patched word, what)
PATCHES = [
    (0x196a8, 0xe1a01006, 0xe3a01001, "home cloud icon: HIDDEN instead of CLICKABLE"),
    (0x2305c, 0xe08f1001, 0xe3a01001, "Settings Cloud tile: flag arg = HIDDEN"),
    (0x23068, 0xea0023c0, 0xea001c95, "Settings Cloud tile: lv_obj_add_event_cb -> lv_obj_add_flag"),
    (0x145bc, 0xe92d41f0, 0xe12fff1e, "Cloud page switch handler: bx lr"),
]
def patched(d):
    d = bytearray(d)
    for off, old, new, _ in PATCHES:
        struct.pack_into("<I", d, off, new)
    return bytes(d)
def state(d):
    h = hashlib.sha256(d).hexdigest()
    if h == ORIG: return "clean"
    try:
        if all(struct.unpack_from("<I", d, o)[0] == n for o, _, n, _ in PATCHES):
            u = bytearray(d)
            for o, old, _, _ in PATCHES: struct.pack_into("<I", u, o, old)
            if hashlib.sha256(u).hexdigest() == ORIG: return "patched"
    except struct.error:
        pass
    return "unknown"
cmd, path = sys.argv[1], sys.argv[2]
d = open(path, "rb").read()
if cmd == "check":
    print(state(d))
elif cmd == "apply":  # apply <orig> <out>
    if state(d) != "clean": sys.exit("refusing: %s is not the expected original" % path)
    open(sys.argv[3], "wb").write(patched(d))
    for o, old, new, what in PATCHES: print("   %#07x %08x -> %08x  %s" % (o, old, new, what))
