# S24+ AI Weather Wallpaper (KernelSU module · zero partition writes)

**English** | [简体中文](README.zh-CN.md)

A runtime unlock module for **Galaxy AI Photo Ambient Wallpaper (AI weather wallpaper)** on **China-market Snapdragon 8 Gen 3 Galaxy S24 series** (`SM-S9260` and other `CHC` models) under **temporary root (DFRoot + KernelSU)**, following the zero-partition-write architecture of `s23-ultra-tweaks` and `s24plus-wifi7`.

> ✅ **Verified on a real SM-S9260 (v1.1.0)**: tested on a China-market Galaxy S24+ (`SM-S9260` / `S9260ZCS6DZJ3` / `CHC` / Android 16 / temporary KernelSU root). The **Wallpaper & style → Photo ambient wallpaper (weather wallpaper)** entry, `com.samsung.android.aicore` (`FEATURE_WALLPAPER=true`, `FEATURE_DOWNLOAD=true`) and the Snapdragon Hexagon V75 on-device model `com.samsung.android.vision.model` are unlocked. Runtime removal of the `SpriteWallpaper.apk` AI watermark is also verified working (toggleable live, no soft restart needed), **with zero writes to system/vendor partitions**.

---

## 1. Supported devices and how it works

- **Supported**: Snapdragon 8 Gen 3 Galaxy S24 series (`SM-S921*` / `SM-S926*` / `SM-S928*`, `ro.board.platform=pineapple`, `ro.soc.model=SM8650`).
- **Not supported**: Exynos 2400 S24/S24+ (e.g. `SM-S926B` / `SM-S926N`); the module refuses to install on them.
- **Why does the China-market S24+ ship without weather wallpaper?**
  1. `/system/etc/floating_feature.xml` lacks `GENWEATHER` (inside `SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE`) and sets `SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER` to `None`;
  2. The China firmware removes the local inference service **Samsung AI Core** (`com.samsung.android.aicore`);
  3. The matching **Hexagon V75 (SM8650)** local diffusion model **Samsung Vision Model** (`com.samsung.android.vision.model`) is missing. Its **`versionCode` must end in `500`** (e.g. `200517500`); versions ending in `300` are the Exynos 2400 build and cannot run on Snapdragon.
- **Why not just `pm install` Samsung AI Core?**
  - `PackageManager` on Samsung user-release firmware rejects normal installs with `INSTALL_FAILED_REJECTED_BY_BUILDTYPE (-3001)`;
  - The China firmware's `/system/etc/sysconfig/allowed-system-preload-apps.xml` already whitelists `com.samsung.android.aicore` and `com.samsung.android.vision.model`, so this module mounts both into `/system/app/` using a **0-byte tmpfs placeholder + read-only `overlay` + `mount -o bind,ro`** — no RAM cost, and a reboot restores stock.

---

## 2. Zero partition writes and safety rules

1. **Never writes to any read-only partition** (`/system`, `/vendor`, `/product`, `/system_ext`, `/optics`, `/prism`). Every modification is one of:
   - `/data/adb/s24weather/layers/<boot_id>/floating_feature.xml` → `mount -o bind,ro` over `/system/etc/floating_feature.xml`;
   - a 0-byte tmpfs placeholder at `/dev/s24weather_app` providing an `overlay` mounted on `/system/app/`, then `/data/adb/s24weather/apks/SamsungAICore.apk` and `SamsungVisionModel.apk` bind-mounted read-only into their paths;
   - `/data/adb/s24weather/patched/SpriteWallpaper.apk` (only the 3 runtime watermark drawing entry points in `classes.dex` changed to `return-void`, DEX/ZIP checksums updated, original timestamps preserved) → `mount -o bind,ro` over `/system/priv-app/SpriteWallpaper/SpriteWallpaper.apk`. Enabled by default; toggle it off live in the WebUI to restore the stock watermark;
   - `settings global scs_visual_supported_feature_info` backed up and restored automatically on revert/uninstall/boot without autostart;
   - `/data/system/package_cache/*/SamsungAICore-*` and `SamsungVisionModel-*` cleaned up so no stale parse cache survives a reboot back to stock.
2. **Never touches the sales code** (`CHC` stays as is).
3. **Never restarts `servicemanager`**; `zygote` is restarted only when `floating_feature.xml` and `/system/app` must be reloaded.
4. **Coexists cleanly with `s24plus-wifi7`**:
   - existing submounts of `/system/app` are saved and restored (`keep_mounts`/`keep_restore`);
   - if `floating_feature.xml` is already mounted by another module, tags are layered onto the current content instead of overwriting it;
   - boot autostart waits 40 seconds and defers while `/dev/s24wifi7_apply.lock` exists, so the two modules never trigger conflicting restarts, with `boot.pending` / `boot.skip` guards against boot loops.

---

## 3. Preparation and installation

### Step 1: Get the two Samsung-signed APKs (once)

From APKMirror, download the matching **Snapdragon SM8650 build (`versionCode` ending in `500`)** pair (recommended `2.0.05.17` / `200517500`):
- `Samsung AI Core` (`com.samsung.android.aicore`, `200517500`, ~28 MB)
- `Samsung Vision Model` (`com.samsung.android.vision.model`, `200517500`, ~957 MB)

Place them on the phone with these exact names:
- `/data/adb/s24weather/apks/SamsungAICore.apk`
- `/data/adb/s24weather/apks/SamsungVisionModel.apk`

### Step 2: Build and install the module

On the computer:
```bash
bash build.sh
```
Transfer `out/s24plus-weather-v1.1.0.zip` to the phone and install it via **KernelSU → Modules → Install**, then reboot once.

### Step 3: Enable and use

- Open **KernelSU → Modules → S24+ AI Weather Wallpaper → page icon (WebUI)** (or tap the Action ▶ button) and press **"Enable weather wallpaper"**;
- The phone soft-restarts the Android framework (black screen for ~15–30 s; the phone itself does not reboot);
- **"Remove AI-generated watermark"** is enabled by default (mounts the patched `SpriteWallpaper.apk` live; toggle it off in the WebUI to restore the stock watermark without a reboot);
- Then open **Settings → Wallpaper and style → Change wallpaper → Create with AI / Creative → Photo ambient**, pick a photo, preview and apply;
- To enable automatically on every boot, turn on **"Auto-enable on boot (DFRoot + KernelSU)"** in the WebUI.

---

## 4. Reverting and uninstalling

- **Temporary revert (no reboot)**: press **"Restore stock state"** in the WebUI, or run:
  ```bash
  adb shell su -c "sh /data/adb/modules/s24plus_weather/weather.sh start revert"
  ```
- **Revert by rebooting**: simply reboot the phone (turn off auto-enable in the WebUI first if it is on).
- **Full uninstall**: remove the module in KernelSU and reboot; `uninstall.sh` then clears the parse caches, restores the system setting and deletes `/data/adb/s24weather`.
