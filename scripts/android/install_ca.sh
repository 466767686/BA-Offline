#!/system/bin/sh
# Build a merged system CA store (all roots + mitm CA) and expose it to new
# Android processes through zygote + a per-process watcher.
HASH=$(cat /sdcard/Download/BA-Offline/ca.hash)
BASE=/sdcard/Download/BA-Offline
STORE=/data/local/tmp/cacerts_apex

# Build the merged store in a temp dir first.
NEW=/data/local/tmp/cacerts_apex.new
rm -rf "$NEW"; mkdir -p "$NEW"
SRC=$(ls -d /apex/com.android.conscrypt@*/cacerts 2>/dev/null | head -1)
[ -z "$SRC" ] && SRC=/apex/com.android.conscrypt/cacerts
cp -a "$SRC"/. "$NEW"/ 2>/dev/null
COUNT=$(ls "$NEW" 2>/dev/null | wc -l)
if [ "$COUNT" -lt 100 ] && [ -d "$STORE" ]; then
  cp -a "$STORE"/. "$NEW"/ 2>/dev/null
  COUNT=$(ls "$NEW" 2>/dev/null | wc -l)
fi
if [ "$COUNT" -lt 100 ]; then
  echo "CA_MERGE_FAILED count=$COUNT"
  exit 1
fi
cp "$BASE/mitmproxy-ca.pem" "$NEW/$HASH.0"
chmod 644 "$NEW/$HASH.0"
chmod 755 "$NEW"

# Peel stale bind mounts in the zygote namespaces BEFORE swapping the source
# directory, so no mount is left pointing at a deleted inode (that is what
# makes TrustedCertificateStore.list() return null and crash Java TLS).
for Z in $(pidof zygote64 2>/dev/null) $(pidof zygote 2>/dev/null); do
  [ -n "$Z" ] || continue
  nsenter -t "$Z" -m -- sh -c 'for i in 1 2 3 4 5; do umount /apex/com.android.conscrypt/cacerts 2>/dev/null || break; done' 2>/dev/null
done

rm -rf /data/local/tmp/cacerts_apex.old
[ -d "$STORE" ] && mv "$STORE" /data/local/tmp/cacerts_apex.old
mv "$NEW" "$STORE"
# The store must carry the same SELinux type as the real system CA bundle,
# otherwise untrusted_app cannot list/read it and Java TLS trust fails.
chcon -R u:object_r:system_security_cacerts_file:s0 "$STORE" 2>/dev/null
echo "CA_MERGED count=$(ls "$STORE" | wc -l)"

# Mount into zygotes so newly spawned processes inherit the merged store.
for Z in $(pidof zygote64 2>/dev/null) $(pidof zygote 2>/dev/null); do
  [ -n "$Z" ] || continue
  nsenter -t "$Z" -m -- mount --bind "$STORE" /apex/com.android.conscrypt/cacerts 2>&1
  echo "ZYGOTE_MOUNT_RC=$? pid=$Z apex=$(nsenter -t "$Z" -m -- sh -c 'ls /apex/com.android.conscrypt/cacerts | wc -l' 2>/dev/null)"
done
