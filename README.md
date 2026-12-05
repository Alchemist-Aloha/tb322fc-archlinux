# tb322fc-linux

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
| `docs/BOOT.md` | Boot chain, kShimC images, ARMADA_BOOT layout, boot counting, recovery |
| `docs/KERNEL.md` | Kernel build, RAM-boot test, install, test checklist |
| `docs/COMPONENTS.md` | Hardware status (display/VRR, touch, audio, sensors, cameras, NPU …) and userspace stack |
| `docs/RESEARCH-LOG.md` | Dated log of everything tried, including failures |
| `kshimc/patches/` | 3 patches on ArmadaOS-Freedom `06d4485c`: plain portrait English menu for TB322FC, DiskLinux entries in the packer, disk boot without the settings store |
| `kshimc/build-runtime.sh` | Builds the 4 MiB `kShimC.bin` runtime in an `ubuntu:24.04` container |
| `kshimc/build-boot-image.py` | Packs stock kernel + runtime + `ARMDSK1` disk descriptor into the stock `boot.img` and signs it |
| `kshimc/sign-kshim-boot.py` | AVB signing with the stock rollback index and properties |
| `kshimc/test-boot.sh` | Waits for fastboot and RAM-boots an image after a sha256 check |
| `kshimc/tablet/` | Tablet side: `armada-boot-prep` (one-time partition setup), `armada-boot-install` (install a kernel), `y700-slot-mark` + timer (boot counting), `boot-disk-manifest.py` |
| `kernel/initramfs-init` | The `/init` of the kernel's built-in initramfs (mounts `rootfs`, write-protects every other partition) |
| `kernel/arm64-builtin-dtb.patch` | `BUILTIN_DTB` support for arm64 |
| `tools/charge-threshold/` | Charge limit daemon (`y700-charged`) override |
| `tools/vaapi/` | VA-API (Iris) test scripts |

Not included: firmware, vendor images, keys, boot images, Android partition backups. Pull firmware from your own device.

## Install outline

The steps the author followed; read `docs/BOOT.md` and `docs/RESEARCH-LOG.md` §29 and §32 first.

1. **Partitions.** Arch rootfs on a GPT partition named `rootfs` (see the log for how the space was made). Back up every partition.
2. **Keys** (keep them safe; losing the private key means rebuilding kShimC):
   ```sh
   openssl ecparam -name prime256v1 -genkey -noout -out armada-boot-p256.pem
   openssl ec -in armada-boot-p256.pem -pubout -out armada-boot-p256.pub
   { echo '#pragma once'; echo '#include <stdint.h>'
     echo 'static const uint8_t armada_disk_boot_key[65] = {'
     openssl ec -in armada-boot-p256.pem -pubout -outform DER 2>/dev/null | tail -c 65 | xxd -i
     echo '};'; } > armada_disk_boot_key.h
   ```
   Boot images are signed with the public AOSP AVB test key (`testkey_rsa4096.pem` from AOSP `external/avb`).
3. **kShimC runtime.** Check out ArmadaOS-Freedom at `06d4485c`, `git am kshimc/patches/*.patch`, then build in Docker:
   ```sh
   docker run --rm -e HOST_UID=$(id -u) \
     -v $PWD/armadaos-freedom/devices/lenovo-tb323fu/boot/kshim-success-source:/src \
     -v $PWD/keys:/keys:ro -v $PWD/kshimc/build-runtime.sh:/build.sh:ro ubuntu:24.04 bash /build.sh
   ```
   The packer (`MultiBootKernelPatcher`) is built from `packages/kshim-tools/vendor/packer` of the same checkout.
4. **Boot image.** Pick UUIDs (`uuidgen` for ARMADA_BOOT, the rootfs ext4 UUID), then run `kshimc/build-boot-image.py --runtime kShimC.bin --boot-uuid … --root-uuid …` with `--stock-boot`, `--key`, `--packer`, … pointed at your files (`--help` lists them).
5. **Test, then flash.** `kshimc/test-boot.sh boot.img <sha256>` RAM-boots it. Only after the menu and both entries work, `fastboot flash boot_<slot> boot.img`. Unsigned images boot with `fastboot boot` but a flashed one gets its slot marked unbootable.
6. **Tablet, one time.** Copy `kshimc/tablet/` to the tablet with `armada-boot.env` (from the `.example`), the private key, the board DTB and a 512-byte empty cpio, then `sudo ./armada-boot-prep` (dry run) and `sudo ./armada-boot-prep --apply`. It refuses anything but the 256 MiB `rawdump` partition.
7. **Kernels.** Build per `docs/KERNEL.md`, then `sudo armada-boot-install Image`. The previous kernel is kept as `recovery`; boot counting falls back to the other slot after 7 failed boots.

## License

Scripts and patches: GPL-2.0-or-later (see `LICENSE`), unless a file says otherwise (`kernel/initramfs-init` carries its own GPL-3.0-or-later header). Docs: CC BY 4.0.
