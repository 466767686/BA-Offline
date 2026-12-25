#!/system/bin/sh
GAME_UID=$(stat -c %u /data/user/0/com.YostarJP.BlueArchive 2>/dev/null)
[ -n "$GAME_UID" ] || GAME_UID=$(stat -c %u /data/data/com.YostarJP.BlueArchive 2>/dev/null)
GAME_UID=${GAME_UID:-10287}
# 断网时给游戏解析域名：所有 A 记录 -> 198.18.0.25（由透明代理接管）
if ! pgrep -f '/data/local/tmp/dnsrelay' >/dev/null 2>&1; then
  setsid /data/local/tmp/dnsrelay >/dev/null 2>&1 &
  sleep 1
fi
iptables -t nat -C OUTPUT -p udp --dport 53 -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 53 2>/dev/null || iptables -t nat -A OUTPUT -p udp --dport 53 -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 53
iptables -t nat -C OUTPUT -p tcp --dport 53 -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 53 2>/dev/null || iptables -t nat -A OUTPUT -p tcp --dport 53 -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 53
echo dns-ok
