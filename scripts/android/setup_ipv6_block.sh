#!/system/bin/sh
# 禁止游戏走 IPv6，强制回退 IPv4（IPv4 已被透明代理接管）
ip6tables -C OUTPUT -m owner --uid-owner 10287 -j REJECT 2>/dev/null || ip6tables -A OUTPUT -m owner --uid-owner 10287 -j REJECT 2>/dev/null
ip6tables -L OUTPUT -n | tail -3
echo ipv6-block-done
