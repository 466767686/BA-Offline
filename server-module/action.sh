#!/system/bin/sh
BASE=/data/adb/ba-offline
LOG=$BASE/logs/action.log
mkdir -p "$BASE/logs"
{
  echo "action $(date)"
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
