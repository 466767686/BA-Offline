# Architecture

This document describes how the LSPosed module and the local server side fit
together. Everything here was verified against Blue Archive **JP 1.75.479435**
(Unity 6000.3, il2cpp metadata v39) on an arm64 Android 15 device.

## High-level flow

```mermaid
sequenceDiagram
    participant U as User
    participant G as Blue Archive (JP 1.75)
    participant M as Schale GM Module
    participant P as mitmproxy (:18080)
    participant S as Shittim Server (:5000 / :5100)
    U->>G: launch game
    G->>M: LSPosed injects dev.schale.gmtoolkit
    M->>G: hook Activity.onResume, attach SurfaceView
    G->>P: HTTPS (iptables REDIRECT for game uid)
    P->>S: prod-game / prod-gateway → localhost
    S-->>P: protocol responses
    P-->>G: response
    M-->>U: ImGui GM overlay
    U->>M: toggle Zero Cost / God / Instant Kill
    M->>G: il2cpp hooks alter battle logic
```

## Native module

### Lifecycle

1. `NativeInit` (legacy Xposed native API) is exported from `libba_mod.so`.
   LSPosed resolves the name from `assets/native_init`.
2. `init_thread` polls `/proc/self/maps` for `libil2cpp.so` and waits for
   `Activity.onResume` (`g_resumed` set by `nativeOnResume`) plus a short grace
   period before resolving il2cpp symbols. Resolving `il2cpp_domain_get` before
   Unity finishes initializing crashed the game in earlier test builds, so the
   delay is deliberate; on failure the thread retries after `sleep(8)`.
3. `bind_il2cpp()` parses the ELF dynamic symbol table of `libil2cpp.so` in
   process (no `dlsym`, no PLT resolution) and grabs the handful of il2cpp API
   functions the module needs.
4. `install_hooks()` resolves:
   * `MX.Logic.Services.SkillCardService`: cost-query methods;
   * `MX.Logic.BattleEntities.BattleEntity`: `AddHitPoint`, `SetHitPoint`,
     `set_HitPoint` (and reads `get_HitPoint`, `get_TacticEntityType`,
     `get_SquadType` directly through the method pointers).
5. `refresh_flags()` loads the persisted switches from
   `/data/user/0/com.YostarJP.BlueArchive/files/ba_cheat_flags`.

### Battle hooks

| Target | Behaviour |
| --- | --- |
| `SkillCardService.IsCostEnough` / `IsMinCostEnough` / `IsCostEnoughIncludeUseReadySkill` | return `true` when `0cd` is on |
| `SkillCardService.GetSkillTotalCost` / `GetSkillMinCost` / `GetExtraCostValue` | return `0` when `0cd` is on |
| `BattleEntity.AddHitPoint(delta)` | Student (`TacticEntityType == 1`) with `god`: ignore negative delta; non-student with `kill`: force HP to 0 on negative delta |
| `BattleEntity.SetHitPoint` / `set_HitPoint` | same policy for direct setters |
| `DamageCalculator.CalcDamagePower` | diagnostic hook; returns the original value (no multiplier) |

There is no `DamageCalculator` hook anymore: `CalcDamagePower` is used for both
sides, so a global multiplier also boosted enemy damage and was removed.

### Overlay

* Java (`NativeModule.java`) attaches a full-screen transparent `SurfaceView`
  with `setZOrderOnTop(true)` to the Activity's decor view on every resume.
* A dedicated thread owns an EGL context and renders the ImGui panel with
  OpenGL ES 2 (`#version 100`).
* Touch events are forwarded to native via `nativeTouch(action, x, y)`.
  `ACTION_DOWN` inside the panel captures the pointer, `MOVE`/`UP` keep the
  capture, and everything outside the panel is passed back to the game.
* The panel has a custom dark-blue theme (`gm_apply_theme`), card rows with
  hand-drawn toggle switches (`gm_toggle_card`), a status line (il2cpp / hook
  count / FPS), a "DISABLE ALL" button and a collapsible title bar.
* The Java entry also hooks `Dialog.show` and replaces AnimeGamesProxy's
  injected dialogs (detected by their labels) with an English dark-blue panel
  exposing only the proxy, SSL, network-check, NetworkConfig and ACE switches.
  It reads/writes the game's `ModuleConfig` SharedPreferences and writes
  diagnostics to `files/ba_gm_ui.log`.
* Fonts stay on the 40 px Roboto/DroidSans path; `NotoSansCJK` is only a
  fallback. The device's CFF-based `NotoSansCJK-Regular.ttc` is rejected by
  ImGui's stb_truetype atlas builder (this caused the v1.0.1 crash), so UI
  labels are English and CJK is not used as a primary font.

### Runtime files

| File | Notes |
| --- | --- |
| `files/ba_cheat_flags` | `0cd=0/1`, `kill=0/1`, `god=0/1` |
| `files/ba_hook.log` | append-only diagnostics; capped HP debug lines |
| `files/ba_il2cpp_disc.txt` | generated once when missing; used as a method-name reference while porting to new game versions |

## Server side

The private server is [Shittim-Server](https://github.com/Neoexm/Shittim-Server)
(.NET 10 / ASP.NET Core / EF Core + SQLite). This repository does not vendor it;
the local modifications are in [`patches/shittim-server.patch`](../patches/shittim-server.patch).

Main areas touched by the patch:

* **JP gateway crypto** — the JP 1.75 client sends its per-session AES key/IV
  RSA-OAEP encrypted in a separate multipart field named `ek`, and the first
  request uses that pair. `GatewayController` now loads `ek` and decrypts the
  handshake payload with it.
* **Protocol compatibility** — adds protocol IDs and DTOs introduced by 1.75
  (`Echelon_BatchSave/Suggestion`, `TacticalRelay_*`, `CharacterAdaptation_*`,
  `VoiceMail_*`, welcome campaign and SNS ids) plus minimal handlers so the
  client is not kicked with "unknown protocol".
* **Grand Assault (EliminateRaid)** —
  * `ClientExcelSchema` has a fallback field ordering for
    `EliminateRaidStageExcel`, because metadata v39 is newer than the realign
    parser and the client has an extra `ExtraRoomLifeTime` column; without it
    every row was skipped and the lobby had no boss/difficulty data.
  * `EliminateRaidManager.FinishBattle` clears `PlayingRaidDB`,
    `ParticipateCharacterServerIds` and the active `RaidBattle` after a
    **non-cleared / practice** `EndBattle` (Boss HP is preserved so a retry can
    continue).
  * `GetUpdatedLobby` self-heals stale `PlayingRaidDB` when a pending battle
    summary already exists — this fixes the "now loading" loop caused by
    repeatedly polling `EliminateRaid_Lobby`.
* **Robustness** — optional AI client init failure no longer blocks startup;
  small handler guards for protocol compatibility.

See [SERVER_SETUP.md](SERVER_SETUP.md) for build/run and device-side scripts.

## Standalone Android runtime

On-device, the same server and proxy run inside an Ubuntu chroot at
`/data/adb/ba-offline/rootfs`. A root host script, `ctl`, prepares the device
and starts the chroot services: Shittim (:5000/:5100), mitmproxy (:18080 and
:18081), the local resource mirror (:5099), split-horizon DNS (:5353) and the
S.C.H.A.L.E. dashboard (:8787).

Two reliability layers sit outside the game:

* **Cgroup escape** — `ctl` moves itself and its children to the root cgroup so
  Android's cached-app freezer cannot freeze the server when the KernelSU
  manager is cached.
* **Google fast-fail** — Play Store (10123) and GMS (10138) traffic is rejected
  immediately until a VPN with an actual Google route is available. This avoids
  the 40-second `play.googleapis.com` timeout that appeared as long black
  screens during client transitions.

The boot/action/WebUI layer is the `ba_offline` module in `server-module/`;
the host and device scripts are in `standalone/`; the UI is in `dashboard/`.
Detailed setup and troubleshooting are in
[STANDALONE_RUNTIME.md](STANDALONE_RUNTIME.md).
