#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Patch Tesla Android 4.64.0-5016 Hermes v96 index.android.bundle to unlock Live Camera (CN).

Replaces 5 gate functions with `LoadConstTrue r0; Ret r0` (78 00 5c 00) + zero padding,
preserving exact file size and recomputing the trailing 20-byte Hermes SHA-1 checksum:

  #38974  isWebcamAvailable                   @0x03c17fc2 ( 34 B)
  #109103 canShowWebcamForSentryNotification  @0x0458e6e7 ( 62 B)
  #109104 capableShowingWebcam                @0x0458e725 (101 B)
  #123706 shouldShowVehicleCameraRow          @0x047bac89 ( 77 B)
  #158836 canShowWebcam                       @0x04d8114b (213 B)

Usage:
  python3 android/patch_android_bundle.py <src_bundle> <dst_bundle>
"""
import hashlib
import sys

EXPECTED_SIZE = 105985476
EXPECTED_ORIG_MD5 = "ca2f8234a9e27f7bc3024138d628cf78"
EXPECTED_PATCHED_MD5 = "15a397ac50aa76adc0e39aa077bf0c7b"

TRUE_RET = bytes.fromhex("78005c00")  # LoadConstTrue r0; Ret r0

# (name, func_id, offset, size, expected_first_4_bytes_hex)
TARGETS = [
    ("isWebcamAvailable",                  38974,  0x03C17FC2,  34, "6c020177"),
    ("canShowWebcamForSentryNotification", 109103, 0x0458E6E7,  62, "6c020129"),
    ("capableShowingWebcam",               109104, 0x0458E725, 101, "6c040129"),
    ("shouldShowVehicleCameraRow",         123706, 0x047BAC89,  77, "6c030137"),
    ("canShowWebcam",                      158836, 0x04D8114B, 213, "7c013600"),
]


def patch_bundle_bytes(raw: bytes) -> bytes:
    if len(raw) != EXPECTED_SIZE:
        raise ValueError(
            f"Bundle size mismatch: got {len(raw)}, expected {EXPECTED_SIZE} "
            "(this patch targets Tesla Android 4.64.0-5016 CN)"
        )
    src_md5 = hashlib.md5(raw).hexdigest()
    if src_md5 != EXPECTED_ORIG_MD5:
        raise ValueError(
            f"Source bundle MD5 mismatch: got {src_md5}, expected {EXPECTED_ORIG_MD5}. "
            "For other app versions, re-locate the 5 functions with tools/readex.py."
        )
    if hashlib.sha1(raw[:-20]).digest() != raw[-20:]:
        raise ValueError("Source bundle trailing 20-byte Hermes SHA-1 is invalid.")

    buf = bytearray(raw)
    for name, fid, off, size, expect_hex in TARGETS:
        actual_head = bytes(buf[off:off + 4]).hex()
        if actual_head != expect_hex:
            raise ValueError(
                f"{name} (#{fid}) @0x{off:08x} head mismatch: "
                f"got {actual_head}, expected {expect_hex}"
            )
        print(f"  [patch] #{fid:<6d} {name:<36s} @0x{off:08x} ({size:3d} B)  {actual_head} -> 78005c00")
        buf[off:off + size] = TRUE_RET + b"\x00" * (size - len(TRUE_RET))

    buf[-20:] = hashlib.sha1(bytes(buf[:-20])).digest()
    out = bytes(buf)
    out_md5 = hashlib.md5(out).hexdigest()
    if out_md5 != EXPECTED_PATCHED_MD5:
        raise RuntimeError(f"Unexpected output MD5: {out_md5} != {EXPECTED_PATCHED_MD5}")
    return out


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <orig_index.android.bundle> <patched_index.android.bundle>", file=sys.stderr)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    with open(src, "rb") as f:
        raw = f.read()
    patched = patch_bundle_bytes(raw)
    with open(dst, "wb") as f:
        f.write(patched)
    print(f"[ok] wrote {dst} ({len(patched)} bytes, md5={hashlib.md5(patched).hexdigest()})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
