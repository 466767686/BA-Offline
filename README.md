<p align="center">
  <img src="docs/assets/icon.svg" alt="Schale GM Toolkit icon" width="128">
</p>

<h1 align="center">Schale GM Toolkit</h1>

<p align="center">
  <b>Blue Archive JP 1.75</b> · standalone offline server · KernelSU module · native LSPosed GM overlay
</p>

<p align="center">
  <a href="https://github.com/466767686/BA-Offline/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/466767686/BA-Offline?style=for-the-badge&color=4a9eff"></a>
  <img alt="License" src="https://img.shields.io/github/license/466767686/BA-Offline?style=for-the-badge&color=22c55e">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%20arm64-3ddc84?style=for-the-badge">
  <img alt="LSPosed" src="https://img.shields.io/badge/LSPosed-native%20ImGui-9b6bff?style=for-the-badge">
  <img alt=".NET" src="https://img.shields.io/badge/server-.NET%2010-512bd4?style=for-the-badge">
</p>

<p align="center">
  <a href="#overview">Overview</a> ·
  <a href="#screenshot">Screenshot</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#build-the-module">Build</a> ·
  <a href="docs/STANDALONE_RUNTIME.md">Standalone Runtime</a> ·
  <a href="docs/SERVER_SETUP.md">Server Setup</a> ·
  <a href="docs/ARCHITECTURE.md">Internals</a>
</p>

> For research and personal offline play only. Not affiliated with NEXON / Yostar.
> This repository contains no official game assets.

---

## Overview

Schale GM Toolkit is a small toolkit for running **Blue Archive JP 1.75** offline
and applying a few battle helpers in-game. It is split into independent parts:

- **LSPosed module** — renders an ImGui overlay inside the game process and
  exposes three hooks: **Zero Cost**, **God Mode** and **Instant Kill**.
- **Private-server integration** — a patch for
  [Shittim-Server](https://github.com/Neoexm/Shittim-Server), a mitmproxy
  routing addon, device-side helper scripts and a JP 1.75 server config template.
- **Standalone Android runtime** — the `/data/adb/ba-offline` chroot stack and
  the `ba_offline` KernelSU/Magisk module with an action button and the
  S.C.H.A.L.E. WebUI dashboard. No PC or DSH app is needed while playing.

The module is self-contained: it can be built and used on its own. The server
patch and scripts are optional extras for people who want the full offline setup.

---

## Screenshot

<p align="center">
  <img src="docs/assets/screenshot-overlay.jpg" alt="Schale GM Toolkit in-game overlay" width="100%">
</p>

<p align="center"><sub>In-game overlay — Zero Cost, Instant Kill, God Mode, hook status and FPS.</sub></p>

---

## Features

| Area | What it does |
| --- | --- |
| **Zero Cost** | Skill cards ignore their COST requirement |
| **God Mode** | Player students never lose HP |
| **Instant Kill** | Enemies drop to 0 HP whenever they take damage |
| **Native overlay** | Independent EGL/GLES2 context; draggable, collapsible and click-through; dark-blue theme with custom toggle cards |
| **Recommended scope** | `xposedscope` metadata pre-selects `com.YostarJP.BlueArchive` in LSPosed Manager |
| **AnimeGamesProxy integration** | When AGP is enabled its injected dialogs are replaced by a matching themed panel with only the five switches needed here |
| **JP 1.75 server patch** | Gateway AES handshake (`ek`), protocol stubs, GPV Excel schema fallback, Grand Assault result-state fix and more |
| **Reproducible build** | One-command build with a pinned ImGui copy; no Gradle project required |
| **Standalone server runtime** | Ubuntu chroot under `/data/adb/ba-offline/rootfs`; Shittim, mitmproxy, local DNS and the dashboard start from a single root `ctl` script |
| **KernelSU module** | `ba_offline` module: boot auto-start, module action button, `system/bin/ba-offline` CLI and v3.0 WebUI dashboard |
| **Dashboard tools** | Per-banner gacha probability and guarantees, automatic banner-time switch, Sensei level control, cafe unlock and one-click story/stage/student collection |
| **Reliability fixes** | Root-cgroup migration avoids the Android cached-app freezer; Google Play/GMS fast-fail removes 40 s black-screen stalls without a proxy |
| **Direct offline bundle** | One flashable module with a clean rootfs, dynamic game-UID detection and a first-boot CA; no PC or source build required |

### AnimeGamesProxy

AnimeGamesProxy is **optional** once the mitmproxy/CA route works. If it stays
enabled, the module detects its dialogs and replaces them with the themed panel:
Enable Proxy, Bypass SSL Verification, Disable Network Check, Disable
NetworkConfig Check, Bypass ACE Detection.

---

## Architecture

```mermaid
flowchart LR
  Game["Blue Archive JP 1.75<br/>(Android)"] -->|SurfaceView / JNI| Mod["Schale GM Toolkit<br/>LSPosed module"]
  Game -->|iptables REDIRECT :18080| Mitm["mitmproxy<br/>mitm_addon_offline.py"]
  Mitm -->|prod-game → :5000| GameSrv["Shittim Server<br/>Game API"]
  Mitm -->|prod-gateway → :5100| GateSrv["Shittim Server<br/>Gateway API"]
  GameSrv --> DB[("shittim.sqlite3")]
  GateSrv --> DB
```

| Layer | Responsibility |
| --- | --- |
| **Injection** | LSPosed loads `dev.schale.gmtoolkit`; after `Activity.onResume` the module adds a transparent `SurfaceView` |
| **Native** | Resolves `libil2cpp.so` symbols in-process, hooks the target methods, renders ImGui on a dedicated EGL thread |
| **Network** | iptables redirects the game UID's TCP traffic to mitmproxy, which forwards game/gateway hosts to localhost and answers CDN metadata requests from captured files |
| **Server** | Shittim-Server (.NET 10 + SQLite), adapted to JP 1.75 by `patches/shittim-server.patch` |

More detail: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

---

## Quick Start

### 1. Install the LSPosed module

1. Download the latest APK from [Releases](https://github.com/466767686/BA-Offline/releases) (or build it below).
2. Install it on the rooted arm64 Android device.
3. Enable **Schale GM Toolkit** in LSPosed Manager; `com.YostarJP.BlueArchive`
   appears as the recommended scope.
4. Force-stop and reopen Blue Archive.

The panel appears in the top-left corner — drag the title bar to move it and use
the arrow to collapse it. Only touches inside the panel are intercepted.

### 2. Start the server (optional)

The server side needs the patched Shittim-Server and the JP 1.75 table bundle.
Follow the step-by-step guide in [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md).

### 3. One-file offline bundle (rooted users)

> New to this? Start with the [Beginner Guide](docs/BEGINNER_GUIDE.md).

The public distribution repository is
**[466767686/BA-Offline](https://github.com/466767686/BA-Offline)**. The easiest
on-device install is its Release asset **`ba_offline-direct-v1.8.zip`**:

1. Download it and flash it in KernelSU Manager (or Magisk Manager).
2. Reboot once. On first boot `service.sh` copies the runtime and extracts the
   clean `rootfs.tar.gz` into `/data/adb/ba-offline/`.
3. The module card now has **▶** (start server) and **< >** (WebUI); the full
   dashboard is at `http://127.0.0.1:8787/`.

Requirements: root manager, Blue Archive **JP 1.75.479435** installed with its
resources downloaded, and ~4 GB free while extracting. The direct bundle ships
a fresh database and a generic AiriSDK mock; it starts a new Shittim account
and does not migrate an existing save or contain any personal account, save
or CA private key.

The module WebUI is a KernelSU-family feature. On Magisk Manager, the action
button is available but the embedded `webroot` may not be shown. For manual /
source setup see [docs/STANDALONE_RUNTIME.md](docs/STANDALONE_RUNTIME.md).

---

## Build the module

Requirements: Linux with `aarch64-linux-gnu-g++`, JDK, Android SDK build-tools
34 / platform android-35, `aapt2` and Python 3.

```bash
cd module
./build.sh
# -> module/dist/SchaleGM-Toolkit-v1.0.14.apk
```

`aapt2` compiles the manifest and resources; `tools/pack_apk.py` assembles the
APK without Gradle. See [module/README.md](module/README.md) for the full
layout, runtime files and internals.

---

## Repository layout

```text
.
├── module/                      # LSPosed module (self-contained build)
│   ├── src/                     # main.cpp, NativeModule.java, manifest + resources
│   ├── stubs/                   # compile-time Xposed API stubs
│   ├── third_party/             # ImGui 1.91.9b, bionic link stubs, GLES/JNI headers
│   ├── tools/pack_apk.py        # aligned APK assembler
│   ├── build.sh                 # one-command build
│   └── README.md
├── patches/
│   ├── shittim-server.patch     # JP 1.75 compatibility patch
│   └── module_dns_changes.patch # experimental module DNS changes
├── server/
│   └── Config.jp175.example.json
├── dashboard/                   # v3.0 S.C.H.A.L.E. dashboard (server + UI)
├── standalone/                  # Android chroot runtime: ctl + device scripts
├── server-module/               # ba_offline KernelSU/Magisk module source
├── scripts/
│   ├── mitm_addon_offline.py
│   ├── offline_dns.py
│   └── android/                 # iptables / CA / DNS helpers
├── docs/
│   ├── ARCHITECTURE.md
│   ├── SERVER_SETUP.md
│   ├── STANDALONE_RUNTIME.md
│   └── assets/                  # icon, banner, screenshot, social preview
├── start_offline.sh
├── stop_offline.sh
├── CHANGELOG.md
├── THIRD_PARTY_NOTICES.md
├── LICENSE
└── .gitignore
```

Game data, local databases, captured CDN responses, CA private keys and the
chroot rootfs stay out of **git** (see `.gitignore`). The one-file Release
bundle carries a clean runtime rootfs, generic mocks and a fresh database; the
source scripts are in `standalone/`, `dashboard/` and `server-module/`.

---

## Runtime files

| File inside the game's private `files/` directory | Purpose |
| --- | --- |
| `ba_cheat_flags` | persisted switches: `0cd=1`, `kill=1`, `god=1` |
| `ba_hook.log` | hook / init diagnostics |
| `ba_il2cpp_disc.txt` | optional il2cpp method dump generated on first launch |
| `ba_gm_ui.log` | AnimeGamesProxy dialog detection diagnostics |

```bash
adb shell "run-as com.YostarJP.BlueArchive cat files/ba_hook.log"
```

---

## Compatibility and limitations

- Verified against **Blue Archive JP 1.75.479435** (metadata v39 / Unity 6000.3);
  other versions may need schema updates.
- The overlay labels are English and use Roboto/DroidSans at 40 px. The device's
  CFF-based `NotoSansCJK-Regular.ttc` is not supported by ImGui's stb_truetype
  atlas builder, so CJK is not used as the primary UI font.
- No damage multiplier is included: `DamageCalculator.CalcDamagePower` is shared
  by both teams, so it would also make enemy attacks lethal.
- The JP 1.75 table bundle (`ExcelDB.db`, `Excel.zip`, ...) and Android captures
  are not redistributed in this repository.
- Server-side account linking can be configured through the optional
  `SHITTIM_JP_*` environment variables described in [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md).

---

## Contributors

- [@466767686](https://github.com/466767686) — project owner and maintainer
- **DeepSeek AI assistant** — implementation, reverse engineering, documentation and release engineering

---

## Credits

- [Shittim-Server](https://github.com/Neoexm/Shittim-Server) — private-server core and protocol implementation
- [Dear ImGui](https://github.com/ocornut/imgui) — 1.91.9b (MIT)
- [LSPosed](https://github.com/LSPosed/LSPosed) — injection framework

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for details.

---

## License

Project-authored code is released under the [MIT License](LICENSE).
Blue Archive names, assets and trademarks belong to NEXON / Yostar.
