#!/usr/bin/env python3
"""Read or replace the static "rootfs" volume of a ubinize-style UBI image, leaving every other
PEB (layout volume, soc, opt, userdata) byte-identical.

  ubi_rootfs.py extract  <in.ubi> <out.sqfs>             write the rootfs volume's data
  ubi_rootfs.py replace  <in.ubi> <new.sqfs> <out.ubi>   swap in a new rootfs volume
  ubi_rootfs.py verify   <in.ubi> [<expected.sqfs>]      check all header/data CRCs (+ content)
  ubi_rootfs.py selftest <in.ubi>                        extract + replace must rebuild <in.ubi> exactly

Built for the GL.iNet RMQ1 image (PEB 256 KiB, VID header at 4096, data at 8192, rootfs = vol 0, static),
but reads the geometry from the EC header. UBI CRCs are crc32 with init 0xffffffff and no final xor,
i.e. zlib.crc32(x) ^ 0xffffffff.
"""
import struct, sys, zlib

PEB = 262144
ROOTFS_VOL = 0
LAYOUT_VOL = 0x7FFFEFFF


def crc(b):
    return zlib.crc32(b) ^ 0xFFFFFFFF


def die(msg):
    sys.exit("ubi_rootfs: " + msg)


def parse(d):
    if len(d) % PEB or d[:4] != b"UBI#":
        die("not a UBI image with %d-byte PEBs" % PEB)
    vho, do, seq = struct.unpack(">III", d[16:28])
    pebs = []
    for p in range(len(d) // PEB):
        b = d[p * PEB:(p + 1) * PEB]
        if b[:4] != b"UBI#" or struct.unpack(">I", b[60:64])[0] != crc(b[:60]):
            die("bad EC header in PEB %d" % p)
        v = b[vho:vho + 64]
        if v[:4] != b"UBI!":
            pebs.append(None)   # empty PEB
            continue
        if struct.unpack(">I", v[60:64])[0] != crc(v[:60]):
            die("bad VID header in PEB %d" % p)
        vol_type, vol_id, lnum, dsz, used, pad, dcrc = struct.unpack(">5xB2xII4xIIII", v[:36])
        pebs.append(dict(peb=p, vol_type=vol_type, vol_id=vol_id, lnum=lnum, dsz=dsz, used=used, pad=pad, dcrc=dcrc))
    return vho, do, pebs


def rootfs_pebs(pebs):
    r = sorted((x for x in pebs if x and x["vol_id"] == ROOTFS_VOL), key=lambda x: x["lnum"])
    if not r or r[0]["vol_type"] != 2:
        die("rootfs (vol 0) is missing or not a static volume")
    if [x["lnum"] for x in r] != list(range(len(r))) or any(x["used"] != len(r) for x in r):
        die("rootfs LEBs are not contiguous / used_ebs mismatch")
    return r


def reserved_pebs(d, pebs, vol_id):
    lay = next(x for x in pebs if x and x["vol_id"] == LAYOUT_VOL)
    _, do, _ = struct.unpack(">III", d[16:28])
    rec = d[lay["peb"] * PEB + do + 172 * vol_id:][:172]
    return struct.unpack(">I", rec[:4])[0]


def extract(d):
    vho, do, pebs = parse(d)
    out = bytearray()
    for x in rootfs_pebs(pebs):
        b = d[x["peb"] * PEB + do:][:x["dsz"]]
        if crc(b) != x["dcrc"]:
            die("data CRC mismatch in rootfs LEB %d" % x["lnum"])
        out += b
    return bytes(out)


def replace(d, new):
    vho, do, pebs = parse(d)
    leb = PEB - do
    old = rootfs_pebs(pebs)
    n = (len(new) + leb - 1) // leb
    res = reserved_pebs(d, pebs, ROOTFS_VOL)
    if n > res:
        die("new rootfs needs %d LEBs, volume has %d reserved" % (n, res))
    tmpl_peb = d[old[0]["peb"] * PEB:(old[0]["peb"] + 1) * PEB]
    ec, gap, vid = tmpl_peb[:vho], tmpl_peb[vho + 64:do], bytearray(tmpl_peb[vho:vho + 64])
    built = []
    for i in range(n):
        chunk = new[i * leb:(i + 1) * leb]
        struct.pack_into(">IIxxxxIIII", vid, 8, ROOTFS_VOL, i, len(chunk), n, 0, crc(chunk))
        struct.pack_into(">I", vid, 60, crc(bytes(vid[:60])))
        built.append(ec + bytes(vid) + gap + chunk + b"\xff" * (leb - len(chunk)))
    first, last = old[0]["peb"], old[-1]["peb"]
    if [x["peb"] for x in old] != list(range(first, last + 1)):
        die("rootfs PEBs are not contiguous in the image")
    return d[:first * PEB] + b"".join(built) + d[(last + 1) * PEB:]


def main():
    if len(sys.argv) < 3:
        die(__doc__)
    cmd, src = sys.argv[1], sys.argv[2]
    d = open(src, "rb").read()
    if cmd == "extract":
        open(sys.argv[3], "wb").write(extract(d))
    elif cmd == "replace":
        new = open(sys.argv[3], "rb").read()
        out = replace(d, new)
        if extract(out) != new:
            die("internal error: replaced image does not read back")
        open(sys.argv[4], "wb").write(out)
        print("rootfs: %d bytes, %d LEBs (was %d); image %d -> %d PEBs"
              % (len(new), (len(new) + PEB - 8193) // (PEB - 8192), len(rootfs_pebs(parse(d)[2])),
                 len(d) // PEB, len(out) // PEB))
    elif cmd == "verify":
        data = extract(d)   # checks every EC/VID header CRC and the rootfs data CRCs
        if len(sys.argv) > 3 and data != open(sys.argv[3], "rb").read():
            die("rootfs content differs from " + sys.argv[3])
        print("ok: %d PEBs, rootfs %d bytes" % (len(d) // PEB, len(data)))
    elif cmd == "selftest":
        if replace(d, extract(d)) != d:
            die("selftest failed: rebuilding the original rootfs did not reproduce the image")
        print("selftest ok: original image rebuilt byte-identical")
    else:
        die(__doc__)


if __name__ == "__main__":
    main()
