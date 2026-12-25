#!/bin/bash
# 蔚蓝档案日服 1.75 离线版 - 一键启动（在 DSH 的 Ubuntu 环境里运行）
set -u
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG=$BASE/logs
mkdir -p "$LOG"
# Optional local JP account-linking values (SHITTIM_JP_*); never committed.
if [ -f "$BASE/.env.local" ]; then
  set -a; . "$BASE/.env.local"; set +a
fi

started=0
# 1) 本地资源镜像 5099
if ! pgrep -f "http.server 5099" >/dev/null; then
  (cd "$BASE" && nohup python3 -m http.server 5099 --bind 127.0.0.1 --directory localserve > "$LOG/localserve.out" 2>&1 & echo $! > "$LOG/localserve.pid"; disown)
  echo "localserve 已启动 (5099)"
  started=1
fi
# 2) mitmproxy 本地路由代理 18080（游戏 API/CDN/公告全部本地应答）
if ! pgrep -f 'mitmdump --mode transparent' >/dev/null; then
  (nohup env BA_OFFLINE_DIR="$BASE" BA_STRICT_OFFLINE=1 BA_SDK_MOCK=1 /opt/python/bin/mitmdump --mode transparent@0.0.0.0:18080 --set confdir=/root/.mitmproxy --set http2=false --set connection_strategy=lazy -s "$BASE/scripts/mitm_addon_offline.py" -q > "$LOG/mitm3.out" 2>&1 & echo $! > "$LOG/mitm.pid"; disown)
  echo "mitmproxy 已启动 (18080)"
  started=1
fi
# 2b) AiriSDK 本地模拟代理 18081；Clash 的系统 HTTP 代理会把 SDK 流量送来
if ! pgrep -f 'mitmdump --listen-host 127.0.0.1 --listen-port 18081' >/dev/null; then
  (nohup env BA_OFFLINE_DIR="$BASE" BA_STRICT_OFFLINE=0 BA_SDK_MOCK=1 /opt/python/bin/mitmdump --listen-host 127.0.0.1 --listen-port 18081 --mode regular --set confdir=/root/.mitmproxy --set http2=false --set connection_strategy=lazy -s "$BASE/scripts/mitm_addon_offline.py" -q > "$LOG/mitm_sdk.out" 2>&1 & echo $! > "$LOG/mitm_sdk.pid"; disown)
  echo "AiriSDK 本地模拟代理已启动 (18081)"
  started=1
fi
# 2c) 选择性本地 DNS（游戏域名 -> 127.0.0.2；其他域名转发）
if ! pgrep -f 'scripts/offline_dns.py' >/dev/null; then
  (nohup python3 "$BASE/scripts/offline_dns.py" > "$LOG/offline_dns.out" 2>&1 & echo $! > "$LOG/offline_dns.pid"; disown)
  echo "本地 DNS 已启动 (127.0.0.1:5353)"
  started=1
fi
# 3) Shittim 本地服务端 5000/5100
if ! pgrep -f "Shittim-Server.dll" >/dev/null; then
  (nohup env DOTNET_ROOT=/root/.dotnet /root/.dotnet/dotnet "$BASE/servers/shittim/Shittim-Server/bin/Release/net10.0/Shittim-Server.dll" > "$LOG/shittim.out" 2>&1 & echo $! > "$LOG/shittim.pid"; disown)
  echo "Shittim 服务端启动中 (5000/5100)..."
  started=1
fi
sleep 3

# 4) 检查 root bridge
if ! dsh-root --status >/dev/null 2>&1; then
  echo "✗ root bridge 未启用。请先启用 dsh-root-bridge（见 DSH-Go/root-bridge/start.sh）。"
  exit 1
fi

# 5) 设备侧准备：CA 挂载源、iptables、离线 SDK 路由、IPv6、DNS 中继
# mitmproxy may have regenerated its CA; use the current subject hash so the
# Android trust-store filename matches the certificate we actually serve.
if [ -f /root/.mitmproxy/mitmproxy-ca-cert.pem ]; then
  CAH=$(openssl x509 -in /root/.mitmproxy/mitmproxy-ca-cert.pem -noout -subject_hash_old 2>/dev/null | tr -d '\r\n')
  if [ -n "$CAH" ]; then
    cp -f /root/.mitmproxy/mitmproxy-ca-cert.pem /sdcard/Download/BA-Offline/mitmproxy-ca.pem
    printf '%s\n' "$CAH" > /sdcard/Download/BA-Offline/ca.hash
  fi
fi
dsh-root 'sh /sdcard/Download/BA-Offline/install_ca.sh' >/dev/null 2>&1 || echo "! CA 准备失败，继续尝试启动"
dsh-root 'sh /sdcard/Download/BA-Offline/install_hosts.sh' >/dev/null 2>&1 || echo "! 离线域名 hosts 准备失败"
dsh-root 'sh /sdcard/Download/BA-Offline/setup_iptables.sh' >/dev/null 2>&1
dsh-root 'sh /sdcard/Download/BA-Offline/clear_sdk_exempt.sh' >/dev/null 2>&1 || true
dsh-root 'sh /sdcard/Download/BA-Offline/setup_ipv6_block.sh' >/dev/null 2>&1
dsh-root 'cp /sdcard/Download/BA-Offline/dnsrelay /data/local/tmp/dnsrelay 2>/dev/null; chmod 755 /data/local/tmp/dnsrelay 2>/dev/null; sh /sdcard/Download/BA-Offline/setup_dns.sh' >/dev/null 2>&1 || true
dsh-root 'sh /sdcard/Download/BA-Offline/setup_offline_extra.sh' >/dev/null 2>&1 || echo "! 离线 SDK 路由规则应用失败"

# 6) 结束旧游戏进程，启动 CA 监听。你现在自己打开游戏即可。
dsh-root 'sh /sdcard/Download/BA-Offline/kill_ba3.sh' >/dev/null 2>&1 || true
dsh-root --bg 'sh /sdcard/Download/BA-Offline/inject_ca_watch.sh' >/dev/null 2>&1 || true

sleep 2
if curl -fsS --max-time 5 http://127.0.0.1:5000/api/Queuing/Ping >/dev/null 2>&1; then
  echo "✓ 服务端正常 (Ping 200)"
else
  echo "! 服务端 5000 暂时没有响应，请看 logs/shittim.out"
fi
echo "✓ 本地服务已启动：5000/5100、18080、18081、5099"
echo "✓ 手机端规则已应用；AiriSDK 由本地模拟代理应答；游戏 UID 不允许直连外网"
echo "现在请自己打开「ブルアカ」。新进程出现后会自动注入 CA；若 60 秒内未进入私服，请查看 /sdcard/Download/BA-Offline/inject_watch.log"

# 7) 启动本机网页控制台（已运行则跳过）
if ! curl -fsS --max-time 2 http://127.0.0.1:8787/api/health >/dev/null 2>&1; then
  bash "$BASE/dashboard/start_dashboard.sh" >/dev/null 2>&1 || true
fi
