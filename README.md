<div align="center">

<img src="docs/banner.svg" alt="LTPO Unlock: 1–120Hz for the OnePlus 15 on LineageOS" width="100%">

<br><br>

[![Release](https://img.shields.io/github/v/release/nikolastama/ltpo-unlock?style=for-the-badge&color=34d399&labelColor=0b1220)](https://github.com/nikolastama/ltpo-unlock/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/nikolastama/ltpo-unlock/total?style=for-the-badge&color=22d3ee&labelColor=0b1220)](https://github.com/nikolastama/ltpo-unlock/releases)
[![License](https://img.shields.io/github/license/nikolastama/ltpo-unlock?style=for-the-badge&color=94a3b8&labelColor=0b1220)](LICENSE)

Stock-like LTPO for LineageOS, as a KernelSU module.<br>
Without it, the screen never goes below 60Hz.

</div>

<br>

<table align="center">
<tr>
<td align="center" width="33%">👆<br><b>120Hz</b><br><sub>while you touch</sub></td>
<td align="center" width="33%">🌙<br><b>1Hz</b><br><sub>when the screen is still</sub></td>
<td align="center" width="33%">🔆<br><b>No flicker</b><br><sub>stock limits when dim</sub></td>
</tr>
</table>

## 📥 Install

1. Download the zip from [**Releases**](https://github.com/nikolastama/ltpo-unlock/releases/latest).
2. Install it in **KernelSU** and reboot.

> [!NOTE]
> Needs a OnePlus 15 on official LineageOS with KernelSU.

## ✅ Check

Press the module's **Action** button and don't touch the screen:

```
✅ Working. Idle refresh: 1Hz
```

## ⚙️ Settings

<details>
<summary>Edit <code>/data/adb/modules/ltpo_unlock/config.sh</code>, then reboot.</summary>

<br>

| Setting | Default | |
|---|:---:|---|
| `LOCK_HZ` | `120` | Rate while touching: 120, 90 or 60 |
| `MIN_FPS` | `1` | Lowest idle rate |
| `IDLE_MS` | `2500` | Wait after the last touch |
| `ANTI_FLICKER` | `safe` | `safe`, `light` or `off` |

</details>

<br>

<div align="center">

[How it works](docs/how-it-works.md) · [Changelog](CHANGELOG.md) · [MIT License](LICENSE)

</div>
