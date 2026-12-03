#!/system/bin/sh
# KernelSU "Action" button: a quick check that LTPO works.
#
# Waits until the daemon has dropped to its idle rate after the tap on the
# button, then reads the last min-fps command the kernel sent to the panel
# ("adfr-min-fps-N-command" in the kernel log). N indexes the timing's
# table, for 120Hz: 0=120 1=60 2=30 3=20 4=10 5=1. That command is what the
# panel really does on a still screen, whatever this screen draws.
# (test_te is not used: on this panel it is only a software estimate, and
# writing it makes the LineageOS kernel log gpiolib warnings.)

MODDIR=${0%/*}
. "$MODDIR/config.sh"
RUN=/dev/ltpo_unlock

case "$LOCK_HZ" in
    90) TABLE="90 45 30 15 10 1" ;;
    60) TABLE="60 40 30 20 10 1" ;;
    *)  TABLE="120 60 30 20 10 1" ;;
esac

read -r p < "$RUN/pid" 2>/dev/null
if [ -z "$p" ] || [ ! -d "/proc/$p" ]; then
    echo "❌ Not running."
    echo ""
    echo "Reboot. If it still fails, send the output of:"
    echo "  logcat -d -s ltpo_unlock"
    exit 0
fi

echo "Checking… don't touch the screen."

# The tap on this button counts as a touch: wait for the idle drop.
i=0
while [ "$i" -lt 20 ]; do
    sleep 0.5
    case "$(cat "$RUN/state" 2>/dev/null)" in *" idle=1 "*) break ;; esac
    i=$((i + 1))
done
sleep 0.5

state=$(cat "$RUN/state" 2>/dev/null)
want=${state#*idle_hz=}; want=${want%% *}
got=$(dmesg | awk -v t="$TABLE" '
    BEGIN { split(t, hz, " ") }
    match($0, /adfr-min-fps-[0-9]+-command/) {
        k = substr($0, RSTART + 13, RLENGTH - 21) + 1; last = hz[k]
    }
    END { print last }')

echo ""
case "$state" in
    *" idle=1 "*) ;;
    *) echo "⚠️ Could not check: the screen was touched."
       echo "Press Action again and wait."
       exit 0 ;;
esac
if [ -z "$got" ] || [ "$got" != "$want" ]; then
    echo "⚠️ Panel at ${got:-?}Hz, expected ${want}Hz."
    echo "Reboot. If it stays, send: logcat -d -s ltpo_unlock"
else
    echo "✅ Working. Idle refresh: ${got}Hz"
    [ "$want" = "$MIN_FPS" ] ||
        echo "(Screen is dim: anti-flicker keeps it above ${MIN_FPS}Hz.)"
fi
