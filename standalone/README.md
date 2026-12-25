# Android standalone runtime (KernelSU / Magisk)

This directory contains the host-side files for the standalone Blue Archive
offline stack. It is **not** a flashable module; use `../server-module/` for the
KernelSU/Magisk module. The Release asset `ba_offline-direct-v1.5.zip` packs
these runtime files and a clean rootfs together for one-flash installation.

## Mapping to the device

```text
standalone/ctl                        -> /data/adb/ba-offline/ctl
standalone/device/*                   -> /data/adb/ba-offline/device/
standalone/start_services.sh          -> /data/adb/ba-offline/rootfs/root/workspace/ba-offline/start_services.sh
standalone/stop_services.sh           -> /data/adb/ba-offline/rootfs/root/workspace/ba-offline/stop_services.sh
../dashboard/*                        -> /data/adb/ba-offline/rootfs/root/workspace/ba-offline/dashboard/
```

The clean rootfs archive is bundled in the direct Release asset; it is not in
git. The extracted rootfs (`/data/adb/ba-offline/rootfs/`) is about 2.4 GB.
It contains Ubuntu, .NET, Python, mitmproxy, the built Shittim server and the
local database. See [../docs/STANDALONE_RUNTIME.md](../docs/STANDALONE_RUNTIME.md).

## Commands

```bash
su -c /data/adb/ba-offline/ctl start
su -c /data/adb/ba-offline/ctl status
su -c /data/adb/ba-offline/ctl stop
su -c /data/adb/ba-offline/ctl restart
su -c /data/adb/ba-offline/ctl dashboard
```

Dashboard: `http://127.0.0.1:8787/`

The module zip is built from `../server-module/` and uses the same runtime.
The module's **▶** button runs `ctl start`; the **< >** button opens the module
WebUI (KernelSU-family managers) and the WebUI starts the server when opened.

## Contents

| Path | Purpose |
| --- | --- |
| `ctl` | Root entry point: device prep, chroot services, dashboard, cgroup migration |
| `device/install_ca.sh` | Bind-mount the mitmproxy CA into zygote's APEX trust store |
| `device/install_hosts.sh` | Offline hostname mappings |
| `device/setup_iptables.sh` | Redirect game UID traffic to the local proxy |
| `device/setup_dns.sh` + `device/dnsrelay` | Local DNS redirect for the game/system UIDs |
| `device/setup_offline_extra.sh` | Extra routes / AiriSDK handling |
| `device/setup_ipv6_block.sh` | Reject game IPv6 so IPv4 local redirect is used |
| `device/inject_ca_watch.sh` | Re-inject CA into newly started game processes |
| `device/gms_fastfail.sh` | Fail Google Play/GMS quickly when no working VPN/Google route |
| `start_services.sh` / `stop_services.sh` | Chroot service control |
| `../dashboard/` | v3.0 S.C.H.A.L.E. full dashboard |
