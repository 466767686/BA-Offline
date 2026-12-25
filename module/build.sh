#!/usr/bin/env bash
# Schale GM Toolkit — build the LSPosed module APK.
#
# Requirements:
#   * JDK (javac + java), Android SDK build-tools 34/35 (d8, apksigner)
#   * Android platform android-35 android.jar
#   * aapt2 (system aapt2, or Android SDK build-tools aapt2)
#   * an aarch64 cross compiler (aarch64-linux-gnu-g++) with static libstdc++
#   * python3
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}}"
BT_VER="${BUILD_TOOLS_VERSION:-34.0.0}"
BT="$SDK/build-tools/$BT_VER"
ANDROID_JAR="${ANDROID_JAR:-$SDK/platforms/android-35/android.jar}"
D8_JAR="${D8_JAR:-$BT/lib/d8.jar}"
APKSIGNER="${APKSIGNER:-$BT/apksigner}"
KEYTOOL="${KEYTOOL:-keytool}"
CXX="${CXX:-aarch64-linux-gnu-g++}"
JAVAC="${JAVAC:-javac}"
JAVA="${JAVA:-java}"
PY="${PYTHON:-python3}"
if [ -z "${AAPT2:-}" ]; then
  if command -v aapt2 >/dev/null 2>&1; then AAPT2="$(command -v aapt2)"; else AAPT2="$BT/aapt2"; fi
fi

PKG="dev.schale.gmtoolkit"
LABEL="Schale GM Toolkit"
DESC="In-game GM overlay for Blue Archive (JP)"
VERSION="1.0.14"
OUT="$ROOT/build"
DIST="$ROOT/dist"

mkdir -p "$OUT/stub_classes" "$OUT/classes" "$OUT/dex" "$DIST"

echo "[1/5] manifest + resources"
VCODE="$(printf '%s' "$VERSION" | tr -cd '0-9')"
"$AAPT2" compile --dir "$ROOT/src/res" -o "$OUT/res.zip"
"$AAPT2" link -I "$ANDROID_JAR" \
  --manifest "$ROOT/src/AndroidManifest.xml" \
  --version-code "$VCODE" --version-name "$VERSION" \
  -o "$OUT/base.apk" "$OUT/res.zip"
echo "[2/5] java"
"$JAVAC" -source 8 -target 8 -parameters -encoding UTF-8 -Xlint:-options -d "$OUT/stub_classes" \
  $(find "$ROOT/stubs" -name '*.java')
"$JAVAC" -source 8 -target 8 -parameters -encoding UTF-8 -Xlint:-options \
  -cp "$OUT/stub_classes:$ANDROID_JAR" -d "$OUT/classes" \
  $(find "$ROOT/src/java" -name '*.java')

echo "[3/5] dex"
"$JAVA" -cp "$D8_JAR" com.android.tools.r8.D8 --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')

echo "[4/5] native"
IMG="$ROOT/third_party/imgui"
"$CXX" -shared -fPIC -O2 -nostdlib -fno-exceptions -fno-rtti \
  -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 \
  -DIMGUI_IMPL_OPENGL_ES2 -DIMGUI_IMPL_OPENGL_LOADER_CUSTOM \
  -I"$IMG" -I"$IMG/backends" -I"$ROOT/third_party/include" \
  "$ROOT/src/main.cpp" \
  "$IMG/imgui.cpp" "$IMG/imgui_draw.cpp" "$IMG/imgui_tables.cpp" "$IMG/imgui_widgets.cpp" \
  "$IMG/backends/imgui_impl_opengl3.cpp" \
  -L"$ROOT/third_party/bionic" \
  -Wl,-Bstatic -lstdc++ -lgcc -Wl,-Bdynamic \
  -Wl,--no-as-needed -lGLESv2 -lEGL -landroid -lc -lm -ldl -lpthread \
  -Wl,--allow-shlib-undefined -o "$OUT/libba_mod.so"

echo "[5/5] package + sign"
"$PY" "$ROOT/tools/pack_apk.py" \
  --res-apk "$OUT/base.apk" \
  --dex "$OUT/dex/classes.dex" --lib "$OUT/libba_mod.so" \
  --xposed-init "$ROOT/src/xposed_init" --native-init "$ROOT/src/native_init" \
  --out "$OUT/schalegm-unsigned.apk"

KS="$ROOT/keys/debug.keystore"
if [ ! -f "$KS" ]; then
  "$KEYTOOL" -genkeypair -keystore "$KS" -storepass android -keypass android \
    -alias gmtoolkit -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Schale GM Toolkit,O=OpenSource,C=US" >/dev/null 2>&1
fi
APK="$DIST/SchaleGM-Toolkit-v$VERSION.apk"
"$APKSIGNER" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
  --min-sdk-version 26 --out "$APK" "$OUT/schalegm-unsigned.apk" >/dev/null 2>&1
echo "built: $APK"
