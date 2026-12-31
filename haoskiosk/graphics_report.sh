#!/bin/bash
# Penny: what draws the wall's screen, and which programs are busy with it. Read only.
# Asked for from Home Assistant (action hassio.addon_stdin, input "graphics"); the answer goes to this app's log.
SECONDS_TO_LOOK=${1:-6}
say() { echo "[graphics] $*"; }

say "start"
apk list -I 2>/dev/null | grep -E "^(webkit2gtk|luakit|mesa-dri|gtk\+3|xorg-server|xf86-video)" | awk '{print $1}' | while read -r p; do say "package $p"; done
grep -E "glamor|EGL|GL_REND|modeset\(0\): (using|Output|Modeline|Shadow|Initializ|\[DRI|TearFree|Using)|\(EE\)|DRI[23]|AIGLX|SwapbuffersWait" /var/log/Xorg.0.log 2>/dev/null \
    | grep -v "Modeline.*\"\(6\|7\|8\|12\|14\|16\)" | cut -c1-150 | sort -u -k3 | head -40 | while read -r l; do say "xorg $l"; done
xrandr --query 2>/dev/null | grep -E " connected|\*" | while read -r l; do say "screen $l"; done

names='Xorg|sway|luakit|WebKitWebProces|WebKitGPUProces|WebKitNetworkP|openbox|onboard|python3'
pids=$(for d in /proc/[0-9]*; do n=$(cat "$d/comm" 2>/dev/null); [[ "$n" =~ ^($names)$ ]] && echo "${d#/proc/}"; done)
for p in $pids; do
    dri=$(for f in "/proc/$p"/fd/*; do readlink "$f"; done 2>/dev/null | grep "/dev/dri" | sort | uniq -c | awk '{printf "%s x%s ", $2, $1}')
    libs=$(grep -oE "lib(gallium|LLVM|EGL|GLESv2|GLX|gbm|glamoregl)[^/ ]*" "/proc/$p/maps" 2>/dev/null | sort -u | tr '\n' ' ')
    set=$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | grep -E "^(WEBKIT|GSK|GDK|MESA|LIBGL|EGL|JSC)_" | tr '\n' ' ')
    [ -n "$dri$libs" ] && say "program $(cat /proc/$p/comm) $p: ${dri:-no graphics chip }| $libs| $set"
done

look() { for p in $pids; do for t in /proc/$p/task/[0-9]*; do
    # utime and stime are the 12th and 13th field after the name in brackets
    s=$(cat "$t/stat" 2>/dev/null) || continue; r=${s##*) }; set -- $r; echo "${t##*/} $((${12}+${13})) $(cat /proc/$p/comm 2>/dev/null | tr ' ' '_') $(cat "$t/comm" 2>/dev/null | tr ' ' '_')"
done; done; }
cpu=/sys/devices/system/cpu/cpu0/cpufreq
look > /tmp/gfx.a
hz=""; for _ in $(seq 1 "$SECONDS_TO_LOOK"); do sleep 1; hz="$hz $(( $(cat $cpu/scaling_cur_freq 2>/dev/null || echo 0) / 1000 ))"; done
look > /tmp/gfx.b
say "processor governor $(cat $cpu/scaling_governor 2>/dev/null) of ($(cat $cpu/scaling_available_governors 2>/dev/null)), at most $(( $(cat $cpu/scaling_max_freq 2>/dev/null || echo 0) / 1000 )) MHz, was$hz; $(( $(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0) / 1000 )) C"
# 100 ticks a second, so ticks per second is percent of one core
awk -v s="$SECONDS_TO_LOOK" 'NR==FNR{a[$1]=$2;next} ($1 in a){d=($2-a[$1])/s; if(d>=1) printf "%5.1f%% %s / %s\n", d, $3, $4}' /tmp/gfx.a /tmp/gfx.b | sort -rn | head -14 | while read -r l; do say "busy $l"; done
rm -f /tmp/gfx.a /tmp/gfx.b
say "end"
