#!/bin/bash
# Build the TB322FC kShimC runtime (plain portrait English menu + ARMADA_BOOT disk boot) in Ubuntu 24.04.
# Usage (host): docker run --rm -e HOST_UID=$(id -u) -v <src>:/src -v <keys>:/keys:ro -v <this>:/build.sh:ro ubuntu:24.04 bash /build.sh
set -eux
apt-get update -qq
apt-get install -y -qq --no-install-recommends git ca-certificates cmake ninja-build \
  gcc-aarch64-linux-gnu g++-aarch64-linux-gnu binutils-aarch64-linux-gnu python3 python3-venv >/dev/null
K=/src
fetch() { [ -d "$2/.git" ] && return 0; git init -q "$2"; git -C "$2" remote add origin "$1"; git -C "$2" fetch -q --depth=1 origin "$3"; git -C "$2" checkout -q --detach FETCH_HEAD; }
fetch https://github.com/Project-Aloha/CrDK $K/lib/CrDK b6c3335136b7f6b28271917de11e8f11982975fc
fetch https://github.com/picolibc/picolibc $K/lib/picolibc f7edb0869e64b9d687f46961adeef7154921fe92
fetch https://github.com/lvgl/lvgl $K/third_party/lvgl 7f07a129e8d77f4984fff8e623fd5be18ff42e74
fetch https://www.bearssl.org/git/BearSSL $K/build/dependency-sources/bearssl 7bea48e5e850ab4cafbe68d3765cdaba13a86d6f
if [ ! -d $K/lib/libfdt ]; then
  fetch https://github.com/sunflower2333/kShimC $K/build/dependency-sources/kShimC 82ce6eaa10c36e64cfd3f16799172d854f9a955b
  git -C $K/build/dependency-sources/kShimC archive 82ce6eaa10c36e64cfd3f16799172d854f9a955b lib/libfdt | tar -x -C $K
  sed -i '/^#include <stdint.h>$/a #include <stdlib.h>' $K/lib/libfdt/include/libfdt_env.h
fi
cd $K
printf '%s  %s\n' 132cb14b8f0b323e5701d4bfcb0ebba4b1f35726bfdfa6739f18ad638d20e582 lib/libfdt/include/libfdt_env.h | sha256sum -c -
sed -i 's/\r$//' ports/crdk/patches/*.patch
[ -x build/venv/bin/genconfig ] || { python3 -m venv build/venv && build/venv/bin/pip install -q kconfiglib; }
export PATH="$K/build/venv/bin:$PATH"
git config --global --add safe.directory '*'
O=build/tb322fc-plain-disk; rm -rf $O; mkdir -p $O
sed -e 's/^CONFIG_KSHIM_UEFI_TEST_MENU=.*$/# CONFIG_KSHIM_UEFI_TEST_MENU is not set/' configs/tb322fc_plain_defconfig > $O/.config
# Disk boot is a CMake cache option; set it before build_runtime.py configures (same as upstream build-edl-runtime.sh).
cmake -S . -B $O -G Ninja -DKSHIM_STANDALONE=OFF -DKSHIM_RUNTIME_SLOT_SIZE=0x400000 -DKSHIM_UEFI_PAYLOAD= \
  -DCMAKE_BUILD_TYPE=Release -DKSHIM_DISK_BOOT_BEARSSL=$K/build/dependency-sources/bearssl \
  -DKSHIM_DISK_BOOT_KEY_HEADER=/keys/armada_disk_boot_key.h >/dev/null
python3 tools/build_runtime.py --config configs/tb322fc_plain_defconfig --out $O --jobs 8
grep -q KSHIM_DISK_BOOT_BEARSSL $O/CMakeCache.txt
grep -aqF 'ARMDSK1' $O/kShimC.bin && echo "disk boot compiled in"
ls -l $O/kShimC.bin; sha256sum $O/kShimC.bin
chown -R $HOST_UID:$HOST_UID $K
