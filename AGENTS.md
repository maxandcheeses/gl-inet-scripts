# AGENTS.md: notes for AI agents maintaining these scripts

Read `README.md` first for what each script does. This file records what was learned on the
devices themselves, so you don't have to rediscover it. **Update this file whenever you learn
something new about a device or firmware.**

## Conventions

- Scripts live in `scripts/` (only `configure.sh` is in the root). One script per device model and job: `glinet-<model>-remove-cloud.sh`
  (GL.iNet cloud only), `glinet-<model>-remove-vpn.sh` (only the VPN servers/clients named by flags), etc., where model is lowercase
  (e.g. `mudi7`, `rm4pe`). Put the full model name and GL part number on line 2 of the header.
- Scripts are bash locally and run a POSIX `sh` body on the device via
  `ssh root@<ip> "VAR=... sh -s" <<'REMOTE' ... REMOTE` (quoted heredoc, so nothing expands locally).
- **Never hardcode device IPs in scripts.** They live in `.env`, which is committed with
  **empty values** and hidden locally with `git update-index --skip-worktree .env` (so filled-in IPs never get
  committed; never `git add` it with values). Variables are
  `<MODEL>_IP` (`MUDI7_IP`, `RM4PE_IP`). The IP comes from the optional first argument, else the
  environment variable, else `.env`. `.env` is parsed line by line, never sourced. A new device gets a new variable
  in `.env` (commit the empty line: `git update-index --no-skip-worktree .env`, blank the values, commit,
  then restore your values and set skip-worktree again); copy the `usage`/`env_ip` block from an existing script (it reads `.env` from the parent of `scripts/`). Support `--dry-run`. Wrap every mutating command
  in `run "..."` so dry-run prints it instead.
- Must be idempotent: a second run on a clean device does nothing harmful and says so.
- Back up configs on the device before changing them, and finish with a verification section.
- Never remove VPN servers/clients or user-configured tunnels (Tailscale, ZeroTier, NetBird, OpenVPN, WireGuard, Cloudflare)
  from the cloud scripts. Since 2026-12-11 they're in separate `remove-vpn` scripts that remove **only what's named**
  (`--tailscale --zerotier --netbird`, Mudi 7: `--openvpn-server --wireguard-server --openvpn-client --wireguard-client --tailscale`;
  `--all` for everything). Unnamed apps are never touched (the old `--keep-*` re-enabled them; that's gone). The KVM scripts have
  `--restore [--<app>...]`; GUI state is derived from what is disabled after the run (all apps of the firmware off: whole
  `headerAppsCenter` hidden; otherwise only the off apps' `<app>Control` cards). The old `--vpn`/`--keep-*` flags exit with a pointer.
  On the Mudi 7, Tor and ZeroTier were removed by hand (not via a script); Tailscale and the VPN servers are still installed there.
- When adding a device, add a row to both tables in `README.md` and a section below.
- `configure.sh` is the interactive entry point (bash 3.2 compatible, own checkbox UI, no whiptail/dialog). It maps ticked boxes to
  the scripts' flags. Update it whenever a script, device or flag is added or renamed. Test it through a pty (a Python `pty.fork`
  driver sending arrow/space/enter keys) and stop at "Cancel" or "Only preview".
- Keep the **Last tested** firmware/date current, both in the README scripts table and on the script's header line,
  whenever a script is run against a device (a dry run counts if it's noted as such).
- This folder is a git repository: public GitHub repo <https://github.com/maxandcheeses/gl-inet-scripts> (branch `main`).

## Testing workflow

1. Survey the device read-only first (packages / init scripts / processes / web UI layout).
2. `bash -n script.sh`, then `./script.sh <ip> --dry-run` against the real device.
3. Test any regex that edits files on a **copy in `/tmp` on the device** before applying it.
4. Ask the user before applying to a device.

## Device: Mudi 7 (GL-E5800), `glinet-mudi7-remove-cloud.sh`

- Firmware 4.10.4, OpenWrt 23.05.4, Qualcomm SDX (`/tmp/sysinfo/model` = "GL.iNet E5800, ...").
  Version is in `/etc/glversion`. Factory default IP 192.168.8.1 (this setup: `MUDI7_IP` in `.env`).
- Package manager: `opkg`. GUI is GL's "oui": menu entries are JSON files in
  `/usr/share/oui/menu.d/`, views are `/www/views/gl-sdk4-ui-*.common.js.gz`.
- The "Cloud Services" menu comes from `account.json` (`"parent": "cloud"`), owned by
  `gl-sdk4-ui-account`. The script also finds any other `"parent": "cloud"` menu file and
  removes the package that owns it (looked up via `/usr/lib/opkg/info/*.list`).
- `gl-sdk4-cloud` (main GoodCloud client) was **not** shipped on 4.10.4, but it is kept in the
  candidate list for other firmware.
- `gl-sdk4-mpifd` is used only by AstroWarp's `mptun` (checked: only `/etc/init.d/mpifd` and
  `/lib/functions/mptun.sh` reference it).
- Harmless noise during `opkg remove`: `ubus call service delete ... (Not found)` (it is filtered out).
- Do NOT confuse with: `stubby`/`chrony` entries mentioning Cloudflare DNS/NTP (not cloud
  services), and `openvpn_init_tap_s2s` (part of the OpenVPN package).
- Tor/ZeroTier (removed by hand 2026-11-25, not in the script): packages `gl-sdk4-ui-torview`,
  `gl-sdk4-tor`, `tor`, `tor-geoip`, `gl-sdk4-ui-zerotierview`, `gl-sdk4-zerotier`, `zerotier`, plus the
  orphaned libs `libminiupnpc` and `libnatpmp1` (used only by zerotier). Their other deps (libevent2-7,
  libcap, libexecinfo, libatomic1, libstdcpp6, kmod-tun, ip-full, libuci-lua, libopenssl3, zlib)
  are shared with other packages and must stay. Check with `opkg whatdepends <pkg>`.
  Backup: `/root/tor-zerotier-backup-20261125-155651.tgz`. `/etc/config/zerotier` is a modified
  conffile that `opkg remove` leaves behind; delete it by hand.
- Other services removed by hand 2026-11-25 (not in the script), at the user's choice:
  AdGuard Home (`gl-sdk4-ui-adguardhome`, `gl-sdk4-adguardhome`, `adguardhome-conntrack`), captive
  portal (`gl-sdk4-portal`, `kmod-wifidog-ng`), RADIUS (all `freeradius3*`, `libtalloc`), EdgeRouter
  (`gl-sdk4-ui-edgerouter`, `gl-sdk4-edgerouter`, `dhcpdiscover`), GL DDNS (`gl-sdk4-ui-dynamicdns`,
  `gl-sdk4-ddns`). `kmod-loop` was deliberately kept even though opkg reports it unused (generic module).
  Backup: `/root/misc-services-backup-20261125-160127.tgz`. `/etc/AdGuardHome` and `/etc/freeradius3`
  are left behind by opkg; delete them by hand.
- **The user chose to KEEP** (don't propose removing again without asking): DPI/netifyd + gl-dpi,
  NAS/file sharing, SMS tools, VPN servers, Tailscale, Qualcomm mesh. (`glinet-mudi7-remove-vpn.sh` exists but has not been
  applied to this unit; only dry runs.)
- VPN packages (4.10.4, checked 2026-12-11; `glinet-mudi7-remove-vpn.sh`): OpenVPN server `gl-sdk4-ui-ovpnserver` + `gl-sdk4-ovpn-server`
  (config `/etc/config/ovpnserver`, netifd proto `ovpnserver`), WireGuard server `gl-sdk4-ui-wgserver` + `gl-sdk4-wg-server`
  (`/etc/config/wireguard_server`), clients `gl-sdk4-ovpn-client` (`/etc/config/ovpnclient`) and `gl-sdk4-wg-client` (`/etc/config/wireguard`)
  behind one UI package `gl-sdk4-ui-vpn-client` (menu `vpn-client.json`, no deps), Tailscale `gl-sdk4-ui-tailscaleview` + `gl-sdk4-tailscale`
  + `tailscale` (init `tailscale`, state `/etc/tailscale`, firewall zone `tailscale0` left in place). Shared and kept: `gl-sdk4-vpn-client`
  (init `vpn-client`, route policy, stubby/dnscrypt-vpn), `gl-sdk4-vpn-policy`, `gl-sdk4-vpn-utils`, kmods (wireguard, ovpn-dco, amneziawg).
  `gl-sdk4-ui-vpndashboard` is UI only. `newstrongswan*` (IPsec) has no GUI and is not handled.
  **Gotcha:** `/usr/bin/setup_tap_s2s` belongs to `gl-sdk4-ovpn-server` but is called by the OpenVPN client's TAP mode (`ovpnclient-up/down`,
  `set_tap_s2s_client.sh`, `openvpn_init_tap_s2s`); the script keeps that file when only the server goes. Server/client interfaces
  exist only while running (`ubus list network.interface.*`), so the script `ifdown`s any `ovpnserver*`/`wgserver*`/`ovpnclient*`/`wgclient*`.
  opkg feeds are GL's own (`fw.gl-inet.com/releases/sdx72_v1.2/...`), so `opkg install` can put packages back. The MAC blocklist
  (`gl-black_white_list`) is in active use.
- netifyd's `sink-http` plugin is enabled and points at `https://sink.netify.ai/v1/` with device UUID
  headers, but as of 2026-11-25 nothing feeds it: only `proc-core` (disabled) lists it as a sink, and
  the aggregator writes to the local `sink-socket` only. Worth rechecking after firmware upgrades.
- `opkg remove` of a dependency chain (e.g. freeradius3) only removes leaves per pass. Remove in leaf
  order, one at a time, or repeat. Firewall `[!] Section ...` warnings during removal are pre-existing
  fw4 config noise, not errors.
- Avoid `grep -r` over `/usr/lib/lua` and the like: it takes more than 2 minutes on this device.

## Device: Comet PoE KVM (GL-RM4PE), `glinet-rm4pe-remove-cloud.sh`, `glinet-rm4pe-remove-vpn.sh`

- Buildroot 2024.02 on Rockchip RV1126B. Model and version are in `/etc/version`
  (`RK_MODEL=`, `RK_VERSION=`). `/etc/os-release` does not reliably contain them.
- **No package manager.** Root is an overlayfs (upper layer `/userdata/overlay/upper`, lower layer `/rom`).
  Edits persist across reboots; a firmware upgrade resets them.
- SysV init: `/etc/init.d/rcS` loops over `/etc/init.d/S??*`, sourcing `*.sh` files and running
  the rest as `$i start`. Disable a service by **moving** its script out of the glob (to
  `/etc/init.d/disabled-cloud/`). That's more robust than chmod, because `*.sh` scripts are sourced
  regardless of permissions and other code may call them via `sh`.
- Cloud pieces: `/usr/bin/gl-cloud` (eco/Lua, config `/etc/glinet/gl-cloud.conf`),
  `/usr/bin/rtty` (+ `check_rtty_status.sh`, starts only when cloud is enabled and bound),
  `/usr/bin/gl_aw` (AstroWarp `mptun` WireGuard-style tunnel, config `/etc/mptun/mpnet.json`),
  `/usr/bin/gl-p2p-daemon` (killed by `S99gl-cloud stop`).
- kvmd (Python, `/usr/lib/python3.12/site-packages/kvmd/apps/kvmd/api/`) exposes
  `api/astrowarp/*` (enable/bind/unbind/status). The GUI's cloud page talks to it. That is why the
  binaries get `chmod a-x`: so toggling cloud in the API can't relaunch them.
- **`chmod -x` is not enough**: with umask 022 GNU chmod only clears the owner bit. Use `chmod a-x`.
- `gl-pion` (pion WebRTC, 10 MB) is restarted by kvmd's `api/system`, has mDNS/ICE UDP sockets
  and connects to `ws://kvmd/hid`. It was left alone because it may serve local video. Only
  disable it after confirming the local web console works without it.
- VPN apps (`glinet-rm4pe-remove-vpn.sh`): `S99tailscale` (`/usr/bin/tailscaled`, state in `/etc/kvmd/user/tailscale/`,
  enable flag in `/etc/kvmd/user/tailscale.json`), `S99zerotier` (`/usr/bin/zerotier-one`, with
  `zerotier-cli`/`zerotier-idtool` symlinks, enable flag in `/etc/kvmd/user/zerotier.json`), `S99netbird`
  (`/usr/bin/netbird`, `/etc/kvmd/user/netbird.json`). Each one only starts if its JSON has `enable: true`.
  When started they append forwarding sysctls to `/etc/sysctl.conf`; the script does not revert those.
  Interfaces when running: `tailscale0`, `zt*`, `wt0`.
- `S99test_mqtt` is a factory test, gated on `/etc/glinet/enable_testing`. Not cloud; leave it.
- GUI: a Vue + antd single-page app in `/usr/share/kvmd/glweb/` (served by nginx,
  config in `/etc/kvmd/nginx/`). The old PiKVM UI in `/usr/share/kvmd/web` is not the main UI.
  - Everything lives in one minified bundle `assets/index-<hash>.js` (~1 MB). Names change
    between firmware builds, so match on string keys, not on identifiers.
  - The Settings dialog menu is an array like
    `const tn=[new Vi(0,"settings.usb",...),...,new Vi(4,"settings.cloud","gl-kvm-cloud-solid"),new Vi(5,...)]`.
    The script removes the `settings.cloud` element with the BRE
    `,new [A-Za-z_$][A-Za-z0-9_$]*([0-9]*,"settings\.cloud","[^"]*")`.
    The app already filters CLOUD out of this list in one of its own modes, so removing it is safe.
  - `$t("settings.cloud")` also appears as the heading inside the cloud page component.
    That's expected; don't use a bare `"settings.cloud"` grep for verification.
  - The **Apps Center** (header button, component `headerAppsCenter`) renders exactly three cards:
    `tailscaleControl`, `zerotierControl`, `netbirdControl`. Removing all VPN apps hides the whole button by
    inserting `return()=>null;` at the start of its setup:
    `s/__name:"headerAppsCenter",setup(\([a-z]*\)){/&return()=>null;/`. It is mounted twice (desktop
    header and mobile drawer), and both use the same component. The apps store `init()` (status polling)
    is only called from `tailscaleControl`, so no VPN API calls happen once it's hidden.
  - Syntax-check a patched bundle locally (the device has no Node): copy it to the scratchpad as `.mjs`
    and run `node --check`.
  - Since 2026-12-11 `remove-cloud.sh --restore` is surgical: python3 finds `<previous entry>,new X(n,"settings.cloud",...)` in the
    original bundle backup (`/userdata/cloud-removal-backup/`, taken before the first patch, never overwritten) and re-inserts the
    cloud entry after that previous entry in the live bundle, so VPN and keyboard patches survive. Tested in a container: restore +
    re-apply is byte-identical, and the menu array equals the original.
  - `remove-vpn.sh` parks init scripts in `/etc/init.d/disabled-vpn/` (and migrates the ones the old `--vpn` left in `disabled-cloud/`);
    `remove-cloud.sh --restore` only moves `S99gl-cloud`/`S99rtty` back. Process checks use `pgrep -x <name>` and app names are passed
    to the device as a letter code: `pkill -f netbird` would also match the ssh session's own `sh -c "... netbird ..."` command line.
  - No precompressed `.js.gz` files on V1.10.3 (only `index.html.gz`).
- **"Display Keyboard" header button** (`glinet-rm4pe-add-keyboard-button.sh`): the top-left header bar is
  component `headerFeatures`. It renders `headerSession, headerToolBox, headerExternal, ..., headerHelpBox`
  twice (desktop bar and mobile drawer), and each button is a `featureItem` (props `title`, `open`, `icon`).
  The virtual keyboard state lives in the store used by `keyboardSettings`:
  shown = `usbStore.enableKeyboard && vk.virtualKeyboardFixed || vk.virtualKeyboardFloat`, toggled with
  `vk.setVirtualKeyboardStatus(Si.FIXED|Si.FLOAT|Si.CLOSED)` (`Si`: FLOAT=0, FIXED=1, CLOSED=2). Icon
  `gl-kvm-keyboard` is in the sprite. The patch is too involved for sed, so it uses **python3, which the device has**
  (kvmd is Python 3.12). It captures the minified identifiers by regex from `headerToolBox` and
  `keyboardSettings`, then injects `__glkb=le({__name:"headerVirtualKeyboard",...})` between
  `/*glkb-start*/.../*glkb-end*/` right after the `headerToolBox` definition. It also adds
  `ue(__glkb),` after both `ue(<toolbox>),` calls. `--restore` removes exactly that, so it is safe alongside the
  cloud script's patches. Bundle is served `Cache-Control: no-cache`, so a plain reload is enough.
- **Toolbar shortcuts** (same script, markers `/*glsc-start*/.../*glsc-end*/`, var `__glsc`): the virtual
  keyboard toolbar is component `virtualKeyboardHeader` (used by both the docked and floating keyboard). It renders
  `[Fix|Float] <empty default slot> [Close]` with `Me("BaseButton")`; the patch inserts `ue(__glsc),` before
  that slot. Saved shortcuts come from component `shortcutBox` (Toolbox → Shortcut, shows only 4 unless "Show all"):
  list = `ps(xn.SHORTCUTS).value` (items `{label, keys}`, max 30), label text `Ni(item)`, send with
  `ns.sendShortcutKey(item.keys)` (forced send, works even when keyboard capture is off). `BaseButton` itself
  lives in `vendor-gl/`, registered globally. The injected component uses plain `createVNode` (no blocks or
  patch flags) so Vue fully diffs it. Its buttons cancel `mousedown` (keeps focus on the keyboard div, whose
  blur handler disables keyboard capture in float mode) and stop `mousedown`/`touchstart` from reaching the floating
  keyboard's drag handle (`Mm(...)` listens on the header wrapper). The patcher's `check` prints
  `clean|partial|outdated|patched`; `apply` adds whichever piece is missing and replaces outdated ones.
  Versioning: `TAGS` in the patcher (glsc is `/*v3*/`, written right after its start marker). Bump it whenever
  the injected code changes.
  `BaseButton` (vendor-gl `baseButton`) defaults to `size:"small"`, `shape:"round"` (pills, like Fix/Close). The shortcut
  buttons pass `shape:"default"` (square corners, like the Toolbox's shortcut buttons). The user found the pills looked odd (v3).
  v2 layout: one row (`nowrap`). A hidden, zero-size, `overflow:hidden` copy of all buttons plus a "..." button is
  measured with a `ResizeObserver` (on the container and on that copy, so list changes re-fit too). The overflow goes into
  an absolutely positioned panel (`bordered bg-surface1`) under "...". It closes on a click outside (document
  `mousedown`/`touchstart` in the capture phase, because the buttons stop propagation) or after sending.
  Vue `ref`/`onMounted`/`onUnmounted` are captured from `shortcutBox` and the `Mm` drag helper.
  Runtime test harness: Vue 3 + jsdom in the scratchpad with stubbed `offsetWidth`/`ResizeObserver` (the device has no Node).
- **The device is fragile under load** (load average ~10 at idle from video streaming). Running
  `strings` on a 10 MB binary made SSH drop for about a minute. Keep remote commands light:
  `grep -ao` with tight patterns, no recursive greps over large trees.
  Use `-o ServerAliveInterval=10`.
- IP in this setup: `RM4PE_IP` in `.env`. SSH alias `rm4pe` in `~/.ssh/config` (root, `~/.ssh/id_rsa`).
- SSH is Dropbear (`/etc/init.d/S50dropbear`, which sources `/etc/default/dropbear` for `DROPBEAR_ARGS`).
  Since 2026-11-25 it is **key-only**: `/etc/default/dropbear` sets `DROPBEAR_ARGS="-s"`, and
  `/root/.ssh/authorized_keys` holds the user's single `ssh-rsa` key. Fallback if the key is lost:
  the web UI terminal (ttyd). `/etc/dropbear` shipped as world-writable (777) and was set to 700.
  A firmware upgrade may undo both; check after upgrading.
  To restart Dropbear remotely without losing the session:
  `(nohup /etc/init.d/S50dropbear restart >/tmp/dropbear-restart.log 2>&1 &)`.

## Device: Comet with touchscreen (RMQ1), `glinet-rmq1-remove-cloud.sh`, `glinet-rmq1-remove-vpn.sh`, `glinet-rmq1-add-keyboard-button.sh`

- `/etc/version`: `RK_MODEL=RMQ1`, `RK_VERSION=V1.8.7 release1`. AXera AX620Q SoC (armv7l), Buildroot, same kvmd/Vue GUI
  family as the RM4PE (`/usr/share/kvmd/glweb/`), but the web bundle is split into lazy chunks (`mainPage-*.js`, `kvmPage-*.js` ...).
  It has a built-in touchscreen run by `/usr/sbin/gl_kvm_gui` (LVGL; init `S39gl-kvm-gui`, config `/etc/glinet/kvm-gui.conf`:
  LockScreen, Brightness, `SessionNotify`, CloudService ...).
- No `sftp-server`, so `scp` fails: copy files with `ssh root@<ip> 'cat <file>' > local`. The device `curl` is broken
  (`undefined symbol: curl_global_trace`); use python3 for local HTTP. The SSH key login works.
- **"Swipe to Accept"** on the screen = **Manual Approval** (kvmd "two-step login"): after a correct password login, the
  remote session waits until someone swipes to accept on the device screen. Setting: `kvmd.auth.two_step_login.enabled`
  in `/etc/kvmd/user/boot.yaml` (true on this unit). API in `kvmd/apps/kvmd/api/auth.pyc`: `GET/PUT /api/auth/two_step_login`
  (`{"enabled": bool}`, saved via `config_utils` to boot.yaml), plus `two_step_pending|approve|reject|complete`. The screen
  toggles it under its Session settings ("Manual Approval", only offered once a device access password is set). The web GUI has
  no toggle (it only implements the login side: `/api/auth/two_step_complete`). Unauthenticated calls on `/run/kvmd/kvmd.sock` get 403.
- **2026-12-06: Manual Approval disabled on this unit**, at the user's choice: `enabled: false` in boot.yaml (edited only that
  line with awk; boot.yaml also has `otg.devices.rndis.enabled`), then `/etc/init.d/S98kvmd restart`
  (run with nohup in the background). Backup: `/userdata/manual-approval-backup/boot.yaml`. Verified: `kvmd -m` shows
  `two_step_login.enabled: false`, web UI HTTP 200. To undo: copy the backup back, then restart kvmd. A firmware upgrade
  may reset it. `pgrep -f kvmd/main` over ssh also matches the ssh command line itself.
- **Cloud** (`glinet-rmq1-remove-cloud.sh`): same pieces as the RM4PE minus `gl-p2p-daemon`/NetBird (not shipped):
  `S99gl-cloud` (runs `eco /usr/bin/gl-cloud` + `check_cloud_status.sh`), `S99rtty` (needs `/etc/rtty_conf`, absent), `gl_aw`,
  `/usr/bin/get_bindlink` (eco). `gl-cloud.conf` was already `enable:false`. kvmd's `api/astrowarp` and the touchscreen
  (`gl_kvm_gui`, "Remote Access" Cloud/LAN mode) both call `/etc/init.d/S99gl-cloud start|stop|restart`, so moving it blocks
  both. GUI: cloud is the header button component `cloudControl` (dialog `cloudDialogOpen`, API `api/astrowarp/*`), not a
  Settings entry. It and `headerAppsCenter` (Tailscale + ZeroTier cards) are in `kvmPlayer-*.js` and are hidden with
  `/*glcl*/return()=>null;` inserted after `setup(e){`. The sed works with BusyBox (tested on a /tmp copy: hide/unhide byte-identical).
  `gl_kvm_monitor` (eco/Lua, ubus) and `repeater` (Wi-Fi) are local, not cloud. Don't `cat /etc/glinet/gl-repeater.conf` into
  logs or output: it holds the Wi-Fi PSK.
- **GUI chunks** (`glinet-rmq1-add-keyboard-button.sh`): `headerToolBox`/`headerFeatures` are in `kvmPlayer-*.js`;
  `keyboardSettings`, `shortcutBox`, `virtualKeyboardHeader` and `floatVirtualKeyboard` are in `kvmPage-*.js`. Both import from
  `index-*.js`. The keyboard store (export `a2`), config store (`a3`) and status enum (`a5`) are index exports; kvmPlayer
  already imports a2/a3, and the patch adds `a5 as __glkb_1` inside `/*glkb-start*/.../*glkb-end*/` markers in its import list.
  The patcher maps locals through the import lists, so it doesn't hardcode export names. This firmware's keyboard switch has no
  `usbStore.enableKeyboard` condition. The patcher takes the asset dir, writes changed files to an out dir, and the shell installs
  them (backing up each once).
  **Lesson:** injected code must not use short local names. Here `i` is Vue's `openBlock` and `o` is `createVNode`, and a local
  `i=()=>...` silently broke the render. All injected locals are `gl`-prefixed, and the patcher refuses if a captured name starts with `gl`.
  (The RM4PE script's button uses short locals and works only because its captures happen not to collide.)
- nginx serves `/usr/share/kvmd/glweb` with `loc-nocache.conf` (no-store), so chunk edits show on a plain reload.
- **Touchscreen** (`gl_kvm_gui`, `glinet-rmq1-hide-screen-cloud.sh`): everything is in **`rmq1-screen/`**. The patch is
  `rmq1-screen/gl_kvm_gui_patch.py` (one copy, streamed to the device by the script and used by the firmware build). The disassembly tools and
  the full analysis (addresses, LVGL functions, navigation map, text table) are in `rmq1-screen/README.md`; update notes about the screen there.
  The patch fits only V1.8.7's binary (sha256 `cf524a53…`) and refuses anything else.
  Other RMQ1 cloud UI: web header `cloudControl` only; the first-setup wizard's Remote Access choice is left alone.
- **Firmware build** (`glinet-rmq1-build-firmware.sh` + `firmware-build/`: Dockerfile, docker-compose.yml, build.sh, ubi_rootfs.py):
  - Downloads the official .swu (SHA-256 from the firmware API), applies the same changes as the three device scripts and repacks it.
    The keyboard patcher is extracted from its script's `cat > "$PATCHER" <<'PY'` heredoc; keep that form.
  - Package format: cpio `-H crc`. sw-description must stay first, and member order is kept.
  - Only `sha256sums.txt` protects the package: `recovery.sh` checks it, and there is no signature over sw-description or the rootfs.
    Bootloader, kernel, dtb and recovery are signed and kept as they are. The kernel mounts the rootfs as plain SquashFS
    (`root=/dev/ubiblock0_0`, no dm-verity).
  - kvmd's `api/upgrade` start handler skips `fwtools verify` (signature) and `check_image_validity` when the model is rmq1, and runs
    `swupdate_start.sh -i /userdata/update.img [-K]` directly. Checked in `upgrade.pyc` with `rmq1-screen/tools/pycdis.py`.
  - The original SquashFS is zstd level 19, 256 KiB blocks, one id (all root), no xattrs. `mksquashfs ... -all-root` reproduces that.
  - UBI: PEB 256 KiB, VID header at 4096, data at 8192; layout volume in PEBs 0-1, then rootfs (static, vol 0, reserved 620 LEBs), soc,
    opt, userdata, all with sqnum 0. `ubi_rootfs.py` rewrites only the rootfs PEBs; its `selftest` rebuilds the original image
    byte-identical, and the other volumes stay byte-identical.
  - Verified 2026-12-06 (V1.8.7, `--vpn`): the only rootfs differences are the intended ones, and `gl_kvm_gui`, `kvmPlayer` and `kvmPage`
    match the files live on the RMQ1. **Not flashed yet.** Preinst `ubiformat`s mtd11, so userdata is reset to the image's copy unless kvmd
    keeps the configuration (`-K`, "keep settings").
- Tests for both scripts: local copies of all `assets/*.js` (apply, idempotent, remove byte-identical, `node --check`, the
  combined keyboard + glcl file too), the jsdom harness for both injected components using the real captured minified names,
  and dry runs against the device (2026-12-06).

## History

- 2026-11-25: Mudi 7 cleaned manually, then the script was written (verified with a dry run
  against the already-clean device). RM4PE script written and applied to the RM4PE. First run
  exposed the `chmod -x`/umask bug and an over-broad verification grep; both fixed and re-run.
  Verified: cloud services not running, Cloud menu entry removed, web UI HTTP 200.
- 2026-11-25: RM4PE made key-only SSH (see above). Added `--vpn`; flags can now be combined in any order.
  Applied `--vpn` to the RM4PE: Tailscale/ZeroTier/NetBird disabled (none were configured),
  Apps Center hidden, live bundle passed `node --check`, web UI HTTP 200.
- 2026-12-04: Added `glinet-rm4pe-add-keyboard-button.sh` ("Display Keyboard" header button). Patch tested on
  a local copy of the live bundle (apply/idempotent/remove byte-identical, `node --check` OK) and
  dry-run against the RM4PE. Applied to the RM4PE: live bundle identical to the tested patch, passed
  `node --check`, web UI HTTP 200, second run was a no-op.
- 2026-12-06: Keyboard script now also adds all saved shortcuts to the virtual keyboard toolbar (glsc).
  Tested on local copies (apply on live bundle adds only glsc; idempotent; remove byte-identical to backup;
  `node --check` OK) and dry-run against the RM4PE (state `partial`, patch OK, HTTP 200). Applied to the RM4PE: live bundle identical
  to the tested patch, passed `node --check`, web UI HTTP 200, second run was a no-op.
- 2026-12-06: glsc v2: one row with "..." overflow panel instead of wrapping. Tested: upgrade from v1 (`outdated` to
  `patched`), idempotent, remove byte-identical, `node --check`, Vue 3 + jsdom runtime test, dry-run against the RM4PE. Applied to the RM4PE: live bundle
  identical to the tested patch, `node --check` OK, web UI HTTP 200, second run was a no-op.
- 2026-12-06: Device IPs moved out of the scripts into `.env`. The IP argument is now optional.
  Tested resolution (argument > environment > `.env`, quotes/comments/CRLF, missing `.env`, `--help`) with a stub ssh, plus a
  real dry run of the keyboard script against the RM4PE.
- 2026-12-06: Renamed `glinet-rm4pe-keyboard-button.sh` to `glinet-rm4pe-add-keyboard-button.sh`. Paths on the device
  (`/userdata/keyboard-button-backup/`, `/*glkb*/` and `/*glsc*/` markers) are unchanged, so existing installs keep working.
- 2026-12-06: glsc v3: square-cornered shortcut buttons (`shape:"default"`). Tested locally (upgrade from v2, idempotent,
  remove byte-identical, `node --check`, jsdom) and dry-run against the RM4PE.
- 2026-12-06: Added `glinet-rmq1-remove-cloud.sh` and `glinet-rmq1-add-keyboard-button.sh` (RMQ1, V1.8.7) and applied both to
  the RMQ1 (remove-cloud with `--vpn`; Tailscale/ZeroTier weren't configured). Verified: no cloud/VPN processes, the 4 init
  scripts are in `disabled-cloud/`, live kvmPage/kvmPlayer byte-identical to the locally tested patches (kvmPlayer carries the
  keyboard and glcl patches), `node --check` OK, HTTP 200, second runs no-ops. Note: the keyboard backup of kvmPlayer was taken
  after the glcl patch. Both restores are surgical, so this doesn't matter.
- 2026-12-06: Analysed the RMQ1 firmware image (V1.8.7) and added `glinet-rmq1-hide-screen-cloud.sh` (binary patch of `gl_kvm_gui`:
  home cloud icon and Settings Cloud tile hidden, Cloud page switch inert). Dry run, then applied to the RMQ1: installed binary sha256
  `2a40de8a…`, screen app running, home screen framebuffer shows no cloud icon, second run a no-op. The Settings tile still needs checking by hand on the screen.
- 2026-12-06: The user confirmed the touchscreen patch works on the screen. Moved the touchscreen patch and tools into `rmq1-screen/`.
  Added `glinet-rmq1-build-firmware.sh` + `firmware-build/` (Docker). It built a V1.8.7 `--vpn` image that matches the device files; not flashed.
- 2026-12-06: Added `--keep-tailscale|--keep-zerotier|--keep-netbird` to both remove-cloud scripts and the RMQ1 firmware build. In both GUIs each
  VPN store is independent: ZeroTier/NetBird read only `appsDialogOpen` from the Tailscale store, which `headerAppsCenter` sets, and the
  ZeroTier/NetBird stores are created only by their own cards. So hiding any card with `return()=>null;` is safe; on the RM4PE, hiding
  `tailscaleControl` only skips the Tailscale store's own `init()`. The RMQ1 marks the inserted text with `/*glcl*/`, the RM4PE inserts a bare
  `return()=>null;` (as for the Apps Center). The sed expressions were tested on /tmp copies on both devices (`node --check` OK, reverse
  byte-identical to the live file). Dry runs against both: `--keep-tailscale` plans re-enable + show Apps Center + hide the other cards, and
  plain `--vpn` is still a no-op. Built a V1.8.7 `--keep-tailscale` image (checks passed). Not applied to either device.
- 2026-12-06: Added `configure.sh` (interactive walkthrough). Tested through a pty with /bin/bash 3.2: every device/action path, VPN to
  `--vpn --keep-*` mapping, the cloud auto-tick prompt, `.env` IP default, preview-only (real dry runs against the RMQ1), and declining after a preview.
- 2026-12-06: Moved all `glinet-*.sh` into `scripts/` (`configure.sh` stays in the root). Paths were updated for `.env` lookup, the touchscreen patch,
  the build wrapper, `firmware-build/build.sh` and `configure.sh`. Verified: dry runs from the root, from `scripts/` and from `/`; a firmware build;
  a `configure.sh` preview.
- 2026-12-11: Split VPN handling out of the cloud scripts into `glinet-<model>-remove-vpn.sh` (Mudi 7, RM4PE, RMQ1): only the named
  servers/clients are removed (`--all` for every one). Added `glinet-mudi7-remove-vpn.sh` (opkg; see the Mudi 7 section). The KVM scripts
  get `--restore [--<app>]`, `/etc/init.d/disabled-vpn/`, and GUI state derived from what's disabled. The RM4PE cloud `--restore` became
  surgical. The RMQ1 build takes `--tailscale|--zerotier|--netbird|--all-vpn` (output `-custom-novpn` / `-custom-no-<app>`). `configure.sh`
  lists each VPN piece per device (and per app under Undo). Tested: dry runs against the Mudi 7 (`--all`, `--openvpn-server` alone keeps
  `setup_tap_s2s`) and the RM4PE; full runs of both KVM scripts in an Alpine (BusyBox) container with the live RM4PE bundle and the
  official RMQ1 V1.8.7 assets (every remove/restore round trip byte-identical, `node --check` OK); RMQ1 builds `--all-vpn` and
  `--zerotier --netbird` passed their checks; `configure.sh` through a pty (Mudi 7 and RM4PE previews ran real dry runs). The RMQ1 was
  offline (SSH timeout), so nothing was run against it. Nothing was applied to any device.
