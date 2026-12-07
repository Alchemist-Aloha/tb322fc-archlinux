# tb322fc-archlinux

Arch Linux next to Android on the **Lenovo Legion Y700 Gen 4** (TB322FC, Snapdragon 8 Elite SM8750 "elden", 12 GB), booted through a **kShimC** menu from the stock, still-locked-format ABL.

This repo holds the boot-side install scripts, the kShimC patches and the research notes. Related repos:

| Repo | What |
| --- | --- |
| [tb322fc-linux-kernel](https://github.com/Alchemist-Aloha/tb322fc-linux-kernel) | Kernel (branch `y700-gen4-12g-linux-latest`, 7.4-rc6 base, board DTS, VRR, cameras, audio …) |
| [tablet-m3](https://github.com/Alchemist-Aloha/tablet-m3) | Quickshell tablet shell used on Hyprland |
| [ArmadaOS-Freedom](https://github.com/ArmadaOS-Freedom/armadaos-freedom) | Upstream of kShimC integration; `kshimc/patches/` apply on top of it |

> **Warning.** This is a personal research setup, not an installer. Flashing the wrong image can leave the tablet in fastboot or EDL. You need an unlocked bootloader, backups of every partition, and the ability to recover with fastboot. Always `fastboot boot` (RAM boot) an image before you `fastboot flash` it.

## How it boots

```
stock ABL ─(signed Android boot v4 + AVB)→ boot_<slot> = stock Android kernel + kShimC runtime
   kShimC menu (volume keys move, power selects)
     ├─ Android → the stock kernel in the same image
     └─ Linux   → reads the ARMADA_BOOT ext4 partition (former Qualcomm "rawdump"):
                  signed manifest → kernel.img + initramfs.img + board.dtb
                  → kernel with built-in DTB, forced cmdline and built-in initramfs
                  → root=PARTLABEL=rootfs → Arch Linux
```

Kernel updates only rewrite `ARMADA_BOOT` (`armada-boot-install`), so no reflashing. Details: [docs/BOOT.md](docs/BOOT.md).

## Contents

| Path | What |
| --- | --- |
| `docs/IMAGE.md` | How the Arch Linux image is built from public sources: firmware from the Lenovo ROM, kernel split (CI modules, local Image), CI pacman repo, rootfs contents |
| `docs/BOOT.md` | Boot chain, kShimC images, ARMADA_BOOT layout, boot counting, recovery |
| `docs/KERNEL.md` | Kernel build, RAM-boot test, install, test checklist |
| `docs/COMPONENTS.md` | Hardware status (display/VRR, touch, audio, sensors, cameras, NPU …) and userspace stack |
| `docs/RESEARCH-LOG.md` | Dated log of everything tried, including failures |
| `firmware/fetch-firmware.sh` | Extracts the device firmware and sensor DSP data from Lenovo's official ROM (`manifest.tsv`: every file and its sha256) |
| `firmware/collect-sensor-state.sh` | Copies your tablet's sensor calibration from its persist partition (read-only) |
| `kernel/build-kernel.sh` | Builds the kernel Image with the firmware in its built-in initramfs |
| `packages/`, `ci/`, `.github/` | Device packages and the CI that publishes them as a pacman repo |
| `rootfs/build-rootfs.sh` | Builds the Arch Linux ARM rootfs image (ext4 + sparse): device packages from the CI repo, tablet-m3 + KDE, firmware, disk-boot tools |
| `kshimc/build-kshimc-image.sh` | Builds the matching kShimC disk-boot `boot.img` (and a bare-kernel image for the first RAM boot) |
| `kshimc/make-keys.sh` | Creates the shared key directory: manifest key, kShimC key header, UUIDs, AOSP AVB test key + avbtool |
| `kshimc/patches/` | 3 patches on ArmadaOS-Freedom `06d4485c`: plain portrait English menu for TB322FC, DiskLinux entries in the packer, disk boot without the settings store |
| `kshimc/build-runtime.sh` | Builds the 4 MiB `kShimC.bin` runtime in an `ubuntu:24.04` container |
| `kshimc/build-boot-image.py` | Packs stock kernel + runtime + `ARMDSK1` disk descriptor into the stock `boot.img` and signs it |
| `kshimc/sign-kshim-boot.py` | AVB signing with the stock rollback index and properties |
| `kshimc/test-boot.sh` | Waits for fastboot and RAM-boots an image after a sha256 check |
| `kshimc/tablet/` | Tablet side (installed into the image): `armada-boot-prep` (one-time partition setup), `armada-boot-install` (install a kernel), `y700-slot-mark` + timer (boot counting), `boot-disk-manifest.py` |
| `kernel/initramfs-init` | The `/init` of the kernel's built-in initramfs (mounts `rootfs`, write-protects every other partition) |
| `kernel/arm64-builtin-dtb.patch` | `BUILTIN_DTB` support for arm64 |

Not included: firmware, vendor images, keys, boot images, Android partition backups. Firmware is extracted from Lenovo's ROM by `firmware/fetch-firmware.sh`.

## Install

Read `docs/BOOT.md`, `docs/IMAGE.md` and `docs/RESEARCH-LOG.md` §29 and §32 first.

**Tablet:** unlocked bootloader, backups of every partition, an empty GPT partition named **`rootfs`** on UFS LUN 0 (this repo does not repartition; the author's is `sda17`), the unused 256 MiB `rawdump` partition (`sda14`), and a dump of your Android `boot` partition (`stock-boot.img`).

**PC** (Arch: `docker git clang lld llvm make bc flex bison perl python openssl curl cpio gnupg libarchive e2fsprogs mtools 7zip android-tools qemu-user-static qemu-user-static-binfmt`). Steps 0–2 need no root; step 4 does (loop mount, `systemd-nspawn`).

```sh
# 0. Firmware from Lenovo's official ROM (10.2 GB download, sha256-checked; nothing proprietary is in this repo)
firmware/fetch-firmware.sh --out out-firmware            # or --rom <the .7z you already have>
# 1. Kernel Image with the firmware in its built-in initramfs (same commit/config as the CI linux-y700 modules)
kernel/build-kernel.sh --firmware out-firmware --out out-kernel
# 2. Keys and UUIDs, created once (see "Keep private" below)
kshimc/make-keys.sh ~/tb322fc-keys
# 3. kShimC boot image (signed with the AOSP test key) + a bare-kernel image for the first RAM boot
kshimc/build-kshimc-image.sh --stock-boot stock-boot.img --keys ~/tb322fc-keys --kernel out-kernel/Image --out out-kshimc
# 4. Rootfs; the device packages come from the CI repo (below)
sudo rootfs/build-rootfs.sh --keys ~/tb322fc-keys --kernel out-kernel/Image --dtb out-kernel/sm8750-lenovo-elden.dtb \
    --firmware out-firmware [--sensor-state <dir>] --out out-rootfs
```

The image: Arch Linux ARM aarch64 base, the device packages, Hyprland with the [tablet-m3](https://github.com/Alchemist-Aloha/tablet-m3) shell as the default session and KDE Plasma as a second one, SDDM logging in `alarm` / `alarm` automatically (root is locked), the kShimC disk-boot tools with boot counting enabled. Power button: s2idle on battery, screen off on the charger. `--desktop none` gives a console-only image. `qcom/vpu/vpu35_p4.mbn` (video decode) is not in the ROM: add it with `--extra-firmware` to steps 1 and 4 if you have it.

Sensor calibration is per device and lives in Android's `persist` partition. Run `sudo firmware/collect-sensor-state.sh <dir>` on the tablet (Linux, read-only) and pass `<dir>` to step 4 with `--sensor-state`, or copy it later into `/var/lib/hexagonrpc/sensors/state/`. Without it, auto-rotate and the light sensor stay off.

> **Keep private, never publish:** the keys directory (its `armada-boot-p256.pem` signs the kernels your kShimC boots), `out-firmware/`, `out-kernel/` and `out-rootfs/`. The kernel Image and the rootfs image contain Lenovo/Qualcomm firmware, and the rootfs also carries your signing key and UUIDs. Share the scripts, not the images.

### First install, in fastboot

1. Write the rootfs: `fastboot flash rootfs out-rootfs/rootfs.simg`. It grows to the partition size on first boot.
2. First boot without touching any boot partition: `fastboot boot out-kshimc/linux-ramboot.img`. It logs `alarm` in.
3. One-time disk-boot setup on the tablet (turns `rawdump` into ARMADA_BOOT and installs the first kernel):
   ```sh
   sudo -i; cd /root/y700-boot-setup
   ./armada-boot-prep                # dry run: shows every change
   ./armada-boot-prep --apply
   armada-boot-install /root/y700-boot-setup/Image
   ```
4. Back in fastboot: `kshimc/test-boot.sh out-kshimc/boot.img <sha256>` RAM-boots the menu. Check that both **Android** and **Linux** entries boot.
5. Only then flash it: `fastboot flash boot_<current slot> out-kshimc/boot.img`. Unsigned images boot with `fastboot boot`, but a flashed one gets its slot marked unbootable; this one is signed.

### Reflashing the rootfs of a working install

kShimC and ARMADA_BOOT stay as they are; only the `rootfs` partition is replaced (**everything on it is lost**). Build the image with the keys and UUIDs your kShimC was built with, so the new filesystem gets the UUID kShimC expects. If you no longer have that keys directory, rebuild it from the running system: `/usr/local/lib/y700-boot/armada-boot.env` and `armada-boot-p256.pub`, plus the private key from `/etc/y700-boot/` (copy it as root, keep it private). Then `fastboot flash rootfs out-rootfs/rootfs.simg`, `fastboot reboot`, and choose **Linux**. No setup step is needed: the installed kernel boots the new rootfs, and boot counting is already enabled.

### After the first boot

- `passwd` (the default is `alarm`); Wi-Fi: `nmcli device wifi connect <SSID> --ask`.
- SSH over USB-C (package `y700-usb-net`): the tablet is `10.55.0.1/24`; give the PC's USB network interface `10.55.0.2/24`, then `ssh alarm@10.55.0.1`.
- Packages: `sudo pacman -Syu`. `linux-y700` is held by `IgnorePkg`, because its modules must match the Image on ARMADA_BOOT.
- New kernel: publish the pinned kernel commit before pushing the package update, then wait for CI to publish the matching modules. RAM-test the local Image with `fastboot boot`; install the modules and run `sudo armada-boot-install` on the raw Image before rebooting. See [kernel updates](docs/IMAGE.md#moving-to-a-newer-kernel) and [boot recovery](docs/BOOT.md#boot-counting-and-fallback).

### Packages

GitHub Actions builds `packages/` in an Arch Linux ARM container on an arm64 runner and publishes an unsigned pacman repo on the release [`repository`](https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/tag/repository); the image already has it:

```ini
[tb322fc-archlinux]
SigLevel = Optional TrustAll
Server = https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/download/repository
```

`linux-y700` holds only the modules (and `linux-y700-headers`, plus the `als-bridge` module): the Image carries proprietary firmware and is built locally from the same commit. CI refuses to build when `packages/linux-y700` and `kernel/kernel.env` disagree.

## License

Scripts and patches: GPL-2.0-or-later (see `LICENSE`), unless a file says otherwise (`kernel/initramfs-init` carries its own GPL-3.0-or-later header). Docs: CC BY 4.0.
