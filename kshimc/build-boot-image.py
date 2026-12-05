#!/usr/bin/env python3
"""Build the Y700 Gen 4 (TB322FC) kShimC disk-boot boot image.

Menu: entry 0 "Android" boots the stock Android kernel taken from the stock
boot image; entry 1 "Linux" is a DiskLinux descriptor (ARMDSK1): kShimC loads
the kernel, initramfs and DTB named by the signed manifest on the ARMADA_BOOT
partition, so a kernel update never needs this image rebuilt or reflashed.

Steps: extract the stock kernel, write the 64-byte descriptor, pack with the
DiskLinux-aware MultiBootKernelPatcher, repack into the stock boot.img, then
sign it with the AVB test key and the stock rollback index and properties.
"""
import argparse
import hashlib
import struct
import subprocess
import sys
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
Y700 = HERE.parents[1]  # ~/y700
DEFAULTS = {
    "packer": HERE / "packer/MultiBootKernelPatcher",
    "repacker": Y700 / "kernel/kshim-disk/packages/kshim-tools/vendor/repack_boot_v4.py",
    "avbtool": Y700 / "kshim/crdroid/plain-74r1/avbtool.py",
    "signer": Y700 / "kshim/crdroid/plain-74r1/sign-kshim-boot.py",
    "key": Y700 / "kshim/keys/testkey_rsa4096.pem",
    "stock_boot": Y700 / "kshim/crdroid/stockref/boot.img",
}


def disk_entry(boot_uuid, root_uuid, diagnostic=False):
    """64-byte ARMDSK1 descriptor, as decoded by kshim_disk_entry_decode()."""
    blob = (b"ARMDSK1\0" + struct.pack("<II", 1, int(diagnostic))
            + uuid.UUID(boot_uuid).bytes + uuid.UUID(root_uuid).bytes + bytes(16))
    assert len(blob) == 64
    return blob


def stock_kernel(boot):
    """The raw ARM64 Image of an Android v4 boot image (header 4096 bytes)."""
    if boot[:8] != b"ANDROID!" or struct.unpack_from("<I", boot, 40)[0] != 4:
        sys.exit("stock boot is not an Android v4 boot image")
    size = struct.unpack_from("<I", boot, 8)[0]
    kernel = boot[4096:4096 + size]
    if kernel[0x38:0x3C] != b"ARM\x64":
        sys.exit("stock kernel is not a raw ARM64 Image")
    return kernel


def run(*cmd):
    subprocess.run([str(c) for c in cmd], check=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runtime", required=True, type=Path, help="4 MiB kShimC.bin built with KSHIM_DISK_BOOT")
    ap.add_argument("--boot-uuid", required=True, help="ext4 UUID of the ARMADA_BOOT filesystem")
    ap.add_argument("--root-uuid", required=True, help="ext4 UUID of the Linux root filesystem")
    ap.add_argument("--out", required=True, type=Path, help="output directory")
    ap.add_argument("--android-name", default="Android")
    ap.add_argument("--linux-name", default="Linux")
    ap.add_argument("--timeout-ms", type=int, default=8000)
    for name, value in DEFAULTS.items():
        ap.add_argument("--" + name.replace("_", "-"), type=Path, default=value)
    a = ap.parse_args()

    runtime = a.runtime.read_bytes()
    if len(runtime) != 4 << 20 or b"ARMDSK1" not in runtime:
        sys.exit("runtime must be the 4 MiB kShimC.bin built with disk boot (ARMDSK1)")
    a.out = a.out.resolve()  # the packer resolves config paths against the config's directory
    work = a.out / "work"
    work.mkdir(parents=True, exist_ok=True)
    stock = a.stock_boot.read_bytes()
    (work / "StockImage").write_bytes(stock_kernel(stock))
    (work / "disk-entry.bin").write_bytes(disk_entry(a.boot_uuid, a.root_uuid))
    (work / "build.cfg").write_text(f"""[Pack]
Shim={a.runtime.resolve()}
Output={work / 'PackedKernel'}
Default=Image-01
Timeout={a.timeout_ms}
[Image-00]
Name={a.android_name}
Path={work / 'StockImage'}
Type=Linux
BaseImage=true
Align=21
[Image-01]
Name={a.linux_name}
Path={work / 'disk-entry.bin'}
Type=DiskLinux
BaseImage=false
Align=3
[Manifest]
Type=Manifest
""")
    run(a.packer, work / "build.cfg")
    unsigned = work / "unsigned-boot.img"
    run(sys.executable, a.repacker, "--original", a.stock_boot, "--kernel", work / "PackedKernel",
        "--output", unsigned, "--report", work / "repack-report.json", "--avbtool", a.avbtool)
    signed = a.out / "boot.img"  # the signer wants the name boot.img
    run(sys.executable, a.signer, "--image", unsigned, "--stock-boot", a.stock_boot, "--key", a.key,
        "--out", signed, "--avbtool", a.avbtool, "--header-template", a.stock_boot)
    print(f"{signed}: sha256 {hashlib.sha256(signed.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()
