# Y700 Gen 4 boot design

How the tablet boots Android and Linux, how kernels are installed, and how it recovers.
State as of 2026-12-03 (history: [RESEARCH-LOG.md](RESEARCH-LOG.md) §2–§4, §29, §32).

## Boot chain

```
power on → stock ABL (locked image format: Android boot v4 + AVB) → active slot
  slot a (active since 2026-12-05, §35): boot_a = kShimC disk-boot menu [out-r2/boot.img, 737fa963…], init_boot_a = KernelSU
     ├─ "Android" → crDroid 6.6 kernel embedded in the menu → crDroid 13 (Android 17) on slot a partitions
     └─ "Linux"   → same ARMADA_BOOT path as below
  slot b (fallback): boot_b = kShimC disk-boot menu          [~/y700/kshim/build-disk/out-r2/boot.img, 737fa963…]
     ├─ "Android" → crDroid 16 on slot b partitions (data is already upgraded to Android 17: likely broken)
     └─ "Linux"   (default after 8 s) → kShimC reads ARMADA_BOOT (/dev/sda14):
                    signed manifest → kernel.img + initramfs.img + board.dtb → 7.4.0-rc5-elden
                    → built-in initramfs /init → root=PARTLABEL=rootfs (/dev/sda17) → Arch, Hyprland
  The self-contained Linux image (vrr-74r3, 28a07ada…) is no longer on any slot; RAM-boot it with
  `fastboot boot ~/y700/kshim/crdroid/vrr-74r3/signed/boot.img` if ARMADA_BOOT breaks.
```

- **ABL** is stock and cannot be replaced (OpenABL needs secure boot off). It only boots signed Android boot images, so everything is wrapped in one.
- **kShimC** is a 4 MiB menu/loader runtime appended to the stock Android kernel inside `boot.img` (MultiBootKernelPatcher). Our build: plain portrait English TERMINAL menu, volume keys move, power selects.
- **The Linux kernel** has the DTB built in (`BUILTIN_DTB`), a forced command line (`CMDLINE_FORCE`: `console=tty0 … root=PARTLABEL=rootfs`) and an embedded initramfs. It ignores what kShimC passes as DTB, bootargs and initrd.

## Two kinds of kShimC image

| | Disk boot (`boot_b`) | Self-contained (`boot_a`) |
| --- | --- | --- |
| Linux kernel | read from `ARMADA_BOOT` at boot | embedded in the image |
| Kernel update | `sudo armada-boot-install <Image>`, no flashing | repack + sign + flash |
| Runtime | `build-disk/src/build/tb322fc-plain-disk/kShimC.bin` (`5394d632…`, disk boot + our key) | `kshim/runtime-plain/kShimC.bin` (`d04aea12…`) |
| Built with | `build-disk/build-boot-image.py` (PC) | `build-kshim-arch.py` with `~/build/kshim-tools-plain` (tablet), then signed on the PC |
| Menu entries | Android (base) + Linux (`DiskLinux`, 64-byte `ARMDSK1` descriptor) + shim | Android (base) + Linux (embedded Image + DTB + initrd blob) + shim |

Both are signed the same way: `sign-kshim-boot.py` with the AOSP AVB test key (`~/y700/kshim/keys/testkey_rsa4096.pem`, pubkey sha1 `2597c218…`), the stock crDroid rollback index `1788220800` and properties from `~/y700/kshim/crdroid/stockref/boot.img`. **Unsigned images (AVB `NONE`) boot with `fastboot boot` but a flashed one gets the slot marked unbootable.**

## ARMADA_BOOT (disk boot)

- **Partition**: `/dev/sda14`, 256 MiB, formerly the Qualcomm `rawdump` (never written; backup in `~/y700-boot-backup/`). GPT name `ARMADA_BOOT` (kShimC finds it by name), type Linux filesystem (so crash-dump firmware ignores it), ext4 with fs UUID `<armada-boot-fs-uuid>` (baked into the boot image's descriptor; kShimC rejects any other UUID).
- **ext4 constraints** (kShimC's reader): 4 KiB blocks, 256-byte inodes, extents; incompat limited to filetype, extents, recover, 64bit, flex_bg, csum_seed. No journal replay, so writes are synced.
- **Layout** (`/boot/armada/armada/…`):

  | File | Content |
  | --- | --- |
  | `boot/kernel.img` | raw ARM64 Image, ≤ 128 MiB |
  | `boot/initramfs.img` | must be non-empty: a 512-byte empty cpio (the Image embeds its initramfs) |
  | `boot/TB322FC/board.dtb` | `elden-kshim.dtb` + `/chosen/armada,release-commit` = kernel SHA-256 |
  | `boot/TB322FC/manifest.bin` | 160 B `ARMBTV1`: board 1, sizes + SHA-256 of kernel, initramfs, DTB |
  | `boot/TB322FC/manifest.sig` | DER ECDSA P-256 signature (key `armada-boot-p256`, pubkey compiled into kShimC) |
  | `boot/binding.bin` | 152 B `ARMDEP1`; commit = kernel SHA-256 (must equal the DTB's release-commit) |
  | `recovery/…` | Same layout: the kernel installed before the current one (no menu entry; manual rollback) |

- **Install**: `sudo armada-boot-install <Image> [--dtb f] [--initramfs f]` (tablet). It lifts the partition's write protection, stages and signs a new set in `.new`, verifies the signature, moves `boot` → `recovery` and `.new` → `boot`, syncs, restores protection, and puts the slot on trial (below). Modules are separate: install them into `/usr/lib/modules/<release>`.
- **Write protection**: the kernel's built-in initramfs runs `blockdev --setro` on every partition except the rootfs. `ARMADA_BOOT` is mounted `ro,noatime,nofail 0 0` and only made writable by the installer.

## Boot counting and fallback

Qualcomm A/B state lives in the GPT attribute bits of `boot_a` (`/dev/sde12`) and `boot_b` (`/dev/sde45`): 48–49 priority, 50 active, 51–53 retry count, 54 successful, 55 unbootable. ABL decrements the retry count of an unmarked slot on each boot and switches slots at 0.

- `y700-slot-mark-good.timer` (90 s after boot) → `y700-slot-mark good`: marks the active slot successful with 7 retries. Writes nothing if already marked.
- `armada-boot-install` → `y700-slot-mark trial`: clears "successful", 7 retries. A new kernel has 7 boots to reach a good boot.
- `sudo /usr/local/lib/y700-boot/y700-slot-mark show`: print both slots.
- Every write lifts `sde`'s write protection for one `sfdisk --part-attrs`, verifies all other GPT entries are unchanged, and restores protection.

| Failure | What happens | Recovery |
| --- | --- | --- |
| New kernel panics or hangs (never reaches 90 s up) | ABL retries 7 times, then boots slot a (kernel #12) | Fix/reinstall the kernel from slot a's Linux, then `fastboot set_active b` (or roll back the directories) |
| kShimC cannot load the disk set (missing file, bad signature/hash, UUID mismatch) | kShimC falls back to menu entry 0: **Android** (which marks slot b good) | Reboot to fastboot; `fastboot boot ~/y700/kshim/crdroid/vrr-74r3/signed/boot.img` or `fastboot set_active a`; reinstall a kernel |
| Bad disk-boot image on boot_b | ABL fails slot b → slot a | Reflash `boot_b` from `build-disk/out-r2/boot.img` |
| Everything broken | | Fastboot (Power + Vol-), EDL as last resort; Android partitions are in `android-backup/` |

## Fastboot procedures (PC)

- Get to fastboot from Linux: `ssh y700 sudo -n systemctl reboot --reboot-argument=bootloader` (allowed by `/etc/sudoers.d/90-avr-test`), or Power + Vol- from off.
- **Test without flashing**: `fastboot boot <boot.img>` (RAM boot). Only images with a kernel: the TWRP recovery image has none and fails (`Bad Buffer Size`), and that failed attempt left the current slot marked **unbootable** (device stays in fastboot) until `fastboot set_active <slot>` (§34). Helpers: `~/y700/kshim/build-disk/test-boot.sh <img> <sha256>`, `kernel/elden-7.4/out-*/test-boot.sh`.
- **Flash**: scripts check sha256, `current-slot == b`, `unlocked == yes` and product (`elden_prc_wifi`) before writing: `build-disk/flash-disk-r2.sh` (boot_a + boot_b), `kshim/crdroid/flash-*.sh` (boot_b only).
- `fastboot set_active b|a` resets that slot's retry count.
- Android OTAs write the inactive slot and switch slots: keep automatic updates off.
- **Since §35 slot a is active**: the flash scripts' `current-slot == b` check and the slot-mark/boot-counting notes above (written for slot b) are not yet re-checked for slot a.

## Rebuilding kShimC

Only needed when the menu or runtime changes. Full steps in [RESEARCH-LOG.md](RESEARCH-LOG.md) §32 "Guide: rebuild kShimC". In short: commit in `kernel/kshim-disk` (branch `y700-disk-boot`) → rsync into `kshim/build-disk/src` → `build-runtime.sh` in Docker → `build-boot-image.py` → `test-boot.sh` → flash boot_b.

Our kShimC patches on top of upstream ArmadaOS `06d4485c`:

| Commit | Change |
| --- | --- |
| `d7595f04` | Plain portrait English profile `tb322fc_plain_defconfig` (rotation 0, TERMINAL style, DejaVu Sans Mono subset, larger text, "Linux" names) |
| `924e51fc` | Packer: `Type=DiskLinux` entries (manifest type 7) |
| `5f0f4779` | Disk boot without the ArmadaOS `ARMADA_BACKUP` settings partition (claims UFS LUN 0 directly) |

Upstream facts worth knowing: disk-boot failures are silent (the boot log needs `ARMADA_BACKUP`); never edit the pinned `kshim-build-boot.py` (the wrapper checks its sha256 `01f698ba…`, rename entries in `arch-explicit-layout.patch` instead); the kShimC DTB must not carry nodes kShimC adds itself (ramoops, `/chosen/framebuffer`, memory).
