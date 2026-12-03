#!/bin/bash
# Fake kernel (oplus_adfr.c behaviour the daemon depends on):
# - in an Oplus-ADFR timing min_fps always reads 120;
# - panel power-on (screen OFF -> ON) resets min_fps to the timing rate;
# - every min_fps change is logged as MINFPS=<value>.
now() { date +%S.%N | cut -c1-6; }
prev=$(cat "$T/props/debug.tracing.screen_state" 2>/dev/null)
last=
while :; do
    set -- $(awk -v a="$(cat "$T/active")" '$1 == a' "$MODES")
    v=$(cat "$T/sys/min_fps")
    if [ "$6" = 2 ] && [ "$v" != 120 ]; then echo 120 > "$T/sys/min_fps"; v=120; fi
    s=$(cat "$T/props/debug.tracing.screen_state" 2>/dev/null)
    if [ "$prev" = 1 ] && [ "$s" = 2 ]; then
        hz=$2
        ( sleep 0.3; echo "$hz" > "$T/sys/min_fps"; echo "$(now) KERNEL power-on, min fps reset to $hz" >> "$T/out.log" ) &
    fi
    prev=$s
    [ "$v" != "$last" ] && echo "$(now) MINFPS=$v" >> "$T/out.log"
    last=$v
    sleep 0.02
done
