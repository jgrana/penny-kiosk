# Penny Kiosk

This is the Grana family's copy of [HAOS Kiosk Display](https://github.com/puterboy/HAOS-kiosk)
by Jeff Kosowsky, used for the Penny wall screen (see jgrana/penny-ai).

## Changes from upstream

- App renamed to "Penny Kiosk", version suffixed `-penny.N`.
- `font-noto-emoji` added to the Dockerfile so emoji (Beacon's weather icons) render
  instead of "NO GLYPH" boxes.

## Pulling upstream updates

```
git remote add upstream https://github.com/puterboy/HAOS-kiosk
git fetch upstream
git merge upstream/main
```

Then bump `version` in `haoskiosk/config.yaml` (for example `1.3.3-penny.1`) so Home
Assistant offers the update.
