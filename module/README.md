# Schale GM Toolkit · LSPosed Module

An in-game GM overlay for **Blue Archive (JP)** built as a native LSPosed module.
It renders an ImGui panel on top of the game via a transparent `SurfaceView`,
and applies its battle helpers by hooking il2cpp methods inside the game process.

> Fan-made and for private/local play only. Not affiliated with NEXON / Yostar.

## Features

| Switch | What it does | Implementation |
| --- | --- | --- |
| Zero Cost | Skill cards ignore their COST requirement | Hook `SkillCardService.IsCostEnough`, `IsMinCostEnough`, `IsCostEnoughIncludeUseReadySkill` (always true) and `GetSkillTotalCost`, `GetSkillMinCost`, `GetExtraCostValue` (return 0) |
| God Mode | Player students never lose HP | Hook `BattleEntity.AddHitPoint` / `SetHitPoint` / `set_HitPoint`, revert negative HP changes for `TacticEntityType == 1` (Student) |
| Instant Kill | Enemies drop to 0 HP whenever they receive damage | Same hook, set HP to 0 for non-student entities |

There is intentionally **no damage multiplier**: `DamageCalculator.CalcDamagePower`
is shared by both teams, so a multiplier would also make enemy attacks lethal.
(The method is still hooked for diagnostics only; it returns the original value.)

Runtime state is stored in the game's private files directory:

| Path | Purpose |
| --- | --- |
| `/data/user/0/com.YostarJP.BlueArchive/files/ba_cheat_flags` | persisted switch state (`0cd=1`, `kill=1`, `god=1`) |
| `/data/user/0/com.YostarJP.BlueArchive/files/ba_hook.log` | hook/init diagnostics |
| `/data/user/0/com.YostarJP.BlueArchive/files/ba_il2cpp_disc.txt` | optional il2cpp class/method dump created on first launch |

## How it works

The hook/Java/native core is the proven 1.0.0 implementation, rebranded to
`dev.schale.gmtoolkit`; v1.0.3 added the themed overlay, v1.0.4 added the
AnimeGamesProxy dialog hook, and v1.0.5 made that panel English, and v1.0.6 added a recommended LSPosed scope and v1.0.7/1.0.8 added the launcher icon. Fonts and the
GL backend stay on the original paths to avoid the v1.0.1 compatibility issues.

* `src/java/dev/schale/gmtoolkit/NativeModule.java` — legacy Xposed API entry point.
  It loads `libba_mod.so` in `com.YostarJP.BlueArchive`, hooks `Activity.onResume`,
  and attaches a transparent `SurfaceView` to the decorated Activity.
* `src/main.cpp` — native side:
  * finds `libil2cpp.so` from `/proc/self/maps`, resolves its exported il2cpp API
    (symbol table is parsed in-process, so no `dlsym`/PLT dependency),
  * waits until the game is resumed, then resolves and hooks the target methods,
  * owns an independent EGL/OpenGL ES 2 context for the ImGui overlay.
* The overlay forwards touches only while the pointer is inside the panel;
  everything else falls through to the game.

The overlay uses ImGui 1.91.9b with a custom dark-blue theme, rounded cards,
animated-looking toggle switches, a status row (il2cpp/hooks/FPS) and a
"DISABLE ALL" button. Fonts stay on the 40 px Roboto/DroidSans path
(`NotoSansCJK` is only a fallback): the device's `NotoSansCJK-Regular.ttc` is
CFF-based and is rejected by ImGui's stb_truetype atlas builder, which caused
the v1.0.1 crash. UI labels are therefore English for now.

## Layout

```
module/
├── build.sh                  # one-command build (manifest → javac → d8 → native → APK)
├── src/
│   ├── main.cpp              # native hooks + ImGui overlay
│   ├── xposed_init           # LSPosed / Xposed entry class
│   ├── native_init
│   ├── AndroidManifest.xml   # xposedmodule/xposeddescription/xposedscope metadata
│   ├── res/                  # xposedscope array + launcher icon mipmaps
│   └── java/dev/schale/gmtoolkit/NativeModule.java
├── stubs/                    # compile-time Xposed API stubs (not packaged)
├── third_party/
│   ├── imgui/                # ImGui 1.91.9b (MIT), trimmed to the needed files
│   ├── bionic/               # link-time Android stub libraries
│   └── include/              # jni.h + GLES2/KHR headers
└── tools/
    └── pack_apk.py           # aligned APK assembly without Gradle
```

## Build

Tested on an arm64 Linux host with an `aarch64-linux-gnu-g++` cross toolchain,
OpenJDK, Android SDK build-tools 34 / platform android-35, and `aapt2` (the
system `aapt2` or the SDK build-tools one). `aapt2` compiles the manifest and
`xposedscope` resource; `tools/pack_apk.py` assembles the final APK without
Gradle.

```bash
cd module
./build.sh
# -> dist/SchaleGM-Toolkit-v1.0.14.apk
```

Environment overrides: `ANDROID_SDK_ROOT`, `BUILD_TOOLS_VERSION`, `ANDROID_JAR`,
`AAPT2`, `D8_JAR`, `APKSIGNER`, `CXX`, `JAVAC`, `JAVA`, `PYTHON`.

The build script generates a local debug keystore at `keys/debug.keystore`
(git-ignored). Reuse that file for future builds if you want to upgrade the
module in place. For publishing your own builds, replace it with your own key.

## Install

1. Install `dist/SchaleGM-Toolkit-v1.0.14.apk` on the rooted Android device.
2. In LSPosed Manager enable **Schale GM Toolkit** and tick
   `com.YostarJP.BlueArchive` in its scope.
3. Force-stop and restart Blue Archive. The panel appears at the top-left;
   drag the title bar to move it or click the arrow to collapse it.

The APK identifies itself as `dev.schale.gmtoolkit` with a distinct label, so it
can be installed beside the older private test build (`com.local.bamodmod222`).
Disable/uninstall the old module to avoid loading two overlays.

The manifest declares `xposedscope` (a `string-array` resource containing
`com.YostarJP.BlueArchive`), so LSPosed Manager lists Blue Archive as the
recommended scope for this module, like other Xposed modules.

## License

The module source in this directory is MIT-licensed (see the repository
`LICENSE`). ImGui is MIT (its license is bundled under `third_party/imgui`).
LSPosed API stubs are provided for compilation only.
