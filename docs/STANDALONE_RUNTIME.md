# Android standalone runtime

This is the KernelSU-or-Magisk-friendly runtime used on the phone itself. It
does **not** require the DSH app or a PC: the server runs inside
`/data/adb/ba-offline/rootfs`, a small Ubuntu userland managed from the root
shell. The module is the UI/boot layer on top of it.

The earlier Linux/ADB setup is documented in [SERVER_SETUP.md](SERVER_SETUP.md);
that guide is still useful for building the server and capturing missing client
responses.

## Architecture

```text
KernelSU/Magisk module (ba_offline)
  ├─ service.sh ──> /data/adb/ba-offline/ctl start
  ├─ action.sh  ──> ctl start + open ksu://webui/ba_offline
  └─ webroot/index.html ──> ksu.exec(".../ctl ...") + iframe :8787

/data/adb/ba-offline/ctl                (host root shell)
  ├─ install_ca / hosts / iptables / DNS / IPv6 / CA watcher
  ├─ start_services.sh (inside chroot)
  │    ├─ python3 -m http.server 5099
  │    ├─ mitmdump :18080  (transparent, game traffic)
  │    ├─ mitmdump :18081  (AiriSDK mock)
  │    ├─ offline_dns.py   (:5353, IPv4 split-horizon DNS)
  │    └─ Shittim-Server   (:5000 game / :5100 gateway)
  └─ dashboard/server.py   (:8787, v3.0 S.C.H.A.L.E. UI)
```

All services bind to `127.0.0.1` only, except the transparent mitmproxy socket
on `:18080` which is reachable through the device's local firewall rules.

## Runtime layout

```text
/data/adb/ba-offline/
├── ctl
├── device/
│   ├── install_ca.sh
│   ├── install_hosts.sh
│   ├── setup_iptables.sh
│   ├── setup_dns.sh
│   ├── dnsrelay
│   ├── setup_ipv6_block.sh
│   ├── setup_offline_extra.sh
│   ├── inject_ca_watch.sh
│   ├── gms_fastfail.sh
│   ├── mitmproxy-ca.pem     # public certificate only
│   └── ca.hash
├── logs/
└── rootfs/                  # ~2.4 GB clean, in direct release asset
    └── root/workspace/ba-offline/
        ├── start_services.sh
        ├── stop_services.sh
        ├── dashboard/
        │   ├── server.py
        │   ├── index.html
        │   ├── assets/
        │   ├── start_dashboard.sh
        │   └── stop_dashboard.sh
        ├── servers/shittim/...
        ├── scripts/mitm_addon_offline.py
        ├── scripts/offline_dns.py
        ├── shittim.sqlite3
        └── logs/
```

The repository carries `standalone/` (host files), `dashboard/` (UI) and
`server-module/` (KernelSU module). Copy them into the paths above.

## Rootfs prerequisite

The clean rootfs is about 2.4 GB extracted (about 1 GB compressed). The direct
Release bundle includes it as `rootfs.tar.gz`; first boot extracts it and
skips an existing `/data/adb/ba-offline/rootfs`. For a source/manual install,
the rootfs is not in git (and `.gitignore` excludes databases, captures and
server binaries). To build or migrate one:

1. Use an Ubuntu 24.04 arm64 userland (or the existing DSH app rootfs;
   `/data/user/0/io.github.ccch1mneyyy.dsh_app/files/runtime/rootfs` on this
   device was the original source) at `/data/adb/ba-offline/rootfs`.
2. Install .NET 10, Python 3.12 and mitmproxy inside it. Typical paths from the
   development device: `/root/.dotnet/dotnet`, `/opt/python/bin/python3`,
   `/opt/python/bin/mitmdump`.
3. Clone/copy this repository to `/root/workspace/ba-offline` inside the rootfs,
   build the patched Shittim server per [SERVER_SETUP.md](SERVER_SETUP.md), and
   populate the JP 1.75 table bundle, `capture/` responses and `shittim.sqlite3`.
4. Copy the repo's `dashboard/` and `standalone/start_services.sh` +
   `stop_services.sh` into `rootfs/root/workspace/ba-offline/`.
5. Copy `standalone/ctl` to `/data/adb/ba-offline/ctl` and
   `standalone/device/` to `/data/adb/ba-offline/device/`.
6. Install the module zip from `server-module/` (or the release asset) and
   reboot.

The rootfs path, `.NET` path, Python path and UIDs are parameters in `ctl` /
`start_services.sh`; adjust them if your device differs.

## Start / stop

```bash
su -c /data/adb/ba-offline/ctl start      # prepare device + services + dashboard
su -c /data/adb/ba-offline/ctl status
su -c /data/adb/ba-offline/ctl stop
su -c /data/adb/ba-offline/ctl restart
su -c /data/adb/ba-offline/ctl dashboard  # only start the 8787 dashboard
```

The Python dashboard listens on `http://127.0.0.1:8787/`. The module WebUI is
served by KernelSU from `webroot/index.html`; it calls `ctl` through
`window.ksu.exec` and embeds the full dashboard in an iframe.

## Reliability fixes

### Cgroup escape (server freezing)

KernelSU runs `service.sh` / `action.sh` under the manager's app cgroup. When
the manager is cached, Android's cached-app freezer can freeze that cgroup —
including root processes started from it. The symptom is a `dotnet` process
stuck in `do_freezer_trap`, with port 5000 open but no responses.

`ctl` now writes its own PID to `/sys/fs/cgroup/cgroup.procs` before starting
anything, and moves existing services to the root cgroup. The servers therefore
stay out of the app freezer.

### Google Play / GMS fast-fail

AiriSDK's Play Billing config fetch goes through Play Store (UID 10123, and GMS
UID 10138). Without a proxy, Android waits up to 40 seconds on
`play.googleapis.com` before returning a network error, which shows up as long
black screens during client UI transitions.

`device/gms_fastfail.sh` maintains two small iptables chains (`BA_GPLAY_FAST`
for IPv4 and `BA_GPLAY_FAST6` for IPv6) that reject those two UIDs' non-loopback
traffic when no working VPN/Google route is available. A watcher removes the
rules only when a VPN interface is up **and** `https://www.google.com/generate_204`
is reachable through it. With no VPN, or a VPN with no upstream, Google traffic
fails in milliseconds instead of 40 seconds. The game's own local redirect and
the 127.0.0.1 server never depend on Google.

Trade-off: while the rules are active, Play Store/GMS cannot use the network.
Starting a working VPN removes the rules automatically; stopping the server with
`ctl stop` also removes them.

## First-run behavior

The direct bundle starts with no `/data/adb/ba-offline` directory and a fresh
Shittim account (existing saves are not migrated):

1. `service.sh` copies `runtime/ctl` and `runtime/device/` into
   `/data/adb/ba-offline/`.
2. It extracts `rootfs.tar.gz` into `/data/adb/ba-offline/rootfs/` and writes
   `.rootfs_ok`. An existing `rootfs` with the Shittim DLL is left untouched.
3. `ctl start` prepares device rules, starts the services, generates a fresh
   mitmproxy CA (the clean rootfs has no private CA), re-reads it with
   `refresh_ca`, installs it, and starts the dashboard.

Game/build UIDs are detected from `stat -c %u /data/user/0/com.YostarJP.BlueArchive`
(and Play Store/GMS package dirs); 10287/10123/10138 are only fallbacks.

## Firewall and trust-store details

- Game traffic (game UID) is redirected to `127.0.0.2` → mitmproxy `:18080` by
  `iptables -t nat`; all non-loopback game traffic is rejected by the filter
  table so external requests fail fast.
- Game DNS is redirected to the local split-horizon resolver on `:5353`; known
  game hosts resolve to `127.0.0.2`, other hosts are forwarded.
- IPv6 from the game UID is rejected (`setup_ipv6_block.sh`), forcing the local
  IPv4 redirect.
- The mitmproxy CA is installed with the correct Android **old-style** subject
  hash (`openssl x509 -subject_hash_old`, here `c8750f0d`), bind-mounted into
  the zygote APEX trust store, and re-injected by `inject_ca_watch.sh` for new
  game processes.
- The CA public cert is in `device/mitmproxy-ca.pem`; the private key stays in
  `/root/.mitmproxy/mitmproxy-ca.pem` inside the rootfs and is never committed.

## Logs and troubleshooting

| Path | Purpose |
| --- | --- |
| `logs/ctl.log` | Control actions and CA setup |
| `logs/services.log` | Start/stop output |
| `logs/shittim.out` | Server requests and protocol logs |
| `logs/mitm_offline.log` | Proxy routing and SDK mock |
| `logs/offline_dns.out` | DNS handling |
| `logs/gms_fastfail.log` | Google fast-fail state transitions |
| `rootfs/.../logs/dashboard.out` | Dashboard server |

Common checks:

```bash
curl -s http://127.0.0.1:5000/api/Queuing/Ping
curl -s http://127.0.0.1:8787/api/health
cat /data/adb/ba-offline/logs/ctl.log | tail -30
```

If the module card lacks `< >` WebUI, the manager is not KernelSU-family or the
module was installed without `webroot/`. If the action button does not open the
WebUI, some ColorOS builds block `am start` from a root shell; use the `< >`
button instead. Ensure `webroot/index.html` has the `system_file` SELinux label
when installing manually:

```bash
chcon u:object_r:system_file:s0 /data/adb/modules/ba_offline/webroot/index.html
```

## Not distributed in git

- `/data/adb/ba-offline/rootfs` (clean copy is in the direct Release asset; it
  is not stored in git): Ubuntu/.NET/Python/Shittim build.
- `shittim.sqlite3` (account data).
- `/root/.mitmproxy` private CA key.
- `capture/` CDN responses and `jp_resources/` game assets.
- `module/dist` built APKs and the module/rootfs archives.

Release assets contain the direct one-file module (bundled runtime + rootfs),
the plain module, and the non-rootfs support archive.
