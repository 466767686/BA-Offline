#!/system/bin/sh
GAME_UID=$(stat -c %u /data/user/0/com.YostarJP.BlueArchive 2>/dev/null)
[ -n "$GAME_UID" ] || GAME_UID=$(stat -c %u /data/data/com.YostarJP.BlueArchive 2>/dev/null)
GAME_UID=${GAME_UID:-10287}
for ip in 173.222.248.147 173.222.248.148 34.54.141.116 8.217.10.153; do
  iptables -t nat -D OUTPUT -p tcp -m owner --uid-owner $GAME_UID -d $ip -j RETURN 2>/dev/null
done
echo sdk-exempt-cleared
