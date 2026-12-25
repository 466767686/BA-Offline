#!/system/bin/sh
# When no VPN is active, make Google Play / GMS network calls fail immediately.
# Play Store (uid 10123) otherwise waits 40s on play.googleapis.com; AiriSDK's
# BillingConfig fetch then reports network error and the game can stall on UI
# transitions. The local game proxy never touches Google, so fast failure is
# safe for the offline stack.
BASE=/data/adb/ba-offline
LOG=$BASE/logs/gms_fastfail.log
PIDFILE=/data/local/tmp/gms_fastfail.pid
CHAIN4=BA_GPLAY_FAST
CHAIN6=BA_GPLAY_FAST6
UIDS=""
for pkg in com.android.vending com.google.android.gms; do
  for d in /data/user/0/$pkg /data/data/$pkg; do
    if [ -d "$d" ]; then
      u=$(stat -c %u "$d" 2>/dev/null)
      case " $UIDS " in *" $u "*) ;; *) [ -n "$u" ] && UIDS="$UIDS $u";; esac
      break
    fi
  done
done
echo "$UIDS" > /data/local/tmp/gms_fastfail.uids

mkdir -p "$BASE/logs"
echo $$ > "$PIDFILE"
last=""
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

vpn_up() {
  ip -o link show up 2>/dev/null | grep -Eiq '(tun|wg|utun|tap|ppp|clash|vpn)[0-9]*:'
}

# A VPN alone is not enough: if it has no real upstream, Google still stalls.
# Only drop the fast-fail rules when the VPN path can actually reach Google.
google_ok() {
  /system/bin/curl -fsS --max-time 2 -o /dev/null "https://www.google.com/generate_204" 2>/dev/null
}

prepare_chains() {
  iptables -w -N "$CHAIN4" 2>/dev/null
  iptables -w -F "$CHAIN4" 2>/dev/null
  iptables -w -A "$CHAIN4" -d 127.0.0.0/8 -j RETURN 2>/dev/null
  iptables -w -A "$CHAIN4" -j REJECT --reject-with icmp-port-unreachable 2>/dev/null
  ip6tables -w -N "$CHAIN6" 2>/dev/null
  ip6tables -w -F "$CHAIN6" 2>/dev/null
  ip6tables -w -A "$CHAIN6" -d ::1/128 -j RETURN 2>/dev/null
  ip6tables -w -A "$CHAIN6" -j REJECT --reject-with icmp6-port-unreachable 2>/dev/null
}

apply_all() {
  for u in $UIDS; do
    iptables -w -C OUTPUT -m owner --uid-owner "$u" -j "$CHAIN4" 2>/dev/null || \
      iptables -w -I OUTPUT 1 -m owner --uid-owner "$u" -j "$CHAIN4" 2>/dev/null
    ip6tables -w -C OUTPUT -m owner --uid-owner "$u" -j "$CHAIN6" 2>/dev/null || \
      ip6tables -w -I OUTPUT 1 -m owner --uid-owner "$u" -j "$CHAIN6" 2>/dev/null
  done
}

remove_all() {
  for u in $UIDS; do
    while iptables -w -D OUTPUT -m owner --uid-owner "$u" -j "$CHAIN4" 2>/dev/null; do :; done
    while ip6tables -w -D OUTPUT -m owner --uid-owner "$u" -j "$CHAIN6" 2>/dev/null; do :; done
  done
}

prepare_chains
while true; do
  if vpn_up && google_ok; then
    remove_all
    if [ "$last" != "vpn-online" ]; then log "VPN+Google reachable: Google fast-fail disabled"; last="vpn-online"; fi
  else
    apply_all
    if [ "$last" != "fastfail" ]; then
      if vpn_up; then log "VPN has no Google route: Google fast-fail enabled"; else log "no VPN: Google fast-fail enabled"; fi
      last="fastfail"
    fi
  fi
  sleep 5
done
