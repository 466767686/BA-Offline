#!/system/bin/sh
# Copy the private server's gateway public key into the installed client's
# external IL2CPP metadata. The client otherwise uses the official Nexon key
# and the server cannot decode its gateway handshake.
# Usage: patch_metadata.sh <module_dir>
MODDIR=${1:-${0%/*}}
PKG=com.YostarJP.BlueArchive
SRC="$MODDIR/metadata/global-metadata.dat"
META=/sdcard/Android/data/$PKG/files/il2cpp/Metadata/global-metadata.dat
LOG=/data/adb/ba-offline/logs/metadata_patch.log
ORIG=74c73f84d157994b4dc9326cd118d50af1626fd45c7a6677746426441b734ea2
PATCHED=d6a1f2e021aa32816067486bf2935994c4cf14b11ca2d72af3f8cadab9a23ac8
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

[ -f "$SRC" ] || { log "patch source missing"; exit 0; }
if [ -n "$(pidof $PKG 2>/dev/null)" ]; then
  log "game running; skip metadata patch"
  exit 0
fi
VER=$(dumpsys package $PKG 2>/dev/null | sed -n 's/.*versionName=//p' | head -n 1)
if [ "$VER" != "1.75.479435" ]; then
  log "unsupported game version '$VER'; skip metadata patch"
  exit 0
fi
if [ -f "$META" ]; then
  H=$(sha256sum "$META" 2>/dev/null | awk '{print $1}')
  if [ "$H" = "$PATCHED" ]; then
    log "client metadata already patched"
    exit 0
  fi
  if [ "$H" != "$ORIG" ]; then
    log "unknown client metadata hash '$H'; skip"
    exit 0
  fi
  cat "$SRC" > "$META" || { log "write failed"; exit 1; }
  log "patched existing client metadata"
else
  # A typical first install has launched the game once to download resources,
  # so the external files directory exists. Do not create unrelated storage if
  # the game has never run.
  [ -d "/sdcard/Android/data/$PKG/files" ] || { log "game external files missing; launch game once and reboot"; exit 0; }
  mkdir -p "$(dirname "$META")" || { log "mkdir failed"; exit 1; }
  cat "$SRC" > "$META" || { log "write new metadata failed"; exit 1; }
  REF=$(stat -c '%u:%g' "/sdcard/Android/data/$PKG/files" 2>/dev/null)
  [ -n "$REF" ] && chown "$REF" "$META" 2>/dev/null
  chmod 660 "$META" 2>/dev/null
  log "created patched client metadata"
fi
