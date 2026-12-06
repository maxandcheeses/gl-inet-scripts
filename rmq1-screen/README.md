# RMQ1 touchscreen (`gl_kvm_gui`) resources

Everything about the Comet RMQ1's built-in touchscreen app, `/usr/sbin/gl_kvm_gui`: the Cloud-control patch and the tools
used to find it.

| File | What it is |
|---|---|
| `gl_kvm_gui_patch.py` | The patch (`check` / `apply`). Used by `../scripts/glinet-rmq1-hide-screen-cloud.sh` (sent to the device over ssh) and by `../firmware-build/build.sh`. |
| `tools/sqx.py` | Pull selected files out of a SquashFS image (PySquashfsImage). |
| `tools/ana.py` | Disassemble the binary in ARM mode (capstone) into a pickle: instructions, function starts, dynsyms, PLT names. |
| `tools/refs.py` | Resolve `ldr rX,[pc,#imm]` + `add rY, pc, rX` address loads into a references pickle (plus a `.strs` pickle of referenced strings). |
| `tools/dis.py` | Print annotated disassembly of an address range, with resolved strings, refs and call targets. |
| `tools/pycdis.py` | Disassemble functions in a Python 3.12 `.pyc` by name (kvmd ships only `.pyc`). Needs Python 3.12, e.g. `docker run --rm -v $PWD:/in:ro python:3.12-slim python -I /in/pycdis.py /in/upgrade.pyc <name>`. |

Tools setup (a throwaway venv; the tools only read the files they are given):

```bash
python3 -m venv /tmp/rmq1-venv && /tmp/rmq1-venv/bin/pip install capstone pyelftools ubi_reader PySquashfsImage zstandard
V=/tmp/rmq1-venv/bin/python
$V tools/ana.py  gl_kvm_gui gui.pkl
$V tools/refs.py gl_kvm_gui gui.pkl refs.pkl
$V tools/dis.py  gui.pkl refs.pkl 0x22f40 0x23070       # the Settings menu tiles
```

## Getting the binary

The official firmware is listed by `https://firmware-api.gl-inet.com/cloud-api/kvm?model=RMQ1&type=stable` (JSON with links and SHA-256).
The `.swu` is a cpio archive (`newc` with CRC). Unpack it with `bsdtar`; macOS `cpio` fails. `rootfs_soc_opt.ubi` holds the UBI volumes
rootfs/soc/opt/userdata. The rootfs volume is a zstd SquashFS, not UBIFS, so use `ubireader_extract_images` (or
`../firmware-build/ubi_rootfs.py extract`), then `tools/sqx.py`. From a device: `ssh root@<ip> 'cat /usr/sbin/gl_kvm_gui' > gl_kvm_gui`
(there is no sftp-server, so `scp` fails).

V1.8.7 release1 (`glkvm-RMQ1-nand-1.8.7-1122-1795337617.swu`, sha256 `3ac36140…aeed3e`): `gl_kvm_gui` sha256 `cf524a53…79bcd4f`,
the same file as on the device.

## What the binary is

- **32-bit ARM code (not Thumb, despite the odd entry point)**, PIE, stripped, with LVGL 9 statically linked. It exports
  `ui_screen_*_screen_init`, which helps orient.
- Addresses are loaded with `ldr rX,[pc,#imm]` + `add rX, pc, rX` (pc = addr+8). Globals are reached through GOT offsets from `.got` 0x14e854.
- File offset == virtual address for `.text`.
- Functions identified (V1.8.7):
  - `lv_obj_add_flag` 0x2a2c4 (`flags@+0x2c |= f`; HIDDEN=1, CLICKABLE=2)
  - `lv_obj_add_event_cb` 0x2bf70 (event 7 = clicked, 0x20 = value changed)
  - `lv_image_set_src` 0x6768c; image-create helper 0x11586c
  - `lv_event_get_code` 0x4fe3c; screen change 0xe5b4
- Screen changes are `bl 0xe5b4` with r0 = GOT slot of the screen variable and [sp] = GOT slot of its init function.
- Text is looked up in a table in `.data` at 0x14f00c + 4*id (English first, Chinese after). For example, id 0x34 = the "Cloud" Settings tile
  and id 0xa0 = the "Cloud" page title.
- Images load from the LVGL `A:` drive, which is `/etc/rmq1-gui/picture/`. Config: `/etc/glinet/kvm-gui.conf`.

## Where the Cloud controls are

- **Home screen:** the cloud status icon (`A:home/cloud_{disable,bind,unbind}.png`) is the "Cloud" button.
  - Object at home-ui+0x3c (home ui struct at 0x14fdb8).
  - Created at 0x196a4 and given CLICKABLE at 0x196a8; its click callback 0x18558 opens the Cloud page.
  - Later code only calls `lv_image_set_src` on it.
- **Settings menu** (Session / Wi-Fi / Cloud / Display):
  - Each tile is built by helper 0x22c50 (container + image + label), from the builder at 0x22ed0.
  - The Cloud tile's callback 0x22d08 is attached by the tail call at 0x23068.
- **Cloud page** (title "Cloud", one "Cloud Service" switch; `ui_screen_cloud_screen_init` 0x14a78):
  - Screen slot 0x718, init function slot 0x640.
  - The switch handler 0x145bc is attached to the row (event 7) and to the switch (event 0x20). It calls `set_cloud_enable` and `S99gl-cloud start|stop`.
  - Only 0x185b8 (home icon) and 0x22d54 (Settings tile) open this page.
- **First-setup wizard** (`ui_screen_welcome_screen_init`): a Remote Access LAN/Cloud choice, shown only until `Init` is true in
  `kvm-gui.conf`. Not patched.
- An "Select Mode" (Attended / Unattended / LAN) screen at 0x1bd98 has no references at all (dead code).
- Web UI: the header component `cloudControl` only. The `cloudService.username` string in kvmPage is a SIM-settings label.

## The patch (V1.8.7 only)

| Offset | Original | Patched | Effect |
|---|---|---|---|
| 0x196a8 | `e1a01006` `mov r1, r6` | `e3a01001` `mov r1, #1` | home cloud icon gets HIDDEN instead of CLICKABLE |
| 0x2305c | `e08f1001` `add r1, pc, r1` | `e3a01001` `mov r1, #1` | Settings Cloud tile: flag argument = HIDDEN … |
| 0x23068 | `ea0023c0` `b 0x2bf70` | `ea001c95` `b 0x2a2c4` | … and `lv_obj_add_flag` instead of `lv_obj_add_event_cb` |
| 0x145bc | `e92d41f0` `push {r4-r8,lr}` | `e12fff1e` `bx lr` | Cloud page switch handler does nothing |

Patched sha256 `2a40de8a…46371c49`. Applied to the RMQ1 on 2026-12-06 and checked on the screen: the icon and the tile are gone, and the
app works. A new firmware needs the analysis redone: the patcher refuses any binary but the exact original.

## On the device

- Started by `/etc/init.d/S39gl-kvm-gui` (together with `sample_vo_s`). `S39gl-kvm-gui status` always says "not running", because BusyBox
  `ps` has no `-p`. Use `pidof gl_kvm_gui`.
- Screen capture: `cat /dev/fb0`. It's 360x720, 32 bpp BGRA, stride 1440; only the top 360 rows are the visible landscape screen.
