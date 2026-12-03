# KernelSU installer hook (sourced by the installer).

ui_print "- LTPO Unlock for OnePlus 15 (AD296 or AA601 panel) on LineageOS"

if [ -n "$(getprop ro.build.version.oplusrom)" ]; then
    abort "! This is stock ColorOS/OxygenOS, which already runs LTPO. Not installing."
fi

if [ ! -e /sys/kernel/oplus_display/min_fps ]; then
    abort "! /sys/kernel/oplus_display/min_fps is missing: this kernel has no Oplus ADFR. Not installing."
fi

# LineageOS reports the stock codename (OP611FL1) for Play Integrity, so
# also accept the Oplus project number of the OnePlus 15.
dev=$(getprop ro.product.device)
prj=$(getprop ro.boot.prjname)
case "$dev:$prj" in
    infiniti:*|OP611FL1:*|*:24863) ;;
    *) ui_print "! Device is '$dev' (project '$prj'), not a OnePlus 15."
       ui_print "! Tuned for the OnePlus 15 panels (AD296, AA601); installing anyway." ;;
esac

set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in boot-completed.sh ltpod.sh action.sh; do
    set_perm "$MODPATH/$f" 0 0 0755
done

ui_print "- Reboot to start. Settings: /data/adb/modules/ltpo_unlock/config.sh"
ui_print "- Check it works: press the module's Action button."
