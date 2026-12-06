#!/bin/bash
# Build the TB322FC Arch Linux ARM rootfs image (design: docs/IMAGE.md). Same <keys-dir> as
# kshimc/build-kshimc-image.sh: the ext4 UUID is ROOT_UUID, the setup kit carries BOOT_UUID and the manifest key.
#   sudo rootfs/build-rootfs.sh --keys <dir> --kernel <out-kernel/Image> --dtb <out-kernel/sm8750-lenovo-elden.dtb> \
#        --firmware <fetch-firmware output> [--extra-firmware <dir>] [--sensor-state <dir>] \
#        [--desktop tablet-m3|none] [--size 12G] [--out <dir>]
# Output: <out>/rootfs.img (raw ext4) and rootfs.simg (sparse, for fastboot).
# Contents: ALARM aarch64 base (signature checked) without linux-aarch64; the CI repo [tb322fc-archlinux] with
#   the device packages (kernel modules linux-y700 match the Image built by kernel/build-kernel.sh, so both are
#   held by IgnorePkg); the ROM firmware and hexagonrpcd data; the kShimC disk-boot tools (armada-boot-install, slot-mark timer,
#   ARMADA_BOOT mount, manifest key) and /root/y700-boot-setup for a device without ARMADA_BOOT yet.
# --desktop tablet-m3 (default): Hyprland + the tablet-m3 shell, KDE Plasma as a second session, SDDM (Wayland,
#   KWin greeter) logging alarm in automatically. --desktop none: console only.
# --sensor-state: the tablet's own sensor calibration (firmware/collect-sensor-state.sh), else empty.
# Accounts: alarm / alarm (wheel, sudo); root is locked.
# Needs: root, qemu-user-static with binfmt_misc (F flag), systemd-nspawn, bsdtar, gpg, curl, cpio, mkfs.ext4, img2simg.
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
. "$here/../kernel/kernel.env"
TARBALL_URL=http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
ALARM_KEY=68B3537F39A313B3E574D06777193F152BDBE6A6   # Arch Linux ARM Build System
REPO_URL=https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/download/repository
keys= kernel= dtb= firmware= extra= state= desktop=tablet-m3 size=12G out=$PWD/out-rootfs
usage() { sed -n '2,16p' "$0"; exit 1; }
while (( $# )); do
    case $1 in
        --keys) keys=$(readlink -f "$2"); shift 2 ;;
        --kernel) kernel=$(readlink -f "$2"); shift 2 ;;
        --dtb) dtb=$(readlink -f "$2"); shift 2 ;;
        --firmware) firmware=$(readlink -f "$2"); shift 2 ;;
        --extra-firmware) extra=$(readlink -f "$2"); shift 2 ;;
        --sensor-state) state=$(readlink -f "$2"); shift 2 ;;
        --desktop) desktop=$2; shift 2 ;;
        --size) size=$2; shift 2 ;;
        --out) out=$(readlink -m "$2"); shift 2 ;;
        *) usage ;;
    esac
done
[[ -n $keys && -f $kernel && -f $dtb && -d $firmware/lib/firmware && -d $firmware/hexagonrpc ]] || usage
[[ $desktop == tablet-m3 || $desktop == none ]] || { echo "--desktop: tablet-m3 or none"; exit 1; }
[[ -z $extra || -d $extra ]] || { echo "--extra-firmware must be a directory"; exit 1; }
[[ -z $state || -d $state ]] || { echo "--sensor-state must be a directory"; exit 1; }
[[ $EUID == 0 ]] || { echo "run with sudo"; exit 1; }
for t in systemd-nspawn bsdtar gpg curl cpio mkfs.ext4 img2simg; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
grep -qs '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 || { echo "qemu-aarch64 binfmt with the F flag is required"; exit 1; }
[[ $(head -c 64 "$kernel" | tail -c 8 | head -c 4) == $'ARM\x64' ]] || { echo "$kernel is not a raw ARM64 Image"; exit 1; }
# the modules come from the linux-y700 package: the Image must be the same release
grep -aq "Linux version $KERNEL_RELEASE " "$kernel" || { echo "$kernel is not $KERNEL_RELEASE (kernel/kernel.env)"; exit 1; }
as_user() { if [[ -n ${SUDO_USER:-} ]]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
as_user "$here/../kshimc/make-keys.sh" "$keys" >/dev/null
. "$keys/armada-boot.env"
mkdir -p "$out/cache"

# 1. Arch Linux ARM tarball, verified against the pinned build key.
T=$out/cache/ArchLinuxARM-aarch64-latest.tar.gz
if [[ -f $T ]]; then curl -fL -o "$T" -z "$T" "$TARBALL_URL"; else curl -fL -o "$T" "$TARBALL_URL"; fi
curl -fsL -o "$T.sig" "$TARBALL_URL.sig"
G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
gpg -q --homedir "$G" --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY"
gpg -q --homedir "$G" --status-fd 1 --verify "$T.sig" "$T" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG $ALARM_KEY " \
    || { echo "tarball signature check failed"; exit 1; }

# 2. Empty ext4 image with the UUID the boot image expects, mounted.
I=$out/rootfs.img
rm -f "$I"; truncate -s "$size" "$I"
mkfs.ext4 -q -U "$ROOT_UUID" -L rootfs "$I"
M=$(mktemp -d)
trap 'umount -R "$M" 2>/dev/null; rmdir "$M"; rm -rf "$G"' EXIT
mount -o loop "$I" "$M"
bsdtar -xpf "$T" -C "$M"

# 3. Firmware, hexagonrpcd data and the first-boot kit (root-owned: the source trees belong to the invoking user,
#    whose uid is usually alarm's 1000 in the image).
mkdir -p "$M/usr/lib/firmware"
cp -a --no-preserve=ownership "$firmware/lib/firmware/." "$M/usr/lib/firmware/"
[[ -z $extra ]] || cp -a --no-preserve=ownership "$extra/." "$M/usr/lib/firmware/"
install -d -m 700 "$M/var/lib/hexagonrpc"
cp -a --no-preserve=ownership "$firmware/hexagonrpc/." "$M/var/lib/hexagonrpc/"
[[ -z $state ]] || { mkdir -p "$M/var/lib/hexagonrpc/sensors/state"; cp -a --no-preserve=ownership "$state/." "$M/var/lib/hexagonrpc/sensors/state/"; }
mkdir -p "$M/usr/share/qcom/y700/dsp"   # fastrpc-y700: the CDSP side of libcdsprpc
cp -a --no-preserve=ownership "$firmware/hexagonrpc/dsp/cdsp" "$M/usr/share/qcom/y700/dsp/"
K=$M/root/y700-boot-setup
install -d -m 700 "$K"
install -m 755 "$here"/../kshimc/tablet/{armada-boot-install,armada-boot-prep,y700-slot-mark} "$K/"
install -m 644 "$here"/../kshimc/tablet/{boot-disk-manifest.py,y700-slot-mark-good.service,y700-slot-mark-good.timer} "$K/"
install -m 644 "$keys/armada-boot.env" "$keys/armada-boot-p256.pub" "$K/"
install -d -m 700 "$M/etc/y700-boot"   # where armada-boot-install looks for the manifest key
install -m 600 "$keys/armada-boot-p256.pem" "$M/etc/y700-boot/"
install -m 644 "$kernel" "$K/Image"
install -m 644 "$dtb" "$K/elden-kshim.dtb"
(cd "$K" && cpio -o -H newc --quiet < /dev/null > empty-initrd.cpio)

# 4. Configure inside the image (aarch64 via qemu-user).
systemd-nspawn -q -D "$M" --resolv-conf=replace-host --pipe /bin/bash -s "$desktop" "$REPO_URL" "$KERNEL_RELEASE" "$KERNEL_COMMIT" <<'EOS'
set -euo pipefail
desktop=$1 repo_url=$2 rel=$3 commit=$4
P=(pacman --noconfirm --needed --disable-sandbox)
pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
# The kernel comes from ARMADA_BOOT; drop ALARM's kernel and its initramfs hooks.
pacman -Rdd --noconfirm linux-aarch64 >/dev/null 2>&1 || true
# The CI repo (unsigned: packages are built from this repo's public recipes by GitHub Actions).
# linux-y700 must match the Image on ARMADA_BOOT: update both together (kernel/build-kernel.sh, armada-boot-install).
sed -i '/^\[options\]/a IgnorePkg = linux-y700 linux-y700-headers' /etc/pacman.conf
cat >> /etc/pacman.conf <<EOF

[tb322fc-archlinux]
SigLevel = Optional TrustAll
Server = $repo_url
EOF
"${P[@]}" -Syu networkmanager openssh sudo dtc python zstd bluez bluez-utils zram-generator \
    libcamera libcamera-ipa \
    linux-y700 hexagonrpc-y700 iio-sensor-proxy-y700 tb322fc-sensors als-bridge fastrpc-y700 y700-audio \
    y700-upower-charge-limit y700-usb-net y700-power-key qcom-va-driver \
    mesa-y700-gen4 vulkan-freedreno-y700-gen4 vulkan-mesa-implicit-layers-y700-gen4
[[ -d /usr/lib/modules/$rel ]] || { echo "linux-y700 does not provide $rel"; exit 1; }
# same commit as the Image (kernel/kernel.env): pkgver ends in .r<first 8 hex of the commit>
[[ $(pacman -Q linux-y700) == *".r${commit:0:8}-"* ]] || { echo "repo $(pacman -Q linux-y700) is not commit $commit"; exit 1; }
systemctl disable systemd-networkd.service >/dev/null 2>&1 || true
systemctl enable NetworkManager.service sshd.service bluetooth.service \
    hexagonrpcd-sensors.service als-bridge.service tb322fc-gyro-bridge.service tb322fc-hall-lid.service \
    y700-power-key.service
echo y700 > /etc/hostname
# ALARM's tarball ships LANG=C; generate en_US.UTF-8 so Qt and UTF-8 TUI apps (btop, etc.) work cleanly.
sed -i 's/^#en_US\.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > /etc/locale.conf
# Compressed swap in RAM (zram is built into the kernel, zstd is its default); set up at boot by zram-generator.
printf '[zram0]\nzram-size = ram / 2\ncompression-algorithm = zstd\n' > /etc/systemd/zram-generator.conf
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
usermod -aG wheel,video alarm   # not input: that group may write /dev/uinput
echo alarm:alarm | chpasswd   # ALARM's default, not expired
passwd -l root >/dev/null
# Mounted by the kernel's initramfs; the fstab line lets systemd grow it to the partition size.
echo 'PARTLABEL=rootfs / ext4 rw,noatime,x-systemd.growfs 0 0' > /etc/fstab
# kShimC's board DTB must not carry what kShimC adds itself (ramoops, splash, framebuffer, memory map).
d=/root/y700-boot-setup/elden-kshim.dtb
fdtput -t s "$d" /chosen/framebuffer@fc800000 status disabled
fdtput -t s "$d" /reserved-memory/ramoops@c2000000 status disabled
fdtput -t s "$d" /reserved-memory/splash-region@fc800000 status disabled
fdtput -r "$d" /memory@a0000000
fdtput -d "$d" /soc@0/display-subsystem@ae00000 memory-region
# armada-boot-prep's file part, pre-applied: kernel installer, slot-mark timer (boot counting), ARMADA_BOOT mount.
# Only turning rawdump into ARMADA_BOOT is left to armada-boot-prep --apply, on a device that has none yet.
k=/root/y700-boot-setup L=/usr/local/lib/y700-boot
install -d "$L" /usr/local/sbin /boot/armada
install -m 755 "$k"/{armada-boot-install,armada-boot-prep,y700-slot-mark} "$L/"
install -m 644 "$k"/{armada-boot.env,armada-boot-p256.pub,boot-disk-manifest.py,elden-kshim.dtb,empty-initrd.cpio} "$L/"
ln -sf "$L/armada-boot-install" /usr/local/sbin/armada-boot-install
install -m 644 "$k"/y700-slot-mark-good.{service,timer} /etc/systemd/system/
systemctl enable y700-slot-mark-good.timer
. "$k/armada-boot.env"
echo "UUID=$BOOT_UUID /boot/armada ext4 ro,noatime,nofail 0 0" >> /etc/fstab
if [[ $desktop == tablet-m3 ]]; then
    "${P[@]}" -S tablet-m3 sddm qt6-virtualkeyboard plasma-desktop plasma-keyboard foot konsole dolphin kscreen plasma-nm \
        plasma-pa powerdevil bluedevil xdg-desktop-portal-kde xdg-desktop-portal-hyprland pipewire-pulse noto-fonts \
        libcamera-tools pipewire-libcamera gst-plugin-libcamera gst-plugin-pipewire snapshot
    # alarm exists before tablet-m3 put its defaults in /etc/skel (hyprland.lua, the shell, its runtime)
    cp -an /etc/skel/. /home/alarm/
    chown -R alarm: /home/alarm
    mkdir -p /etc/sddm.conf.d
    cat > /etc/sddm.conf.d/10-tb322fc.conf <<'EOF'
[General]
DisplayServer=wayland
GreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell

[Wayland]
CompositorCommand=kwin_wayland --drm --no-lockscreen --no-global-shortcuts --locale1 --inputmethod qtvirtualkeyboard

[Theme]
Current=breeze

[Autologin]
User=alarm
Session=hyprland.desktop
Relogin=false
EOF
    systemctl enable sddm.service
    systemctl set-default graphical.target
fi
pacman -Scc --noconfirm >/dev/null
EOS

umount -R "$M"
e2fsck -fy "$I" >/dev/null || [[ $? == 1 ]]
img2simg "$I" "$out/rootfs.simg"
[[ -z ${SUDO_USER:-} ]] || chown -R "$SUDO_USER:" "$out"
(cd "$out" && sha256sum rootfs.img rootfs.simg | tee SHA256SUMS)
