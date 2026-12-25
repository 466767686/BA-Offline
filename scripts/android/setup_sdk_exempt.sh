#!/system/bin/sh
# 让 AiriSDK 直连官方（豁免出 REDIRECT），其余流量仍走本地代理
for ip in 173.222.248.147 173.222.248.148 34.54.141.116 8.217.10.153; do
  iptables -t nat -C OUTPUT -p tcp -m owner --uid-owner 10287 -d $ip -j RETURN 2>/dev/null || iptables -t nat -I OUTPUT -p tcp -m owner --uid-owner 10287 -d $ip -j RETURN
done
iptables -t nat -L OUTPUT -n | head -8
