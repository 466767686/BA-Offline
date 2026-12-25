#!/bin/bash
set -u
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PIDFILE="$BASE/logs/dashboard.pid"
if [ -f "$PIDFILE" ]; then
  PID="$(cat "$PIDFILE" 2>/dev/null || true)"
  [ -n "$PID" ] && kill "$PID" 2>/dev/null || true
  rm -f "$PIDFILE"
fi
# Fallback for a stale/missing pidfile; does not match this script's own command line.
pkill -f 'python3 server.py' 2>/dev/null || true
echo "控制台已停止。"
