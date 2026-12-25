#!/system/bin/sh
# Resolve all known Blue Archive/Yostar hostnames without DNS. Connections go
# to a dedicated loopback address and are redirected to the local proxy.
HOSTS=/data/local/tmp/hosts_offline
Z=$(pidof zygote64 2>/dev/null | awk '{print $1}')
[ -z "$Z" ] && Z=$(pidof zygote 2>/dev/null | awk '{print $1}')
[ -z "$Z" ] && Z=1
nsenter -t "$Z" -m -- cat /system/etc/hosts > "$HOSTS.orig" 2>/dev/null || true
{
  cat "$HOSTS.orig" 2>/dev/null || printf '127.0.0.1 localhost\n::1 ip6-localhost\n'
  for h in \
    prod-game.bluearchiveyostar.com \
    prod-gateway.bluearchiveyostar.com \
    prod-notice.bluearchiveyostar.com \
    prod-noticeindex.bluearchiveyostar.com \
    prod-clientpatch.bluearchiveyostar.com \
    prod-logcollector.bluearchiveyostar.com \
    yostar-serverinfo.bluearchiveyostar.com \
    jp-sdk-api.yostarplat.com \
    jp-sdk-api-bk.yostarplat.com \
    sdk-callback.yo-star.com \
    bluearchive.jp \
    ba-account-migration.yostar.co.jp \
    d2vaidpni345rp.cloudfront.net \
    yostar-oversea-client-logging.ap-southeast-1.log.aliyuncs.com \
    ap-southeast-1.log.aliyuncs.com \
    android.bugly.qq.com \
    app.adjust.com \
    app.adjust.io \
    firebaselogging.googleapis.com \
    firebaselogging-pa.googleapis.com \
    crashlyticsreports-pa.googleapis.com \
    ba.dn.nexoncdn.co.kr \
    www.google.com \
    storage.googleapis.com
  do
    printf '127.0.0.2 %s\n' "$h"
  done
} > "$HOSTS"
chmod 644 "$HOSTS"
for p in $(pidof zygote64 2>/dev/null) $(pidof zygote 2>/dev/null) $(pidof netd 2>/dev/null); do
  [ -n "$p" ] || continue
  nsenter -t "$p" -m -- mount --bind "$HOSTS" /system/etc/hosts 2>/dev/null && echo "HOSTS_MOUNTED pid=$p"
done
echo "HOSTS pid=$Z jp=$(nsenter -t "$Z" -m -- grep -c 'jp-sdk-api.yostarplat.com' /system/etc/hosts 2>/dev/null)"
