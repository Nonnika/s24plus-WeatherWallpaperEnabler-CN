#!/system/bin/sh
# s24plus-weather: Runtime Galaxy AI Photo Ambient (Weather) Wallpaper enabler for temporary-rooted Snapdragon Galaxy S24 series.
# Zero partition writes; reboot always restores stock.
#
# Commands:
#   inspect [--save]   Read-only inspection of device, APKs, floating_feature, mounts, and AI Core status
#   start [apply|revert]
#                      Run apply/revert detached in init's mount namespace and root cgroup
#   apply              Bind floating_feature.xml + /system/app overlay + no-watermark SpriteWallpaper and restart zygote
#   revert             Unmount module mounts, restore scs_visual_supported_feature_info, and restart zygote
#   nowatermark [on|off|status]
#                      Toggle runtime AI watermark removal on SpriteWallpaper.apk live (no zygote restart)
#   probe              Single-line JSON for WebUI
#   status             Human-readable status
#   autostart [on|off] Enable/disable automatic re-apply at every boot
#   openpage           Open Photo Ambient (Weather) Wallpaper landing/settings page
#   boot               (internal) Boot-time apply with fail-safe sentinel and s24plus-wifi7 lock wait
#   cleanup            (internal) Post-uninstall state cleanup

unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH

D=$(cd "$(dirname "$0")" && pwd)
V=${S24W_STATE:-/data/adb/s24weather}
case "$1" in inspect|probe|status|openpage|"") ;; *) mkdir -p "$V" ;; esac
L=$V/weather.log
HIST=/dev/s24weather.history
LOCK=/dev/s24weather_apply.lock
LY=$V/layers/$(cat /proc/sys/kernel/random/boot_id)
APKS=$V/apks
FF=/system/etc/floating_feature.xml
FF_MARK=/dev/s24weather_ff_ours
T=/dev/s24weather_app
APP_OV_NAME=s24weather_sysapp
AICORE_APK=$APKS/SamsungAICore.apk
VMODEL_APK=$APKS/SamsungVisionModel.apk
AICORE_DST=/system/app/SamsungAICore/SamsungAICore.apk
VMODEL_DST=/system/app/SamsungVisionModel/SamsungVisionModel.apk
ALLOWLIST=/system/etc/sysconfig/allowed-system-preload-apps.xml

# Runtime AI watermark removal for SpriteWallpaper.apk (keyed on exact APK MD5):
#   <stock_md5> <patched_md5> <patch_file_in_files> <version>
SW_APK=/system/priv-app/SpriteWallpaper/SpriteWallpaper.apk
SW_PKG=com.samsung.android.wallpaper.live
SW_PATCHED=$V/patched/SpriteWallpaper.apk
SW_TABLE="31141928ce263641152f573b7607ed85 815ce45f76f25aaf87b0927d338923a8 SpriteWallpaper-nowm-2.6.74.0.patch 2.6.74.0"

ly_init() { [ -d "$LY" ] || { rm -rf "$V/layers"; mkdir -p "$LY"; }; }
log() {
  m="$(cut -d' ' -f1 /proc/uptime) $*"
  echo "$m" >> "$L"
  echo "$m" >> "$HIST" 2>/dev/null
  echo "s24weather: $*" > /dev/kmsg 2>/dev/null
  sync
}
rollback_mounts() {
  bound "$SW_APK" && umount "$SW_APK" 2>/dev/null
  bound "$AICORE_DST" && umount "$AICORE_DST" 2>/dev/null
  bound "$VMODEL_DST" && umount "$VMODEL_DST" 2>/dev/null
  app_ov_mounted && umount /system/app 2>/dev/null
  if [ -f "$FF_MARK" ] && bound "$FF"; then
    umount "$FF" 2>/dev/null
    rm -f "$FF_MARK"
  fi
}
fail() {
  if [ "${ROLLBACK:-0}" = 1 ]; then
    ROLLBACK=0
    log "error: $*"
    log "rolling back mounts"
    rollback_mounts
    log "FAILED: $* (rolled back)"
  else
    log "FAILED: $*"
  fi
  exit 1
}
wait_for() { n=$1; shift; while [ "$n" -gt 0 ]; do "$@" && return 0; n=$((n - 1)); sleep 1; done; return 1; }
mounted() { mount | grep -q " $1 type $2"; }
bound() { grep -q " $1 " /proc/mounts 2>/dev/null; }
md5() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }
app_ov_mounted() {
  awk -v n="$APP_OV_NAME" '$1 == n && $2 == "/system/app" && $3 == "overlay" { f = 1 } END { exit !f }' /proc/mounts 2>/dev/null
}
to_root_cgroup() { echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null; }

lock_alive() {
  lp=$(cat "$LOCK/pid" 2>/dev/null)
  [ -n "$lp" ] && kill -0 "$lp" 2>/dev/null
}
take_lock() {
  if ! mkdir "$LOCK" 2>/dev/null; then
    lock_alive && return 1
    rm -rf "$LOCK"
    mkdir "$LOCK" 2>/dev/null || return 1
  fi
  echo $$ > "$LOCK/pid"
}

keep_mounts() {
  K=/dev/s24weather_keep
  rm -rf "$K"
  mkdir -p "$K"
  i=0
  awk -v p="$1/" 'index($2, p) == 1 && $2 !~ /\\/ && !seen[$2]++ {print $2}' /proc/mounts > /dev/s24weather_keep.list
  while read -r km; do
    [ -n "$km" ] || continue
    i=$((i + 1))
    if [ -d "$km" ]; then mkdir -p "$K/$i"; else : > "$K/$i"; fi
    mount --bind "$km" "$K/$i" || fail "keep $km"
  done < /dev/s24weather_keep.list
}
keep_restore() {
  K=/dev/s24weather_keep
  [ -f /dev/s24weather_keep.list ] || return 0
  i=0
  while read -r km; do
    [ -n "$km" ] || continue
    i=$((i + 1))
    mount --bind "$K/$i" "$km" || fail "put back $km"
    umount "$K/$i" 2>/dev/null
  done < /dev/s24weather_keep.list
  [ "$i" = 0 ] || log "kept $i mounts inside /system/app"
  rm -rf "$K" /dev/s24weather_keep.list
}

phone_facts() {
  model=$(getprop ro.product.model)
  platform=$(getprop ro.board.platform)
  hardware=$(getprop ro.hardware)
  soc=$(getprop ro.soc.model)
  build=$(getprop ro.build.PDA)
  csc=$(getprop ro.csc.sales_code)
  android=$(getprop ro.build.version.release)
  kern=$(uname -r)
}

why_not() {
  case "$model" in
    SM-S921*|SM-S926*|SM-S928*) ;;
    *) echo "仅支持 Galaxy S24 系列 (SM-S921/S926/S928)，当前为 $model"; return ;;
  esac
  case "$platform:$hardware:$soc" in
    *s5e9945*|*exynos*|*S5E9945*)
      echo "Exynos 2400 ($platform/$hardware) 与骁龙 V75 (500) 模型不兼容"; return ;;
  esac
  [ -f "$FF" ] || { echo "未找到 $FF"; return; }
  if [ ! -f "$AICORE_APK" ] || [ "$(wc -c < "$AICORE_APK" 2>/dev/null || echo 0)" -lt 1048576 ]; then
    echo "缺少 $AICORE_APK（请放入骁龙 SM8650 200517500 版 Samsung AI Core APK）"; return
  fi
  if [ ! -f "$VMODEL_APK" ] || [ "$(wc -c < "$VMODEL_APK" 2>/dev/null || echo 0)" -lt 1048576 ]; then
    echo "缺少 $VMODEL_APK（请放入骁龙 SM8650 200517500 版 Samsung Vision Model APK）"; return
  fi
}

ff_ok() {
  grep -q '<SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE>.*GENWEATHER.*</SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE>' "$FF" 2>/dev/null &&
  grep -q '<SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER>V2<' "$FF" 2>/dev/null
}

feat_check() {
  content call --uri content://com.samsung.android.aicore.feature --method featureSupportRequest --arg "$1" 2>/dev/null | grep -q 'isFeatureSupported=true'
}

is_on() {
  ff_ok && bound "$AICORE_DST" && bound "$VMODEL_DST" &&
    pm path com.samsung.android.aicore >/dev/null 2>&1 &&
    pm path com.samsung.android.vision.model >/dev/null 2>&1
}

backup_scs_visual() {
  mkdir -p "$V/undo"
  [ -f "$V/undo/scs_visual" ] && return 0
  cur=$(settings get global scs_visual_supported_feature_info 2>/dev/null)
  [ -n "$cur" ] && [ "$cur" != "null" ] || return 0
  case "$cur" in
    *'"app_version":"2.0.05.17"'*) return 0 ;;
  esac
  printf '%s\n' "$cur" > "$V/undo/scs_visual"
  log "backed up scs_visual_supported_feature_info"
}

restore_scs_visual() {
  [ -f "$V/undo/scs_visual" ] || return 0
  prev=$(cat "$V/undo/scs_visual" 2>/dev/null)
  if [ -n "$prev" ] && [ "$prev" != "null" ]; then
    settings put global scs_visual_supported_feature_info "$prev" >/dev/null 2>&1
    log "restored scs_visual_supported_feature_info"
  fi
  rm -f "$V/undo/scs_visual"
}

drop_pkg_cache() {
  rm -f /data/system/package_cache/*/SamsungAICore-* /data/system/package_cache/*/SamsungVisionModel-* 2>/dev/null
}

apply_floating_feature() {
  if ff_ok; then
    log "floating_feature: GENWEATHER and TIME_WEATHER_WALLPAPER=V2 already active"
    return 0
  fi
  ly_init
  [ -f "$FF_MARK" ] && bound "$FF" && umount "$FF" 2>/dev/null
  awk '
    /<SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE>/ {
      if ($0 !~ /GENWEATHER/) sub(/<\/SEC_FLOATING_FEATURE_LOCKSCREEN_CONFIG_WALLPAPER_STYLE>/, ",GENWEATHER&")
    }
    /<SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER>/ {
      sub(/>[^<]*</, ">V2<")
      seen_tw = 1
    }
    /<\/SecFloatingFeatureSet>/ {
      if (!seen_tw) print "    <SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER>V2</SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER>"
    }
    { print }
  ' "$FF" > "$LY/floating_feature.xml.tmp"
  grep -q '</SecFloatingFeatureSet>' "$LY/floating_feature.xml.tmp" || fail "floating_feature edit failed"
  grep -q 'GENWEATHER' "$LY/floating_feature.xml.tmp" || fail "GENWEATHER missing after edit"
  grep -q '<SEC_FLOATING_FEATURE_GENAI_SUPPORT_TIME_WEATHER_WALLPAPER>V2<' "$LY/floating_feature.xml.tmp" || fail "TIME_WEATHER_WALLPAPER missing after edit"
  mv "$LY/floating_feature.xml.tmp" "$LY/floating_feature.xml"
  chmod 644 "$LY/floating_feature.xml"
  chcon u:object_r:system_file:s0 "$LY/floating_feature.xml" || fail "chcon floating_feature.xml"
  mount -o bind,ro "$LY/floating_feature.xml" "$FF" || fail "bind $FF"
  : > "$FF_MARK"
  log "floating_feature: mounted read-only (GENWEATHER + TIME_WEATHER_WALLPAPER=V2)"
}

apply_app_overlay() {
  if ! app_ov_mounted; then
    mkdir -p "$T"
    mounted "$T" tmpfs || mount -t tmpfs -o mode=755 s24weather_app "$T" || fail "tmpfs $T"
    mkdir -p "$T/SamsungAICore" "$T/SamsungVisionModel"
    : > "$T/SamsungAICore/SamsungAICore.apk"
    : > "$T/SamsungVisionModel/SamsungVisionModel.apk"
    chmod 755 "$T" "$T/SamsungAICore" "$T/SamsungVisionModel"
    chmod 644 "$T/SamsungAICore/SamsungAICore.apk" "$T/SamsungVisionModel/SamsungVisionModel.apk"
    chcon -R u:object_r:system_file:s0 "$T" || fail "chcon $T"
    keep_mounts /system/app
    mount -t overlay "$APP_OV_NAME" -o ro,lowerdir="$T:/system/app" /system/app || { keep_restore; fail "overlay /system/app"; }
    keep_restore
    log "overlay: mounted placeholder layer on /system/app"
  fi
  for pair in "SamsungAICore" "SamsungVisionModel"; do
    src="$APKS/$pair.apk"
    dst="/system/app/$pair/$pair.apk"
    chmod 644 "$src"
    chcon u:object_r:system_file:s0 "$src" || fail "chcon $src"
    bound "$dst" || mount -o bind,ro "$src" "$dst" || fail "bind $dst"
  done
  log "overlay: bound SamsungAICore.apk & SamsungVisionModel.apk"
}

sw_row() {
  m=$(md5 "$SW_APK")
  printf '%s\n' "$SW_TABLE" | awk -v m="$m" '$1 == m || $2 == m'
}
wm_disabled_pref() { [ ! -f "$V/keep_watermark" ]; }
wm_patch_active() {
  r=$(sw_row)
  [ -n "$r" ] || return 1
  set -- $r
  bound "$SW_APK" && [ "$(md5 "$SW_APK")" = "$2" ]
}
revert_nowatermark() {
  bound "$SW_APK" || return 0
  umount "$SW_APK" 2>/dev/null || fail "nowatermark: umount $SW_APK"
  am force-stop "$SW_PKG" >/dev/null 2>&1
  log "nowatermark: unmounted patched SpriteWallpaper.apk (stock watermark restored)"
}
apply_nowatermark() {
  if ! wm_disabled_pref; then
    revert_nowatermark
    log "nowatermark: disabled by preference (stock AI watermark kept)"
    return 0
  fi
  r=$(sw_row)
  if [ -z "$r" ]; then
    log "nowatermark: unsupported SpriteWallpaper.apk (md5=$(md5 "$SW_APK")); skipped"
    return 0
  fi
  set -- $r
  stock_md5=$1; patched_md5=$2; patch_file=$3; sw_ver=$4
  if [ "$(md5 "$SW_APK")" = "$patched_md5" ] && bound "$SW_APK"; then
    log "nowatermark: SpriteWallpaper $sw_ver patch already active"
    return 0
  fi
  [ -f "$D/files/$patch_file" ] || { log "nowatermark: missing $D/files/$patch_file; skipped"; return 0; }
  bound "$SW_APK" && umount "$SW_APK" 2>/dev/null
  mkdir -p "$V/patched"
  if [ "$(md5 "$SW_PATCHED")" != "$patched_md5" ]; then
    cp "$SW_APK" "$SW_PATCHED.new" || fail "nowatermark: copy $SW_APK"
    grep -v '^#' "$D/files/$patch_file" | while read -r off oct; do
      [ -n "$off" ] || continue
      printf "\\$oct" | dd of="$SW_PATCHED.new" bs=1 seek="$off" conv=notrunc 2>/dev/null
    done
    [ "$(md5 "$SW_PATCHED.new")" = "$patched_md5" ] || { rm -f "$SW_PATCHED.new"; fail "nowatermark: patch MD5 mismatch"; }
    mv "$SW_PATCHED.new" "$SW_PATCHED"
  fi
  touch -r "$SW_APK" "$SW_PATCHED" 2>/dev/null
  chmod 644 "$SW_PATCHED"
  chcon u:object_r:system_file:s0 "$SW_PATCHED" || fail "chcon $SW_PATCHED"
  mount -o bind,ro "$SW_PATCHED" "$SW_APK" || fail "nowatermark: bind $SW_APK"
  am force-stop "$SW_PKG" >/dev/null 2>&1
  log "nowatermark: bound patched SpriteWallpaper.apk ($sw_ver, AI watermark off)"
}

restart_framework() {
  old=$(pidof system_server 2>/dev/null)
  log "restarting Android framework (zygote; screen black for ~15-30 s)"
  setprop ctl.restart zygote
  n=150
  until p=$(pidof system_server 2>/dev/null) && [ -n "$p" ] && [ "$p" != "$old" ] && pm path android >/dev/null 2>&1; do
    n=$((n - 1))
    [ "$n" = 0 ] && fail "framework did not come back"
    sleep 1
  done
  sleep 6
  log "framework back (system_server=$p)"
}

json_clean() {
  printf '%s' "$1" | tr '\r\n' '  ' | sed 's/["\\]/ /g'
}

run_inspect() {
  phone_facts
  report=$({
    echo "=== S24+ AI Weather Wallpaper Read-Only Inspection ==="
    echo "date: $(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "model: $model"
    echo "platform: $platform, hardware: $hardware, soc: $soc"
    echo "firmware: $build ($csc)"
    echo "android: $android, kernel: $kern"
    echo "root: $(/data/adb/ksud -V 2>/dev/null || id -u), SELinux: $(getenforce 2>/dev/null)"
    echo
    echo "--- Staged APKs ($APKS) ---"
    ls -lh "$APKS" 2>/dev/null || echo "directory $APKS not found"
    echo
    echo "--- System Preload Allowlist ($ALLOWLIST) ---"
    grep -E 'com\.samsung\.android\.(aicore|vision\.model)"' "$ALLOWLIST" 2>/dev/null || echo "not found"
    echo
    echo "--- floating_feature.xml & Mounts ---"
    grep -E 'WALLPAPER_STYLE|TIME_WEATHER_WALLPAPER' "$FF" 2>/dev/null | sed 's/^ */  /'
    grep -E "floating_feature|/system/app" /proc/mounts 2>/dev/null | sed 's/^/  /'
    echo
    echo "--- Package Paths ---"
    echo "aicore: $(pm path com.samsung.android.aicore 2>/dev/null || echo 'not installed')"
    echo "vision.model: $(pm path com.samsung.android.vision.model 2>/dev/null || echo 'not installed')"
    echo
    echo "--- AI Core Feature Provider ---"
    echo "FEATURE_WALLPAPER: $(content call --uri content://com.samsung.android.aicore.feature --method featureSupportRequest --arg FEATURE_WALLPAPER 2>&1)"
    echo "FEATURE_DOWNLOAD:  $(content call --uri content://com.samsung.android.aicore.feature --method featureSupportRequest --arg FEATURE_DOWNLOAD 2>&1)"
    echo
    echo "--- SpriteWallpaper Watermark Patch ---"
    echo "apk: $SW_APK (md5=$(md5 "$SW_APK"), bound=$(bound "$SW_APK" && echo true || echo false))"
    echo "pref: $(wm_disabled_pref && echo 'no-watermark (on)' || echo 'keep-watermark (off)')"
    echo "patch active: $(wm_patch_active && echo true || echo false)"
    echo
    echo "--- Global Feature Cache ---"
    echo "scs_visual_supported_feature_info: $(settings get global scs_visual_supported_feature_info 2>/dev/null)"
  })
  printf '%s\n' "$report"
  if [ "$1" = "--save" ]; then
    mkdir -p /sdcard/Download
    out="/sdcard/Download/s24plus-weather-inspect-$(date +%Y%m%d-%H%M%S).txt"
    printf '%s\n' "$report" > "$out" && echo "Saved to: $out"
  fi
}

case "$1" in
inspect)
  run_inspect "$2"
  ;;
apply)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  if [ "${S24W_LOCKED:-0}" = 1 ] && [ -d "$LOCK" ]; then
    echo $$ > "$LOCK/pid"
  else
    take_lock || { echo "another operation is running (see $L)" >&2; exit 3; }
  fi
  trap 'rm -rf "$LOCK"' EXIT
  : > "$L"
  phone_facts
  log "applying S24+ AI Weather Wallpaper on $model ($platform/$soc) $build ($csc), Android $android"
  w=$(why_not)
  [ -z "$w" ] || fail "$w"

  already=0
  is_on && already=1

  backup_scs_visual
  ROLLBACK=1
  apply_floating_feature
  apply_app_overlay
  ROLLBACK=0

  if [ "$already" = 0 ]; then
    drop_pkg_cache
    restart_framework
    drop_pkg_cache
  else
    log "mounts and packages already active; skipping zygote restart"
  fi
  apply_nowatermark

  pm path com.samsung.android.aicore >/dev/null 2>&1 || fail "com.samsung.android.aicore not recognized by Android"
  pm path com.samsung.android.vision.model >/dev/null 2>&1 || fail "com.samsung.android.vision.model not recognized by Android"
  wait_for 5 feat_check FEATURE_WALLPAPER || log "warning: FEATURE_WALLPAPER provider not ready yet"
  feat_check FEATURE_WALLPAPER && log "verified: FEATURE_WALLPAPER supported"
  feat_check FEATURE_DOWNLOAD && log "verified: FEATURE_DOWNLOAD supported"
  touch /dev/s24weather_applied
  log "DONE"
  ;;
revert)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  if [ "${S24W_LOCKED:-0}" = 1 ] && [ -d "$LOCK" ]; then
    echo $$ > "$LOCK/pid"
  else
    take_lock || { echo "another operation is running (see $L)" >&2; exit 3; }
  fi
  trap 'rm -rf "$LOCK"' EXIT
  : > "$L"
  phone_facts
  log "reverting S24+ AI Weather Wallpaper mounts to stock"
  need_fw=0
  (bound "$AICORE_DST" || bound "$VMODEL_DST" || [ -f "$FF_MARK" ]) && need_fw=1
  rollback_mounts
  drop_pkg_cache
  restore_scs_visual
  rm -f /dev/s24weather_applied
  [ "$need_fw" = 1 ] && restart_framework && drop_pkg_cache
  log "reverted to stock"
  log "DONE"
  ;;
start)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  cmd=${2:-apply}
  case "$cmd" in apply|revert) ;; *) echo "usage: weather.sh start [apply|revert]" >&2; exit 2 ;; esac
  to_root_cgroup
  take_lock || { echo "another operation is running (see $L)" >&2; exit 3; }
  : > "$L"
  S24W_LOCKED=1 nsenter -t 1 -m -- setsid /system/bin/sh "$D/weather.sh" "$cmd" </dev/null >/dev/null 2>&1 &
  n=30
  while [ "$n" -gt 0 ] && [ "$(cat "$LOCK/pid" 2>/dev/null)" = $$ ]; do
    n=$((n - 1))
    sleep 0.1
  done
  echo "started ($cmd); progress in $L"
  ;;
probe)
  phone_facts
  w=$(why_not)
  act=false; is_on && act=true
  ffb=false; bound "$FF" && ffb=true
  appov=false; app_ov_mounted && appov=true
  ai_apk=false; [ -f "$AICORE_APK" ] && [ "$(wc -c < "$AICORE_APK" 2>/dev/null || echo 0)" -ge 1048576 ] && ai_apk=true
  vm_apk=false; [ -f "$VMODEL_APK" ] && [ "$(wc -c < "$VMODEL_APK" 2>/dev/null || echo 0)" -ge 1048576 ] && vm_apk=true
  ai_inst=false; pm path com.samsung.android.aicore >/dev/null 2>&1 && ai_inst=true
  vm_inst=false; pm path com.samsung.android.vision.model >/dev/null 2>&1 && vm_inst=true
  fw_ok=false; feat_check FEATURE_WALLPAPER && fw_ok=true
  fd_ok=false; feat_check FEATURE_DOWNLOAD && fd_ok=true
  nowm_sup=false; [ -n "$(sw_row)" ] && nowm_sup=true
  nowm_pref=false; wm_disabled_pref && nowm_pref=true
  nowm_act=false; wm_patch_active && nowm_act=true
  printf '{"phone":{"model":"%s","platform":"%s","soc":"%s","firmware":"%s","csc":"%s","android":"%s"},' \
    "$(json_clean "$model")" "$(json_clean "$platform")" "$(json_clean "$soc")" \
    "$(json_clean "$build")" "$(json_clean "$csc")" "$(json_clean "$android")"
  printf '"available":%s,"why":"%s","active":%s,"ff_bound":%s,"app_overlay":%s,"aicore_apk":%s,"vmodel_apk":%s,"aicore_installed":%s,"vmodel_installed":%s,"feat_wallpaper":%s,"feat_download":%s,"nowm_supported":%s,"nowm_pref":%s,"nowm_active":%s,"autostart":%s,"applying":%s}\n' \
    "$([ -z "$w" ] && echo true || echo false)" "$(json_clean "$w")" "$act" "$ffb" "$appov" \
    "$ai_apk" "$vm_apk" "$ai_inst" "$vm_inst" "$fw_ok" "$fd_ok" \
    "$nowm_sup" "$nowm_pref" "$nowm_act" \
    "$([ -f "$V/autostart" ] && echo true || echo false)" \
    "$(lock_alive && echo true || echo false)"
  ;;
nowatermark)
  case "${2:-status}" in
    on|off)
      [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
      if [ "${S24W_NS:-0}" != 1 ]; then
        S24W_NS=1 nsenter -t 1 -m -- /system/bin/sh "$D/weather.sh" nowatermark "$2"
        exit $?
      fi
      to_root_cgroup
      if [ "$2" = "on" ]; then
        rm -f "$V/keep_watermark"
        apply_nowatermark
      else
        touch "$V/keep_watermark"
        revert_nowatermark
      fi
      ;;
    status) ;;
    *) echo "usage: weather.sh nowatermark [on|off|status]" >&2; exit 2 ;;
  esac
  printf 'nowatermark: pref=%s, active=%s\n' \
    "$(wm_disabled_pref && echo on || echo off)" \
    "$(wm_patch_active && echo active || echo stock)"
  ;;
status)
  phone_facts
  echo "model:           $model ($platform/$soc), firmware $build ($csc)"
  echo "floating_feat:   $(ff_ok && echo 'GENWEATHER + V2' || echo stock) ($(bound "$FF" && echo bound || echo unbound))"
  echo "app overlay:     $(app_ov_mounted && echo mounted || echo stock)"
  echo "aicore:          $(pm path com.samsung.android.aicore 2>/dev/null || echo 'not recognized')"
  echo "vision.model:    $(pm path com.samsung.android.vision.model 2>/dev/null || echo 'not recognized')"
  echo "FEATURE_WALLPAPER: $(feat_check FEATURE_WALLPAPER && echo true || echo false)"
  echo "FEATURE_DOWNLOAD:  $(feat_check FEATURE_DOWNLOAD && echo true || echo false)"
  echo "no watermark:    $(wm_patch_active && echo active || echo stock) (pref=$(wm_disabled_pref && echo on || echo off), md5=$(md5 "$SW_APK"))"
  echo "autostart:       $([ -f "$V/autostart" ] && echo on || echo off)"
  ;;
autostart)
  case "$2" in
    on)
      rm -f "$V/boot.skip" "$V/boot.pending"
      touch "$V/autostart"
      echo "autostart on"
      ;;
    off)
      rm -f "$V/autostart" "$V/boot.pending" "$V/boot.skip"
      echo "autostart off"
      ;;
    *)
      [ -f "$V/autostart" ] && echo "autostart on" || echo "autostart off"
      ;;
  esac
  ;;
openpage)
  am start -a com.samsung.dressroom.intent.action.WEATHER_LANDING >/dev/null 2>&1 ||
    am start -a com.samsung.intent.action.WALLPAPER_SETTING >/dev/null 2>&1
  ;;
boot)
  B=$V/boot.log
  blog() { echo "$(date '+%F %T') $*" >> "$B"; }
  note() { cmd notification post -S bigtext -t "S24+ 天气壁纸" s24weather "$1" >/dev/null 2>&1; }
  [ -f "$V/autostart" ] || [ -f "$V/undo/scs_visual" ] || exit 0
  mkdir /dev/s24weather_boot.lock 2>/dev/null || exit 0
  to_root_cgroup
  n=600
  until [ "$(getprop sys.boot_completed)" = 1 ]; do
    n=$((n - 1)); [ "$n" = 0 ] && break; sleep 1
  done
  if [ ! -f "$V/autostart" ]; then
    restore_scs_visual
    drop_pkg_cache
    blog "autostart off: restored scs_visual_supported_feature_info"
    exit 0
  fi
  sleep 40
  # Coexist cleanly with s24plus-wifi7 if both autostart on boot
  w7_wait=60
  while [ "$w7_wait" -gt 0 ]; do
    w7p=$(cat /dev/s24wifi7_apply.lock/pid 2>/dev/null)
    [ -n "$w7p" ] && kill -0 "$w7p" 2>/dev/null || break
    w7_wait=$((w7_wait - 1))
    sleep 1
  done
  why=""
  [ -f "$V/boot.pending" ] && why="上次开机自动应用未正常完成"
  [ -f "$V/boot.skip" ] && why=$(cat "$V/boot.skip")
  if [ -n "$why" ]; then
    rm -f "$V/boot.pending" "$V/boot.skip"
    restore_scs_visual
    blog "skipped: $why"
    note "AI 天气壁纸开机未启用：$why。请在 KernelSU 模块页重试。"
    exit 0
  fi
  [ -f /dev/s24weather_applied ] && { blog "skipped: already applied in this boot"; exit 0; }
  touch "$V/boot.pending"; sync; blog "applying"
  sh "$D/weather.sh" apply; rc=$?
  rm -f "$V/boot.pending"
  [ "$rc" = 3 ] && { blog "skipped: apply already running"; exit 0; }
  if grep -q 'DONE$' "$L"; then
    blog "done"
    note "AI 天气壁纸运行时挂载已生效。"
  else
    f=$(grep 'FAILED:' "$L" | tail -n 1 | cut -d' ' -f2-)
    blog "failed: $f"
    note "AI 天气壁纸启用失败：$f（详见 $L）"
  fi
  ;;
cleanup)
  n=0
  until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] && pm path android >/dev/null 2>&1; do
    n=$((n + 1)); [ "$n" -gt 4320 ] && exit 1; sleep 5
  done
  restore_scs_visual
  drop_pkg_cache
  cd /
  rm -rf "$V"
  case "$0" in /dev/*) rm -f "$0" ;; esac
  exit 0
  ;;
*)
  echo "usage: weather.sh inspect [--save] | start [apply|revert] | apply | revert | nowatermark [on|off|status] | probe | status | autostart [on|off] | openpage" >&2
  exit 2
  ;;
esac
