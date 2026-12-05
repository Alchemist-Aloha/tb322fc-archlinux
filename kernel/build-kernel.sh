#!/bin/bash
# Build the TB322FC kernel Image (and its DTB) with the device firmware in its built-in initramfs.
#   kernel/build-kernel.sh --firmware <fetch-firmware output> [--extra-firmware <dir>] [--src <kernel checkout>] [--out <dir>]
# Commit and config: kernel/kernel.env and kernel/config, the same ones CI builds the linux-y700 modules from,
# so the Image matches the modules pacman installs. The Image is never published: its initramfs holds the
# proprietary firmware extracted by firmware/fetch-firmware.sh.
# Initramfs: static BusyBox and wireless-regdb from Arch Linux ARM (package signatures checked against the
# ALARM build key), kernel/initramfs-init as /init, <firmware>/lib/firmware (+ --extra-firmware, same layout).
# Needs: git, clang, lld, llvm, make, bc, flex, bison, perl, python3, gpg, curl, bsdtar. No root.
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
. "$here/kernel.env"
MIRROR=http://mirror.archlinuxarm.org/aarch64
ALARM_KEY=68B3537F39A313B3E574D06777193F152BDBE6A6   # Arch Linux ARM Build System
firmware= extra= src= out=$PWD/out-kernel
usage() { sed -n '2,9p' "$0"; exit 1; }
while (( $# )); do
    case $1 in
        --firmware) firmware=$(readlink -f "$2"); shift 2 ;;
        --extra-firmware) extra=$(readlink -f "$2"); shift 2 ;;
        --src) src=$(readlink -f "$2"); shift 2 ;;
        --out) out=$(readlink -m "$2"); shift 2 ;;
        *) usage ;;
    esac
done
[[ -d $firmware/lib/firmware ]] || usage
[[ -z $extra || -d $extra ]] || { echo "--extra-firmware must be a directory"; exit 1; }
for t in git clang ld.lld make bc flex bison perl python3 gpg curl bsdtar; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
mkdir -p "$out/cache"

# 1. Kernel source at the pinned commit.
if [[ -z $src ]]; then
    src=$out/linux
    if [[ ! -d $src/.git ]]; then
        git init -q "$src"
        git -C "$src" fetch -q --depth=1 "$KERNEL_REPO" "$KERNEL_COMMIT"
        git -C "$src" checkout -q --detach FETCH_HEAD
    fi
fi
[[ $(git -C "$src" rev-parse HEAD) == "$KERNEL_COMMIT" ]] || { echo "$src is not at $KERNEL_COMMIT"; exit 1; }

# 2. BusyBox and wireless-regdb packages from ALARM, signature-checked.
G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
gpg -q --homedir "$G" --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY"
alarm_pkg() {  # alarm_pkg <repo> <name>: prints the verified package path
    local db=$out/cache/$1.db file
    curl -fsSL -o "$db" "$MIRROR/$1/$1.db"
    file=$(bsdtar -xOf "$db" --include "$2-[0-9]*/desc" | sed -n '/^%FILENAME%$/{n;p;q}')
    [[ -n $file ]] || { echo "$2 not found in ALARM $1" >&2; return 1; }
    [[ -f $out/cache/$file ]] || curl -fsSL -o "$out/cache/$file" "$MIRROR/$1/$file"
    curl -fsSL -o "$out/cache/$file.sig" "$MIRROR/$1/$file.sig"
    gpg -q --homedir "$G" --status-fd 1 --verify "$out/cache/$file.sig" "$out/cache/$file" 2>/dev/null \
        | grep -q "^\[GNUPG:\] VALIDSIG .* $ALARM_KEY\$\|^\[GNUPG:\] VALIDSIG $ALARM_KEY " \
        || { echo "bad signature: $file" >&2; return 1; }
    echo "$out/cache/$file"
}
R=$out/initramfs-root; rm -rf "$R"; mkdir -p "$R"
bsdtar -xf "$(alarm_pkg extra busybox)" -C "$R" usr/bin/busybox
bsdtar -xf "$(alarm_pkg core wireless-regdb)" -C "$R" usr/lib/firmware/regulatory.db usr/lib/firmware/regulatory.db.p7s

# 3. Initramfs as a gen_init_cpio list (device nodes without root).
L=$out/initramfs.list
{
    for d in /bin /sbin /etc /lib /proc /sys /newroot; do echo "dir $d 555 0 0"; done
    for d in /dev /dev/pts /run; do echo "dir $d 755 0 0"; done
    echo "file /init $here/initramfs-init 555 0 0"
    echo "file /bin/busybox $R/usr/bin/busybox 555 0 0"
    echo "slink /bin/sh /bin/busybox 777 0 0"
    echo "slink /sbin/init /init 777 0 0"
    echo "nod /dev/console 600 0 0 c 5 1"
    echo "nod /dev/null 666 0 0 c 1 3"
    echo "nod /dev/tty 666 0 0 c 5 0"
    echo "nod /dev/tty0 600 0 0 c 4 0"
    echo "nod /dev/ptmx 666 0 0 c 5 2"
    echo "dir /lib/firmware 755 0 0"
    for t in "$R/usr/lib/firmware" "$firmware/lib/firmware" ${extra:+"$extra"}; do
        (cd "$t" && find . -mindepth 1 -type d | sort | sed "s|^\.|dir /lib/firmware|; s|$| 755 0 0|")
        (cd "$t" && find . -type f | sort | while read -r f; do echo "file /lib/firmware/${f#./} $t/${f#./} 444 0 0"; done)
    done
} | awk '!seen[$2]++' > "$L"   # first entry per path wins: regdb, then ROM firmware, then extra

# 4. Build.
B=$out/build; mkdir -p "$B"
cp "$here/config" "$B/.config"
"$src/scripts/config" --file "$B/.config" --set-str INITRAMFS_SOURCE "$L" --set-str EXTRA_FIRMWARE_DIR "$firmware/lib/firmware"
K=(make -C "$src" O="$B" ARCH=arm64 LLVM=1 LOCALVERSION=)
"${K[@]}" olddefconfig >/dev/null
rel=$("${K[@]}" -s kernelrelease)
[[ $rel == "$KERNEL_RELEASE" ]] || { echo "kernel release $rel, expected $KERNEL_RELEASE"; exit 1; }
"${K[@]}" -j"$(nproc)" Image qcom/sm8750-lenovo-elden.dtb
cp "$B/arch/arm64/boot/Image" "$B/arch/arm64/boot/dts/qcom/sm8750-lenovo-elden.dtb" "$out/"
(cd "$out" && sha256sum Image sm8750-lenovo-elden.dtb | tee SHA256SUMS)
echo "kernel $rel ($KERNEL_COMMIT): $out/Image"
