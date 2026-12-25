HASH=$(cat /sdcard/Download/BA-Offline/ca.hash)
for i in $(seq 1 40); do
  PID=""
  for p in /proc/[0-9]*; do
    c=$(cat $p/comm 2>/dev/null)
    case "$c" in *BlueArchive*) PID=${p##*/};; esac
  done
  if [ -n "$PID" ]; then
    echo "GAME_PID=$PID"
    nsenter -t $PID -m -- mount --bind /data/local/tmp/cacerts_apex /apex/com.android.conscrypt/cacerts 2>&1
    echo "NSENTER_RC=$?"
    ls -l /proc/$PID/root/apex/com.android.conscrypt/cacerts/$HASH.0 2>&1
    ls -l /proc/$PID/root/system/etc/security/cacerts/$HASH.0 2>&1
    exit 0
  fi
  sleep 1
done
echo NO_GAME
