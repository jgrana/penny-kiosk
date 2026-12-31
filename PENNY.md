# Penny Kiosk

This is the Grana family's copy of [HAOS Kiosk Display](https://github.com/puterboy/HAOS-kiosk)
by Jeff Kosowsky, used for the Penny wall screen (see jgrana/penny-ai).

## Changes from upstream

- App renamed to "Penny Kiosk", version suffixed `-penny.N`.
- `font-noto-emoji` added to the Dockerfile so emoji (Beacon's weather icons) render
  instead of "NO GLYPH" boxes.
- `run.sh` waits for Home Assistant to answer before opening the browser, so a power
  cut doesn't leave the screen on an error page.
- Fraunces and Inter fonts (Google Fonts, OFL) added so Beacon and the Penny popup cards
  render in their intended typefaces instead of DejaVu.
- `userconf.lua` pins View Assist's browser ID to `va-haos_kiosk` (like the existing
  Browser Mod ID `haos_kiosk`), so the wall screen keeps the same View Assist display ID
  across restarts.
- Monitor brightness over HDMI (1.3.2-penny.5): `ddcutil` in the Dockerfile, `/dev/i2c-0` to
  `/dev/i2c-20` in `config.yaml`, and two REST commands in `rest_server.py`:
  `GET /brightness` (returns `brightness` and `max`) and `POST /set_brightness {"value": 0-100}`.
  They use the first display `ddcutil detect` finds. Needs DDC/CI on in the monitor's menu
  and the `i2c-dev` module loaded on the host (see penny-ai `docs/screen.md`, "Night mode").

- The shortcuts for two and three fingers (keyboard, reload, mute, back, Google) are out of the `gestures` option, on the wall and in the defaults: a child
  drawing with both hands set them off. Left: the top right corner and three mouse clicks for the keyboard.
- 1.3.2-penny.9 and .10: **Wayland** as another way to run the screen (option `display_server`, default `x11`; `wayland.sh`: sway, wvkbd as keyboard, grim, wtype).
  On X WebKitGTK copies every finished picture with the processor and X turns it after that: 42 pictures a second for a test page, about 32 for Penny's
  screens. On Wayland the graphics chip does both: 59, never late. No setting of WebKit, GDK or Mesa made X better (tried with `browser_env`). If sway
  doesn't start, `run.sh` starts again on X. Not there on Wayland: the gestures of `mouse_touch_inputs.py` and VNC. The keyboard shows when a text
  field is touched (`keyboard_js` in `userconf.lua`, which asks through the made-up address `penny-keyboard:show`).
  `penny_kiosk_lab/` is the test app that measured it. stdin words: `graphics`, `picture`, `keyboard`.
- 1.3.2-penny.8: a graphics report for finding out why the screen repaints slowly (`graphics_report.sh`; action `hassio.addon_stdin`, input `graphics`,
  answer in the log), and the option `browser_env` to try WebKit and Mesa settings with a restart instead of a build.
- 1.3.2-penny.7: web pages can't be zoomed with two fingers and a resting finger opens no menu (Penny's own screens do this themselves,
  `useSteadyTouch` in penny-beacon).
- Pages from the web (1.3.2-penny.6), in `userconf.lua`: a link that opens a new window opens as a second tab over Home Assistant,
  with a "Back to Penny" bar. It closes after 3 untouched minutes, and when Home Assistant's page navigates to `penny-home:`.
  Such pages can't open anything on this device or the home network, files are not downloaded, and `rest_server.py` refuses
  requests that come from a web page (it trusts localhost).
- The periodic reload (`browser_refresh`) waits while the page's `window.pennyHold()` says it is in use (same version).

## Second app: Penny Voice ID

`penny_voice_id/` is not from upstream. It tells Penny which family member is speaking; see its README.
Tests: `cd penny_voice_id && python -m unittest discover tests` (needs numpy and aiohttp).

## Pulling upstream updates

```
git remote add upstream https://github.com/puterboy/HAOS-kiosk
git fetch upstream
git merge upstream/main
```

Then bump `version` in `haoskiosk/config.yaml` (for example `1.3.3-penny.1`) so Home
Assistant offers the update.
