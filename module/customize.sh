# s24plus-weather: KernelSU install-time script (BusyBox ash).
# Changes nothing on any system/vendor partition; stores runtime state in /data/adb/s24weather.

V=/data/adb/s24weather
APKS=$V/apks

model=$(getprop ro.product.model)
platform=$(getprop ro.board.platform)
hardware=$(getprop ro.hardware)
soc=$(getprop ro.soc.model)
build=$(getprop ro.build.PDA)
csc=$(getprop ro.csc.sales_code)
android=$(getprop ro.build.version.release)

ui_print "- Phone: $model, platform $platform ($hardware/$soc), firmware $build ($csc), Android $android"

case "$model" in
  SM-S921*|SM-S926*|SM-S928*) ;;
  *) abort "! This module is for the Galaxy S24 series (SM-S921/S926/S928), not $model" ;;
esac

case "$platform:$hardware:$soc" in
  *s5e9945*|*exynos*|*S5E9945*)
    abort "! Exynos 2400 ($platform / $hardware) is incompatible with Snapdragon SM8650 (500) Vision Model."
    ;;
esac

if [ -n "$platform" ] && [ "$platform" != "pineapple" ]; then
  ui_print "! Warning: expected ro.board.platform=pineapple (Snapdragon 8 Gen 3), got $platform"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in weather.sh service.sh action.sh uninstall.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done

mkdir -p "$APKS"

for apk in SamsungAICore.apk SamsungVisionModel.apk; do
  if [ -f "$APKS/$apk" ]; then
    ui_print "- Found $APKS/$apk"
  else
    ui_print "! Missing $APKS/$apk (place SM8650 200517500 APK there before applying)"
  fi
done

[ -f "$V/autostart" ] && ui_print "- Apply at every boot is on"
ui_print "- Zero partition writes: reboot always restores stock."
ui_print "- Next steps:"
ui_print "  1. Reboot (DFRoot will re-load KernelSU on boot if Start at Boot is on)."
ui_print "  2. Open KernelSU -> Modules -> S24+ AI Weather Wallpaper (WebUI or Action) to apply."
