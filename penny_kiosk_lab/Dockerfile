ARG BUILD_FROM=ghcr.io/home-assistant/base:latest
FROM $BUILD_FROM
RUN apk update && apk add --no-cache \
      xorg-server xf86-video-modesetting xf86-input-libinput xrandr openbox \
      sway seatd libinput udev libinput-udev \
      mesa-dri-gallium mesa-egl mesa-gles mesa-gbm libdrm \
      ttf-dejavu dbus bash util-linux jq \
   && apk add --no-cache --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/community luakit=2.3.6-r0
COPY xorg.conf /etc/X11/xorg.conf
COPY userconf.lua /root/.config/luakit/userconf.lua
COPY bench.html /bench.html
COPY graphics_report.sh run.sh /
CMD ["bash", "/run.sh"]
