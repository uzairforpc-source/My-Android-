#!/usr/bin/env python3
"""
Clean-room build-time ARM64 AOT scanner & manifest generator for DroidPod.
Inspects any ARM64 ELF64 (.so) or .apk payloads placed in aot-input/ without
using proprietary binaries, verifies AArch64 compatibility, flags Vulkan libs
for MoltenVK binding, and emits ios/DroidPod/Resources/aot_manifest.json.
"""
import json
import os
import struct
import zipfile
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INPUT_DIR = os.path.join(ROOT, "aot-input")
OUTPUT_PATH = os.path.join(ROOT, "ios", "DroidPod", "Resources", "aot_manifest.json")

ELF_MAGIC = b"\x7fELF"
EM_AARCH64 = 183


def inspect_elf_header(data: bytes) -> dict:
    if len(data) < 20 or data[:4] != ELF_MAGIC:
        return {"is_elf": False}
    ei_class = data[4]  # 2 = ELF64
    ei_data = data[5]   # 1 = little-endian
    e_type, e_machine = struct.unpack("<HH", data[16:20]) if ei_data == 1 else struct.unpack(">HH", data[16:20])
    return {
        "is_elf": True,
        "elf64": ei_class == 2,
        "arm64": (ei_class == 2 and e_machine == EM_AARCH64),
        "type": e_type,
        "machine": e_machine,
    }


def scan_inputs() -> dict:
    os.makedirs(INPUT_DIR, exist_ok=True)
    os.makedirs(os.path.dirname(OUTPUT_PATH), exist_ok=True)

    apks = []
    elfs = []
    rejected_non_arm64 = []

    for dirpath, _, filenames in os.walk(INPUT_DIR):
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, INPUT_DIR)
            if name.lower().endswith(".so"):
                with open(full, "rb") as f:
                    hdr = inspect_elf_header(f.read(64))
                if hdr.get("arm64"):
                    elfs.append({"path": rel, "vulkan_redirect": "vulkan" in name.lower()})
                elif hdr.get("is_elf"):
                    rejected_non_arm64.append(rel)
            elif name.lower().endswith(".apk"):
                arm64_libs = []
                other_abis = set()
                has_dex = False
                try:
                    with zipfile.ZipFile(full, "r") as zf:
                        for zn in zf.namelist():
                            if zn.endswith(".dex"):
                                has_dex = True
                            elif zn.startswith("lib/arm64-v8a/") and zn.endswith(".so"):
                                arm64_libs.append(os.path.basename(zn))
                            elif zn.startswith("lib/") and zn.endswith(".so"):
                                parts = zn.split("/")
                                if len(parts) >= 3:
                                    other_abis.add(parts[1])
                except zipfile.BadZipFile:
                    continue
                apks.append({
                    "name": name,
                    "path": rel,
                    "arm64_libs": arm64_libs,
                    "has_dex": has_dex,
                    "arm64_ready": bool(arm64_libs or has_dex),
                    "other_abis": sorted(other_abis),
                })

    manifest = {
        "schemaVersion": 1,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "architecture": "arm64-v8a",
        "graphicsBackend": "MoltenVK (VK_EXT_metal_surface)",
        "mode": "clean-room-build-time-aot",
        "apks": apks,
        "elfLibraries": elfs,
        "rejectedNonArm64": rejected_non_arm64,
    }
    with open(OUTPUT_PATH, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    print(f"Wrote AOT manifest: {len(apks)} APKs, {len(elfs)} ARM64 ELFs, {len(rejected_non_arm64)} rejected")
    return manifest


if __name__ == "__main__":
    scan_inputs()
