#!/system/bin/sh
pkill -f '/data/local/tmp/dnsrelay' 2>/dev/null
iptables -t nat -D OUTPUT -p udp --dport 53 -m owner --uid-owner 10287 -j REDIRECT --to-ports 53 2>/dev/null
iptables -t nat -D OUTPUT -p tcp --dport 53 -m owner --uid-owner 10287 -j REDIRECT --to-ports 53 2>/dev/null
echo dns-off
