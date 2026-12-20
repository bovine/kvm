#!/bin/sh
# q1-prepare.sh - get an AweSun Q1 (OrayOS) ready to run jetkvm_app by hand.
#
# What it does (all reversible by a reboot; nothing is written to flash except
# one tiny symlink, /userdata -> /tmp/userdata):
#   1. stops vendor services that hold the video, HID gadget and port 80
#   2. tears down the vendor USB gadget ("rockchip") and any leftover
#      JetKVM gadget ("jetkvm") from a previous run
#   3. gives jetkvm_app a RAM-backed /userdata
#
# Usage:   sh q1-prepare.sh            (stop what jetkvm_app needs)
#          STOP_CLOUD=1 sh q1-prepare.sh   (also stop the vendor cloud/telemetry)
#
# It never touches boot/uboot/idblock/factory/bdinfo, reset_key.sh, or any flash partition.

CFG=/sys/kernel/config/usb_gadget

say() { printf '%s\n' "$*"; }

# --- 1. stop vendor services (stop only; do not disable, so a reboot restores stock) ---
stop_svc() {
    if [ -x "/etc/init.d/$1" ]; then
        say "stopping $1"
        "/etc/init.d/$1" stop >/dev/null 2>&1
    fi
}

# a previous jetkvm_app run would hold the gadget and ports
for p in jetkvm_app jknative-bin; do
    pids=$(pidof "$p" 2>/dev/null)
    if [ -n "$pids" ]; then
        say "killing leftover $p ($pids)"
        kill $pids 2>/dev/null
        sleep 1
        kill -9 $pids 2>/dev/null
    fi
done

stop_svc video-server       # holds /dev/video0 and Rockit
stop_svc oraymcu-daemon     # creates the vendor gadget and holds /dev/hidg0-3
stop_svc uhttpd             # vendor CGI web server on port 80 (and 30080)
stop_svc led_control        # drives the front LED off sunlogin/cloud status; we want it for ourselves
pkill orayled_helper 2>/dev/null   # its own invocation detaches, so stopping the script above doesn't kill it
if [ "$STOP_CLOUD" = "1" ]; then
    stop_svc sunlogin       # vendor cloud client
    stop_svc oraystate-report 2>/dev/null
fi

# procd may have respawned the gadget script; make sure nothing still holds the HID nodes
if ls /dev/hidg* >/dev/null 2>&1; then
    for f in /dev/hidg*; do
        for pid in $(lsof "$f" 2>/dev/null | awk 'NR>1 {print $2}' | sort -u); do
            say "killing $pid (has $f open)"
            kill "$pid" 2>/dev/null
        done
    done
    sleep 1
fi

# --- 2. tear down USB gadgets (vendor "rockchip" and leftover "jetkvm") ---
remove_gadget() {
    g="$CFG/$1"
    [ -d "$g" ] || return 0
    say "removing USB gadget $1"
    # unbind from the UDC (an error here only means it was not bound)
    echo "" > "$g/UDC" 2>/dev/null
    # os_desc may hold a symlink to a config, which keeps the config "busy"
    for l in "$g"/os_desc/*; do
        [ -L "$l" ] && rm -f "$l"
    done
    # unlink functions from configs (symlink names vary: f1, hid.usb0, ...)
    for c in "$g"/configs/*; do
        [ -d "$c" ] || continue
        for l in "$c"/*; do
            [ -L "$l" ] && rm -f "$l"
        done
        for s in "$c"/strings/*; do
            [ -d "$s" ] && rmdir "$s" 2>/dev/null
        done
        rmdir "$c" 2>/dev/null || say "  could not remove config $c"
    done
    for f in "$g"/functions/*; do
        [ -d "$f" ] && { rmdir "$f" 2>/dev/null || say "  could not remove function $f (busy?)"; }
    done
    for s in "$g"/strings/*; do
        [ -d "$s" ] && rmdir "$s" 2>/dev/null
    done
    # os_desc and other sub-dirs created by configfs are removed with the gadget
    rmdir "$g" 2>/dev/null || say "  could not remove gadget $g"
}

remove_gadget rockchip
remove_gadget jetkvm

# --- 3. RAM-backed userdata for jetkvm_app (config is not persisted across reboots) ---
# NOTE: /userdata is a symlink stored on the persistent overlay. If JetKVM is installed
# (q1-install.sh), use its persistent directory; otherwise use RAM. A symlink to /tmp/userdata
# left behind here is dangling after a reboot; q1-install.sh's run.sh re-points it.
if [ -d /opt/jetkvm/userdata ]; then
    [ "$(readlink /userdata 2>/dev/null)" = /opt/jetkvm/userdata ] || { rm -f /userdata; ln -s /opt/jetkvm/userdata /userdata; }
    say "/userdata -> /opt/jetkvm/userdata (persistent)"
else
    [ -L /userdata ] && [ ! -e /userdata ] && rm -f /userdata   # dangling link from an earlier run
    if [ ! -e /userdata ]; then
        mkdir -p /tmp/userdata
        ln -s /tmp/userdata /userdata
        say "created /userdata -> /tmp/userdata (RAM only)"
    fi
fi

# Q1 has no UVC/UAC1 gadget modules, no screen, and we do not want the app to
# self-update from the JetKVM cloud. Seed a minimal config unless one exists.
if [ ! -e /userdata/kvm_config.json ]; then
    cat > /userdata/kvm_config.json <<'EOF2'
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
EOF2
    say "seeded /userdata/kvm_config.json (audio/camera off, auto-update off)"
fi

# --- verify ---
say ""
say "== verification =="
say "gadgets:       $(ls "$CFG" 2>/dev/null | tr '\n' ' ')"
say "hid nodes:     $(ls /dev/hidg* 2>/dev/null | tr '\n' ' ')"
if netstat -tln 2>/dev/null | grep -q ':80 '; then
    say "port 80:       STILL IN USE"
else
    say "port 80:       free"
fi
if [ -d "$CFG/rockchip" ]; then
    say "RESULT: vendor gadget still present - HID functions will stay allocated. See messages above."
    exit 1
fi
say "RESULT: ready. Start with:  cd /tmp && ./jetkvm_app 2>&1 | tee /tmp/app.log"
