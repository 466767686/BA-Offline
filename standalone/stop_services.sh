#!/bin/bash
set -u
export PATH=/opt/python/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
pkill -f 'http.server 5099' 2>/dev/null
pkill -f 'mitmdump --mode transparent' 2>/dev/null
pkill -f 'mitmdump --listen-host 127.0.0.1 --listen-port 18081' 2>/dev/null
pkill -f 'scripts/offline_dns.py' 2>/dev/null
pkill -f 'Shittim-Server.dll' 2>/dev/null
exit 0
