#!/bin/bash
# Runs module/ltpod.sh on a PC against fake Android commands (tests/stubs)
# and a fake kernel (tests/kernel.sh), then checks what it wrote to min_fps.
#
# Needs bash, coreutils, awk, mkfifo and ps (Linux, macOS or Git Bash).
# Usage: tests/run.sh [scenario...]   (default: all)
#        KEEP=1 tests/run.sh          keep each scenario's temp dir and log
#
# Timings use IDLE_MS=600. Each check polls for up to a few seconds, so a
# slow machine (Git Bash forks slowly) still passes.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
MODULE=$(cd "$HERE/../module" && pwd)
export STUBS="$HERE/stubs"
export PATH="$STUBS:$PATH"

PASS=0
FAIL=0
FAILED=

now() { date +%S.%N | cut -c1-6; }
note() { echo "$(now) ==== $*" >> "$T/out.log"; }
setp() { echo "$2" > "$T/props/$1"; }
ok() { PASS=$((PASS + 1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL + 1)); FAILED="$FAILED\n  $SCEN: $*"; echo "  FAIL $*"; }

# wait_min VALUE SECONDS DESCRIPTION: min_fps reaches VALUE in time.
wait_min() {
    local i=0 n=$(( $2 * 10 )) v
    while [ "$i" -lt "$n" ]; do
        v=$(cat "$T/sys/min_fps")
        [ "$v" = "$1" ] && { ok "$3 (min_fps $1)"; return; }
        sleep 0.1
        i=$((i + 1))
    done
    bad "$3: min_fps is $v, expected $1"
}

# hold_min VALUE SECONDS DESCRIPTION: min_fps stays VALUE the whole time.
hold_min() {
    local i=0 n=$(( $2 * 10 )) v
    while [ "$i" -lt "$n" ]; do
        v=$(cat "$T/sys/min_fps")
        [ "$v" = "$1" ] || { bad "$3: min_fps went to $v, expected $1"; return; }
        sleep 0.1
        i=$((i + 1))
    done
    ok "$3 (min_fps stays $1)"
}

# wait_log REGEX SECONDS DESCRIPTION: a line matching REGEX is logged.
wait_log() {
    local i=0 n=$(( $2 * 10 ))
    while [ "$i" -lt "$n" ]; do
        grep -q -E "$1" "$T/out.log" && { ok "$3"; return; }
        sleep 0.1
        i=$((i + 1))
    done
    bad "$3: no log line matching '$1'"
}

# wait_exit SECONDS DESCRIPTION: the daemon exits and leaves no children.
wait_exit() {
    local i=0 n=$(( $1 * 10 )) kids
    while [ "$i" -lt "$n" ]; do
        if ! kill -0 "$DP" 2>/dev/null; then
            sleep 0.5
            kids=$(pgrep -P "$DP")
            [ -z "$kids" ] && ok "$2" || bad "$2: children left: $kids"
            return
        fi
        sleep 0.1
        i=$((i + 1))
    done
    bad "$2: daemon still running"
}

finger_down() {
    echo "EV_ABS       ABS_MT_TRACKING_ID   0000000${1:-1}" >> "$T/touch"
    echo "EV_KEY       BTN_TOUCH            DOWN" >> "$T/touch"
}
finger_up() {
    echo "EV_ABS       ABS_MT_TRACKING_ID   ffffffff" >> "$T/touch"
    echo "EV_KEY       BTN_TOUCH            UP" >> "$T/touch"
}

# setup SCREEN_STATE LOCK_HZ MODES_FILE
setup() {
    T=$(mktemp -d)
    export T MODES="$HERE/$3"
    mkdir -p "$T/props" "$T/sys/bl" "$T/run" "$T/proc/1234" "$T/mod" "$T/settings"
    if [ "$1" = none ]; then
        echo Awake > "$T/wakefulness"
    else
        setp debug.tracing.screen_state "$1"
    fi
    setp debug.tracing.screen_brightness 0.5
    setp init.svc_debug_pid.surfaceflinger 1234
    echo 1234 > "$T/sfpid"
    echo 1 > "$T/active"          # an Oplus-ADFR timing, as after boot
    echo false > "$T/pinned"
    echo 120 > "$T/sys/min_fps"
    echo 2051 > "$T/sys/bl/brightness"
    echo 4094 > "$T/sys/bl/max_brightness"
    : > "$T/touch"
    : > "$T/out.log"
    # Point the daemon at the fake sysfs, run dir and /proc.
    sed -e "s#^NODE=.*#NODE=$T/sys/min_fps#" \
        -e "s#^BL=.*#BL=$T/sys/bl#" \
        -e "s#^RUN=.*#RUN=$T/run#" \
        -e "/CAL=0/s|/proc/|$T/proc/|" \
        "$MODULE/ltpod.sh" > "$T/mod/ltpod.sh"
    sed -e 's/^IDLE_MS=.*/IDLE_MS=600/' -e 's/^DEBUG=.*/DEBUG=1/' \
        -e "s/^LOCK_HZ=.*/LOCK_HZ=$2/" \
        "$MODULE/config.sh" > "$T/mod/config.sh"
    bash "$HERE/kernel.sh" &
    KP=$!
    bash --posix "$T/mod/ltpod.sh" &
    DP=$!
}

teardown() {
    kill "$DP" 2>/dev/null
    sleep 0.5
    kill "$KP" 2>/dev/null
    wait 2>/dev/null
    if [ "${KEEP:-0}" = 1 ]; then
        echo "  log: $T/out.log"
    else
        rm -rf "$T"
    fi
}

scenario_main() {
    setup 2 120 modes.txt
    wait_log 'pinned SF mode 2 ' 15 "skips the OA timing, pins SA mode 2"
    wait_min 1 5 "idle after start"
    note "finger down"; finger_down
    wait_min 120 3 "finger down boosts"
    note "finger up"; finger_up
    wait_min 1 4 "idle after lift"
    note "brightness 30-50 nits"; setp debug.tracing.screen_brightness 0.26
    wait_min 30 3 "anti-flicker floor 30-50 nits"
    note "brightness 20-30 nits"; setp debug.tracing.screen_brightness 0.20
    wait_min 120 3 "anti-flicker floor below 30 nits"
    note "brightness high"; setp debug.tracing.screen_brightness 0.8
    wait_min 1 3 "back to 1Hz at high brightness"
    note "two fingers, lift one"
    finger_down 1; finger_down 2
    echo "EV_ABS       ABS_MT_TRACKING_ID   ffffffff" >> "$T/touch"
    wait_min 120 3 "two fingers down"
    hold_min 120 2 "one finger still down"
    finger_up
    wait_min 1 4 "idle after last finger"
    note "screen off"; setp debug.tracing.screen_state 1
    sleep 1
    note "screen on"; setp debug.tracing.screen_state 2
    wait_log 'KERNEL power-on' 3 "kernel resets min fps on power-on"
    wait_min 1 5 "idle again after screen on"
    note "doze then on"; setp debug.tracing.screen_state 3; sleep 1; setp debug.tracing.screen_state 2
    wait_min 120 3 "full rate when leaving doze"
    wait_min 1 4 "idle after leaving doze"
    note "surfaceflinger restart"
    echo 1 > "$T/active"; echo false > "$T/pinned"; echo 5678 > "$T/sfpid"
    mkdir -p "$T/proc/5678"; rmdir "$T/proc/1234"
    setp init.svc_debug_pid.surfaceflinger 5678
    wait_log 'surfaceflinger restarted' 3 "notices the restart"
    wait_min 1 20 "re-pinned and idle after restart"
    [ "$(cat "$T/pinned")" = true ] && ok "pin restored" || bad "pin not restored"
    note "disable module, screen off/on"
    : > "$T/mod/disable"
    setp debug.tracing.screen_state 1; sleep 1; setp debug.tracing.screen_state 2
    wait_log 'UNPIN' 5 "releases the pin when disabled"
    wait_exit 5 "exits cleanly when disabled"
    teardown
}

scenario_boot_screen_off() {
    setup 1 120 modes.txt
    sleep 2
    [ "$(cat "$T/pinned")" = false ] && ok "waits for the screen" || bad "pinned with the screen off"
    setp debug.tracing.screen_state 2
    wait_log 'pinned SF mode 2 ' 15 "pins after screen on"
    wait_min 1 5 "idle after screen on"
    teardown
}

scenario_boot_no_screen_prop() {
    # Right after boot, DisplayPowerController has not set screen_state yet;
    # the daemon must ask PowerManager instead.
    setup none 120 modes.txt
    wait_log 'started \(v3\), screen state 2' 5 "reads the screen state from PowerManager"
    wait_log 'pinned SF mode 2 ' 15 "pins without screen_state"
    wait_min 1 5 "idle"
    teardown
}

scenario_display_late() {
    setup 2 120 modes.txt
    : > "$T/dm_down"
    sleep 6
    [ "$(cat "$T/pinned")" = false ] && ok "waits for the display service" || bad "pinned without display service"
    rm -f "$T/dm_down"
    wait_log 'pinned SF mode 2 ' 15 "pins once the display service answers"
    teardown
}

scenario_no_sa_mode() {
    setup 2 120 modes-no-sa.txt
    wait_log 'no SA mode at 120Hz' 15 "detects that no timing keeps min fps"
    wait_log 'UNPIN' 2 "releases the pin"
    wait_exit 5 "exits"
    teardown
}

scenario_60hz() {
    setup 2 60 modes.txt
    wait_log 'pinned SF mode 0 ' 15 "LOCK_HZ=60 pins the 60Hz MFR timing"
    wait_min 1 5 "idle at 60Hz"
    teardown
}

scenario_resolution() {
    setup 2 120 modes.txt
    wait_log 'pinned SF mode 2 ' 15 "pins at 1272x2772"
    note "user picks 1080x2354 in Settings"
    echo 1080 > "$T/settings/user_preferred_resolution_width"
    echo 2354 > "$T/settings/user_preferred_resolution_height"
    setp debug.tracing.screen_state 1; sleep 1; setp debug.tracing.screen_state 2
    wait_log 'pinned SF mode 5 ' 15 "re-pins at the new resolution"
    wait_min 1 5 "idle at 1080x2354"
    teardown
}

ALL="main boot_screen_off boot_no_screen_prop display_late no_sa_mode 60hz resolution"
for SCEN in ${*:-$ALL}; do
    echo "== $SCEN"
    "scenario_$SCEN"
done

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ] || { printf "Failed:$FAILED\n"; exit 1; }
