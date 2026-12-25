# Local server setup

> This guide documents the original Linux/ADB development setup. For the
> self-contained on-phone stack (KernelSU module, chroot services and WebUI
> dashboard), see [STANDALONE_RUNTIME.md](STANDALONE_RUNTIME.md).

This is the reference setup used during development. Commands assume a Linux
host/container with the Android device reachable over ADB or a root shell.
Paths such as `/root/workspace/ba-offline` are examples — adjust them to your
own environment.

## Components

| Component | Port | Purpose |
| --- | --- | --- |
| Shittim Server · Game API | 5000 | Game-facing protocol endpoints |
| Shittim Server · Gateway API | 5100 | Gateway/authentication endpoint |
| mitmproxy transparent addon | 18080 | Routes game/gateway hosts to localhost, answers CDN metadata |
| `shittim.sqlite3` | — | Shittim account/server database |
| `logs/mitm_offline.log` | — | Proxy routing log |

## Quick start for other users

The repository does not ship the game, its data tables, or a prebuilt server
binary. A fresh user needs four things: .NET 10 SDK, the patched Shittim
source, the JP 1.75 server config, and the JP 1.75 table bundle (ExcelDB).

```bash
# 1) patched Shittim Server (the patch is based on commit 4a5c56f)
git clone https://github.com/Neoexm/Shittim-Server.git /opt/Shittim-Server
cd /opt/Shittim-Server
git checkout 4a5c56f
git apply /path/to/ba-offline/patches/shittim-server.patch

# 2) build
dotnet build Shittim-Server/Shittim-Server.csproj -c Release

# 3) install the JP 1.75 server config
mkdir -p Shittim-Server/bin/Release/net10.0/Config
cp /path/to/ba-offline/server/Config.jp175.example.json \
   Shittim-Server/bin/Release/net10.0/Config/Config.json
```

`Config.json` is read relative to the DLL directory (`.../net10.0/Config/Config.json`).
The example points `OverrideCdnBaseUrl` at `http://127.0.0.1:5099` and expects a
local resource mirror with these four JP 1.75 files (game data, **not** included
in the repo). Put them inside your checkout of this repository:

```text
localserve/Preload/TableBundles/ExcelDB.db
localserve/Preload/TableBundles/Excel.zip
localserve/GameData/TableBundles/HexaMap.zip
localserve/GameData/TableBundles/TableBoardMapData.zip
```

Start the resource mirror from a second terminal in this repository, then run
the server from its output directory:

```bash
# terminal B: /path/to/ba-offline
python3 -m http.server 5099 --bind 127.0.0.1 --directory localserve &

# terminal A: /opt/Shittim-Server
cd /opt/Shittim-Server/Shittim-Server/bin/Release/net10.0
DOTNET_ROOT=~/.dotnet ~/.dotnet/dotnet Shittim-Server.dll
```

### Optional JP account-linking values

The patch supports optional environment variables for emulating an already
linked official Yostar role. Nothing account-specific is stored in the repo:

| Variable | Meaning |
| --- | --- |
| `SHITTIM_JP_LINKED_ACCOUNT_ID` | publisher account id that is linked to an official role |
| `SHITTIM_JP_ENCRYPTED_UID` | that role's official EncryptedUID |
| `SHITTIM_JP_LAST_RETURNING_UTC` | ISO-8601 timestamp for the returning-account marker |

Leave them unset for a fresh account. Set them in your shell or in an untracked
`.env.local` next to `start_offline.sh` if the JP client shows a Yostar
account-link error; the example startup script sources that file automatically.

The SQLite database (`shittim.sqlite3`) is created automatically in the
current working directory on first run (or in whatever directory you launch
from). Ports default to 5000 (API) and 5100 (gateway); check with:

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:5000/api/Queuing/Ping
```

A third-party user still needs to bring the Android side themselves: a rooted
arm64 device with the official JP 1.75 client installed **and its game data
already downloaded**, mitmproxy + the addon, the CA certificate, the
`capture/serverinfo.json` + `capture/notice_index.json` responses, and the
device-side scripts adapted to their game uid. The scripts in `scripts/android/`
and `scripts/start_offline.sh` are working examples from the development device
(uid 10287, `/sdcard/Download/BA-Offline/`), not a universal installer.
Running the server on a PC instead of the phone also requires changing the
iptables redirect target to that PC's IP.

## 1. Shittim Server

```bash
git clone https://github.com/Neoexm/Shittim-Server.git
cd Shittim-Server
git apply /path/to/ba-offline/patches/shittim-server.patch
```

The patch applies cleanly to the commit this project was built against (see the
patch header). Build and run with .NET 10:

```bash
dotnet build Shittim-Server/Shittim-Server.csproj -c Release
DOTNET_ROOT=~/.dotnet ~/.dotnet/dotnet \
  Shittim-Server/bin/Release/net10.0/Shittim-Server.dll
```

The server writes `shittim.sqlite3` (plus WAL files). Confirm it is listening:

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:5000/api/Queuing/Ping
```

See the upstream project for the first-run setup and resource requirements.

## 2. mitmproxy routing addon

```bash
BA_OFFLINE_DIR=/path/to/ba-offline \
mitmdump --mode transparent@0.0.0.0:18080 \
  --set confdir=$HOME/.mitmproxy --set http2=false \
  -s scripts/mitm_addon_offline.py -q
```

The addon expects these captured files (not included in this repository because
they are game CDN responses):

* `capture/serverinfo.json`
* `capture/notice_index.json`

It redirects `prod-game`/`prod-gateway` hosts to the local server and answers
the client-patch hash endpoints with static values matching the local resources.

## 3. Android device

The helper scripts under `scripts/android/` expect the files to be reachable on
the device (for example copied to `/sdcard/Download/BA-Offline/`). They are
written for a rooted device where the game runs as uid `10287`; verify your own
uid with:

```bash
adb shell dumpsys package com.YostarJP.BlueArchive | grep userId=
```

| Script | Function |
| --- | --- |
| `setup_iptables.sh` | Redirect TCP from the game uid to port 18080 (IPv4 + IPv6), excluding loopback |
| `setup_sdk_exempt.sh` | Let the AiriSDK endpoints bypass the redirect |
| `setup_ipv6_block.sh` / `clear_ipv6_block.sh` | Optional IPv6 handling |
| `setup_dns.sh` / `teardown_dns.sh` | DNS override helpers |
| `inject_ca_once.sh` | Bind-mount mitmproxy CA into the game process's namespace via `nsenter` |
| `kill_ba3.sh` | Force-stop the game before injecting the CA |

Typical start sequence:

```bash
# host
./start_offline.sh

# or manually on the device (root shell)
sh setup_iptables.sh
sh setup_sdk_exempt.sh
sh kill_ba3.sh
sh inject_ca_once.sh
```

The Android side configuration is device-specific (uid, package name, CA hash);
the scripts are working examples rather than a universal installer.

## Captures needed locally

The development environment uses these additional local directories:

```
capture/        # CDN metadata responses used by the mitmproxy addon
jp_resources/   # game resource mirror
localserve/     # optional local HTTP mirror on :5099
assetdl/        # downloader scratch space
work/           # scratch / extracted game files
```

They are intentionally excluded by `.gitignore`. You need your own copies or
a fresh setup procedure for your client version.

## Logs and debugging

* `logs/shittim.out` — server stdout, protocol request log
* `servers/shittim/Shittim-Server/bin/Release/net10.0/logs/wire-YYYY-MM-DD.txt`
  — decoded gateway wire dumps
* `logs/mitm_offline.log` — mitmproxy addon routing log
* module logs: `/data/user/0/com.YostarJP.BlueArchive/files/ba_hook.log`
