#!/bin/bash
# Build a minimal Arch Linux ARM rootfs image for the TB322FC that matches kshimc/build-kshimc-image.sh
# (same <keys-dir>: the image's ext4 UUID is ROOT_UUID, the setup kit carries BOOT_UUID and the manifest key).
#   sudo rootfs/build-rootfs.sh --keys <dir> --kernel <Image> --dtb <sm8750-lenovo-elden.dtb> \
#        --modules <stage>/lib/modules/<release> [--firmware <dir>] [--desktop xfce] [--size 6G] [--out <dir>]
# Output: <out>/rootfs.img (raw ext4) and rootfs.simg (sparse, for fastboot).
# Contents: Arch Linux ARM aarch64 base (signature checked) without its kernel; NetworkManager, OpenSSH, sudo,
#   python, dtc, zstd; your kernel modules and optional firmware tree (/usr/lib/firmware layout); and
#   /root/y700-boot-setup, the kit for the first boot (armada-boot-prep/-install, Image, kShimC DTB, key).
# --desktop xfce adds Xorg + XFCE + LightDM + Onboard keyboard (HiDPI scale 2, portrait panel; ALARM's
#   Mesa 26.3 knows the Adreno 830). Use --size 8G or more with it.
# Accounts are the ALARM defaults root/root and alarm/alarm, both expired: you choose new passwords at first login.
# Needs: root, qemu-user-static with binfmt_misc (F flag), systemd-nspawn, bsdtar, gpg, curl, cpio, mkfs.ext4, img2simg.
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
TARBALL_URL=http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
ALARM_KEY=68B3537F39A313B3E574D06777193F152BDBE6A6   # Arch Linux ARM Build System
keys= kernel= dtb= modules= firmware= desktop= size=6G out=$PWD/out-rootfs
usage() { sed -n '2,13p' "$0"; exit 1; }
while (( $# )); do
    case $1 in
        --keys) keys=$(readlink -f "$2"); shift 2 ;;
        --kernel) kernel=$(readlink -f "$2"); shift 2 ;;
        --dtb) dtb=$(readlink -f "$2"); shift 2 ;;
        --modules) modules=$(readlink -f "$2"); shift 2 ;;
        --firmware) firmware=$(readlink -f "$2"); shift 2 ;;
        --desktop) desktop=$2; shift 2 ;;
        --size) size=$2; shift 2 ;;
        --out) out=$(readlink -m "$2"); shift 2 ;;
        *) usage ;;
    esac
done
[[ -n $keys && -f $kernel && -f $dtb && -d $modules ]] || usage
[[ -z $desktop || $desktop == xfce ]] || { echo "--desktop: only xfce is supported"; exit 1; }
[[ -z $firmware || -d $firmware ]] || { echo "--firmware must be a directory"; exit 1; }
[[ $EUID == 0 ]] || { echo "run with sudo"; exit 1; }
for t in systemd-nspawn bsdtar gpg curl cpio mkfs.ext4 img2simg; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
grep -qs '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 || { echo "qemu-aarch64 binfmt with the F flag is required"; exit 1; }
[[ $(head -c 64 "$kernel" | tail -c 8 | head -c 4) == $'ARM\x64' ]] || { echo "$kernel is not a raw ARM64 Image"; exit 1; }
[[ -f $modules/modules.order ]] || { echo "$modules does not look like lib/modules/<release>"; exit 1; }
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

# 3. Kernel modules, firmware and the first-boot kit.
rel=$(basename "$modules")
mkdir -p "$M/usr/lib/modules"; cp -a "$modules" "$M/usr/lib/modules/"
rm -f "$M/usr/lib/modules/$rel/build" "$M/usr/lib/modules/$rel/source"
[[ -z $firmware ]] || cp -a "$firmware/." "$M/usr/lib/firmware/"
K=$M/root/y700-boot-setup
install -d -m 700 "$K"
install -m 755 "$here"/../kshimc/tablet/{armada-boot-install,armada-boot-prep,y700-slot-mark} "$K/"
install -m 644 "$here"/../kshimc/tablet/{boot-disk-manifest.py,y700-slot-mark-good.service,y700-slot-mark-good.timer} "$K/"
install -m 644 "$keys/armada-boot.env" "$keys/armada-boot-p256.pub" "$K/"
install -m 600 "$keys/armada-boot-p256.pem" "$K/"
install -m 644 "$kernel" "$K/Image"
install -m 644 "$dtb" "$K/elden-kshim.dtb"
(cd "$K" && cpio -o -H newc --quiet < /dev/null > empty-initrd.cpio)

# 4. Configure inside the image (aarch64 via qemu-user).
systemd-nspawn -q -D "$M" --resolv-conf=replace-host --pipe /bin/bash -s "$rel" "$desktop" <<'EOS'
set -euo pipefail
rel=$1 desktop=$2
pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
# The kernel comes from ARMADA_BOOT; drop ALARM's kernel and its initramfs hooks.
pacman -Rdd --noconfirm linux-aarch64 >/dev/null 2>&1 || true
pacman -Syu --noconfirm --needed --disable-sandbox networkmanager openssh sudo dtc python zstd
pacman -Scc --noconfirm >/dev/null
depmod "$rel"
systemctl disable systemd-networkd.service >/dev/null 2>&1 || true
systemctl enable NetworkManager.service sshd.service
echo y700 > /etc/hostname
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
usermod -aG wheel alarm
passwd -e root >/dev/null
passwd -e alarm >/dev/null
# Mounted by the kernel's initramfs; the fstab line lets systemd grow it to the partition size.
echo 'PARTLABEL=rootfs / ext4 rw,noatime,x-systemd.growfs 0 0' > /etc/fstab
# kShimC's board DTB must not carry what kShimC adds itself (ramoops, splash, framebuffer, memory map).
d=/root/y700-boot-setup/elden-kshim.dtb
fdtput -t s "$d" /chosen/framebuffer@fc800000 status disabled
fdtput -t s "$d" /reserved-memory/ramoops@c2000000 status disabled
fdtput -t s "$d" /reserved-memory/splash-region@fc800000 status disabled
fdtput -r "$d" /memory@a0000000
fdtput -d "$d" /soc@0/display-subsystem@ae00000 memory-region
if [[ $desktop == xfce ]]; then
    # Minimal X11 desktop: Xorg modesetting picks the display controller (the GPU node has no connectors).
    pacman -S --noconfirm --needed --disable-sandbox xorg-server xf86-input-libinput mesa xfce4 \
        lightdm lightdm-gtk-greeter network-manager-applet onboard ttf-dejavu
    pacman -Scc --noconfirm >/dev/null
    systemctl enable lightdm.service
    systemctl set-default graphical.target
    # 3040x1904 on a 12.7" panel: scale 2 for every new user.
    x=/etc/xdg/xfce4/xfconf/xfce-perchannel-xml
    mkdir -p "$x"
    cat > "$x/xsettings.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Gdk" type="empty">
    <property name="WindowScalingFactor" type="int" value="2"/>
  </property>
</channel>
XML
fi
EOS

umount -R "$M"
e2fsck -fy "$I" >/dev/null || [[ $? == 1 ]]
img2simg "$I" "$out/rootfs.simg"
[[ -z ${SUDO_USER:-} ]] || chown -R "$SUDO_USER:" "$out"
(cd "$out" && sha256sum rootfs.img rootfs.simg | tee SHA256SUMS)
