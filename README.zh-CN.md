# S24+ AI Weather Wallpaper (KernelSU 模块 · 零分区写入)

**简体中文** | [English](README.md)

参考 `s23-ultra-tweaks` 与 `s24plus-wifi7` 的零分区修改架构，为**临时 Root（DFRoot + KernelSU）**下的**国行骁龙 8 Gen 3 版 Galaxy S24 系列（`SM-S9260` 等 `CHC` 机型）**提供 **Galaxy AI 照片环境壁纸（AI 天气壁纸）** 运行时解锁模块。

> ✅ **SM-S9260 实机验证通过（v1.1.0）**：已在国行 Galaxy S24+（`SM-S9260` / `S9260ZCS6DZJ3` / `CHC` / Android 16 / KernelSU 临时 Root）实测验证通过，成功解锁 **壁纸与样式 → 照片环境壁纸（天气壁纸）** 入口、`com.samsung.android.aicore` (`FEATURE_WALLPAPER=true`, `FEATURE_DOWNLOAD=true`) 与骁龙 Hexagon V75 端侧模型 `com.samsung.android.vision.model`，并已实测验证运行时去除 `SpriteWallpaper.apk` AI 水印成功（可实时开关，无需软重启），**全程零系统/厂商分区写入**。

---

## 1. 适用机型与原理

- **支持**：骁龙 8 Gen 3 版 Galaxy S24 系列（`SM-S921*` / `SM-S926*` / `SM-S928*`，`ro.board.platform=pineapple`，`ro.soc.model=SM8650`）。
- **不支持**：Exynos 2400 版 S24/S24+（如 `SM-S926B` / `SM-S926N`），模块会在安装期直接拦截。
- **为什么国行 S24+ 原厂没有天气壁纸？**
  1. `/system/etc/floating_feature.xml` 缺少 `GENWEATHER`（位于 `SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE`）且 `SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER` 为 `None`；
  2. 国行系统移除了本地推理服务 **Samsung AI Core**（`com.samsung.android.aicore`）；
  3. 缺少对应 **Hexagon V75（SM8650）** 的本地扩散模型 **Samsung Vision Model**（`com.samsung.android.vision.model`，**`versionCode` 必须以 `500` 结尾**，如 `200517500`；`300` 结尾为 Exynos 2400 版，无法在骁龙版运行）。
- **为什么不直接用 `pm install` 安装 `Samsung AI Core`？**
  - 三星 user 正式版固件的 `PackageManager` 会拦截普通安装并报 `INSTALL_FAILED_REJECTED_BY_BUILDTYPE (-3001)`；
  - 国行系统 `/system/etc/sysconfig/allowed-system-preload-apps.xml` 已内置 `com.samsung.android.aicore` 与 `com.samsung.android.vision.model` 白名单，因此本模块使用 **0 字节 tmpfs 占位 + 只读 `overlay` + `mount -o bind,ro`** 将两者挂载进 `/system/app/`，不占用内存且重启即恢复原厂。

---

## 2. 零分区写入与安全守则

1. **绝不写入任何只读分区**（`/system`、`/vendor`、`/product`、`/system_ext`、`/optics`、`/prism`）。所有修改均为：
   - `/data/adb/s24weather/layers/<boot_id>/floating_feature.xml` → `mount -o bind,ro` 覆盖 `/system/etc/floating_feature.xml`；
   - `/dev/s24weather_app` 0 字节 tmpfs 占位 `overlay` 挂载到 `/system/app/`，再将 `/data/adb/s24weather/apks/SamsungAICore.apk` 和 `SamsungVisionModel.apk` 通过 `mount -o bind,ro` 挂载进对应路径；
   - `/data/adb/s24weather/patched/SpriteWallpaper.apk`（仅修改 `classes.dex` 中 3 个运行时水印绘制入口为 `return-void` 并更新 DEX/ZIP 校验，保留原文件时间戳）→ `mount -o bind,ro` 覆盖 `/system/priv-app/SpriteWallpaper/SpriteWallpaper.apk`，默认开启，可在 WebUI 中实时关闭恢复原厂水印；
   - 备份并在回滚/卸载/未启用开机自启的开机时自动恢复 `settings global scs_visual_supported_feature_info`；
   - 清理 `/data/system/package_cache/*/SamsungAICore-*` 与 `SamsungVisionModel-*`，避免重启恢复原厂后残留过期解析缓存。
2. **绝不触碰销售码**（`CHC` 保持不变）。
3. **绝不重启 `servicemanager`**；仅在需要重新加载 `floating_feature.xml` 与 `/system/app` 时重启 `zygote`。
4. **与 `s24plus-wifi7` 完美共存**：
   - `/system/app` 挂载前自动保存并恢复已有子挂载（`keep_mounts`/`keep_restore`）；
   - `floating_feature.xml` 若已被其他模块挂载，会基于当前内容叠加标签而非粗暴覆盖；
   - 开机自启时等待 40 秒并避让 `/dev/s24wifi7_apply.lock`，防止两个模块同时操作重启冲突，且带 `boot.pending` / `boot.skip` 防卡开机保护。

---

## 3. 准备工作与安装步骤

### 第 1 步：准备两个三星官方签名 APK（仅需一次）
从 APKMirror 下载 **骁龙 SM8650 专用（`versionCode` 末三位为 `500`）** 的配对版本（推荐 `2.0.05.17` / `200517500`）：
- `Samsung AI Core` (`com.samsung.android.aicore`, `200517500`, ~28 MB)
- `Samsung Vision Model` (`com.samsung.android.vision.model`, `200517500`, ~957 MB)

放到手机目录 `/data/adb/s24weather/apks/`（文件名固定如下）：
- `/data/adb/s24weather/apks/SamsungAICore.apk`
- `/data/adb/s24weather/apks/SamsungVisionModel.apk`

### 第 2 步：构建并安装模块
在电脑执行：
```bash
bash build.sh
```
将生成的 `out/s24plus-weather-v1.1.0.zip` 传入手机并在 **KernelSU → 模块 → 安装**，重启一次手机。

### 第 3 步：启用与使用
- 打开 **KernelSU → 模块 → S24+ AI 天气壁纸 → 页面图标（WebUI）**（或点击 Action ▶ 按钮），点击 **「启用天气壁纸」**；
- 手机会软重启 Android 框架（黑屏约 15–30 秒，不会重启手机）；
- 默认同时启用 **「去除 AI 生成水印」**（实时挂载去水印版 `SpriteWallpaper.apk`；若需恢复原厂水印，可直接在 WebUI 关闭该开关，无需重启）；
- 完成后打开 **设置 → 壁纸与样式 → 更改壁纸 → 使用 AI 创建 / 创意 → 照片环境**，选择照片预览并应用；
- 如需每次重启后自动启用，在 WebUI 打开 **「开机自动启用 (DFRoot + KernelSU)」** 开关即可。

---

## 4. 恢复原厂与卸载

- **临时恢复原厂（不重启）**：在 WebUI 点击 **「恢复原厂状态」**，或运行：
  ```bash
  adb shell su -c "sh /data/adb/modules/s24plus_weather/weather.sh start revert"
  ```
- **重启恢复**：直接重启手机即可回到原厂状态（如已开启开机自启，请先在 WebUI 关闭）。
- **彻底卸载**：在 KernelSU 中移除本模块并重启，`uninstall.sh` 会在解锁后自动清理解析缓存、还原系统设置并删除 `/data/adb/s24weather`。
