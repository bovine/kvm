#!/bin/sh
# q1-install.sh - install JetKVM as a boot service on an AweSun Q1 (OrayOS) and,
# optionally, lock down the vendor cloud/remote-access services.
#
# Everything lives on the UBIFS overlay (/opt/jetkvm, /etc/init.d/jetkvm, rc.d links).
# Nothing here touches flash partitions, U-Boot, or the reset button script, so a
# 3-second reset-button press (firstboot -y) returns the unit to stock.
#
# Usage (run as root on the Q1, with jetkvm_app next to this script or given as $2):
#   sh q1-install.sh install [/path/to/jetkvm_app]   copy app, add boot service, enable it
#   sh q1-install.sh lockdown                        stop + disable vendor cloud/remote services
#   sh q1-install.sh unlock                          re-enable what lockdown disabled
#   sh q1-install.sh uninstall [--purge]             remove service (and, with --purge, saved data)
#   sh q1-install.sh status
#
# Safe-mode: `touch /opt/jetkvm/NOSTART` makes the service refuse to start the app.

ROOT="${ROOT:-}"            # test hook: prefix for all paths (leave empty on the device)
APP_DIR="$ROOT/opt/jetkvm"
INIT="$ROOT/etc/init.d/jetkvm"
STATE="$APP_DIR/vendor-services.state"

# Vendor init scripts that give cloud / remote access or compete for our hardware.
# Anything not present on the unit is skipped. Deliberately NOT in this list:
# fac_start, insmod_rk_ko (kernel modules), bootcount, orayreset_daemon (reset button),
# dropbear on port 22, network, system/log services.
# led_control is here because it drives the front LED based on sunlogin/cloud status
# (breathing red = "not logged in to the cloud"), which fights with our own LED use
# in run.sh; its orayled_helper process detaches, so it's also killed directly below.
VENDOR_SERVICES="sunlogin video-server oraymcu-daemon uhttpd sanbox lan_ctrl oraystate-report bluetoothd oray_ble led_control"

say() { printf '%s\n' "$*"; }
die() { say "ERROR: $*" >&2; exit 1; }

need_root() { [ -n "$ROOT" ] || [ "$(id -u)" = "0" ] || die "run as root"; }

# svc <name> <action>: run an init script quietly, giving up after 20 s if
# `timeout` exists, so one stuck service cannot hang the whole script.
svc() {
    [ -x "$ROOT/etc/init.d/$1" ] || return 0
    if command -v timeout >/dev/null 2>&1; then
        timeout 20 "$ROOT/etc/init.d/$1" "$2" >/dev/null 2>&1
    else
        "$ROOT/etc/init.d/$1" "$2" >/dev/null 2>&1
    fi
    [ $? -eq 124 ] && say "  (warning: $1 $2 timed out after 20 s)"
    return 0
}

write_runner() {
    cat > "$APP_DIR/run.sh" <<'EOF_RUN'
#!/bin/sh
# Started by /etc/init.d/jetkvm (procd). Prepares the hardware, then execs jetkvm_app.
APP_DIR=/opt/jetkvm
CFG=/sys/kernel/config/usb_gadget

log() { echo "jetkvm-run: $*"; }

# Front LED: reuses the vendor's own orayled_helper (it talks to the GPIO-driven RGB LED
# directly; there is no /sys/class/leds entry for it). Never let this block startup: it
# always backgrounds the call, and silently does nothing if the binary isn't there.
led() {
    command -v orayled_helper >/dev/null 2>&1 || return 0
    orayled_helper "$@" >/dev/null 2>&1 &
}

# Anything of the vendor stack that is still running would hold the camera, the HID
# gadget or port 80. (After `q1-install.sh lockdown` these are disabled and this is a no-op.)
for s in video-server oraymcu-daemon uhttpd led_control; do
    [ -x /etc/init.d/$s ] && /etc/init.d/$s stop >/dev/null 2>&1
done
# led_control's own orayled_helper invocation detaches, so stopping the script above
# does not kill it; take over the LED for ourselves.
pkill orayled_helper 2>/dev/null
led -b blue -s fast   # "starting"

# Wait for the kernel modules and the RK628 / USB controller to show up.
i=0
while [ $i -lt 60 ]; do
    [ -e /dev/video0 ] && [ -e /dev/v4l-subdev2 ] && [ -d /sys/class/udc/ffb00000.usb ] && break
    i=$((i + 1)); sleep 1
done
[ -e /dev/video0 ] || log "WARNING: /dev/video0 not present after 60 s"

# Remove any USB gadget left behind by the vendor stack or a previous run.
remove_gadget() {
    g="$CFG/$1"
    [ -d "$g" ] || return 0
    log "removing USB gadget $1"
    echo "" > "$g/UDC" 2>/dev/null
    for l in "$g"/os_desc/*; do [ -L "$l" ] && rm -f "$l"; done
    for c in "$g"/configs/*; do
        [ -d "$c" ] || continue
        for l in "$c"/*; do [ -L "$l" ] && rm -f "$l"; done
        for s in "$c"/strings/*; do [ -d "$s" ] && rmdir "$s" 2>/dev/null; done
        rmdir "$c" 2>/dev/null
    done
    for f in "$g"/functions/*; do [ -d "$f" ] && rmdir "$f" 2>/dev/null; done
    for s in "$g"/strings/*; do [ -d "$s" ] && rmdir "$s" 2>/dev/null; done
    rmdir "$g" 2>/dev/null
}
remove_gadget rockchip
remove_gadget jetkvm

# /userdata: persistent config, TLS, virtual-media images live on the overlay.
# Crash dumps and the last log go to RAM to spare the NAND.
mkdir -p "$APP_DIR/userdata/jetkvm" /tmp/jetkvm/crashdump
# (/userdata is a symlink kept on the overlay, so it must be re-pointed if anything else, such as
# an old q1-prepare.sh run that linked it to /tmp/userdata, left it aiming somewhere else.)
if [ -L /userdata ]; then
    [ "$(readlink /userdata)" = "$APP_DIR/userdata" ] || { log "re-pointing /userdata (was $(readlink /userdata))"; rm -f /userdata; ln -s "$APP_DIR/userdata" /userdata; }
else
    [ -e /userdata ] && mv /userdata /userdata.orig.$$
    ln -s "$APP_DIR/userdata" /userdata
fi
[ -L "$APP_DIR/userdata/jetkvm/crashdump" ] || { rm -rf "$APP_DIR/userdata/jetkvm/crashdump"; ln -s /tmp/jetkvm/crashdump "$APP_DIR/userdata/jetkvm/crashdump"; }
[ -L "$APP_DIR/userdata/jetkvm/last.log" ]  || { rm -f "$APP_DIR/userdata/jetkvm/last.log";  ln -s /tmp/jetkvm/last.log "$APP_DIR/userdata/jetkvm/last.log"; }

cd "$APP_DIR" || exit 1

# Watch for jetkvm_app actually serving the UI (not just started) and switch the LED
# to solid green, matching the stock firmware's "ready" signal. This subshell detaches
# and keeps running after the exec below replaces this script with jetkvm_app.
(
    i=0
    while [ $i -lt 60 ]; do
        if command -v netstat >/dev/null 2>&1; then
            netstat -tln 2>/dev/null | grep -q ':80 ' && break
        elif [ -r /proc/net/tcp ]; then
            # local_address is hex "ADDR:PORT"; st=0A is TCP_LISTEN. 0050 hex = port 80.
            awk '$2 ~ /:0050$/ && $4 == "0A" {f=1} END{exit !f}' /proc/net/tcp && break
        fi
        i=$((i + 1)); sleep 1
    done
    if [ $i -lt 60 ]; then
        led -a green
    else
        log "LED watcher: jetkvm_app never showed up listening on :80 after 60 s"
    fi
) &

log "starting jetkvm_app"
exec "$APP_DIR/jetkvm_app"
EOF_RUN
    chmod 755 "$APP_DIR/run.sh"
}

write_init() {
    cat > "$INIT" <<'EOF_INIT'
#!/bin/sh /etc/rc.common
# JetKVM on the AweSun Q1. Installed by q1-install.sh.
USE_PROCD=1
START=99
STOP=10

APP_DIR=/opt/jetkvm

start_service() {
    if [ -e "$APP_DIR/NOSTART" ]; then
        echo "jetkvm: $APP_DIR/NOSTART exists, not starting"
        return 0
    fi
    procd_open_instance
    procd_set_param command "$APP_DIR/run.sh"
    # at most 5 restarts per hour, 10 s apart: a crash loop cannot starve SSH
    procd_set_param respawn 3600 10 5
    procd_set_param stdout 1
    procd_set_param stderr 1
    procd_close_instance
}

stop_service() {
    # Best-effort only: signal "not running" on the front LED before the instance dies.
    command -v orayled_helper >/dev/null 2>&1 && orayled_helper -a red >/dev/null 2>&1 &
}
EOF_INIT
    chmod 755 "$INIT"
}

cmd_install() {
    need_root
    app="${1:-}"
    [ -n "$app" ] || { [ -f ./jetkvm_app ] && app=./jetkvm_app; }
    [ -f "$app" ] || die "jetkvm_app not found (put it next to this script or pass its path)"
    say "[1/5] creating $APP_DIR"
    mkdir -p "$APP_DIR" "$ROOT/etc/init.d"
    say "[2/5] copying $(ls -l "$app" | awk '{printf "%.1f MB", $5/1048576}') to flash (can take up to a minute)..."
    cp "$app" "$APP_DIR/jetkvm_app.new" && chmod 755 "$APP_DIR/jetkvm_app.new" || die "copy failed (disk full?)"
    mv "$APP_DIR/jetkvm_app.new" "$APP_DIR/jetkvm_app"
    say "      copied; flushing to flash..."
    sync
    say "[3/5] writing run.sh and /etc/init.d/jetkvm"
    write_runner
    write_init
    say "[4/5] preparing userdata and config"
    mkdir -p "$APP_DIR/userdata/jetkvm"
    if [ ! -e "$APP_DIR/userdata/kvm_config.json" ]; then
        cat > "$APP_DIR/userdata/kvm_config.json" <<'EOF_CFG'
{
  "auto_update_enabled": false,
  "updates_disabled": true,
  "audio_enabled": false,
  "usb_devices": {
    "absolute_mouse": true,
    "relative_mouse": true,
    "keyboard": true,
    "mass_storage": true,
    "serial_console": false,
    "audio": false,
    "camera": false,
    "microphone": false
  }
}
EOF_CFG
        say "seeded $APP_DIR/userdata/kvm_config.json"
    fi
    say "[5/5] enabling the boot service"
    if [ -z "$ROOT" ]; then
        "$INIT" enable
        say "installed. Start now with:  /etc/init.d/jetkvm start   (logs: logread -f -e jetkvm)"
        say "After a reboot it starts automatically. Vendor services are untouched until you run: sh q1-install.sh lockdown"
    else
        say "installed under $ROOT (test mode)"
    fi
}

have_ssh_key() {
    for f in "$ROOT/etc/dropbear/authorized_keys" "$ROOT/root/.ssh/authorized_keys"; do
        [ -s "$f" ] && return 0
    done
    return 1
}

UCI_STATE="$APP_DIR/uci.state"

# Settings changed through uci are recorded (one line each: "S key old" for a plain option,
# "L key old words..." for a list) so that unlock can put the originals back.
# Only the first change to a key is recorded, so running lockdown twice is safe.
uci_set_recorded() { # uci_set_recorded <key> <new>
    command -v uci >/dev/null 2>&1 || return 0
    grep -q "^. $1 " "$UCI_STATE" 2>/dev/null || {
        old=$(uci -q get "$1")
        printf 'S %s %s\n' "$1" "${old:-__unset__}" >> "$UCI_STATE"
    }
    uci set "$1=$2" && say "  uci $1 -> $2"
}

uci_setlist_recorded() { # uci_setlist_recorded <key> <new-value>  (replaces the whole list)
    command -v uci >/dev/null 2>&1 || return 0
    grep -q "^. $1 " "$UCI_STATE" 2>/dev/null || {
        old=$(uci -q get "$1")
        printf 'L %s %s\n' "$1" "${old:-__unset__}" >> "$UCI_STATE"
    }
    uci -q delete "$1"
    uci add_list "$1=$2" && say "  uci $1 -> $2 (list)"
}

default_gateway() { ip route 2>/dev/null | awk '/^default/ {print $3; exit}'; }

lock_uci() {
    command -v uci >/dev/null 2>&1 || return 0
    say "Hardening settings (originals recorded in $UCI_STATE):"
    touch "$UCI_STATE"
    uci_set_recorded system.@system[0].telnetd 0
    uci_set_recorded wireless.radio0.disabled 1
    # mwan3 pings 223.5.5.5 (AliDNS) every few seconds to judge link health; ping the router instead.
    gw=$(default_gateway)
    if [ -n "$gw" ]; then
        uci -q get mwan3.wan >/dev/null && uci_setlist_recorded mwan3.wan.track_ip "$gw"
        uci -q get mwan3.wlan0 >/dev/null && uci_setlist_recorded mwan3.wlan0.track_ip "$gw"
    else
        say "  (no default gateway found; mwan3 tracking left alone)"
    fi
    # Optional: NTP_SERVER=192.168.1.1 sh q1-install.sh lockdown
    [ -n "${NTP_SERVER:-}" ] && uci_setlist_recorded system.ntp.server "$NTP_SERVER"
    # SSH: keys only. Never done without a key installed, or you would lock yourself out.
    if have_ssh_key; then
        uci_set_recorded dropbear.@dropbear[0].PasswordAuth off
        uci_set_recorded dropbear.@dropbear[0].RootPasswordAuth off
    else
        say "  (no SSH key installed: password login left ON)"
    fi
    for c in system wireless mwan3 dropbear; do uci commit "$c" 2>/dev/null; done
    say "  (these take effect at the next reboot; test a NEW ssh login with your key before closing this one)"
}

unlock_uci() {
    [ -s "$UCI_STATE" ] && command -v uci >/dev/null 2>&1 || return 0
    while read -r typ key old; do
        [ -n "$key" ] || continue
        if [ "$old" = "__unset__" ]; then
            uci -q delete "$key"
        elif [ "$typ" = "L" ]; then
            uci -q delete "$key"
            for v in $old; do uci add_list "$key=$v"; done
        else
            uci set "$key=$old"
        fi
        say "  uci $key restored"
    done < "$UCI_STATE"
    for c in system wireless mwan3 dropbear; do uci commit "$c" 2>/dev/null; done
}

cmd_lockdown() {
    need_root
    [ -d "$APP_DIR" ] || die "run install first"
    if ! have_ssh_key && [ "$1" != "--force" ]; then
        die "no SSH key found for root on port 22 (/etc/dropbear/authorized_keys). Lockdown also disables the port-44022 admin chroot, so make sure you can still log in, or pass --force"
    fi
    touch "$STATE"   # keep earlier records so a second lockdown run cannot lose them
    say "Stopping and disabling vendor services (each step can take a few seconds)..."
    # orayled_helper detaches from led_control.sh, so stopping that service alone
    # leaves the currently-running breathing/blink process alive; kill it directly.
    pkill orayled_helper 2>/dev/null || true
    for s in $VENDOR_SERVICES; do
        [ -x "$ROOT/etc/init.d/$s" ] || continue
        if "$ROOT/etc/init.d/$s" enabled >/dev/null 2>&1; then
            grep -qx "$s" "$STATE" || echo "$s" >> "$STATE"
            say "disabling $s"
            svc "$s" stop
            svc "$s" disable
        else
            say "skipping $s (not enabled)"
        fi
    done
    lock_uci
    say ""
    say "Recorded in $STATE: $(tr '\n' ' ' < "$STATE")"
    say "Other vendor-looking init scripts left alone (review them yourself):"
    for f in "$ROOT"/etc/init.d/*; do
        n=$(basename "$f")
        case " $VENDOR_SERVICES jetkvm " in *" $n "*) continue ;; esac
        case "$n" in
            *oray*|*sun*|*ble*|*bluetooth*|*hostapd*|*wpa*|*fwd*|*mwan*) say "  $n" ;;
        esac
    done
    say "Reboot to confirm everything comes up (or: /etc/init.d/jetkvm restart)."
}

cmd_unlock() {
    need_root
    [ -s "$STATE" ] || die "nothing recorded in $STATE"
    while read -r s; do
        [ -n "$s" ] || continue
        say "re-enabling $s"
        svc "$s" enable
    done < "$STATE"
    unlock_uci
    say "Re-enabled. Reboot (or start them by hand) to get the stock behaviour back."
}

cmd_uninstall() {
    need_root
    [ -e "$INIT" ] && { svc jetkvm stop; svc jetkvm disable; rm -f "$INIT"; }
    [ -s "$STATE" ] && { cmd_unlock; rm -f "$STATE"; }
    rm -f "$APP_DIR/jetkvm_app" "$APP_DIR/run.sh"
    if [ "$1" = "--purge" ]; then
        rm -rf "$APP_DIR"
        [ -L "$ROOT/userdata" ] && rm -f "$ROOT/userdata"
        say "removed $APP_DIR (including config and images)"
    else
        say "kept $APP_DIR/userdata (config, images); use --purge to delete"
    fi
}

cmd_status() {
    say "app:       $([ -x "$APP_DIR/jetkvm_app" ] && echo "installed ($(ls -l "$APP_DIR/jetkvm_app" | awk '{print $5}') bytes)" || echo "not installed")"
    say "service:   $([ -x "$INIT" ] && { "$INIT" enabled >/dev/null 2>&1 && echo enabled || echo "installed, not enabled"; } || echo "none")"
    say "safe mode: $([ -e "$APP_DIR/NOSTART" ] && echo "NOSTART present" || echo off)"
    say "vendor services (enabled?):"
    for s in $VENDOR_SERVICES; do
        [ -x "$ROOT/etc/init.d/$s" ] || continue
        say "  $s: $("$ROOT/etc/init.d/$s" enabled >/dev/null 2>&1 && echo enabled || echo disabled)"
    done
    say "listening:"
    netstat -tln 2>/dev/null | awk 'NR>2 {print "  " $4}' | sort -u
}

case "$1" in
    install)   shift; cmd_install "$@" ;;
    lockdown)  shift; cmd_lockdown "$@" ;;
    unlock)    shift; cmd_unlock "$@" ;;
    uninstall) shift; cmd_uninstall "$@" ;;
    status)    cmd_status ;;
    *) sed -n '2,20p' "$0"; exit 1 ;;
esac
