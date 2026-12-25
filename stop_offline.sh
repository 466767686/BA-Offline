#!/bin/bash
# 停止离线版（还原网络与进程）
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 停游戏（root）
dsh-root 'sh /sdcard/Download/BA-Offline/kill_ba3.sh' >/dev/null 2>&1
# 停 CA 监听
dsh-root 'if [ -f /data/local/tmp/inject_ca_watch.pid ]; then kill $(cat /data/local/tmp/inject_ca_watch.pid) 2>/dev/null; rm -f /data/local/tmp/inject_ca_watch.pid; fi' >/dev/null 2>&1 || true
# 清理设备侧附加规则
dsh-root 'sh /sdcard/Download/BA-Offline/teardown_dns.sh' >/dev/null 2>&1 || true
dsh-root 'sh /sdcard/Download/BA-Offline/clear_sdk_exempt.sh' >/dev/null 2>&1 || true
dsh-root 'sh /sdcard/Download/BA-Offline/clear_ipv6_block.sh' >/dev/null 2>&1 || true
# 停 proot 内服务
for f in "$BASE"/logs/shittim.pid "$BASE"/logs/mitm.pid "$BASE"/logs/localserve.pid; do
  [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null && rm -f "$f"
done
pkill -f 'mitmdump --mode transparent' 2>/dev/null
pkill -f 'http.server 5099' 2>/dev/null
pkill -f 'Shittim-Server.dll' 2>/dev/null
# 还原 iptables（root）
dsh-root 'iptables -t nat -D OUTPUT -m owner --uid-owner 10287 -j BA_REDIRECT 2>/dev/null; iptables -t nat -F BA_REDIRECT 2>/dev/null; iptables -t nat -X BA_REDIRECT 2>/dev/null; ip6tables -t nat -D OUTPUT -m owner --uid-owner 10287 -j BA_REDIRECT 2>/dev/null; ip6tables -t nat -F BA_REDIRECT 2>/dev/null; ip6tables -t nat -X BA_REDIRECT 2>/dev/null; echo iptables-cleared' >/dev/null 2>&1
echo "已停止。官方登录恢复需再还原 global-metadata（见 README）。"
