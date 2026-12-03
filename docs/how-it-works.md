# How it works

The details behind the module: what stock OxygenOS does, what LineageOS
lacks, how the module fills the gap, and how it was tested.

## How stock OxygenOS does it

Read from the CPH2745 17.0.1.201(EX01) OTA (`vendor`, `odm`, `my_product`,
`system_ext`, `dtbo`):

| Layer | Stock component | What it does |
|---|---|---|
| Panel and kernel | `oplus_adfr.c`, dtbo timings | Standard-ADFR (SA) timings. The panel shows each new frame and, when no frame comes, refreshes itself at "min fps". 120Hz table: 120 60 30 20 10 1. |
| Policy | `oplus-services.jar` (`com.oplus.vrr`), `oplus_vrr_config.json` | Touch idle: full rate while touched, low rate 2500 ms after the last touch. |
| Anti-flicker | `libdisplayadfr2minfps_qcom.so`, `multimedia_display_adfr2minfps_config.xml` | Lowest allowed min fps by panel brightness (50/30/20/10 nit bands) and content gray level. |
| Transport | Oplus composer, DRM property | Sends the result to the kernel on each commit. |

## Why LineageOS stays at 60 to 120Hz

The kernel side is the same as stock: the same driver, and the same
120/90/60Hz min-fps tables and panel commands in the device tree. What is
missing sits above the kernel:

- The CAF composer never sends min fps, so min fps stays equal to the timing
  rate.
- SurfaceFlinger's idle timer (`ro.surface_flinger.set_idle_timer_ms=80`)
  switches between the 120Hz and 60Hz timings all the time. Every switch and
  every panel power-on calls `oplus_adfr_status_reset()`, which puts min fps
  back to the timing rate.
- A value written to `/sys/kernel/oplus_display/min_fps` only reaches the
  panel on the next commit. On a still screen there is no next commit.

## What the module does

1. Pins one standard-ADFR timing with SurfaceFlinger backdoor 1035, at the
   current resolution (or the one picked in Settings). It picks the timing by
   writing a test value to `min_fps` and reading it back, because Oplus-ADFR
   timings ignore the write. While the timing is pinned nothing switches
   timings, so nothing resets min fps.
2. Watches the touchscreen with `getevent`. On finger down it sets min fps to
   `LOCK_HZ`. `IDLE_MS` after the last finger lifts, it sets the idle rate.
3. The idle rate is the higher of `MIN_FPS` and the stock anti-flicker floor
   for the current brightness. The brightness comes from DisplayPowerController's
   target.
4. After each change it asks SurfaceFlinger for one composite (backdoor 1004),
   so the panel gets the command even on a still screen.
5. On every screen-on (from off or from AOD) it starts again from `LOCK_HZ`.
   If SurfaceFlinger restarts, it re-pins the timing.

It reacts to events only: blocking property waits, the touchscreen stream and
one timer. It does no polling. All changes are in RAM; uninstalling and
rebooting gives plain LineageOS.

### Anti-flicker floors (stock values)

| Panel brightness | `safe` (stock, dark content) | `light` (stock, bright content) |
|---|---|---|
| 50 nits or more | 1Hz | 1Hz |
| 30 to 50 nits | 30Hz | 1Hz |
| 20 to 30 nits | `LOCK_HZ` | 1Hz |
| 10 to 20 nits | `LOCK_HZ` | 10Hz |
| below 10 nits | `LOCK_HZ` | 10Hz |

Stock measures the content's gray level with the panel histogram and picks a
column for each frame. A module cannot read that histogram, so you pick one
column in `config.sh`. The default, `safe`, never flickers.

## Checking that it works

Press the module's **Action** button in KernelSU and wait a few seconds
without touching the screen. It shows `✅ Working. Idle refresh: 1Hz`.

The button waits until the daemon has dropped to its idle rate after your
tap, then reads the last min-fps command the kernel sent to the panel
(`adfr-min-fps-N-command` in the kernel log). That command is what the panel
really does on a still screen. The `test_te` node is not used: on this panel
the kernel fills it from a software estimate, not from the panel.

On a dim screen it shows the anti-flicker rate instead, for example 30Hz.

Logs: `adb shell logcat -s ltpo_unlock`, or `/dev/ltpo_unlock/log`.

## Tested

On a OnePlus 15 (CPH2749) with official LineageOS (Android 17, build
CP2A.260605.016, 2026-11-01 patch), KernelSU 3.4.2 and its BusyBox 1.36.1.
The results come from the kernel's panel-command log:

| Case | Result |
|---|---|
| Plain LineageOS, still screen | 60Hz (SurfaceFlinger idle timing), min fps never lower |
| Still screen, 50 nits or more | 1Hz command 2.5 s after the last touch |
| Still screen, 30 to 50 nits | 30Hz command |
| Still screen, below 30 nits | stays at 120Hz |
| Finger down | 120Hz command within about 40 ms |
| Screen off then on | kernel resets to 120Hz; 1Hz again 2.5 s later |
| AOD then on | 120Hz, then 1Hz 2.5 s later |
| SurfaceFlinger restart | re-pinned, 1Hz again |
| Reboot | daemon starts at boot-completed and pins within 1 s; 1Hz 2.5 s later |
| `LOCK_HZ=90` | pins the 90Hz timing, 1Hz idle |
| CPU use | daemon 0 s after 8 minutes; its helper commands 0.13 s in total |

The `tests/` folder runs the daemon on a PC against fake Android commands and a
fake kernel (`tests/run.sh`, 35 checks). It covers the cases above plus:

- the 60Hz timing;
- a display service that answers late;
- a device with no usable timing;
- a resolution change;
- disabling the module.

## Limits

- **165Hz and 144Hz cannot do LTPO on LineageOS.** The LineageOS device tree
  has no min-fps table for those timings (stock has one for 165Hz). The kernel
  accepts a `min_fps` write in those timings but sends no command to the
  panel. Fixing that needs a device tree change, not a module.
- While the timing is pinned, LineageOS's "peak refresh rate" setting, battery
  saver's 60Hz cap and the 60Hz lockscreen cap have no effect. Apps that
  render at 60 or 30 fps still get a panel refresh rate that follows their
  frames, because the panel refreshes only when a frame arrives.
- A new resolution picked in Settings applies the next time the screen turns
  on.
- Stock also lowers app render rates in some cases ("software touch idle").
  This module does not; it changes only the panel's self-refresh.
- Input other than the touchscreen (mouse, keyboard, game pad) does not count
  as touch. Content still updates at full rate while they are in use; only the
  idle rate applies sooner.

## Turning it off

Disable or remove the module in KernelSU. The change takes effect the next
time the screen turns on: the daemon releases the pin and exits. A reboot
also undoes everything.

## Building

```
python3 tools/build.py
```

This writes `dist/ltpo-unlock-<version>.zip`. Scripts must keep LF line
endings; the build stops if one has CRLF.

## Repository layout

| Path | Contents |
|---|---|
| `module/ltpod.sh` | The daemon. Its header explains the design. |
| `module/config.sh` | User settings. |
| `module/boot-completed.sh` | Starts the daemon once per boot. |
| `module/action.sh` | Action button: checks that the panel idles at the right rate. |
| `module/customize.sh` | Install-time checks. |
| `tools/build.py` | Builds the zip. |
| `update.json` | Update info that KernelSU reads (`updateJson`). |
| `tests/` | PC test harness: fake `getprop`, `resetprop`, `service`, `dumpsys`, `getevent`, `settings` and a fake ADFR kernel. |
