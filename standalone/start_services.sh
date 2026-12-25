#!/bin/bash
# Start only the local service stack. Device-side rules are prepared by ba-offline ctl.
set -u
BASE=/root/workspace/ba-offline
LOG=$BASE/logs
mkdir -p "$LOG"
if [ -f "$BASE/.env.local" ]; then set -a; . "$BASE/.env.local"; set +a; fi
export PATH=/opt/python/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

if ! pgrep -f 'http.server 5099' >/dev/null; then
  (cd "$BASE" && nohup python3 -m http.server 5099 --bind 127.0.0.1 --directory localserve > "$LOG/localserve.out" 2>&1 & echo $! > "$LOG/localserve.pid")
fi
if ! pgrep -f 'mitmdump --mode transparent' >/dev/null; then
  (nohup env BA_OFFLINE_DIR="$BASE" BA_STRICT_OFFLINE=1 BA_SDK_MOCK=1 /opt/python/bin/mitmdump --mode transparent@0.0.0.0:18080 --set confdir=/root/.mitmproxy --set http2=false --set connection_strategy=lazy -s "$BASE/scripts/mitm_addon_offline.py" -q > "$LOG/mitm3.out" 2>&1 & echo $! > "$LOG/mitm.pid")
fi
if ! pgrep -f 'mitmdump --listen-host 127.0.0.1 --listen-port 18081' >/dev/null; then
  (nohup env BA_OFFLINE_DIR="$BASE" BA_STRICT_OFFLINE=0 BA_SDK_MOCK=1 /opt/python/bin/mitmdump --listen-host 127.0.0.1 --listen-port 18081 --mode regular --set confdir=/root/.mitmproxy --set http2=false --set connection_strategy=lazy -s "$BASE/scripts/mitm_addon_offline.py" -q > "$LOG/mitm_sdk.out" 2>&1 & echo $! > "$LOG/mitm_sdk.pid")
fi
if ! pgrep -f 'scripts/offline_dns.py' >/dev/null; then
  (nohup python3 "$BASE/scripts/offline_dns.py" > "$LOG/offline_dns.out" 2>&1 & echo $! > "$LOG/offline_dns.pid")
fi
if ! pgrep -f 'Shittim-Server.dll' >/dev/null; then
  (nohup env DOTNET_ROOT=/root/.dotnet /root/.dotnet/dotnet "$BASE/servers/shittim/Shittim-Server/bin/Release/net10.0/Shittim-Server.dll" > "$LOG/shittim.out" 2>&1 & echo $! > "$LOG/shittim.pid")
fi

for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  if curl -fsS --max-time 2 http://127.0.0.1:5000/api/Queuing/Ping >/dev/null 2>&1; then
    echo "OK server up"
    exit 0
  fi
  sleep 2
done
echo "server not responding yet; see $LOG/shittim.out"
exit 0
