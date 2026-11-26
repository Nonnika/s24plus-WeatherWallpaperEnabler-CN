# s24plus-weather: KernelSU Action button.
# Applies AI Weather Wallpaper runtime overlays and tails progress up to 180 s.
MODDIR=${0%/*}
V=/data/adb/s24weather
L=$V/weather.log
unset ASH_STANDALONE

echo "Starting S24+ AI Weather Wallpaper..."
echo "Android framework (zygote) will soft-restart (~15-30 s black screen)."
echo

out=$(/system/bin/sh "$MODDIR/weather.sh" start apply 2>&1); rc=$?
case $rc in
  0) ;;
  3) echo "$out"; echo "Following active run instead:" ;;
  *) echo "$out"; exit 1 ;;
esac

shown=0
end=$(( $(date +%s) + 180 ))
while [ "$(date +%s)" -lt "$end" ]; do
  sleep 2
  [ -f "$L" ] || continue
  n=$(grep -c '' "$L")
  [ "$n" -lt "$shown" ] && shown=0
  [ "$n" -gt "$shown" ] || continue
  sed -n "$((shown + 1)),${n}p" "$L" | sed 's/^[0-9.]* //'
  shown=$n
  if grep -q '^[0-9.]* DONE$' "$L"; then
    echo
    echo "Done. Open Settings -> Wallpaper and style -> Change wallpapers -> Photo ambient."
    exit 0
  fi
  if grep -q '^[0-9.]* FAILED:' "$L"; then
    echo
    echo "Stopped at the error above. Stock state restored (or reboot to reset)."
    exit 1
  fi
done

echo
echo "Still running after 180 s. Check $L or open the module WebUI."
