# shellcheck shell=bash
# Penny: the kiosk's screen on Wayland (sway) instead of X. Sourced by run.sh when the option display_server is "wayland".
#
# On X the browser copies every finished picture with the processor, and X turns it for the portrait screen after that: about 32 pictures a second
# while drawing. Here the graphics chip does both, and the wall reaches the monitor's 60 (measured 2026-12-31, penny_kiosk_lab).
# If sway doesn't come up, run.sh starts again on X by itself.

unset DISPLAY
export XDG_RUNTIME_DIR=/tmp/penny-run GDK_BACKEND=wayland SEATD_VTBOUND=0 LIBSEAT_BACKEND=seatd WLR_LIBINPUT_NO_DEVICES=1
mkdir -p "$XDG_RUNTIME_DIR" && chmod 700 "$XDG_RUNTIME_DIR"
rm -f "$XDG_RUNTIME_DIR"/wayland-* "$XDG_RUNTIME_DIR"/sway-ipc* 2>/dev/null || true

seatd >/tmp/seatd.log 2>&1 &
sleep 1

# sway turns clockwise, like "right" in xrandr
case "$ROTATE_DISPLAY" in right) TURN=90 ;; inverted) TURN=180 ;; left) TURN=270 ;; *) TURN=normal ;; esac

# No key bindings at all: a keyboard, real or on the screen, can only type into the page.
cat > /tmp/sway.conf <<EOF
xwayland disable
default_border none
default_floating_border none
focus_follows_mouse no
output * transform $TURN
output * power on
seat * hide_cursor $(( CURSOR_TIMEOUT < 0 ? 1 : (CURSOR_TIMEOUT == 0 ? 0 : CURSOR_TIMEOUT * 1000) ))
input * xkb_layout "$KEYBOARD_LAYOUT"
EOF

# The packaged program carries a privilege (cap_sys_nice) that an app may not have, and then doesn't start. A copy carries none.
cp /usr/bin/sway /tmp/sway-kiosk
/tmp/sway-kiosk -c /tmp/sway.conf >/tmp/sway.log 2>&1 &
SWAY_PID=$!

WAYLAND_DISPLAY=""
for _ in $(seq 1 20); do
    for f in "$XDG_RUNTIME_DIR"/wayland-*; do if [ -S "$f" ]; then WAYLAND_DISPLAY=${f##*/}; fi; done
    if [ -n "$WAYLAND_DISPLAY" ]; then break; fi
    kill -0 "$SWAY_PID" 2>/dev/null || break
    sleep 1
done
SWAYSOCK=""; for f in "$XDG_RUNTIME_DIR"/sway-ipc*; do if [ -S "$f" ]; then SWAYSOCK=$f; fi; done
export WAYLAND_DISPLAY SWAYSOCK

OUTPUT_NAME=$(swaymsg -r -t get_outputs 2>/dev/null | jq -r '[.[] | select(.active)][0].name // empty' 2>/dev/null || true)
if [ -z "$WAYLAND_DISPLAY" ] || [ -z "$OUTPUT_NAME" ]; then
    bashio::log.error "Wayland didn't start. Going back to X. What sway said:"
    tail -15 /tmp/sway.log | cut -c1-200 | sed 's/^/  /' || true
    trap - HUP INT QUIT ABRT TERM EXIT
    pkill sway-kiosk || true; pkill seatd || true; pkill udevd || true
    sleep 2
    unset WAYLAND_DISPLAY SWAYSOCK GDK_BACKEND
    export DISPLAY=:0 DISPLAY_SERVER=x11
    exec /run.sh
fi

# A finger lands where it points, turned like the picture
if [ "$MAP_TOUCH_INPUTS" = true ]; then swaymsg "input type:touch map_to_output $OUTPUT_NAME" >/dev/null 2>&1 || true; fi
read -r SCREEN_WIDTH SCREEN_HEIGHT < <(swaymsg -r -t get_outputs | jq -r '[.[] | select(.active)][0].rect | "\(.width) \(.height)"')
bashio::log.info "Wayland is up on $OUTPUT_NAME: ${SCREEN_WIDTH}x${SCREEN_HEIGHT}, turned $TURN"
swaymsg -r -t get_inputs | jq -r '.[] | "  input: \(.type) \(.name)"' || true

if [ "$ONSCREEN_KEYBOARD" = true ]; then
    # Shown and hidden by userconf.lua when a text field is touched. It takes its own strip at the bottom; the page moves up.
    wvkbd-mobintl --hidden -H 520 -L 360 --fn "Inter 26" --bg 0b1430 --fg 24304f --fg-sp 1a2340 --press 2563eb --press-sp 2563eb --text eaf0ff --text-sp eaf0ff >/tmp/keyboard.log 2>&1 &
fi
