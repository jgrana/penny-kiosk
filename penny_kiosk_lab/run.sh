#!/bin/bash
# Penny Kiosk Lab: see README.md
MODE=$(jq -r .mode /data/options.json); ROTATE=$(jq -r .rotate /data/options.json); FAST=$(jq -r .full_speed /data/options.json)
echo "[lab] mode $MODE rotate $ROTATE full_speed $FAST"
G=/sys/devices/system/cpu/cpufreq/policy0/scaling_governor; OLD=$(cat $G)
if [ "$FAST" = true ]; then
    mount -o remount,rw /sys 2>&1 | sed 's/^/[lab] /'
    echo performance > $G; echo "[lab] governor now $(cat $G)"
fi
export XDG_RUNTIME_DIR=/tmp/run HOME=/root NO_AT_BRIDGE=1 GTK_USE_PORTAL=0 GIO_USE_VFS=local
mkdir -p "$XDG_RUNTIME_DIR" && chmod 700 "$XDG_RUNTIME_DIR"
export DBUS_SESSION_BUS_ADDRESS=$(dbus-daemon --session --fork --print-address)
udevd --daemon; udevadm trigger; udevadm settle --timeout=10
for c in /dev/dri/card*; do echo "[lab] $c $(basename "$(readlink -f /sys/class/drm/"$(basename "$c")"/device/driver)")"; done

if [ "$MODE" = x11 ]; then
    export DISPLAY=:0 GDK_BACKEND=x11
    # Like Penny Kiosk: X needs a virtual terminal it may open
    mount -o remount,rw /dev 2>/dev/null; rm -f /dev/tty0
    Xorg -nocursor </dev/null >/tmp/server.log 2>&1 &
    for _ in $(seq 1 20); do xrandr >/dev/null 2>&1 && break; sleep 1; done
    mknod -m 620 /dev/tty0 c 4 0
    openbox >/dev/null 2>&1 &
    out=$(xrandr | awk '/ connected/{print $1; exit}')
    [ "$ROTATE" = true ] && xrandr --output "$out" --rotate right
else
    export SEATD_VTBOUND=0 LIBSEAT_BACKEND=seatd GDK_BACKEND=wayland WLR_LIBINPUT_NO_DEVICES=1
    seatd >/tmp/seatd.log 2>&1 &
    sleep 1
    T=normal; [ "$ROTATE" = true ] && T=90
    printf 'output * transform %s\noutput * bg #15306b solid_color\ndefault_border none\nxwayland disable\nfor_window [app_id=".*"] fullscreen enable\n' "$T" > /tmp/sway.conf
    cp /usr/bin/sway /tmp/sway  # the packaged one carries a privilege (cap_sys_nice) an app may not have, and then doesn't start
    /tmp/sway -d -c /tmp/sway.conf >/tmp/server.log 2>&1 &
    for _ in $(seq 1 20); do s=$(ls "$XDG_RUNTIME_DIR" | grep -m1 '^wayland-[0-9]*$') && break; sleep 1; done
    export WAYLAND_DISPLAY=$s SWAYSOCK=$(ls "$XDG_RUNTIME_DIR"/sway-ipc* 2>/dev/null | head -1)
    echo "[lab] wayland '$s'"
    swaymsg -t get_outputs 2>&1 | grep -E "Output|Current|Transform" | sed 's/^/[lab] /'
fi
luakit file:///bench.html > /tmp/browser.log 2>&1 &
B=$!
sleep 9
bash /graphics_report.sh 5 | grep -v "Modeline"
for _ in $(seq 1 12); do grep -q "\[lab\]" /tmp/browser.log && break; sleep 1; done
grep "\[lab\]" /tmp/browser.log | sed 's/^.*\[lab\]/[lab]/' || true
kill -0 $B 2>/dev/null && echo "[lab] browser still up" || echo "[lab] browser died"
grep -v "deprecated\|adblock\|styles" /tmp/browser.log | tail -8 | cut -c1-200 | sed 's/^/[browser] /'
[ "$MODE" = wayland ] && { tail -5 /tmp/seatd.log | cut -c1-160 | sed 's/^/[seatd] /'; tail -8 /tmp/server.log | cut -c1-180 | sed 's/^/[sway] /'; }
grep -E "ERROR|EE|rror|enderer|GL_RENDERER|modeset|DRM" /tmp/server.log | grep -v "Modeline\|(EE) error" | head -24 | cut -c1-200 | sed 's/^/[server] /'
kill $B 2>/dev/null; sleep 1; pkill sway; pkill Xorg; pkill seatd; sleep 1
[ "$FAST" = true ] && echo "$OLD" > $G
echo "[lab] end"
