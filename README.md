# GL.iNet device scripts

Scripts for GL.iNet devices. The `remove-cloud` scripts remove GL.iNet's cloud services (GoodCloud, AstroWarp,
rtty remote terminal, site-to-site, P2P remote access) and hide the cloud pages in the web GUI. The `remove-vpn`
scripts remove only the VPN servers and clients you name. Others add keyboard features to the Comet KVM's web GUI. Each runs from your Mac and connects to the device
over SSH as `root`.

## Quick start: `./configure.sh`

```bash
./configure.sh
```

An interactive walkthrough:

1. Pick the device.
2. Pick what to do: change the device, build RMQ1 firmware, or undo changes.
3. Tick the features you want: cloud removal, which VPN servers/clients to remove, the keyboard button, the touchscreen Cloud.
4. Confirm the device address (taken from `.env`).
5. See the exact commands, then choose: **preview first** (dry run, then it asks before changing anything), apply now, or preview only.

Keys: Up/Down (or k/j), Space to tick, Enter to continue, q to quit. It only runs the scripts below, so you can also call them directly.

## Scripts

All scripts are in [`scripts/`](scripts/) and can be run from any directory. They read `.env` from the repo root.
`configure.sh` (above) stays in the root.

| Script | Device | What it does | Last tested against | Last tested |
|---|---|---|---|---|
| [`glinet-mudi7-remove-cloud.sh`](#mudi-7-glinet-mudi7-remove-cloudsh) | Mudi 7 (GL-E5800) travel router | Removes cloud packages and the "Cloud Services" menu | firmware 4.10.4 (OpenWrt 23.05.4) | 2026-12-11 (dry run on a device already cleaned by hand) |
| [`glinet-mudi7-remove-vpn.sh`](#vpn-servers-and-clients--remove-vpnsh) | Mudi 7 (GL-E5800) travel router | Removes the VPN servers/clients you name (OpenVPN/WireGuard server and client, Tailscale) | firmware 4.10.4 (OpenWrt 23.05.4) | 2026-12-11 (dry run) |
| [`glinet-rm4pe-remove-cloud.sh`](#comet-rm4pe-glinet-rm4pe-remove-cloudsh) | Comet PoE KVM (GL-RM4PE) | Disables cloud services and hides the Cloud page | firmware V1.10.3 release1 (Buildroot 2024.02) | 2026-12-11 (dry run; applied 2026-11-25) |
| [`glinet-rm4pe-remove-vpn.sh`](#vpn-servers-and-clients--remove-vpnsh) | Comet PoE KVM (GL-RM4PE) | Disables the VPN apps you name (Tailscale, ZeroTier, NetBird) and hides them in the Apps Center | firmware V1.10.3 release1 | 2026-12-11 (dry run) |
| [`glinet-rm4pe-add-keyboard-button.sh`](#comet-rm4pe-display-keyboard-button-glinet-rm4pe-add-keyboard-buttonsh) | Comet PoE KVM (GL-RM4PE) | "Display Keyboard" header button + all saved shortcuts in the virtual keyboard toolbar | firmware V1.10.3 release1 (GUI bundle `index-Bbkxcuu2.js`) | 2026-12-06 (applied) |
| [`glinet-rmq1-remove-cloud.sh`](#comet-rmq1-glinet-rmq1-remove-cloudsh) | Comet KVM with touchscreen (RMQ1) | Disables cloud services and hides the Cloud header button | firmware V1.8.7 release1 | 2026-12-06 (applied, together with the VPN apps) |
| [`glinet-rmq1-remove-vpn.sh`](#vpn-servers-and-clients--remove-vpnsh) | Comet KVM with touchscreen (RMQ1) | Disables the VPN apps you name (Tailscale, ZeroTier) and hides them in the Apps Center | firmware V1.8.7 release1 | 2026-12-11 (tested on the firmware's files in a container; not run on the device yet) |
| [`glinet-rmq1-add-keyboard-button.sh`](#comet-rmq1-display-keyboard-button-glinet-rmq1-add-keyboard-buttonsh) | Comet KVM with touchscreen (RMQ1) | Same as the RM4PE keyboard script, for this firmware's split GUI | firmware V1.8.7 release1 (chunks `kvmPlayer-45aL06BU.js`, `kvmPage-iHMLxxK7.js`) | 2026-12-06 (applied) |
| [`glinet-rmq1-hide-screen-cloud.sh`](#comet-rmq1-touchscreen-cloud-controls-glinet-rmq1-hide-screen-cloudsh) | Comet KVM with touchscreen (RMQ1) | Hides the Cloud icon and Settings tile on the built-in touchscreen; the Cloud page switch does nothing (binary patch) | firmware V1.8.7 release1 (`gl_kvm_gui` sha256 `cf524a53…`) | 2026-12-06 (applied, checked on the screen) |
| [`glinet-rmq1-build-firmware.sh`](#comet-rmq1-modified-firmware-glinet-rmq1-build-firmwaresh) | Comet KVM with touchscreen (RMQ1) | Builds a modified `.swu` from the official firmware with all of the above already applied (Docker) | firmware V1.8.7 release1 | 2026-12-11 (built and verified, not flashed) |

On other firmware versions, run with `--dry-run` first: the scripts look for specific packages, files and
GUI code, and stop with a message if they can't find them.

## Setup: device IPs

Device IPs are never hardcoded in the scripts. They live in `.env`, which is committed **without values**.
Fill it in, then tell git to ignore your local edits so the IPs are never committed:

```bash
# edit .env: MUDI7_IP=..., RM4PE_IP=..., RMQ1_IP=...
git update-index --skip-worktree .env
```

A script uses its first argument as the IP if you give one (e.g. `./scripts/glinet-rm4pe-remove-cloud.sh 10.1.2.3`),
otherwise `MUDI7_IP` / `RM4PE_IP` / `RMQ1_IP` from the environment, otherwise from `.env`. Hostnames and SSH aliases work too.

## Usage

```bash
# Mudi 7
./scripts/glinet-mudi7-remove-cloud.sh
./scripts/glinet-mudi7-remove-cloud.sh --dry-run                         # preview only
./scripts/glinet-mudi7-remove-vpn.sh --openvpn-server --wireguard-server # only the VPN servers
./scripts/glinet-mudi7-remove-vpn.sh --all --dry-run                     # preview removing every VPN

# Comet RM4PE
./scripts/glinet-rm4pe-remove-cloud.sh
./scripts/glinet-rm4pe-remove-cloud.sh --dry-run           # preview only
./scripts/glinet-rm4pe-remove-cloud.sh --restore           # undo (cloud only)
./scripts/glinet-rm4pe-remove-vpn.sh --zerotier --netbird  # remove these two, leave Tailscale alone
./scripts/glinet-rm4pe-remove-vpn.sh --all                 # remove all three
./scripts/glinet-rm4pe-remove-vpn.sh --restore --tailscale # turn Tailscale back on

# Comet RMQ1 (same options as the RM4PE)
./scripts/glinet-rmq1-remove-cloud.sh
./scripts/glinet-rmq1-remove-vpn.sh --all --dry-run
```

You can run the scripts more than once. On a device that's already clean
they report that there's nothing to do (Mudi 7) or skip the steps already done (RM4PE, RMQ1).

After running a script, hard-refresh the browser (Cmd+Shift+R) so the GUI
change shows up.

**A firmware upgrade or factory reset restores the cloud services.** Run the
script again afterwards.

## What gets removed

### Mudi 7 (`glinet-mudi7-remove-cloud.sh`)

OpenWrt-based, so cloud components are removed with `opkg remove`:

| Package | Purpose |
|---|---|
| `gl-sdk4-ui-account` | "Cloud Services" menu page in the web GUI |
| `aw-s2s` | AstroWarp multipath tunnel client (`mptun`, `api.astrowarp.net`) |
| `gl-sdk4-mpifd` | Interface daemon used only by AstroWarp |
| `gl-sdk4-s2s` | Cloud site-to-site VPN |
| `gl-sdk4-rtty`, `rtty-openssl` | GoodCloud remote SSH / web terminal |
| `gl-sdk4-p2p-daemon` | GoodCloud P2P remote access |
| `gl-sdk4-cloud`, `gl-cloud`, `gl-sdk4-ui-cloud`, ... | GoodCloud client (removed if present; not shipped on 4.10.4) |

It also removes any other GUI menu file under the `cloud` parent, deletes
leftover configs and reloads the web UI.
Backup on the router: `/root/cloud-backup-<timestamp>.tgz`. VPN servers and clients are
[a separate script](#vpn-servers-and-clients--remove-vpnsh).

### Comet RM4PE (`glinet-rm4pe-remove-cloud.sh`)

Buildroot-based with no package manager. Services are **disabled** rather
than uninstalled, and the originals stay in the read-only `/rom` image:

- Sets `enable: false` in `/etc/glinet/gl-cloud.conf`
- Stops `gl-cloud`, `rtty`, the AstroWarp tunnel (`gl_aw`) and `gl-p2p-daemon`
- Moves `S99gl-cloud` and `S99rtty` to `/etc/init.d/disabled-cloud/` (no autostart)
- Runs `chmod a-x` on the cloud binaries so the GUI/API can't relaunch them
- Removes the **Cloud** entry from the GUI Settings menu by patching
  `/usr/share/kvmd/glweb/assets/index-*.js`

Backups on the KVM: `/userdata/cloud-removal-backup/`. `--restore` turns cloud back on and puts only the
Cloud menu entry back (taken from the backed-up original), so the VPN and keyboard patches in the same file stay.

**Current state of the RMQ1:** cloud and all VPN apps removed (with the old `--vpn` flag); "Display Keyboard" button and toolbar shortcuts added; touchscreen Cloud controls hidden; Manual Approval ("Swipe to Accept") turned off by hand (see `AGENTS.md`).

**Current state of the RM4PE:** cloud and all VPN apps removed (with the old `--vpn` flag); "Display Keyboard" button and toolbar shortcuts added.

### Comet RMQ1 (`glinet-rmq1-remove-cloud.sh`)

Same approach as the RM4PE (Buildroot, services disabled rather than uninstalled):

- Sets `enable: false` in `/etc/glinet/gl-cloud.conf` (already false on the tested unit)
- Stops `gl-cloud`, `rtty` and the AstroWarp tunnel (`gl_aw`)
- Moves `S99gl-cloud` and `S99rtty` to `/etc/init.d/disabled-cloud/`. Both kvmd's cloud API and the touchscreen's
  Remote Access setting start cloud through `S99gl-cloud`, so neither can switch it back on.
- Runs `chmod a-x` on the cloud binaries
- Hides the **Cloud** button in the GUI header. On this firmware it's a header button, not a Settings tab.

The GUI change is surgical: a marked `return()=>null;` is inserted in the button's code (in `assets/kvmPlayer-*.js`).
`--restore` removes exactly that, so it doesn't undo the keyboard script's patches in the same file.
Backups on the KVM: `/userdata/cloud-removal-backup/`.

### VPN servers and clients (`*-remove-vpn.sh`)

One script per device. Name what to remove; anything you don't name is left as it is, and running it again with
other names adds to what was removed. `--all` removes everything the script knows about. `--dry-run` previews.

**Mudi 7** (`glinet-mudi7-remove-vpn.sh`) uninstalls with `opkg`, including the web pages:

| Flag | Packages | Web GUI |
|---|---|---|
| `--openvpn-server` | `gl-sdk4-ui-ovpnserver`, `gl-sdk4-ovpn-server` | VPN > OpenVPN Server |
| `--wireguard-server` | `gl-sdk4-ui-wgserver`, `gl-sdk4-wg-server` | VPN > WireGuard Server |
| `--openvpn-client` | `gl-sdk4-ovpn-client` | OpenVPN in VPN > VPN Client |
| `--wireguard-client` | `gl-sdk4-wg-client` | WireGuard in VPN > VPN Client |
| `--tailscale` | `gl-sdk4-ui-tailscaleview`, `gl-sdk4-tailscale`, `tailscale` | Applications > Tailscale |

- With both clients gone, the VPN Client page (`gl-sdk4-ui-vpn-client`) goes too; with both servers and both clients gone,
  the VPN Dashboard. `openvpn-openssl` and `wireguard-tools` go when nothing uses them any more. Kernel modules and
  `gl-sdk4-vpn-client` (route policy and VPN DNS, shared by all of them) stay.
- The OpenVPN client's TAP mode needs `/usr/bin/setup_tap_s2s`, which ships in the OpenVPN server package. If you remove the
  server but keep the OpenVPN client, that file is kept.
- Configs, keys and Tailscale's node state are backed up to `/root/vpn-backup-<timestamp>.tgz` on the router, then deleted.
  There is no `--restore`: the script prints the `opkg install` command that puts the packages back.

**Comet RM4PE / RMQ1** (`glinet-rm4pe-remove-vpn.sh`, `glinet-rmq1-remove-vpn.sh`): `--tailscale`, `--zerotier`, `--netbird`
(V1.8.7 on the RMQ1 has no NetBird).

- The app is stopped and disabled, not uninstalled: its init script moves to `/etc/init.d/disabled-vpn/`, its binaries get
  `chmod a-x` (so kvmd's API can't start it), and its network interface is deleted.
- In the web UI each removed app's card is hidden in the **Apps Center**. Once every app is removed, the whole Apps Center
  button is hidden instead.
- `--restore --<app>` turns that app back on (init script back, exec bit back, started; it still only runs if it's switched on
  in the web UI) and shows its card again. `--restore` alone does it for all of them.
- Init scripts that the old `remove-cloud.sh --vpn` parked in `/etc/init.d/disabled-cloud/` are found there and moved over.
- Backups of patched GUI files: `/userdata/vpn-removal-backup/`.

## What is deliberately kept

- **VPN servers and clients** (Tailscale, ZeroTier, NetBird, OpenVPN, WireGuard): the cloud scripts never touch them.
  They're removed only by the `remove-vpn` scripts, and only the ones you name.
  (On the Mudi 7, Tor and ZeroTier were removed by hand on 2026-11-25; Tailscale and the VPN servers are
  still installed. See `AGENTS.md`.)
- **Cloudflare tunnel** (RM4PE, RMQ1): kept.
- **`gl-pion`** (RM4PE): the WebRTC engine that kvmd restarts itself. It may
  carry local video, so disabling it could break the web console.

## Comet RM4PE "Display Keyboard" button (`glinet-rm4pe-add-keyboard-button.sh`)

Not cloud-related. Adds a **Display Keyboard** button to the top menu of the KVM web GUI, right after
**Toolbox**, that shows or hides the on-screen virtual keyboard. It does the same as
Settings → Keyboard → "Show virtual keyboard" (docked; floating in fullscreen) and is highlighted
while the keyboard is shown.

It also puts **all saved keyboard shortcuts** (Toolbox → Shortcut, not just the first four) as buttons
in the virtual keyboard's toolbar, between Fix/Float and Close, on one line. The ones that don't fit
go behind a **...** button that opens a panel with the rest. Clicking one sends the shortcut. The list
is read live, so shortcuts added or removed in the Toolbox show up there right away.

```bash
./scripts/glinet-rm4pe-add-keyboard-button.sh              # add the button + toolbar shortcuts
./scripts/glinet-rm4pe-add-keyboard-button.sh --dry-run    # test-patch a copy, change nothing
./scripts/glinet-rm4pe-add-keyboard-button.sh --restore    # remove both (other GUI patches stay)
```

Backup on the KVM: `/userdata/keyboard-button-backup/`. A firmware upgrade removes these patches; run this script again afterwards.

## Comet RMQ1 "Display Keyboard" button (`glinet-rmq1-add-keyboard-button.sh`)

The same two features as the RM4PE keyboard script (header **Display Keyboard** button, and all saved shortcuts
on one line in the keyboard toolbar with a **...** overflow panel), for the RMQ1's firmware. Its GUI is split
into lazy-loaded files, so the script patches `assets/kvmPlayer-*.js` (header) and `assets/kvmPage-*.js`
(keyboard), finding them by component name.

```bash
./scripts/glinet-rmq1-add-keyboard-button.sh              # add the button + toolbar shortcuts
./scripts/glinet-rmq1-add-keyboard-button.sh --dry-run    # test-patch copies, change nothing
./scripts/glinet-rmq1-add-keyboard-button.sh --restore    # remove both (other GUI patches stay)
```

Backups on the KVM: `/userdata/keyboard-button-backup/`. A firmware upgrade removes the patches; run it again.

## Comet RMQ1 touchscreen Cloud controls (`glinet-rmq1-hide-screen-cloud.sh`)

Binary-patches the touchscreen app `/usr/sbin/gl_kvm_gui` (four 4-byte changes) so that:

- the cloud status icon on the home screen is hidden (it used to open the Cloud page)
- the **Cloud** tile in the screen's Settings menu (Session / Wi-Fi / Cloud / Display) is hidden
- the **Cloud Service** switch on the Cloud page does nothing (the page can no longer be reached anyway)

```bash
./scripts/glinet-rmq1-hide-screen-cloud.sh              # patch and restart the screen app
./scripts/glinet-rmq1-hide-screen-cloud.sh --dry-run    # check the binary, change nothing
./scripts/glinet-rmq1-hide-screen-cloud.sh --restore    # put the original back
```

The patch (`rmq1-screen/gl_kvm_gui_patch.py`) is made for one exact binary (firmware V1.8.7 release1); how it was found is in
[`rmq1-screen/README.md`](rmq1-screen/README.md). On anything else the script refuses and changes
nothing. Backup on the KVM: `/userdata/screen-cloud-backup/`. A firmware upgrade restores the original. The first-setup
wizard's Remote Access (LAN / Cloud) choice is left alone: it is only shown before setup is finished, and cloud can't
start anyway after `glinet-rmq1-remove-cloud.sh`.

## Comet RMQ1 modified firmware (`glinet-rmq1-build-firmware.sh`)

Builds a firmware update package with the RMQ1 changes already in it, so a factory-fresh or upgraded KVM needs no scripts.
It runs in Docker (`firmware-build/`: `Dockerfile`, `docker-compose.yml`, `build.sh`, `ubi_rootfs.py`) and never connects to a device.

```bash
./scripts/glinet-rmq1-build-firmware.sh                  # newest release: cloud off, keyboard button, touchscreen Cloud hidden
./scripts/glinet-rmq1-build-firmware.sh --all-vpn        # also all VPN apps off and the Apps Center hidden
./scripts/glinet-rmq1-build-firmware.sh --zerotier       # only ZeroTier off (its card hidden); --tailscale/--netbird likewise
./scripts/glinet-rmq1-build-firmware.sh --version 1.8.7  # a specific version
./scripts/glinet-rmq1-build-firmware.sh --no-screen      # firmware other than V1.8.7 (the touchscreen patch only fits V1.8.7)
```

1. Gets the `.swu` from GL.iNet's firmware API and checks its SHA-256. Downloads are cached in `firmware-build/dl/`.
2. Unpacks it and applies the same changes as `glinet-rmq1-remove-cloud.sh`, `glinet-rmq1-remove-vpn.sh` (the apps you named), `glinet-rmq1-add-keyboard-button.sh` and
   `glinet-rmq1-hide-screen-cloud.sh`, using the same patchers.
3. Rebuilds the rootfs (SquashFS, same settings as GL.iNet's) and puts it into the UBI image. Only the rootfs volume changes; the other
   volumes stay byte-identical.
4. Updates `sha256sums.txt` and repacks the `.swu`, keeping GL.iNet's signed bootloader, kernel and recovery as they are.
5. Unpacks the result again and checks everything.

Output: `firmware-build/out/<official name>-custom[-novpn | -no-<app>...].swu` and a `.sha256` file. `/etc/glinet-scripts-build.txt` in the image records
what was built.

To install: open the web UI, go to firmware upgrade and upload the file. On the RMQ1, kvmd doesn't check signatures for uploaded files; the
package's own SHA-256 manifest is checked during the install.

**Not flashed yet.** How the KVM recovers from a bad flash hasn't been checked. The package doesn't change the bootloader or the recovery
partition, but keep the official `.swu` at hand. Upgrading erases the rootfs partition. Choose "keep settings" if you want the configuration kept.

## Requirements

- SSH access as `root` to the device (key-based login recommended)
- `bash` on the machine running the script
