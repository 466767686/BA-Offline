#!/system/bin/sh
GAME_UID=$(stat -c %u /data/user/0/com.YostarJP.BlueArchive 2>/dev/null)
[ -n "$GAME_UID" ] || GAME_UID=$(stat -c %u /data/data/com.YostarJP.BlueArchive 2>/dev/null)
GAME_UID=${GAME_UID:-10287}
# AiriSDK uses Android's HTTP proxy (Clash mixed port 7890). Route only the
# game's connections to that proxy through the local mock SDK proxy.
iptables -t nat -C OUTPUT -d 127.0.0.1/32 -p tcp -m owner --uid-owner $GAME_UID \
  -m tcp --dport 7890 -j DNAT --to-destination 127.0.0.1:18081 2>/dev/null || \
  iptables -t nat -I OUTPUT 1 -d 127.0.0.1/32 -p tcp -m owner --uid-owner $GAME_UID \
  -m tcp --dport 7890 -j DNAT --to-destination 127.0.0.1:18081

# Resolve all system DNS through the selective local DNS server. The resolver
# process runs as UID 1073; UID 0 and $GAME_UID are included for direct queries.
for u in 0 1073 $GAME_UID; do
  iptables -t nat -C OUTPUT -p udp --dport 53 -m owner --uid-owner $u -j REDIRECT --to-ports 5353 2>/dev/null || \
    iptables -t nat -I OUTPUT 1 -p udp --dport 53 -m owner --uid-owner $u -j REDIRECT --to-ports 5353
  iptables -t nat -C OUTPUT -p tcp --dport 53 -m owner --uid-owner $u -j REDIRECT --to-ports 5353 2>/dev/null || \
    iptables -t nat -I OUTPUT 1 -p tcp --dport 53 -m owner --uid-owner $u -j REDIRECT --to-ports 5353
done

# Hosts entries map game domains to 127.0.0.2; send those connections to the
# transparent proxy before the generic loopback bypass in BA_REDIRECT.
iptables -t nat -C OUTPUT -d 127.0.0.2/32 -p tcp -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 18080 2>/dev/null || \
iptables -t nat -I OUTPUT 1 -d 127.0.0.2/32 -p tcp -m owner --uid-owner $GAME_UID -j REDIRECT --to-ports 18080

# Keep the game strictly on loopback; no direct external traffic can escape.
iptables -C OUTPUT -d 127.0.0.0/8 -m owner --uid-owner $GAME_UID -j ACCEPT 2>/dev/null || \
  iptables -I OUTPUT 1 -d 127.0.0.0/8 -m owner --uid-owner $GAME_UID -j ACCEPT
iptables -C OUTPUT -m owner --uid-owner $GAME_UID -j REJECT --reject-with icmp-port-unreachable 2>/dev/null || \
  iptables -I OUTPUT 2 -m owner --uid-owner $GAME_UID -j REJECT --reject-with icmp-port-unreachable

echo OFFLINE_EXTRA_OK
