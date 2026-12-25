# BA Offline Server — KernelSU / Magisk module

A module for the standalone Blue Archive offline stack. It starts the server on
boot and exposes an action button and (on KernelSU-family managers) a module
WebUI dashboard.

## Direct bundle (recommended)

The release asset `ba_offline-direct-v1.5.zip` contains the module **and** a
clean runtime payload:

```text
module files (module.prop / action.sh / service.sh / webroot / system/bin)
runtime/ctl + runtime/device/   # host control and device scripts
rootfs.tar.gz                  # clean Ubuntu + .NET + Python/mitmproxy + Shittim
```

On first boot `service.sh`:

1. copies `runtime/` to `/data/adb/ba-offline/` when `ctl` is absent;
2. extracts `rootfs.tar.gz` to `/data/adb/ba-offline/rootfs/` when absent;
3. starts the stack with `ctl start`.

An existing runtime/rootfs is never overwritten. The module is ~1 GB because of
the compressed runtime; the extracted rootfs is about 2.4 GB.

## Plain module

If the runtime is already on the device, install the smaller module asset and
keep the existing `/data/adb/ba-offline` directory. The repository also has
`standalone/` and `dashboard/` for manual deployment.

## Contents

```text
module.prop
action.sh              # module card ▶ action
service.sh             # first-install extraction + boot start
uninstall.sh           # stops local services on uninstall
webroot/index.html     # module WebUI (v3.0 S.C.H.A.L.E. dashboard)
system/bin/ba-offline  # CLI wrapper for ctl
```

## Requirements

- Root manager (KernelSU-family recommended; Magisk can run the action/boot
  parts, but the `< >` WebUI is a KernelSU-family feature).
- Blue Archive JP **1.75.479435** with its resources downloaded.
- At least ~4 GB free for rootfs extraction plus the module ZIP.
- The game UID is detected dynamically (the scripts no longer require 10287).

The clean runtime uses a fresh database and a generic AiriSDK mock; it starts
a new Shittim account. No personal account data, CA private key, or existing save
is bundled.

```bash
su -c /data/adb/ba-offline/ctl status
```
