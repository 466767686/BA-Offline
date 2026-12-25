GAME_UID=$(stat -c %u /data/user/0/com.YostarJP.BlueArchive 2>/dev/null)
[ -n "$GAME_UID" ] || GAME_UID=$(stat -c %u /data/data/com.YostarJP.BlueArchive 2>/dev/null)
GAME_UID=${GAME_UID:-10287}

iptables -t nat -N BA_REDIRECT 2>/dev/null
iptables -t nat -F BA_REDIRECT
iptables -t nat -A BA_REDIRECT -d 127.0.0.0/8 -j RETURN
iptables -t nat -A BA_REDIRECT -p tcp -j REDIRECT --to-ports 18080
iptables -t nat -C OUTPUT -m owner --uid-owner $GAME_UID -j BA_REDIRECT 2>/dev/null || iptables -t nat -A OUTPUT -m owner --uid-owner $GAME_UID -j BA_REDIRECT
echo '--- ipv4 nat OUTPUT ---'
iptables -t nat -L OUTPUT -n -v | tail -5
ip6tables -t nat -N BA_REDIRECT 2>/dev/null
ip6tables -t nat -F BA_REDIRECT 2>/dev/null
ip6tables -t nat -A BA_REDIRECT -d ::1/128 -j RETURN 2>/dev/null
ip6tables -t nat -A BA_REDIRECT -p tcp -j REDIRECT --to-ports 18080 2>/dev/null
ip6tables -t nat -C OUTPUT -m owner --uid-owner $GAME_UID -j BA_REDIRECT 2>/dev/null || ip6tables -t nat -A OUTPUT -m owner --uid-owner $GAME_UID -j BA_REDIRECT 2>/dev/null
echo '--- ipv6 nat ---'
ip6tables -t nat -L OUTPUT -n -v 2>&1 | tail -5
