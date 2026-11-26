# s24plus-weather: KernelSU late_start service.
# Re-applies AI Weather Wallpaper runtime overlays on boot if autostart is enabled.
# Unsets ASH_STANDALONE and detaches into init's mount namespace so mounts are globally visible.
MODDIR=${0%/*}
unset ASH_STANDALONE
/system/bin/nsenter -t 1 -m -- /system/bin/setsid /system/bin/sh "$MODDIR/weather.sh" boot </dev/null >/dev/null 2>&1 &
