#!/system/bin/sh
# KernelSU runs this once per boot, after boot completed, without waiting
# for it. The daemon runs until reboot; see ltpod.sh for how it works.
MODDIR=${0%/*}
exec sh "$MODDIR/ltpod.sh"
