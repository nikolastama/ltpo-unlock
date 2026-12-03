#!/system/bin/sh
# LTPO Unlock daemon (v3). Started once per boot by boot-completed.sh.
#
# What stock OxygenOS does (CPH2745 17.0.1.201, AD296 and AA601 panels)
# ----------------------------------------------------------
# - The panel has Standard-ADFR (SA) timings at 120/90/60Hz. In an SA timing
#   the panel shows every frame it gets and, when no frame comes, refreshes
#   itself at "min fps" (120Hz table: 120 60 30 20 10 1).
# - oplus-services (touch idle, oplus_vrr_config.json) keeps min fps at the
#   timing rate while the screen is touched and lowers it 2500 ms after the
#   last touch.
# - The Oplus composer clamps that request with an anti-flicker floor from
#   multimedia_display_adfr2minfps_config.xml (by panel nits and content
#   gray level), then sends it to the kernel as a DRM property.
#
# What LineageOS does
# -------------------
# - The CAF composer never sends min fps, so the panel stays at the timing
#   rate (min fps = 120) forever.
# - SurfaceFlinger's idle timer (ro.surface_flinger.set_idle_timer_ms=80)
#   switches timings (120 -> 60 -> 120) all the time. Every timing switch
#   and every panel power-on calls oplus_adfr_status_reset(), which puts min
#   fps back to the timing rate.
# - DisplayManager may pick the 120Hz Oplus-ADFR (OA) timing, which looks
#   the same to userspace but ignores /sys/kernel/oplus_display/min_fps.
#
# What this daemon does
# ---------------------
# 1. Pins one SA timing with SurfaceFlinger backdoor 1035 (found by writing
#    a test value and reading it back: only SA/SM timings keep it). While
#    pinned, SurfaceFlinger ignores DisplayManager's mode policy, so no
#    timing switch resets min fps.
# 2. Emulates stock touch idle: LOCK_HZ while a finger is down and for
#    IDLE_MS after it lifts, then the idle rate.
# 3. Idle rate = max(MIN_FPS, stock anti-flicker floor for the current
#    brightness), see config.sh.
# 4. The kernel only sends a written min fps to the panel on the next
#    commit (oplus_adfr_sa_handle runs at kickoff). On a still screen there
#    is no next commit, so after each change the daemon asks SurfaceFlinger
#    for one composite (backdoor 1004).
# 5. Re-applies after every panel power-on. Re-pins if SurfaceFlinger
#    restarts or the user picks another resolution in Settings.
#
# Everything is event-driven: one FIFO, fed by blocking watchers
# (resetprop -w on DisplayPowerController's debug.tracing.* properties,
# getevent on the touchscreen, one sleep per idle countdown). Nothing polls.

MODDIR=${0%/*}
. "$MODDIR/config.sh"

TAG=ltpo_unlock
NODE=/sys/kernel/oplus_display/min_fps
BL=/sys/class/backlight/panel0-backlight
RUN=/dev/ltpo_unlock
FIFO=$RUN/events
P_SCREEN=debug.tracing.screen_state       # Display.STATE_*: 1 OFF, 2 ON, 3 DOZE, 4 DOZE_SUSPEND
P_BRIGHT=debug.tracing.screen_brightness  # brightness target, float 0..1 (-1 = off)
P_SFPID=init.svc_debug_pid.surfaceflinger

# Log to logcat and to a small file in RAM that the Action button shows
# (logcat's ring buffer is often overwritten within a minute of boot).
say() {
    log -t "$TAG" "$*"
    echo "$(date '+%m-%d %H:%M:%S') $*" >> "$RUN/log" 2>/dev/null
}
dbg() { [ "$DEBUG" != 1 ] || log -t "$TAG" "$*"; }

# ---- Settings --------------------------------------------------------------

case "$LOCK_HZ" in 60|90|120) ;; *) LOCK_HZ=120 ;; esac
case "$MIN_FPS" in ''|*[!0-9]*) MIN_FPS=1 ;; esac
[ "$MIN_FPS" -ge 1 ] || MIN_FPS=1
[ "$MIN_FPS" -le "$LOCK_HZ" ] || MIN_FPS=$LOCK_HZ
case "$IDLE_MS" in ''|*[!0-9]*) IDLE_MS=2500 ;; esac
[ "$IDLE_MS" -ge 100 ] || IDLE_MS=100
case "$ANTI_FLICKER" in safe|light|off) ;; *) ANTI_FLICKER=safe ;; esac
IDLE_S=$(awk -v m="$IDLE_MS" 'BEGIN { printf "%.3f", m / 1000 }')

# Calibration test value: in every SA/SM table, and never equal to LOCK_HZ.
TEST_FPS=30

# Panel DBV at 50/30/20/10 nits, from stock display_brightness_config_P_3.xml
# (AD296) and _P_7.xml (AA601), which agree at these levels. Bands match
# multimedia_display_adfr2minfps_config.xml panelnit_level "50 30 20 10".
DBV_50=1162
DBV_30=921
DBV_20=766
DBV_10=559

RP=$(command -v resetprop) || RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || { say "resetprop not found, exiting"; exit 0; }
[ -w "$NODE" ] || { say "no $NODE, exiting"; exit 0; }

# The composer turns DisplayPowerController's float into a backlight level as
# f * (max - min) + min. Measured on this panel: max 4094, min 8.
BL_MAX=4094
[ -r "$BL/max_brightness" ] && read -r BL_MAX < "$BL/max_brightness"
case "$BL_MAX" in ''|*[!0-9]*|0) BL_MAX=4094 ;; esac
BL_MIN=8

# ---- Single instance, cleanup ----------------------------------------------

killtree() {
    local c
    for c in $(pgrep -P "$1"); do killtree "$c"; done
    kill "$1" 2>/dev/null
}

mkdir -p "$RUN"
if [ -f "$RUN/pid" ]; then
    read -r old < "$RUN/pid"
    [ -n "$old" ] && [ "$old" != $$ ] && [ -d "/proc/$old" ] && killtree "$old"
fi
echo $$ > "$RUN/pid"
[ -f "$RUN/log" ] && tail -n 100 "$RUN/log" > "$RUN/log.new" && mv -f "$RUN/log.new" "$RUN/log"

cleanup() {
    trap - EXIT TERM INT
    local c
    for c in $(pgrep -P $$); do killtree "$c"; done
    rm -f "$FIFO" "$RUN/pid"
}
trap cleanup EXIT
trap 'exit 0' TERM INT

rm -f "$FIFO"
mkfifo "$FIFO" || { say "mkfifo failed, exiting"; exit 0; }
exec 3<>"$FIFO"

# ---- SurfaceFlinger ----------------------------------------------------------

pin() { service call SurfaceFlinger 1035 i32 "$1" >/dev/null 2>&1; }
kick() { service call SurfaceFlinger 1004 >/dev/null 2>&1; }

active_id() {
    dumpsys display 2>/dev/null | grep -m1 -o 'mActiveSfDisplayMode=DisplayMode{id=[0-9]*' | grep -o '[0-9]*$'
}

# The resolution chosen in Settings > Display > Screen resolution, as WxH,
# or empty if the user never chose one.
pref_res() {
    local pw ph
    pw=$(settings get global user_preferred_resolution_width 2>/dev/null)
    ph=$(settings get global user_preferred_resolution_height 2>/dev/null)
    case "$pw:$ph" in
        *[!0-9:]*|:*|*:) PREF= ;;
        *) PREF=${pw}x$ph ;;
    esac
}

# Returns 0 when an SA timing is pinned, 1 to retry later, 2 to give up.
calibrate() {
    local dump act w h cur ids id i try v
    dump=$(dumpsys display 2>/dev/null)
    act=$(echo "$dump" | grep -m1 'mActiveSfDisplayMode=DisplayMode{')
    [ -n "$act" ] || return 1
    w=${act#*width=}; w=${w%%,*}
    h=${act#*height=}; h=${h%%,*}
    cur=${act#*\{id=}; cur=${cur%%,*}
    # While pinned, SurfaceFlinger ignores resolution changes from Settings,
    # so follow the user's choice here when there is one.
    pref_res
    if [ -n "$PREF" ]; then
        w=${PREF%x*}
        h=${PREF#*x}
    fi
    # Every SF mode at that resolution and LOCK_HZ. The active one goes
    # first: if it is already SA, nothing switches.
    ids=$(echo "$dump" | grep -o "DisplayMode{id=[0-9]*, width=$w, height=$h, [^}]*}" \
        | awk -v hz="$LOCK_HZ" -v cur="$cur" '{
            match($0, /peakRefreshRate=[0-9.]+/); r = substr($0, RSTART + 16, RLENGTH - 16)
            match($0, /id=[0-9]+/); id = substr($0, RSTART + 3, RLENGTH - 3)
            if (int(r + 0.5) == hz && !seen[id]++) print (id == cur ? 0 : 1), id
          }' | sort -n | awk '{ print $2 }')
    [ -n "$ids" ] || { say "no ${LOCK_HZ}Hz mode at ${w}x${h}"; return 2; }

    for id in $ids; do
        pin "$id"
        # Wait for the switch (max 3s); the kernel resets min fps during it.
        i=0
        while [ "$(active_id)" != "$id" ] && [ "$i" -lt 10 ]; do
            sleep 0.3
            i=$((i + 1))
        done
        # SA/SM timings keep a written min fps; OA timings always read 120.
        for try in 1 2 3; do
            echo "$TEST_FPS" > "$NODE"
            kick
            sleep 0.4
            read -r v < "$NODE"
            if [ "$v" = "$TEST_FPS" ]; then
                SF_PID=$(pidof surfaceflinger)
                PIN_ID=$id
                PIN_RES=${w}x$h
                say "pinned SF mode $id (${w}x${h} ${LOCK_HZ}Hz standard ADFR), idle ${MIN_FPS}Hz after ${IDLE_MS}ms, anti-flicker $ANTI_FLICKER"
                return 0
            fi
        done
    done

    pin -1    # an invalid id releases the pin; DisplayManager takes over again
    say "no SA mode at ${LOCK_HZ}Hz (${w}x${h}, tried: $(echo $ids))"
    return 2
}

release() {
    pin -1
    [ "$SCREEN" = 2 ] && { echo "$LOCK_HZ" > "$NODE"; kick; }
    say "module disabled: pin released"
}

# ---- Policy ------------------------------------------------------------------

# Brightness band from DisplayPowerController's target (float) or, without
# one, the current backlight level. 0: >=50 nits, 1: 30-50, 2: 20-30,
# 3: 10-20, 4: <10.
update_band() {
    local dbv=
    case "$1" in
        ''|-*) ;;
        *) dbv=$(awk -v f="$1" -v m="$BL_MAX" -v n="$BL_MIN" 'BEGIN { printf "%d", f * (m - n) + n }') ;;
    esac
    case "$dbv" in ''|*[!0-9]*) read -r dbv < "$BL/brightness" ;; esac
    case "$dbv" in ''|*[!0-9]*) dbv=$DBV_50 ;; esac
    DBV=$dbv
    if   [ "$dbv" -ge "$DBV_50" ]; then BAND=0
    elif [ "$dbv" -ge "$DBV_30" ]; then BAND=1
    elif [ "$dbv" -ge "$DBV_20" ]; then BAND=2
    elif [ "$dbv" -ge "$DBV_10" ]; then BAND=3
    else BAND=4
    fi
    # Stock floors (minfps<HZ>_level, pairs of low-gray/high-gray content).
    case "$ANTI_FLICKER:$BAND" in
        safe:0|light:0|light:1|light:2|off:*) FLOOR=1 ;;
        safe:1) FLOOR=30 ;;
        light:*) FLOOR=10 ;;
        *) FLOOR=$LOCK_HZ ;;
    esac
    IDLE_HZ=$FLOOR
    [ "$IDLE_HZ" -ge "$MIN_FPS" ] || IDLE_HZ=$MIN_FPS
}

# set_min HZ [force] [kick]: write min fps if it differs (or force), and
# optionally request one composite so the kernel sends it now.
set_min() {
    local cur=
    read -r cur < "$NODE"
    if [ "$2" = 1 ] || [ "$cur" != "$1" ]; then
        echo "$1" > "$NODE"
        [ "$3" = 1 ] && kick
        dbg "min fps $1 (was $cur)"
    fi
}

GEN=0
TPID=
cancel_idle() {
    [ -n "$TPID" ] && kill "$TPID" 2>/dev/null
    TPID=
}
arm_idle() {
    cancel_idle
    GEN=$((GEN + 1))
    ( sleep "$IDLE_S"; echo "I $GEN" >&3 ) &
    TPID=$!
}

retry_later() { ( sleep 5; echo "R" >&3 ) & }

# Screen turned on (or a retry): calibrate if needed, then behave as after
# a touch: LOCK_HZ now, the idle rate after IDLE_MS.
screen_on() {
    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
        release
        exit 0
    fi
    [ -n "$SF_PID" ] && [ ! -d "/proc/$SF_PID" ] && CAL=0
    # A resolution chosen in Settings since the last calibration.
    if [ "$CAL" = 1 ]; then
        pref_res
        [ -n "$PREF" ] && [ "$PREF" != "$PIN_RES" ] && { say "resolution changed to $PREF, re-pinning"; CAL=0; }
    fi
    if [ "$CAL" = 0 ]; then
        calibrate
        case $? in
            0) CAL=1; CAL_TRIES=0 ;;
            2) say "exiting"; exit 0 ;;
            *) CAL_TRIES=$((CAL_TRIES + 1))
               [ "$CAL_TRIES" -lt 12 ] || { say "display service not ready after 12 tries, exiting"; exit 0; }
               retry_later
               return ;;
        esac
    fi
    update_band "$(getprop "$P_BRIGHT")"
    # Power-on resets min fps to the timing rate; leaving doze does not.
    # Write LOCK_HZ either way so both cases start from the same state.
    set_min "$LOCK_HZ" 1 1
    arm_idle
}

write_state() {
    echo "screen=$SCREEN touch=$TOUCH idle=$IDLE dbv=$DBV band=$BAND idle_hz=$IDLE_HZ lock_hz=$LOCK_HZ pin=$PIN_ID anti_flicker=$ANTI_FLICKER" > "$RUN/state"
}

# ---- Watchers ----------------------------------------------------------------

# watch_prop PROP LETTER: send "LETTER value" on every change. resetprop -w
# blocks until PROP differs from the value passed. If it ever stops
# blocking, fall back to a 1s check rather than spin.
watch_prop() {
    local cur new spur=0 poll=0
    cur=$(getprop "$1")
    while :; do
        if [ "$poll" = 1 ]; then
            sleep 1
        elif ! "$RP" -w "$1" "$cur" >/dev/null 2>&1; then
            poll=1; say "resetprop -w $1 failed, checking every 1s"
        fi
        new=$(getprop "$1")
        if [ "$new" = "$cur" ]; then
            [ "$poll" = 1 ] && continue
            spur=$((spur + 1))
            if [ "$spur" -ge 20 ]; then
                poll=1; say "resetprop -w $1 does not block, checking every 1s"
            fi
            continue
        fi
        spur=0
        cur=$new
        echo "$2 $new" >&3
    done
}

# The touchscreen: a direct-input device with multitouch positions.
find_touch() {
    getevent -pl 2>/dev/null | awk '
        /^add device/ { dev = $NF; mt = 0 }
        /ABS_MT_POSITION_X/ { mt = 1 }
        /INPUT_PROP_DIRECT/ { if (mt) { print dev; exit } }'
}

# Sends D when the first finger lands and U when the last one lifts.
# Counts tracking ids (type-B multitouch) and trusts BTN_TOUCH when present.
watch_touch() {
    getevent -lq "$1" | awk '
        function emit(s) { print s; fflush() }
        {
            for (i = 1; i < NF; i++) {
                if ($i == "ABS_MT_TRACKING_ID") {
                    if ($(i + 1) == "ffffffff") {
                        if (n > 0) n--
                        if (n == 0 && d) { d = 0; emit("U") }
                    } else {
                        n++
                        if (!d) { d = 1; emit("D") }
                    }
                    break
                }
                if ($i == "BTN_TOUCH") {
                    if ($(i + 1) == "DOWN") { if (!d) { d = 1; emit("D") } }
                    else if ($(i + 1) == "UP") { n = 0; if (d) { d = 0; emit("U") } }
                    break
                }
            }
        }' >&3
}

# ---- Start -------------------------------------------------------------------

# DisplayPowerController sets this property only when the screen state
# changes, so it does not exist yet right after boot. Ask PowerManager then.
SCREEN=$(getprop "$P_SCREEN")
if [ -z "$SCREEN" ]; then
    case "$(dumpsys power 2>/dev/null | grep -m1 -o 'mWakefulness=[A-Za-z]*')" in
        *=Awake) SCREEN=2 ;;
        *=Dozing) SCREEN=3 ;;
        *) SCREEN=1 ;;
    esac
fi
TOUCH=0
IDLE=0
PIN_ID=
PIN_RES=
SF_PID=
CAL=0
CAL_TRIES=0
update_band "$(getprop "$P_BRIGHT")"

watch_prop "$P_SCREEN" S &
watch_prop "$P_BRIGHT" B &
[ -n "$(getprop "$P_SFPID")" ] && watch_prop "$P_SFPID" P &

TOUCHDEV=$(find_touch)
if [ -n "$TOUCHDEV" ]; then
    watch_touch "$TOUCHDEV" &
    say "touchscreen $TOUCHDEV"
else
    say "no touchscreen found: idle timer runs from screen-on only"
fi

# Screen on now (normal at boot-completed): calibrate and start as if it
# had just turned on. Otherwise the first S 2 event does it.
say "started (v3), screen state $SCREEN"
[ "$SCREEN" = 2 ] && echo "S 2" >&3
SCREEN=0

while :; do
    # fd 3 is open read-write here, so read never sees EOF; a failure can
    # only be an interrupted read.
    read -r ev arg <&3 || { sleep 1; continue; }
    case "$ev" in
    S)
        SCREEN=$arg
        cancel_idle
        TOUCH=0
        IDLE=0
        dbg "screen $arg"
        [ "$arg" = 2 ] && screen_on
        ;;
    R)
        [ "$SCREEN" = 2 ] && [ "$CAL" = 0 ] && screen_on
        ;;
    D)
        [ "$SCREEN" = 2 ] && [ "$CAL" = 1 ] || continue
        TOUCH=1
        IDLE=0
        cancel_idle
        # Send full rate to the panel now, like stock's touch boost, rather
        # than with the app's first frame.
        set_min "$LOCK_HZ" 0 1
        ;;
    U)
        [ "$SCREEN" = 2 ] && [ "$CAL" = 1 ] || continue
        TOUCH=0
        arm_idle
        ;;
    I)
        [ "$arg" = "$GEN" ] || continue
        TPID=
        [ "$SCREEN" = 2 ] && [ "$CAL" = 1 ] && [ "$TOUCH" = 0 ] || continue
        IDLE=1
        set_min "$IDLE_HZ" 0 1
        ;;
    B)
        update_band "$arg"
        dbg "brightness $arg dbv $DBV band $BAND idle ${IDLE_HZ}Hz"
        [ "$SCREEN" = 2 ] && [ "$CAL" = 1 ] && [ "$IDLE" = 1 ] && set_min "$IDLE_HZ" 0 1
        ;;
    P)
        # SurfaceFlinger restarted: its backdoor pin is gone.
        say "surfaceflinger restarted (pid $arg), re-pinning"
        CAL=0
        cancel_idle
        IDLE=0
        [ "$SCREEN" = 2 ] && retry_later
        ;;
    esac
    write_state
done
