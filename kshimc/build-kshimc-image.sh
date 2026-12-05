#!/bin/bash
# Build the kShimC disk-boot image that matches a rootfs from rootfs/build-rootfs.sh (same <keys-dir>).
#   kshimc/build-kshimc-image.sh --stock-boot <android boot.img> --keys <dir> [--kernel <Image>] [--out <dir>]
# --stock-boot: a full, AVB-signed dump of your Android boot partition; its kernel becomes the "Android" entry.
# Steps: ArmadaOS-Freedom at 06d4485c + patches/ → kShimC runtime (Docker ubuntu:24.04, our P-256 key compiled in)
#        → packer (host cmake/ninja) → build-boot-image.py (stock kernel + runtime + ARMDSK1 descriptor, AVB-signed).
# With --kernel it also writes linux-ramboot.img, the bare kernel as a boot image for the first `fastboot boot`
# (before ARMADA_BOOT exists). Nothing is flashed.
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
FREEDOM_URL=https://github.com/ArmadaOS-Freedom/armadaos-freedom
FREEDOM_BASE=06d4485ca6470c15eedc0becd9bb14fb3a7e7062
stock= keys= kernel= out=$PWD/out-kshimc
while (( $# )); do
    case $1 in
        --stock-boot) stock=$(readlink -f "$2"); shift 2 ;;
        --keys) keys=$(readlink -f "$2"); shift 2 ;;
        --kernel) kernel=$(readlink -f "$2"); shift 2 ;;
        --out) out=$(readlink -m "$2"); shift 2 ;;
        *) sed -n '2,8p' "$0"; exit 1 ;;
    esac
done
[[ -f $stock && -n $keys ]] || { sed -n '2,8p' "$0"; exit 1; }
for t in docker git cmake ninja python3 openssl xxd curl mkbootimg; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
"$here/make-keys.sh" "$keys" >/dev/null
. "$keys/armada-boot.env"
W=$out/work; mkdir -p "$W"

# 1. Source: upstream base + our three patches.
F=$W/freedom
if [[ ! -d $F/.git ]]; then
    git init -q "$F"
    git -C "$F" fetch -q --depth=1 "$FREEDOM_URL" "$FREEDOM_BASE"
    git -C "$F" checkout -q --detach FETCH_HEAD
    git -C "$F" -c user.name=build -c user.email=build@localhost am -q "$here"/patches/*.patch
fi

# 2. kShimC runtime (4 MiB kShimC.bin with disk boot and our manifest key).
S=$F/devices/lenovo-tb323fu/boot/kshim-success-source
docker run --rm -e HOST_UID="$(id -u)" -v "$S:/src" -v "$keys/armada_disk_boot_key.h:/keys/armada_disk_boot_key.h:ro" \
    -v "$here/build-runtime.sh:/build.sh:ro" ubuntu:24.04 bash /build.sh
runtime=$S/build/tb322fc-plain-disk/kShimC.bin

# 3. DiskLinux-aware packer (host binary).
cmake -S "$F/packages/kshim-tools/vendor/packer" -B "$W/packer" -G Ninja -DBUILD_SHIMS=OFF >/dev/null
ninja -C "$W/packer" MultiBootKernelPatcher >/dev/null

# 4. Boot image: Android (stock kernel) + Linux (kernel from ARMADA_BOOT, filesystem UUID $BOOT_UUID).
python3 -I "$here/build-boot-image.py" --runtime "$runtime" --boot-uuid "$BOOT_UUID" --root-uuid "$ROOT_UUID" \
    --out "$out" --packer "$W/packer/MultiBootKernelPatcher" --repacker "$F/packages/kshim-tools/vendor/repack_boot_v4.py" \
    --avbtool "$keys/avbtool.py" --signer "$here/sign-kshim-boot.py" --key "$keys/testkey_rsa4096.pem" --stock-boot "$stock"

# 5. Optional first-boot image: the bare kernel (built-in DTB, forced cmdline, built-in initramfs).
if [[ -n $kernel ]]; then
    : > "$W/empty-ramdisk"
    mkbootimg --header_version 4 --kernel "$kernel" --ramdisk "$W/empty-ramdisk" --os_version 15.0.0 \
        --os_patch_level 2026-08 --cmdline console=tty0 --output "$out/linux-ramboot.img"
    python3 -I "$keys/avbtool.py" add_hash_footer --image "$out/linux-ramboot.img" --partition_size 100663296 \
        --partition_name boot --rollback_index 1738713600 --algorithm SHA256_RSA4096 --key "$keys/testkey_rsa4096.pem"
fi
(cd "$out" && sha256sum *.img | tee SHA256SUMS)
echo "RAM-boot first: kshimc/test-boot.sh $out/boot.img <sha256>"
