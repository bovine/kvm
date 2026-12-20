# AweSun Q1 (OrayOS) helper scripts

Run these as root on the Q1, next to a `jetkvm_app` built by the `build-q1` workflow
(download the `q1-jetkvm-*` artifact from the Actions run — it now bundles this
`scripts/q1/` directory too, so you can copy the whole artifact to the device).

- `q1-install.sh install [jetkvm_app]` - copy the app to `/opt/jetkvm`, add the `jetkvm` boot
  service (procd), keep config and virtual-media images in `/opt/jetkvm/userdata` (persistent).
  Safe mode: `touch /opt/jetkvm/NOSTART`.
- `q1-install.sh lockdown` - stop and disable the vendor cloud/remote services and apply
  small hardening settings (recorded, reversible with `unlock`). Needs an SSH key installed first.
  `NTP_SERVER=<ip> sh q1-install.sh lockdown` also replaces the NTP server list.
- `q1-install.sh unlock | uninstall [--purge] | status`
- `q1-prepare.sh` - one-off helper for running `jetkvm_app` by hand (stops vendor services, removes
  the vendor USB gadget). Not needed once the service is installed.

The 3-second reset-button press still wipes the overlay (`firstboot`) and returns the unit to stock.
Nothing here touches flash partitions, U-Boot or the factory/identity data.

## Getting root access on a stock unit

A stock Q1 exposes two SSH listeners, on port 22 and port 44022. Only one of them is a normal login; the other
is a restricted admin account reachable from a vendor-published account/password pair,
which you should treat as compromised the moment you learn it (anyone else who has it
has the same access to your unit).

1. **Log in to the admin shell on port 44022** using the vendor-published admin
   credentials for your unit (check the device's manual/label or your vendor
   documentation — this project does not republish them). This account is `admin`,
   uid 0, but it runs inside a restricted chroot (`/etc/oray/sanbox_prepare.sh`) with a
   limited shell, not a normal root login, and it is not accepted on port 22 (its shell
   isn't listed in `/etc/shells`, so dropbear rejects it there).
2. **From that session, add your own SSH public key to the real root account.** The
   chroot bind-mounts the real `/dev` and `/proc`, so the real filesystem is one hop
   away:
   ```
   mkdir -p /proc/1/root/etc/dropbear
   cat >> /proc/1/root/etc/dropbear/authorized_keys <<'EOF'
   ssh-ed25519 AAAA... you@yourhost
   EOF
   chmod 600 /proc/1/root/etc/dropbear/authorized_keys
   ```
   (If root already has a `/root/.ssh/authorized_keys` instead, append there — check
   `cat /proc/1/root/etc/config/dropbear` or similar for which path dropbear is using.)
3. **Open a second connection, this time to port 22, as root, with your key** (`ssh -i
   yourkey root@<device-ip>`). Confirm this works and you get a full, unrestricted
   shell — not the chroot — before doing anything else. `id`, `cat /proc/1/root -ef`
   (should fail — you should *be* PID 1's root now, not looking at it from outside) and
   `ls /` are good sanity checks.
4. **Close the 44022 session for good once step 3 is confirmed.** From here on, do all
   work over port 22. The published admin credentials on 44022 are the single biggest
   exposure on this device (reachable from the whole LAN, and from WiFi if you haven't
   disabled it yet) — there is no reason to keep using them once your own key works.
5. From here, follow the rest of this README: download a `q1-jetkvm-*` build artifact
   to your PC, copy `jetkvm_app` and `q1-install.sh` to the `/tmp/` directory of the device (`scp`, now that you
   have a normal key-based root login), then run `./q1-install.sh install` followed by
   `./q1-install.sh lockdown`. Lockdown will refuse to disable password SSH login unless
   it finds a key in `authorized_keys`, so do not skip step 2.
6. Only after `lockdown` has run and you've verified a *new* SSH login with your key
   succeeds, consider changing the real root password too (`passwd`) so the vendor's
   original root password (which the chroot's broken credential separation exposes to
   anyone on 44022 — see `claude/q1-port-plan.md` in the project docs, security item 16)
   stops being valid at all.

## Front LED

Stock OrayOS uses the front RGB LED to show cloud-connection status (driven by
`/etc/oray/led_control.sh` via `orayled_helper`, a small GPIO-bit-banging tool — the LED
isn't one of the kernel's own `/sys/class/leds` entries). Once `jetkvm_app` runs instead,
both `q1-install.sh` and `q1-prepare.sh` stop that script and take the LED over (and
`lockdown` disables it permanently):

- **breathing blue** — `run.sh` has started and is waiting on the hardware (camera,
  USB gadget) to come up.
- **solid green** — `jetkvm_app` is actually listening on port 80 (not just started).
- **solid red** — the service was deliberately stopped (`/etc/init.d/jetkvm stop`).
  A crash isn't distinguished from "not started yet": the LED just stays on whatever
  it last showed until procd respawns the app and the cycle above repeats.

`orayled_helper`'s own usage (`-b` breathe, `-k` blink, `-a` always on, each taking
`red`/`green`/`blue`) still works if you want a different scheme — it's called from
`led()` in `run.sh` and from `stop_service()` in `/etc/init.d/jetkvm`.

## Troubleshooting

- **Recurring `configfs-gadget gadget: sending command-failure status` in `dmesg`:**
  this is the kernel's USB gadget layer reporting that the connected host (via the
  USB-C OTG link) sent a HID class request (e.g. `SET_REPORT`/`GET_REPORT`) that the
  active gadget function didn't handle — normal around gadget teardown/rebuild
  (`q1-prepare.sh`/`install` both remove and recreate the gadget), and not itself a
  sign of a problem. If it repeats steadily *during* ordinary use rather than just
  around a restart, correlate the timestamp against `jetkvm_app`'s own log
  (`/opt/jetkvm/userdata/jetkvm/last.log` or `logread`) to see which HID endpoint
  (keyboard/mouse) it lines up with.

## Hardware: Q1 vs. JetKVM reference device

The Q1 and the official JetKVM device are both built around the same Rockchip SoC
family, but differ in several places that matter for this port — most importantly,
the Q1 has no screen and uses a different HDMI capture chip than the one JetKVM's
native code assumes.

| | AweSun Q1 | JetKVM reference device |
|---|---|---|
| SoC | Rockchip RV1106G3, single Cortex-A7 | Rockchip RV1106G3, single Arm Cortex-A7 @ 1.0GHz |
| RAM | 256 MB (about 210 MB usable; CMA pool currently 24 MB) | 256 MB DDR3L on-chip |
| Storage | 256 MiB SPI-NAND (UBI: ~20 MB squashfs + ~177 MB overlay) | 16 GB eMMC flash |
| HDMI capture bridge | RK628F/H (HDMI to MIPI/CSI), driven over V4L2 subdev | HDMI-to-CSI bridge chip (one teardown reported it as a Toshiba part; JetKVM's own native-layer code commonly assumes a Lontium LT6911) |
| Display out | None | 1.69-inch IPS capacitive touchscreen, 280 x 240 |
| Video in connector | Full-size HDMI (via the Pi/host cable in our test setup) | Mini HDMI port |
| Hardware video encode | Yes - rkvenc/rga2 via the `rockit`/`mpp_vcodec` stack, H.264 (H.265 untested) | H.264 & H.265 hardware encoder |
| Ethernet | stmmac GMAC + internal RK630 PHY, 100 Mbps | Embedded 10/100 Ethernet, RJ45 |
| USB (to controlled host) | dwc3 UDC in gadget mode, USB-C | USB 2.0 Type-C port (480 Mbps) for mouse/keyboard emulation |
| WiFi / Bluetooth | AIC8800DC (SDIO), both present on-board | Not present (wired Ethernet only on the base model) |
| Reset / recovery | Physical button, 3 s hold triggers `firstboot -y` (overlay wipe); no confirmed UART or maskrom path yet | Vendor-documented recovery via its own bootloader/flashing tools |
| Boot layout | No A/B slots; single rootfs + overlay | Not publicly documented in detail |
| Base OS at purchase | OrayOS (OpenWrt-derived), closed vendor userland | Linux 5.10 with Buildroot, official JetKVM firmware (the software this project is porting) |

Practical consequence for this port: the native video code (`internal/native/cgo/video.c`)
hard-codes paths (`/dev/video0`, `/dev/v4l-subdev2`) and assumptions (limited-range YUV,
optional LT6911 `sleep_mode` sysfs file) that happen to line up with the Q1's RK628
bridge closely enough to work unmodified so far, but the two are different chips and
behavior may still diverge (see "RK628 CSC mode" notes in `claude/q1-port-plan.md`).
The Q1's smaller CMA/DMA pool (24 MB vs. whatever headroom the reference device's
16 GB eMMC and presumably larger reservation give it) is also why the capture buffer
pool had to be shrunk (patch 0010).
