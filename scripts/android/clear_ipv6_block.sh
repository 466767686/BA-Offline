#!/system/bin/sh
ip6tables -D OUTPUT -m owner --uid-owner 10287 -j REJECT 2>/dev/null
echo ipv6-block-cleared
