#!/system/bin/sh
GAME_UID=$(stat -c %u /data/user/0/com.YostarJP.BlueArchive 2>/dev/null)
[ -n "$GAME_UID" ] || GAME_UID=$(stat -c %u /data/data/com.YostarJP.BlueArchive 2>/dev/null)
GAME_UID=${GAME_UID:-10287}
# 禁止游戏走 IPv6，强制回退 IPv4（IPv4 已被透明代理接管）
ip6tables -C OUTPUT -m owner --uid-owner $GAME_UID -j REJECT 2>/dev/null || ip6tables -A OUTPUT -m owner --uid-owner $GAME_UID -j REJECT 2>/dev/null
ip6tables -L OUTPUT -n | tail -3
echo ipv6-block-done
