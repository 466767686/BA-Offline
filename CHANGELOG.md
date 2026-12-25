# Changelog

All notable changes to this project are documented here. This project follows
[Semantic Versioning](https://semver.org/).

## v1.1.3 — 2026-12-26

- **New Gacha Studio dashboard tab**:
  - per-banner custom featured/UP students;
  - custom 3★ / 2★ / 1★ pools;
  - per-banner 3★/2★/1★ rates and UP share;
  - optional first-pull guaranteed character and 10-pull 3★ guarantee;
  - banner search and character search;
  - configuration saved to `gacha_config.json` and applied on the next pull.
- Direct bundle refreshed to `ba_offline-direct-v1.6.zip`; the module v1.6
  carries a small `rootfs_update/` overlay so server/dashboard changes no
  longer require rebuilding the 2.4 GB rootfs.
- Existing v1.5 users can update with the plain module v1.6 (no rootfs
  redownload) or flash the direct v1.6 bundle.

## v1.1.2 — 2026-12-26

- **Fix fresh-install login after AiriSDK succeeds**: the client's
  `global-metadata.dat` still contains the official Nexon gateway RSA key, so
  the server cannot decode its first gateway handshake and the client shows
  "データを取得できませんでした". The v1.5 module now bundles the 1.75.479435
  patched metadata and installs it into the game's external IL2CPP metadata
  path at boot/action time (version- and hash-guarded).
- Direct bundle refreshed to `ba_offline-direct-v1.5.zip` (module v1.5).
- v1.4 users can flash v1.5 without clearing the rootfs/account; the runtime
  and metadata patch are synced on boot.
- The metadata payload is not committed to git; it is shipped in the release
  module/support assets.

## v1.1.1 — 2026-12-26

- **Fix first-boot CA race (100404 / certificate unknown)**: `ctl start` now
  refreshes the CA on the "already running" path as well as the cold-start
  path, and waits for mitmproxy's CA to appear before installing it. The first
  game launch no longer uses the stale public CA shipped in the runtime.
- Direct bundle refreshed to `ba_offline-direct-v1.4.zip` (module v1.4).
- If a first launch already hit 100404 with an older bundle, run the updated
  `ctl start` (or blink/refresh the module) and restart the game; the CA is
  regenerated and installed automatically.

## v1.1.0 — 2026-12-26

### Added
- **One-file direct bundle**: `ba_offline-direct-v1.3.zip` contains the
  KernelSU/Magisk module, `runtime/ctl` + `runtime/device/`, and a clean
  `rootfs.tar.gz` (~2.4 GB extracted). First boot copies the runtime, extracts
  the rootfs, then starts the stack. Existing runtime/rootfs is never overwritten.
- Generic AiriSDK mock and fresh database support for new users; no personal
  email, token, account row, CA private key or save is included.
- Dynamic game UID detection in device scripts (`stat` of the game data dir)
  and dynamic Play Store/GMS UID detection in `gms_fastfail.sh`.
- `server-module/build_direct.sh` to rebuild the direct bundle from a clean
  rootfs archive.

### Changed
- `ctl start` re-reads the mitmproxy CA after services start, so a fresh rootfs
  with no `.mitmproxy` gets a newly generated CA installed correctly.
- `server-module` bumped to v1.3 (versionCode 4).
- Clean runtime trims unused Python/CUDA/toolchain packages and .NET SDKs;
  rootfs archive is about 1 GB compressed.

## v1.0.14 — 2026-12-25

### Added
- **Standalone Android runtime**: `/data/adb/ba-offline/ctl`, a chroot service
  layout, and `start_services.sh` / `stop_services.sh` that let the phone run
  the local Shittim/mitmproxy/DNS/dashboard stack without a PC or the DSH app.
- `server-module/` (`ba_offline` v1.2): KernelSU/Magisk module with boot
  auto-start, module action button, `system/bin/ba-offline` CLI and a
  `webroot` module WebUI.
- **S.C.H.A.L.E. dashboard v3.0** (`dashboard/`): themed full dashboard with
  assets, game overview/GM actions, service controls and embedded WebUI.
- Device helpers for the standalone runtime: split-horizon `offline_dns.py`,
  AiriSDK mock routing on port 18081, hosts/iptables/CA installers, CA
  re-injection watcher, local DNS relay and IPv6 blocking.
- `device/gms_fastfail.sh`: when no working VPN/Google route exists, Play
  Store/GMS traffic is rejected immediately instead of waiting 40 seconds on
  `play.googleapis.com`, removing long black-screen stalls on screen changes.

### Changed
- `ctl` moves itself and its child services to the root cgroup before starting
  them. This prevents Android's cached-app freezer from freezing the server
  while the KernelSU manager is cached (`dotnet` stuck in `do_freezer_trap`).
- Standalone services keep `127.0.0.1`-only bindings and independent logs;
  the dashboard is served on port 8787 and the module WebUI embeds it.
- LSPosed build version bumped to 1.0.14.
- Server setup documentation now points to the standalone runtime and documents
  its prerequisite 15 GB rootfs.

### Security
- Standalone repository files contain only the public mitmproxy CA certificate
  and device scripts. The CA private key, game database, captures and the
  rootfs (including `.mitmproxy` keys) stay out of git.

## v1.0.10 — 2026-12-22

### Added
- Native LSPosed module with an in-game ImGui overlay and three il2cpp-backed
  battle helpers: Zero Cost, God Mode and Instant Kill.
- Themed overlay with custom toggle cards, hook/FPS status row, collapsible
  title bar and persistent switch state.
- Optional AnimeGamesProxy integration: its injected dialogs are detected and
  replaced with a focused five-switch proxy panel.
- `xposedscope` recommended scope for `com.YostarJP.BlueArchive`.
- Shittim-Server JP 1.75 compatibility patch: gateway AES handshake (`ek`),
  protocol stubs, EliminateRaid schema fallback and Grand Assault result-state
  fix.
- JP 1.75 server config template, mitmproxy routing addon, Android helper
  scripts and setup documentation.

### Changed
- The build pipeline compiles the manifest and resources with aapt2 and packs
  every compiled resource entry into the APK.
- JP account-linking emulation is configured through optional `SHITTIM_JP_*`
  environment variables instead of account-specific values in the patch.

### Fixed
- Grand Assault practice / non-cleared battles no longer leave a stale
  `PlayingRaidDB`, which caused the client to loop on `EliminateRaid_Lobby`.
- `EliminateRaidStageExcel` schema drift in JP 1.75 (extra
  `ExtraRoomLifeTime` field) no longer results in an empty Grand Assault lobby.

### Security
- Removed hard-coded account identifiers and encrypted UIDs from the public
  server patch; deployment-specific linking values are supplied via environment
  variables.
