#!/system/bin/sh
BASE=/data/adb/ba-offline
MODDIR=${0%/*}
LOG=$BASE/logs/action.log
mkdir -p "$BASE/logs"
{
  echo "action $(date)"
  if [ -x "$MODDIR/patch_metadata.sh" ]; then
    "$MODDIR/patch_metadata.sh" "$MODDIR" >> "$BASE/logs/metadata_patch.log" 2>&1
  fi
  "$BASE/ctl" start
  "$BASE/ctl" dashboard
  # Prefer the module WebUI deep link supported by newer KernelSU.
  /system/bin/am start -a android.intent.action.VIEW -d "ksu://webui/ba_offline" >/dev/null 2>&1
  RC=$?
  if [ "$RC" -ne 0 ]; then
    # Fallback: open the Python dashboard in the browser.
    /system/bin/am start -a android.intent.action.VIEW -d "http://127.0.0.1:8787/" >/dev/null 2>&1
    RC=$?
  fi
  echo "open rc=$RC"
} >> "$LOG" 2>&1
exit 0
