import sys, os
from PySquashfsImage import SquashFsImage
img, out = sys.argv[1], sys.argv[2]
want = ("/usr/sbin/gl_kvm_gui", "/etc/rmq1-gui", "/etc/glinet", "/usr/share/kvmd/glweb", "/etc/init.d",
        "/usr/lib/python3.12/site-packages/kvmd/apps/kvmd/api", "/usr/bin/gl_kvm_monitor", "/usr/bin/gl-cloud",
        "/usr/bin/get_bindlink", "/etc/version", "/usr/lib/libgl", "/usr/lib/liblvgl")
n = 0
with SquashFsImage.from_file(img) as im:
    for f in im:
        p = f.path
        if not any(p == w or p.startswith(w + "/") or (w.endswith(("libgl", "liblvgl")) and p.startswith(w)) for w in want): continue
        dst = os.path.join(out, p.lstrip("/"))
        if f.is_dir: os.makedirs(dst, exist_ok=True); continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if f.is_symlink: open(dst + ".symlink", "w").write(f.readlink()); continue
        if f.is_file: open(dst, "wb").write(f.read_bytes()); n += 1
print("extracted", n, "files")
