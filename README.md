# tb322fc-archlinux

Arch Linux next to Android on the **Lenovo Legion Y700 Gen 4** (TB322FC, Snapdragon 8 Elite SM8750 "elden", 12 GB), booted through a **kShimC** menu from the stock, still-locked-format ABL.

This repo holds the boot-side install scripts, the kShimC patches and the research notes. Related repos:

| Repo | What |
| --- | --- |
| [tb322fc-linux-kernel](https://github.com/Alchemist-Aloha/tb322fc-linux-kernel) | Kernel (branch `y700-gen4-12g-linux-latest`, 7.4-rc5 base, board DTS, VRR, cameras, audio …) |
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
| `rootfs/build-rootfs.sh` | Builds the Arch Linux ARM rootfs image (ext4 + sparse): device packages, tablet-m3 + KDE, firmware, first-boot kit |
| `kshimc/build-kshimc-image.sh` | Builds the matching kShimC disk-boot `boot.img` (and a bare-kernel image for the first RAM boot) |
| `kshimc/make-keys.sh` | Creates the shared key directory: manifest key, kShimC key header, UUIDs, AOSP AVB test key + avbtool |
| `kshimc/patches/` | 3 patches on ArmadaOS-Freedom `06d4485c`: plain portrait English menu for TB322FC, DiskLinux entries in the packer, disk boot without the settings store |
| `kshimc/build-runtime.sh` | Builds the 4 MiB `kShimC.bin` runtime in an `ubuntu:24.04` container |
| `kshimc/build-boot-image.py` | Packs stock kernel + runtime + `ARMDSK1` disk descriptor into the stock `boot.img` and signs it |
| `kshimc/sign-kshim-boot.py` | AVB signing with the stock rollback index and properties |
| `kshimc/test-boot.sh` | Waits for fastboot and RAM-boots an image after a sha256 check |
| `kshimc/tablet/` | Tablet side: `armada-boot-prep` (one-time partition setup), `armada-boot-install` (install a kernel), `y700-slot-mark` + timer (boot counting), `boot-disk-manifest.py` |
| `kernel/initramfs-init` | The `/init` of the kernel's built-in initramfs (mounts `rootfs`, write-protects every other partition) |
| `kernel/arm64-builtin-dtb.patch` | `BUILTIN_DTB` support for arm64 |

Not included: firmware, vendor images, keys, boot images, Android partition backups. Firmware is extracted from Lenovo's ROM by `firmware/fetch-firmware.sh`.

## Install

Read `docs/BOOT.md` and `docs/RESEARCH-LOG.md` §29 and §32 first. You need: an unlocked bootloader, backups of every partition, an empty GPT partition named **`rootfs`** on UFS LUN 0 (this repo does not repartition; the author's is `sda17`), the unused 256 MiB `rawdump` partition (`sda14`), and a full dump of your Android `boot` partition (`stock-boot.img`).

**PC** (on Arch: `docker cmake ninja gcc clang lld llvm bc python openssl curl cpio gnupg libarchive e2fsprogs mtools 7zip android-tools qemu-user-static qemu-user-static-binfmt`):

```sh
# 0. Firmware from Lenovo's official ROM (10.2 GB download, sha256-checked; nothing proprietary is in this repo)
firmware/fetch-firmware.sh --out out-firmware            # or --rom <the .7z you already have>
# 1. Kernel Image with the firmware in its built-in initramfs (same commit/config as the CI linux-y700 modules)
kernel/build-kernel.sh --firmware out-firmware --out out-kernel
# 2. Shared keys and UUIDs (created once; keep this directory safe and private)
kshimc/make-keys.sh ~/tb322fc-keys
# 3. kShimC boot image + first-boot kernel image
kshimc/build-kshimc-image.sh --stock-boot stock-boot.img --keys ~/tb322fc-keys --kernel out-kernel/Image --out out-kshimc
# 4. Rootfs (root needed for loop mount and systemd-nspawn); packages come from the CI repo below
sudo rootfs/build-rootfs.sh --keys ~/tb322fc-keys --kernel out-kernel/Image --dtb out-kernel/sm8750-lenovo-elden.dtb \
    --firmware out-firmware [--sensor-state <dir>] --out out-rootfs
```

The image (design: [docs/IMAGE.md](docs/IMAGE.md)): Arch Linux ARM aarch64 base, the device packages, Hyprland with the [tablet-m3](https://github.com/Alchemist-Aloha/tablet-m3) shell as the default session and KDE Plasma as a second one, SDDM logging in `alarm` / `alarm` automatically (root is locked). `--desktop none` gives a console-only image. Sensor calibration is per device: run `firmware/collect-sensor-state.sh` on your tablet (as root, read-only) and pass its output with `--sensor-state`, or copy it later. `qcom/vpu/vpu35_p4.mbn` (video decode) is not in the ROM: add it with `--extra-firmware` to both scripts if you have it.

**Packages.** GitHub Actions builds `packages/` in an Arch Linux ARM container on an arm64 runner and publishes an unsigned pacman repo on the release [`repository`](https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/tag/repository):

```ini
[tb322fc-archlinux]
SigLevel = Optional TrustAll
Server = https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/download/repository
```

The kernel package `linux-y700` holds only the modules (and `linux-y700-headers`): the Image carries proprietary firmware and is built locally from the same commit (`kernel/kernel.env`). The image therefore has `IgnorePkg = linux-y700 linux-y700-headers`; update the Image and the package together.

**Tablet, in fastboot:**

1. Write the rootfs: `fastboot flash rootfs out-rootfs/rootfs.simg` (or `dd` `rootfs.img` from a recovery shell). It grows to the partition size on first boot.
2. First boot without touching any boot partition: `fastboot boot out-kshimc/linux-ramboot.img`. It logs `alarm` in (password `alarm`; change it).
3. One-time disk-boot setup on the tablet (the image already has the installer, key, fstab entry and slot-mark
   timer; this turns `rawdump` into ARMADA_BOOT and installs the first kernel). Skip it if the tablet already
   has ARMADA_BOOT, e.g. when reflashing the rootfs of a working install:
   ```sh
   sudo -i; cd /root/y700-boot-setup
   ./armada-boot-prep                # dry run: shows every change
   ./armada-boot-prep --apply        # rawdump → ARMADA_BOOT (re-installs the same files)
   armada-boot-install /root/y700-boot-setup/Image
   ```
4. Back in fastboot: `kshimc/test-boot.sh out-kshimc/boot.img <sha256>` RAM-boots the menu. Check that both **Android** and **Linux** entries boot.
5. Only then flash it: `fastboot flash boot_<current slot> out-kshimc/boot.img`. Unsigned images boot with `fastboot boot`, but a flashed one gets its slot marked unbootable; this one is signed.

Later kernels: `sudo armada-boot-install Image` on the tablet (modules into `/usr/lib/modules/<release>`), reboot. The previous kernel is kept as `recovery`; after 7 failed boots ABL switches to the other slot. Keep Android OTA off: it overwrites the inactive slot.

## License

Scripts and patches: GPL-2.0-or-later (see `LICENSE`), unless a file says otherwise (`kernel/initramfs-init` carries its own GPL-3.0-or-later header). Docs: CC BY 4.0.
