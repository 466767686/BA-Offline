#!/system/bin/sh
# Boot service. Handles both a plain module (runtime installed separately) and
# the direct bundle, which carries runtime/ and rootfs.tar.gz inside the module.
MODDIR=${0%/*}
BASE=/data/adb/ba-offline
LOGS=$BASE/logs
mkdir -p "$LOGS"

# Sync ctl/device scripts from the bundled runtime payload on every boot.
# Always updating is important for upgrades: a newer module may carry a ctl
# fix while an older /data/adb/ba-offline/ctl already exists. The rootfs and
# data are left untouched.
if [ -f "$MODDIR/runtime/ctl" ]; then
  mkdir -p "$BASE"
  cp -a "$MODDIR/runtime/." "$BASE/" >> "$LOGS/install.log" 2>&1
  chmod 755 "$BASE/ctl" "$BASE/device/"*.sh "$BASE/device/dnsrelay" 2>/dev/null
  echo "$(date) runtime synced from module" >> "$LOGS/install.log"
fi

# First install: extract the bundled clean rootfs. Skip when the device already
# has a working rootfs (a normal/migrated install).
NEED_ROOTFS=1
if [ -f "$BASE/rootfs/.rootfs_ok" ]; then NEED_ROOTFS=0; fi
if [ -f "$BASE/rootfs/root/workspace/ba-offline/servers/shittim/Shittim-Server/bin/Release/net10.0/Shittim-Server.dll" ]; then NEED_ROOTFS=0; fi
if [ "$NEED_ROOTFS" = 1 ] && [ -f "$MODDIR/rootfs.tar.gz" ]; then
  mkdir -p "$BASE/rootfs"
  echo "$(date) extracting rootfs" >> "$LOGS/rootfs_extract.log"
  gzip -dc "$MODDIR/rootfs.tar.gz" | tar -C "$BASE/rootfs" -xf - >> "$LOGS/rootfs_extract.log" 2>&1
  if [ -f "$BASE/rootfs/root/workspace/ba-offline/servers/shittim/Shittim-Server/bin/Release/net10.0/Shittim-Server.dll" ]; then
    touch "$BASE/rootfs/.rootfs_ok"
    echo "$(date) rootfs ready" >> "$LOGS/rootfs_extract.log"
  else
    echo "$(date) rootfs extraction FAILED" >> "$LOGS/rootfs_extract.log"
    exit 0
  fi
fi

# Apply the small server/dashboard overlay after the rootfs exists. This lets
# the module carry server feature updates without re-shipping the 2.4 GB rootfs.
if [ -d "$MODDIR/rootfs_update" ] && [ -d "$BASE/rootfs/root/workspace/ba-offline" ]; then
  cp -a "$MODDIR/rootfs_update/." "$BASE/rootfs/" >> "$LOGS/install.log" 2>&1
  echo "$(date) rootfs update synced from module" >> "$LOGS/install.log"
fi

i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 180 ]; do sleep 2; i=$((i+1)); done
sleep 5
i=0
while [ -z "$(pidof zygote64)" ] && [ "$i" -lt 60 ]; do sleep 2; i=$((i+1)); done
# Run through sh: some module installers do not preserve the executable bit,
# which made fresh installs skip the metadata patch (gateway decode failures).
if [ -f "$MODDIR/patch_metadata.sh" ]; then
  sh "$MODDIR/patch_metadata.sh" "$MODDIR" >> "$LOGS/metadata_patch.log" 2>&1
fi
[ -x "$BASE/ctl" ] || exit 0
"$BASE/ctl" start >> "$LOGS/boot.log" 2>&1
