#!/bin/bash
# Create (once) everything both builds share, in <keys-dir>:
#   armada-boot-p256.{pem,pub}  ARMADA_BOOT manifest key (private key stays with you and the tablet)
#   armada_disk_boot_key.h      its public key, compiled into kShimC
#   armada-boot.env             BOOT_UUID (ARMADA_BOOT ext4) and ROOT_UUID (rootfs ext4), baked into the boot image
#   testkey_rsa4096.pem, avbtool.py   AOSP AVB test key and tool (public, pinned by sha256)
# Existing files are kept: regenerating the P-256 key means rebuilding kShimC and reinstalling the kernel.
set -euo pipefail
K=${1:?usage: make-keys.sh <keys-dir>}
mkdir -p "$K"; chmod 700 "$K"; cd "$K"
AVB=https://android.googlesource.com/platform/external/avb/+/refs/tags/android-16.0.0_r1
fetch() {  # fetch <path> <file> <sha256>
    if [[ ! -f $2 ]]; then curl -fsSL "$AVB/$1?format=TEXT" | base64 -d > "$2.tmp"; mv "$2.tmp" "$2"; fi
    echo "$3  $2" | sha256sum -c --quiet
}
fetch avbtool.py avbtool.py e5a664a38db623da00f080219bc0ee60a640a9dc4a872803616fae4938ac749b
fetch test/data/testkey_rsa4096.pem testkey_rsa4096.pem 6a224754880a57ab9cbd308267cd157d94cf05a1c8cb851aec4090e045d24121
if [[ ! -f armada-boot-p256.pem ]]; then
    (umask 077; openssl ecparam -name prime256v1 -genkey -noout -out armada-boot-p256.pem)
    rm -f armada-boot-p256.pub armada_disk_boot_key.h
fi
[[ -f armada-boot-p256.pub ]] || openssl ec -in armada-boot-p256.pem -pubout -out armada-boot-p256.pub 2>/dev/null
if [[ ! -f armada_disk_boot_key.h ]]; then
    point=$(openssl ec -pubin -in armada-boot-p256.pub -outform DER 2>/dev/null | tail -c 65 | xxd -i)
    [[ $point =~ ^[[:space:]]*0x04, ]] || { echo "unexpected public key encoding"; exit 1; }
    printf '#pragma once\n#include <stdint.h>\n\nstatic const uint8_t armada_disk_boot_key[65] = {\n%s\n};\n' "$point" > armada_disk_boot_key.h
fi
[[ -f armada-boot.env ]] || printf 'BOOT_UUID=%s\nROOT_UUID=%s\n' "$(cat /proc/sys/kernel/random/uuid)" "$(cat /proc/sys/kernel/random/uuid)" > armada-boot.env
echo "keys in $K:"; ls -1 "$K"
