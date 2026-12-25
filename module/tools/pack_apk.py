#!/usr/bin/env python3
"""Assemble the LSPosed module APK without Gradle.

The manifest/resources are precompiled by aapt2. The native library is stored
uncompressed and 4096-byte aligned so Android can map it directly; resources.arsc
is stored uncompressed; other entries use raw deflate.
"""
import argparse
import os
import struct
import zipfile
import zlib


def raw_deflate(data):
    co = zlib.compressobj(6, zlib.DEFLATED, -15)
    return co.compress(data) + co.flush()


def build_aligned_apk(entries, out):
    locals_, central, offset = [], [], 0
    for name, data, compress, align in entries:
        extra = b""
        if align:
            align_to = 4096 if align is True else int(align)
            while (offset + 30 + len(name) + 4 + len(extra)) % align_to != 0:
                extra += b"\x00"
            if extra:
                extra = struct.pack("<HH", 0x0000, len(extra)) + extra
        method = 0 if (compress == 0 or align) else 8
        crc = zipfile.crc32(data)
        comp = data if method == 0 else raw_deflate(data)
        lh = struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, 0, method, 0, 0,
                         crc, len(comp), len(data), len(name), len(extra))
        lh += name.encode() + extra + comp
        locals_.append(lh)
        ch = struct.pack("<IHHHHHHIIIHHHHHII", 0x02014B50, 20, 20, 0, method, 0, 0,
                         crc, len(comp), len(data), len(name), len(extra),
                         0, 0, 0, 0, offset)
        ch += name.encode() + extra
        central.append(ch)
        offset += len(lh)
    cd = b"".join(central)
    eocd = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(entries), len(entries),
                       len(cd), offset, 0)
    open(out, "wb").write(b"".join(locals_) + cd + eocd)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--res-apk", required=True,
                    help="APK produced by aapt2 link (manifest + resources.arsc + res/**)")
    ap.add_argument("--dex", required=True)
    ap.add_argument("--lib", required=True)
    ap.add_argument("--xposed-init", required=True)
    ap.add_argument("--native-init", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    entries = []
    with zipfile.ZipFile(args.res_apk) as rz:
        # Keep every compiled resource file from aapt2 (mipmap PNGs, layouts, ...).
        entries.append(("AndroidManifest.xml", rz.read("AndroidManifest.xml"), 1, False))
        entries.append(("resources.arsc", rz.read("resources.arsc"), 0, 4))
        for name in rz.namelist():
            if name.startswith("res/"):
                data = rz.read(name)
                entries.append((name, data, 0 if name.endswith(".png") else 1, False))
    entries += [
        ("classes.dex", open(args.dex, "rb").read(), 1, False),
        ("assets/xposed_init", open(args.xposed_init, "rb").read(), 1, False),
        ("assets/native_init", open(args.native_init, "rb").read(), 1, False),
        ("lib/arm64-v8a/" + os.path.basename(args.lib), open(args.lib, "rb").read(), 0, True),
    ]
    build_aligned_apk(entries, args.out)
    print("apk:", args.out)


if __name__ == "__main__":
    main()
