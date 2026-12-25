# Third-party notices

This repository contains or links against the following third-party components:

- **Dear ImGui 1.91.9b** — MIT License. The license text is bundled at
  `module/third_party/imgui/LICENSE.txt`. Files are trimmed to the backends
  needed by the module.
- **LSPosed / Xposed API** — this repository only carries minimal compile-time
  Java stubs under `module/stubs/` (interface/method signatures). LSPosed itself
  is a separate project under its own license and is not redistributed here.
- **Shittim-Server** — the private-server code is an upstream project
  (https://github.com/Neoexm/Shittim-Server) under its own license; this
  repository only distributes a patch against it.
- **Android link-time stubs** — `module/third_party/bionic/*.so` are minimal
  ELF stub libraries used solely for linking the module on a Linux host; they
  are not the Android system libraries.
- **GLES2/KHR and JNI headers** — `module/third_party/include/` contains the
  standard Khronos/OpenJDK headers needed for compilation.

Blue Archive is a trademark of NEXON / Yostar. No official game assets are
included in this repository.
