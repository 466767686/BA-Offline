#!/bin/bash
# Start the local web control panel (127.0.0.1:8787), detached from the terminal.
set -u
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG="$BASE/logs"
mkdir -p "$LOG"
if curl -fsS --max-time 2 http://127.0.0.1:8787/api/health >/dev/null 2>&1; then
  echo "控制台已在运行： http://127.0.0.1:8787/"
  exit 0
fi
cd "$BASE/dashboard" || exit 1
setsid python3 server.py </dev/null > "$LOG/dashboard.out" 2>&1 &
echo $! > "$LOG/dashboard.pid"
disown
for i in $(seq 1 40); do
  if curl -fsS --max-time 1 http://127.0.0.1:8787/api/health >/dev/null 2>&1; then
    echo "控制台已启动： http://127.0.0.1:8787/"
    exit 0
  fi
  sleep 0.3
done
echo "控制台启动失败，请查看 $LOG/dashboard.out"
tail -20 "$LOG/dashboard.out" 2>/dev/null
exit 1
