#!/system/bin/sh
HASH=$(cat /sdcard/Download/BA-Offline/ca.hash 2>/dev/null)
LOG=/sdcard/Download/BA-Offline/inject_watch.log
PIDFILE=/data/local/tmp/inject_ca_watch.pid
if [ -f "$PIDFILE" ]; then OLD=$(cat "$PIDFILE" 2>/dev/null); [ -n "$OLD" ] && kill "$OLD" 2>/dev/null; fi
echo $$ > "$PIDFILE"
echo "$(date '+%F %T') watcher start hash=$HASH" >> "$LOG"
last=""
while true; do
  PID=""
  for p in /proc/[0-9]*; do
    c=$(cat "$p/comm" 2>/dev/null)
    case "$c" in *BlueArchive*) PID=${p##*/};; esac
  done
  if [ -n "$PID" ] && [ "$PID" != "$last" ]; then
    echo "$(date '+%F %T') found pid=$PID" >> "$LOG"
    nsenter -t "$PID" -m -- sh -c 'for i in 1 2 3 4 5; do umount /apex/com.android.conscrypt/cacerts 2>/dev/null || break; done; mount --bind /data/local/tmp/cacerts_apex /apex/com.android.conscrypt/cacerts' >> "$LOG" 2>&1
    RC=$?
    echo "$(date '+%F %T') NSENTER_RC=$RC pid=$PID" >> "$LOG"
    if [ "$RC" -eq 0 ]; then last="$PID"; fi
  fi
  sleep 2
done
