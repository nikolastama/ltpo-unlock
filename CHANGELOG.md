# Changelog

## v3.2

- Names both OnePlus 15 panels, AD296 and AA601. Stock uses the same
  brightness levels on both, so the behaviour is unchanged.

## v3.1

- The Action button is a one-press check: it waits a few seconds and shows
  `✅ Working. Idle refresh: 1Hz`, or what is wrong.

## v3.0

Rewritten to behave like stock OxygenOS.

- Full rate while a finger is down and for 2.5 s after the last lift, then the
  idle rate (stock touch idle). v2.1 kept 1Hz all the time.
- Stock anti-flicker floors by brightness (`ANTI_FLICKER=safe|light|off`).
- Forces one composite after each change. v2.1 wrote min fps but the panel
  only got it on the next frame, so a still screen could stay at full rate.
- Re-pins after a SurfaceFlinger restart without waiting for a screen cycle,
  and retries while the display service starts.
- Works right after boot, before DisplayPowerController has set
  `debug.tracing.screen_state`.
- Follows a resolution picked in Settings.
- Releases the pin when the module is disabled.
- The Action button shows status and the module log, and measures the panel
  from the kernel's panel-command log. It no longer writes `test_te`, which
  made the LineageOS kernel log gpiolib warnings and is only a software
  estimate on this panel.
- The installer accepts the `OP611FL1` codename that LineageOS reports, and
  refuses stock ColorOS/OxygenOS.

## v2.1

- Pins the 120Hz standard-ADFR timing and sets min fps to 1Hz after each
  panel power-on.
