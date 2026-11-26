# s24plus-weather: runs on the boot where the module is removed.
# Copies weather.sh to /dev because KernelSU deletes $MODDIR right after uninstall.sh returns.
MODDIR=${0%/*}
cp "$MODDIR/weather.sh" /dev/s24weather_cleanup.sh || exit 0
unset ASH_STANDALONE
/system/bin/nsenter -t 1 -m -- /system/bin/setsid /system/bin/sh /dev/s24weather_cleanup.sh cleanup </dev/null >/dev/null 2>&1 &
