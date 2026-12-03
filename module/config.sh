# LTPO Unlock settings. Edit, then reboot: the daemon reads this file once,
# when it starts.

# Panel timing to pin: 120, 90 or 60. These are the only AD296 timings that
# have a Standard-ADFR min-fps table in the LineageOS device tree.
# (Stock OxygenOS also has one for 165Hz; LineageOS's dtbo does not.)
LOCK_HZ=120

# Lowest panel refresh rate when idle, 1 to LOCK_HZ. The kernel rounds up to
# the panel's table. 120Hz: 120 60 30 20 10 1. 90Hz: 90 45 30 15 10 1.
# 60Hz: 60 40 30 20 10 1.
MIN_FPS=1

# How long after the last finger lifts before the panel may drop below
# LOCK_HZ, in milliseconds. Stock OxygenOS uses 2500 (oplus_vrr_config.json,
# touch_idle.timeout).
IDLE_MS=2500

# Anti-flicker floor by screen brightness, from stock
# multimedia_display_adfr2minfps_config.xml.
#   safe  : stock values for dark content (default). 1Hz above 50 nits,
#           30Hz from 30 to 50 nits, no LTPO below 30 nits.
#   light : stock values for bright content. 1Hz down to 20 nits, 10Hz below.
#           Saves more power; dark images may flicker at low brightness.
#   off   : MIN_FPS at every brightness.
ANTI_FLICKER=safe

# 1 = log every touch, idle and brightness event to logcat (tag ltpo_unlock).
DEBUG=0
