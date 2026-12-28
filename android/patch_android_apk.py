#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Repackage and re-sign an official Tesla Android 4.64.0-5016 APK with Live Camera unlocked.

Steps:
  1. Read official APK (e.g. pulled via `adb pull` from phone or downloaded from CN app store).
  2. Patch `assets/index.android.bundle` in memory using `patch_android_bundle.py`.
  3. Write a new unsigned APK keeping `assets/index.android.bundle` uncompressed (ZIP_STORED)
     and stripping old META-INF signature files.
  4. Run `zipalign -p 4` (if found) and `apksigner sign` with the provided or auto-generated keystore.

Usage:
  python3 android/patch_android_apk.py <orig.apk> <out.apk> [--keystore path.keystore]
"""
import argparse
import glob
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from patch_android_bundle import patch_bundle_bytes

BUNDLE_ENTRY = "assets/index.android.bundle"


def find_build_tool(name: str) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    sdk_roots = [
        os.environ.get("ANDROID_HOME"),
        os.environ.get("ANDROID_SDK_ROOT"),
        os.path.expanduser("~/Library/Android/sdk"),
        os.path.expanduser("~/Android/Sdk"),
    ]
    for root in sdk_roots:
        if not root:
            continue
        matches = sorted(glob.glob(os.path.join(root, "build-tools", "*", name)))
        if matches:
            return matches[-1]
    return None


def ensure_keystore(ks_path: str, alias: str, password: str) -> None:
    if os.path.exists(ks_path):
        return
    keytool = shutil.which("keytool")
    if not keytool:
        raise RuntimeError("keytool not found (install JDK) and no --keystore provided.")
    print(f"[keystore] generating self-signed keystore at {ks_path}")
    subprocess.run(
        [
            keytool, "-genkeypair", "-v",
            "-keystore", ks_path,
            "-storepass", password,
            "-keypass", password,
            "-alias", alias,
            "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000",
            "-dname", "CN=TeslaLiveCamLocal, OU=Local, O=Local, L=Local, ST=Local, C=CN",
        ],
        check=True,
    )


def repack_apk(orig_apk: str, unsigned_apk: str) -> None:
    found_bundle = False
    with zipfile.ZipFile(orig_apk, "r") as zin, zipfile.ZipFile(unsigned_apk, "w") as zout:
        for info in zin.infolist():
            if info.filename.startswith("META-INF/") and (
                info.filename.endswith((".SF", ".RSA", ".DSA", ".EC"))
                or info.filename == "META-INF/MANIFEST.MF"
            ):
                continue
            data = zin.read(info.filename)
            if info.filename == BUNDLE_ENTRY:
                print(f"[bundle] patching {BUNDLE_ENTRY} ({len(data)} bytes)...")
                data = patch_bundle_bytes(data)
                found_bundle = True
            new_info = zipfile.ZipInfo(info.filename, date_time=info.date_time)
            new_info.compress_type = (
                zipfile.ZIP_STORED if info.filename == BUNDLE_ENTRY else info.compress_type
            )
            new_info.external_attr = info.external_attr
            zout.writestr(new_info, data)
    if not found_bundle:
        raise RuntimeError(f"{BUNDLE_ENTRY} not found inside {orig_apk}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Patch & sign Tesla Android 4.64.0-5016 APK for Live Camera.")
    ap.add_argument("orig_apk", help="Path to official Tesla 4.64.0-5016 APK")
    ap.add_argument("out_apk", help="Path to output patched & signed APK")
    ap.add_argument("--keystore", default="livecam-local.keystore", help="Keystore path (auto-created if missing)")
    ap.add_argument("--alias", default="livecam", help="Keystore key alias (default: livecam)")
    ap.add_argument("--pass", dest="password", default="android", help="Keystore/key password (default: android)")
    ap.add_argument("--no-sign", action="store_true", help="Only repack & zipalign without signing")
    args = ap.parse_args()

    zipalign = find_build_tool("zipalign")
    apksigner = find_build_tool("apksigner")

    with tempfile.TemporaryDirectory(prefix="tesla-apk-") as tmp:
        unsigned_apk = os.path.join(tmp, "unsigned.apk")
        aligned_apk = os.path.join(tmp, "aligned.apk")

        print(f"[1/3] Repacking {args.orig_apk} -> {unsigned_apk}")
        repack_apk(args.orig_apk, unsigned_apk)

        work_apk = unsigned_apk
        if zipalign:
            print(f"[2/3] Aligning APK with {zipalign}")
            subprocess.run([zipalign, "-f", "-p", "4", unsigned_apk, aligned_apk], check=True)
            work_apk = aligned_apk
        else:
            print("[2/3] WARNING: zipalign not found; skipping alignment (install Android build-tools recommended)")

        if args.no_sign:
            shutil.copy2(work_apk, args.out_apk)
            print(f"[3/3] Wrote unsigned APK to {args.out_apk}")
            return 0

        if not apksigner:
            raise RuntimeError(
                "apksigner not found in PATH or Android SDK build-tools. "
                "Install Android SDK build-tools or pass --no-sign and sign manually."
            )
        ensure_keystore(args.keystore, args.alias, args.password)
        print(f"[3/3] Signing APK with {apksigner} -> {args.out_apk}")
        subprocess.run(
            [
                apksigner, "sign",
                "--ks", args.keystore,
                "--ks-key-alias", args.alias,
                "--ks-pass", f"pass:{args.password}",
                "--key-pass", f"pass:{args.password}",
                "--out", args.out_apk,
                work_apk,
            ],
            check=True,
        )
        subprocess.run([apksigner, "verify", "--print-certs", args.out_apk], check=True)
        print(f"[done] Ready to install: adb install {args.out_apk}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
