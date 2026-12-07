# Lenovo Legion Y700 Gen4 (TB322FC) — Linux setup notes

Last updated: 2026-12-07

Dated research log; some Android installation entries are omitted. Current guides: [BOOT.md](BOOT.md), [KERNEL.md](KERNEL.md), [COMPONENTS.md](COMPONENTS.md).

## 1. Device snapshot (2026-12-03)

| Item | Value |
| --- | --- |
| Device | TB322FC (`elden`), SM8750, 12 GB RAM, unlocked bootloader |
| Android | crDroid 16 on slot **b** (§12); slot a still holds Lineage system partitions, unused |
| Arch Linux | GPT partition 17 `rootfs` (`/dev/sda17`, ext4, ~145 GiB), PARTUUID `<rootfs-partuuid>` |
| Kernel | `7.4.0-rc5-elden` (`y700-gen4-12g-linux-latest`), loaded by kShimC from `ARMADA_BOOT` (§32); modules in `/usr/lib/modules/7.4.0-rc5-elden` |
| Active slot | **b** |
| boot_b | kShimC **disk-boot** menu (§32): Android / Linux (default after 8 s); Linux = kernel on `ARMADA_BOOT`, so kernel updates need no flashing |
| boot_a | **last-known-good** self-contained kShimC image (`vrr-74r3`, kernel #12 embedded, §32); ABL falls back to it if slot b fails 7 boots |
| ARMADA_BOOT | `/dev/sda14` (former `rawdump`), ext4, mounted read-only at `/boot/armada` (§32) |
| Recovery | TWRP on both recovery slots (no kernel of its own; borrows the active slot's boot kernel) |
| Login | SDDM autologin `<user>` → `hyprland.desktop`; Hyprland starts Noctalia via `~/.config/hypr/tablet.lua` |
| Access | `ssh y700` (user <user>, login shell fish → send commands through `bash -s`); sudo needs a password |

## 2. Boot chain

```
power on → stock ABL → slot b → boot_b = kShimC menu
                                  ├─ 原厂 Android → stock boot_b kernel → Android (slot b partitions)
                                  └─ 机身 Linux   → 7.2.8-y700+ (built-in 12 GB DTB, forced cmdline,
                                                    embedded initramfs) → root=PARTLABEL=rootfs → Arch
fastboot set_active a → boot_a = plain Arch, no menu
```

### Common commands (PC side)

`fastboot` = `~/develop/Android/Sdk/platform-tools/fastboot`

| Task | Command |
| --- | --- |
| Enter bootloader fastboot | Volume Down + Power (from off), or `adb reboot bootloader` from Android |
| Plain Arch (no menu) | `fastboot set_active a` |
| Back to the menu | `fastboot set_active b` |
| Restore stock Android boot | `fastboot flash boot_b ~/y700/twrp/stock-backup/boot_b.img` |
| Restore plain Arch boot_a | `fastboot flash boot_a ~/y700/arch/boot-12g.img` |
| Test an image without writing | `fastboot boot <image>` |
| TWRP | reboot to recovery; the kShimC menu appears; pick 原厂 Android |

Note: TWRP's userspace fastboot (`fastbootd`, `is-userspace: yes`) can't `fastboot boot`; use `fastboot reboot bootloader` first.

## 3. Slot retry counter (important)

- Arch never marks a slot "successful". Each Linux boot lowers that slot's retry count (7 → 0).
- At 0, or when a boot fails, the bootloader marks the slot **unbootable**. It then drops to fastboot (it did not switch slots), and even `fastboot boot` fails with `Failed to load/authenticate boot image: Load Error`.
- Fix: `fastboot set_active b` (or `a`) resets the count to 7 and clears the unbootable flag. Booting Android also marks slot b successful.
- Check: `fastboot getvar slot-retry-count:b`, `slot-unbootable:b`, `slot-successful:b`.
- Done 2026-12-03: `y700-slot-mark-good.timer` marks the active slot successful 90 s after boot, and kernel installs put the slot on trial (§32).

## 4. kShimC menu (boot_b)

### Files

| Path | What |
| --- | --- |
| `~/y700/kshim/signed/boot.img` | **flashed image**, sha256 `a137575af470f97d6b97dd57974b1219aad5f4df76a9ee6fb9a0b441b3d7f5a6` |
| `~/y700/kshim/boot-kshim-b.img` | same payload, unsigned (NONE footer): `fastboot boot` only |
| `~/y700/kernel/inputs/kshim/elden-kshim.dtb` | DTB handed to kShimC (see below) |
| `~/y700/kernel/inputs/kshim/elden-12g.dtb` | 12 GB DTB extracted from the 7.2.8 kernel |
| `~/y700/kernel/inputs/kshim/Image-7.2.8-y700-12g` | Linux payload (kernel from boot-12g.img) |
| `~/y700/twrp/stock-backup/boot_b.img` | stock Android boot_b, sha256 `e6352a26…` (= Android base) |
| tablet `~/build/kshim-freedom/` | kshim-freedom recipe (pkgrel 6), built with `makepkg --nodeps`, not installed |
| tablet `~/build/kshim-tools-local/` | tool copy with the raised loader budget (below) |
| tablet `~/build/venv` | Python venv with `kconfiglib` (not in Arch ARM repos) |

### Rebuild procedure (on the tablet)

```sh
L=~/build/kshim-tools-local; B=~/build
python $L/build-kshim-arch.py --builder $L/kshim-build-boot.py --manifest $L/freedom-sources.json \
  --stock-boot $B/stock-boot_b.img --runtime $L/kShimC.bin --image $B/Image-7.2.8-y700-12g \
  --dtb $B/elden-kshim.dtb --initrd $B/empty-initrd.cpio --packer $L/MultiBootKernelPatcher \
  --unpacker $L/UnpackTool --repacker $L/repack_boot_v4.py --avbtool $L/avbtool.py \
  --out $B/kshim-out --root-partuuid <rootfs-partuuid> \
  --header-template $B/stock-boot_b.img --cmdline "$(cat cmdline.txt)"
# output: $B/kshim-out/arch/boot.img (unsigned)
```

Then sign it on the PC. The stock image must be named `boot.img` for avbtool:

```sh
cd ~/y700/kshim && cp ~/y700/twrp/stock-backup/boot_b.img stockref/boot.img
python3 ~/y700/arch/src-master/packages/kshim-freedom/sign-kshim-boot.py \
  --image boot-kshim-b.img --stock-boot stockref/boot.img \
  --key ~/y700/kshim/keys/testkey_rsa4096.pem \
  --out signed/boot.img --avbtool ~/y700/arch/src-master/tools/avbtool --header-template stockref/boot.img
```

Test with `fastboot set_active b && fastboot boot signed/boot.img`, then `fastboot flash boot_b signed/boot.img`.

### Lessons learned

1. **An image must be signed before flashing.** `build-kshim-arch.py` outputs an AVB footer with `--algorithm NONE`. `fastboot boot` accepts it, but a flashed boot_b got slot b marked unbootable. Signing with the test key (same key as boot_a, `2597c218…`) plus the stock rollback index and properties fixed it.
2. **The kShimC DTB must not carry nodes that kShimC adds itself.** With an enabled `ramoops` node, the Linux entry silently fell back to Android (`tb323fu_ramoops_bind`: "Any other ramoops node conflicts"). `elden-kshim.dtb` = the 12 GB DTB with ramoops, splash-region and `/chosen/framebuffer` disabled, the `memory@a0000000` node removed (kShimC supplies the bootloader's map), and `mdss`'s `memory-region` removed. These are the same edits Freedom's DTS makes. The 7.2.8 kernel ignores this DTB and uses its own built-in one.
3. **Loader budget.** The builder only trusts the `.259` stock hash; for others it caps the raw payload at 128 MiB. Ours is 143 MB: stock kernel 36.7 MB + Linux Image 99 MB + 4 MiB runtime, with an empty initrd because the Image embeds its initramfs. The local copy raises the cap to the `.259`-measured 254,713,856 bytes. The `.229` bootloader has loaded it fine (3 boots).
4. Android OTA updates would overwrite boot_b. Keep automatic system updates off.

## 5. Running kernel provenance (7.2.8-y700+)

| Item | Value |
| --- | --- |
| Build repo | [h0cheung/tb322fc-linux](https://github.com/h0cheung/tb322fc-linux) `a4d6992` (2026-10-17), CI run `39049176880`, `build-arch.yml` |
| Kernel source | [h0cheung/tb322fc-linux-kernel](https://github.com/h0cheung/tb322fc-linux-kernel) `bf96c3d` = tip of `v7.2.8-elden` (no newer branch exists) |
| Config | `configs/kernel.config` at `a4d6992` (matches `/proc/config.gz` apart from ~40 symbols that depend on the compiler) |
| Toolchain | Ubuntu clang 18.1.3, `LLVM=1`, ThinLTO, no MODVERSIONS, no module signing, BTF on |
| Recipe | `scripts/ci/build-kernel.sh` → `scripts/build-boot.sh`: BusyBox initramfs from `configs/initramfs.list`; `BUILTIN_DTB` + `CMDLINE_FORCE` + embedded initramfs; `mkbootimg` v4, empty ramdisk; AVB test key, 96 MiB |
| Release string | `7.2.8` + `-y700` + `+` (not a tagged commit) |
| 12 GB fix | not in the build; the built-in DTB's memory node was patched afterwards with the tablet's real `/proc/device-tree/memory/reg` (`~/y700/arch/bootx/tablet-mem.reg`) → `boot-12g.img` |

`~/y700/arch/src-master` is a newer revision of the build repo: same kernel pin, but the native Freedom packaging (`linux-freedom` 7.2.6, kShim, `patches/freedom/0001…0017`).

DKMS won't work on the running kernel: no headers, the dirty vermagic can't be reproduced, and BTF/LLVM must match. It works with a self-built kernel plus its headers package (`linux-freedom-headers` + `als-bridge-dkms` pattern).

## 6. Freedom 7.2.6 direct-boot test (removed)

ArmadaOS-Freedom `main` `2f1d2eb` (Linux 7.2.6 + 318 patches, clang 23) reached the desktop through a direct `fastboot boot`, but Wi-Fi failed. The kernel, modules and build tree have been deleted. Findings:

- A direct boot needed: the arm64 `BUILTIN_DTB` option ported from h0cheung `dc7d14dc64c8` (`~/y700/kernel/inputs/arm64-builtin-dtb.patch`), the 12 GB memory node re-added, and the splash handoff restored (simplefb, splash reservation, `mdss` `memory-region`, ramoops). Without those, the screen went black and nothing reached the journal.
- The initramfs extracted from the running kernel (`~/y700/kernel/inputs/initramfs.cpio`) works unchanged.
- Freedom firmware paths are now symlinked in `/usr/lib/firmware` (harmless for 7.2.8):
  - `qcom/sm8750/lenovo/elden/gen80000_zap.mbn` → `qcom/sm8750/gen80000_zap.mbn` (without it: GPU down, black screen)
  - `ath12k/WCN7860` → `PEACH`
  - `qca/lenovo/tb322fc/brhbtnv20.bin` → `qca/brhbtnv20.bin`
- Wi-Fi: Freedom does the WCN7861 TME-L setup in the Bluetooth driver (patch 0227). `ath12k` probed at 2.8 s and stalled in QMI; Bluetooth finished at 28.5 s. h0cheung does TME-L, AUX_UC and PDC votes inside `ath12k`.
- Also seen: RTC read 1970, ADSP "Handover signaled" spam (965×), UFS without MCQ.
- Script: `~/y700/kernel/make-boot.sh`; logs: `~/y700/kernel/build.log`, `make-boot.log`.

## 7. Other Y700 Gen4 projects (2026-11-20)

| Project | Base | Notes |
| --- | --- | --- |
| [xiaquwan1001 elden-linux](https://github.com/xiaquwan1001/lenovo-legion-y700-gen4-tb322fc-elden-linux) | stable 7.3.6 (rebased 2026-11-29) | Most advanced: CDSP, DisplayPort, USB NCM/ACM gadget, camera, Waydroid, UEFI chain boot, Adreno 830v1 GPU rendering. Most active upstreamer: series kept in `patches/upstream/` (elden board DTS v11, dwc3 v17, wl2868c v12, camss SM8750, aw86927 haptics, aw88461 amp v3, battmgr SDP, DPU gamma LUT, DSI PHY/PLL, NT36536 touch prep) |
| [h0cheung/tb322fc-linux](https://github.com/h0cheung/tb322fc-linux) | 7.2.8 | Original base of this kernel; idle since 2026-11-08 (kernel repo since 2026-10-17) |
| [GEEKiDoS/tb322fc-linux](https://github.com/GEEKiDoS/tb322fc-linux) | 7.2 | The original version of the h0cheung tree |
| [5aaee9/nixos-tb322fc-linux](https://github.com/5aaee9/nixos-tb322fc-linux) | 7.2.15 + v7.2.8-elden stack | NixOS; stock ABL → kShimC → U-Boot EFI → systemd-boot menu on boot_a; marks the A/B slot successful with `qbootctl -m` (our §3 TODO) |
| [ArmadaOS-Freedom](https://github.com/ArmadaOS-Freedom/armadaos-freedom) | 7.2.6 | kShimC multi-boot (kShimC source snapshot used for §29), Steam gaming mode; kernel patch queue in `packages/kernel/patches/series`. Local clone `~/y700/kernel/armadaos-freedom` |
| [skywalker512/armada-tb322fc](https://github.com/skywalker512/armada-tb322fc) | — | research, status matrix |
| [retro98boy/lenovo-elden-sensors](https://github.com/retro98boy/lenovo-elden-sensors) | userspace | packaged SSC sensor stack; 0.5.x adds bypass-charging daemon and GUIs |
| [sunflower2333/kShimC](https://github.com/sunflower2333/kShimC) (`feature/2610`) | — | kShimC upstream (boot menu runtime) |
| [yzddmr6/linux-sm8750](https://github.com/yzddmr6/linux-sm8750) | 7.4-rc2 | Full kernel tree for other SM8750P tablets (Xiaomi Pad 8 Pro, OnePlus Pad 2 Pro). Very active; generic SM8750 fixes worth mining: Type-C/QMP-combo/dwc3 role and orientation, battmgr, ath12k WCN7860, rpmh regulator, drm/msm VM_BIND |
| [JohnTheFarm3r/erhai-linux](https://github.com/JohnTheFarm3r/erhai-linux) | — | OnePlus Pad 3 (SM8750) kernel: battmgr bypass charging, stepped thermal throttling |
| [WYR-233/y700-linux-archive](https://github.com/WYR-233/y700-linux-archive) | — | Archived TB322FC port: config, DT, scripts, post-mortem notes |
| [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) | — | Gen 5 (TB323FU, SM8850): different SoC, reference only |

Upstream: Pengyu Luo's board DTS [v1](https://patchew.org/linux/20260719093226.197740-1-mitltlatltl@gmail.com/) / [v2](https://lkml.iu.edu/2607.3/03457.html) (July 2026), reviewed; xiaquwan's elden DTS is at v11 (2026-11-26). As of next-20261202 **no elden board DTS is in linux-next** (only sm8750-mtp/qrd). See §30 for the 2026-12-02 check.

Boot menus: **OpenABL does not work** on this tablet. Its [images](https://github.com/OpenHandheldCollective/OpenABL) are signed with Qualcomm test keys and need secure boot off ([issue #59](https://github.com/OpenHandheldCollective/OpenABL/issues/59)); the 5aaee9 project's TB322FC trial crash-looped and needed EDL to restore the stock ABL. kShimC (used here) is the most supported option.

## 8. Candidate kernel additions (onto `v7.2.8-elden`)

| # | Addition | Source | Why |
| --- | --- | --- | --- |
| 1 | ath12k connection-loss timer (`0012`), MHI timeout (`0001`) | xiaquwan `patches/` | Wi-Fi drops |
| 2 | ath12k scan-cancel drain | `src-master/packages/linux-freedom/ath12k-scan-cancel.patch` | `SCAN-FAILED -16` after resume |
| 3 | WCN7861 IBS deep-sleep off (`0004`) | xiaquwan | Bluetooth stability |
| 4 | UFS MCQ, ESI restore, clock-scaling deadlock | local `linux-freedom` patches | speed, hangs under load |
| 5 | q6v5 handover IRQ fix | upstream `bb7c5d6f5b41` + local patch | ADSP log spam |
| 6 | DSI wake/cold-boot recovery | local `dsi-*`; xiaquwan `q28-dsi-*` | display reliability |
| 7 | DisplayPort | xiaquwan (7.3.1) | external display |
| 8 | USB NCM/ACM gadget | xiaquwan config fragments | SSH over USB-C |
| 9 | DSPP gamma LUT, thermal trips, flash-LED NTC, CDSP | xiaquwan; h0cheung `master` | colour, thermal, NPU |

Approach: a patch queue on the pinned base, rebuilt with the `build-boot.sh` recipe plus the 12 GB DTB patch, and tested with `fastboot boot`. For the kShimC menu, re-pack the new Image as the Linux entry and re-sign.

## 9. Desktop login

- `/etc/sddm.conf.d/20-autologin-user.conf`: `[Autologin] User=<user>`, `Session=hyprland.desktop`, `Relogin=false`.
- The previous `30-default-session.conf` (forced Plasma) and `99-disable-autologin.conf` are in `/etc/sddm.conf.d.bak/`; move them back to undo.
- Hyprland (Lua config `~/.config/hypr/hyprland.lua`) loads `tablet.lua`, which starts `noctalia`, `kwalletd6`, autorotate, autobrightness, `power-policy` and the `floatkb` touch keyboard.
- With autologin, KDE Wallet may prompt for a password; rely on Noctalia's lock screen.

## 10. Other device notes

- Sensors work via SSC after copying Android data into `/var/lib/hexagonrpc`. DSP libraries come from the `dsp_b` partition. `sensors/state` must hold `persist/sensors/registry`. Calibration backup: `~/y700/persist-sensors-backup`.
- Any new kernel or boot image from h0cheung needs the 12 GB DTB memory patch before it boots on this unit.
- Stock backups: `~/y700/twrp/stock-backup/{boot_a,boot_b,recovery_a}.img` + `SHA256SUMS`.

## 13. Local kernel build 7.2.8-elden (2026-11-22)

- Source `bf96c3d` + 12 GB memory map in the DTS only; Ubuntu 24.04 clang 18.1.3 in Docker. Rebuild: `~/y700/kernel/elden-7.2.8/run.sh` → `out/` (boot.img sha256 `70c352c3…`, Image, modules tarball). `boot.img` is packed on the host because Ubuntu's `mkbootimg` lacks `gki`.
- Release name `7.2.8-elden`; its modules sit beside `7.2.8-y700+` on the tablet.
- Tested with `fastboot boot` (slot b, nothing flashed): Wi-Fi, BT powered, display/Hyprland, audio card, touch, ADSP, charging, als-bridge all up; no failed units; no new kernel error types vs the previous boot. Not tested: suspend, sound output, camera, sensor readings, DP.
- Kernel work happens on the fork `Alchemist-Aloha/tb322fc-linux-kernel` (`origin`; h0cheung = `upstream`, push disabled). Local tree `~/y700/kernel/elden-7.2.8/linux`, branch `y700-12g` (v7.2.8-elden + 12 GB map commit; `build.sh` no longer patches the DTS).
- Not in the kShimC menu yet; a normal reboot returns to 7.2.8-y700+.

## 14. Local kernel build 7.3.5-elden (2026-11-22)

- v7.3.5 + 81 commits, branch `y700-gen4-12g-7.3.5` (worktree `~/y700/kernel/elden-7.3.5/linux`, sharing the git store of the 7.2.8 tree; local only, not pushed). Rebuild: `~/y700/kernel/elden-7.3.5/run.sh`.
- Tested with `fastboot boot` (nothing flashed): display/Hyprland, Wi-Fi, BT powered, charging, audio devices, als-bridge, H.264 hw decode (bit-exact vs software); no new warning types vs 7.2.8. Not tested: sound output, camera, BT pairing, sensor readings, suspend.
- Dropped vs 7.2.8: iris frame interval fix (upstream) and the DT `iris-iova` reservation (7.3's driver reserves 0–0x25800000 itself; both together = iris probe -12).
- Adapted: DSI bridge → atomic callbacks, msm_fbdev, SM8750 sound card uses 7.3's MI2S flags, rpmhpd retention flag removed (7.3 skips it globally), ath12k rx desc count helper.
- Embedded initramfs is zstd: with gzip the boot.img is ~225 KB over 96 MiB.

## 15. VA-API on Iris (2026-11-22)

- Kernel: Radxa patches 0001 (decode-order), 0003 (deblocking), 0004 (error timestamps) on `y700-gen4-12g-7.3.5`; only `qcom-iris.ko` changes (Iris is `=m`). Swap/undo: `~/vaapi/iris-swap.sh` on the tablet.
- Userspace: radxa-pkg/libva-v4l2 1.1.1 (`0980a1d`), built on the tablet with `-Dcdsp_vpp=disabled` in `~/vaapi/libva-v4l2/build`; install/undo: `~/vaapi/install-driver.sh`. Test: `~/vaapi/test-vaapi.sh`.
- Verified: 1080p60 H.264, HEVC, HEVC Main10, VP9 decode bit-exact vs software; 4K HEVC decode ~7x real time; 3 parallel decodes; survives SIGKILL mid-decode; H.264/HEVC encode (H.264 SSIM 0.9896 vs x264 0.9909 at 8M). AV1 not enabled (patch 0005 needs porting).
- Chromium 158 (no V4L2 decoder built in) uses `~/.config/chromium-flags.conf`.
- Charge limit: firmware ignores charge_control_*_threshold; `~/y700/charge-threshold` overrides y700-charged to enforce 80/70 via constant_charge_current=0.

## 16. Local package repo (2026-11-22)

- Recipes: `~/y700/y700-pkgs` (local git, no remote; copy on the tablet in `~/y700-pkgs`): `linux-y700` + `linux-y700-headers` 7.3.5-1, `qcom-va-driver` 1.1.1-1, `y700-charge` 20261006-2.1. Built on the tablet with makepkg (output in `~/.cache/makepkg/pkgs`).
- `sudo bash setup-repo.sh` → `/srv/y700-repo`, `[y700]` above `[tb322fc]` in pacman.conf, installs; `publish` for later builds.
- The VA-API driver fails on 7.2.8-y700+ (no decode-order control), verified; plain v4l2m2m works there. Headers verified by building als-bridge natively with clang 23.
- h0cheung's `[tb322fc]` repo: online, frozen since 2026-10-25, unsigned, no kernel packages. Do not run steamos-update/tb322fc-update (installs the Freedom kernel and writes boot_a).

## 17. AV1 fix and 7.3.5 menu (2026-11-22)

- Grey flicker in Chromium/YouTube = AV1: without Radxa patch 0005 (hidden frames returned as errors) the VA driver paints visible frames grey (78/120 correct). Ported 0005 to `y700-gen4-12g-7.3.5` (`0036733ad`); now 120/120 for AV1 8/10-bit, VP9, H.264, 240/240 for AV1 1080p60. Test: `~/vaapi/av1-test.sh` on the tablet. Contrary to the sm8750-video-accel notes, AV1 decode works here.
- `linux-y700` 7.3.5-2 carries the fixed qcom-iris.ko.
- 7.3.5 kShimC menu: `~/y700/kshim/crdroid/signed-735/boot.img` sha256 `2a385fd9…` (crDroid base + 7.3.5 Image `a4ee7f56…`, built in `~/build/kshim-out-crdroid-735` on the tablet). Test-booted OK, then FLASHED to boot_b on 2026-11-22: 7.3.5-elden is the default Linux entry on slot b; slot a menu still has 7.2.8-y700+. Restore: `~/y700/kshim/crdroid/signed/boot.img` (`0531487e…`). "Kernel image misaligned" at boot also appears with the old menu.

## 18. Ramoops, RTC and USB network (2026-11-22)

- Kernel `y700-gen4-12g-7.3.5`: `a7e59d060df9` (ramoops: 8 × 256K panic records replace the unused pmsg half; region unchanged) and `87d13d86d4f2` (RTC offset cell, PMK8550 SDAM2 0xb0: unclaimed in stock DTs, read as 0). `kernel.config`: RTC_HCTOSYS, RTC_SYSTOHC, USB_CONFIGFS_NCM/ACM; `build.sh` checks them. Not pushed. Previous build: `kernel/elden-7.3.5/out-before-fixes`.
- Menu `~/y700/kshim/crdroid/signed-735r2/boot.img` sha256 `4ac4d1a7…` (Image `b23dccd5…`, `--cmdline console=tty0`, built in `~/build/kshim-out-crdroid-735r2` on the tablet) FLASHED to boot_b. Restore: `~/y700/kshim/crdroid/signed-735/boot.img` (`2a385fd9…`).
- Verified: RTC sets the clock before NTP after a reboot. NOT verified: pstore panic record, suspend with the gadget bound, crDroid menu entry of this image.
- Panic test: the old kernel's console overwrites the new records, and `panic=10` auto-reboots. Boot the new kernel next (now the boot_b default).
- USB network: `ssh y700-usb`; tablet 10.55.0.1, PC 10.55.0.2 (NetworkManager profile `y700-usb`). Tested 2026-11-22: USB 2.0 high-speed, 36.6 MB/s PC → tablet, replug works. Package `y700-usb-net` 1-1 (`y700-pkgs`), built on the tablet, replaces `~/y700/usb-gadget/`; install with `sudo bash ~/y700-pkgs/setup-repo.sh`, which removes the hand-installed copies. Do not run `usb-gadget/install.sh` after that: its /etc unit overrides the package.
- Do not add `qcom,non-secure-domain` to ADSP fastrpc: it replaces `/dev/fastrpc-adsp-secure`, which `hexagonrpcd-sensors.service` needs.
- `linux-y700` package still has the modules from 7.3.5-2 (no module options changed).
- OPEN: `als-bridge.service` hits its start limit because iio-sensor-proxy reports no ambient light/proximity (accelerometer is fine). Seen on 3 of 4 menu boots of 7.3.5, including the 17:10 build before these changes; 0 of 4 direct `fastboot boot`s of 7.3.5 and 0 of 4 menu boots of 7.2.8-y700+. Cause unknown.

## 19. Sensors (2026-11-22)

- Kernel `y700-gen4-12g-7.3.5`: `1a79f99efeb6` (GPU passive trip 105 → 95 °C) and `b4a0ad229f61` (PMIC ADC thermistors and die temperatures, from stock `dtbo_b` overlay 51 "Sun QRD SKU2", soc_id 639). `kernel.config`: QCOM_SPMI_ADC5_GEN3, QCOM_SPMI_ADC_TM5_GEN3 = y. Built (`out/boot.img`), `fastboot boot` verified 2026-11-22 (9 thermistors 30–34 °C, 6 PMIC dies 31–38 °C, ADC probes clean), FLASHED to boot_b 2026-11-22 as `kshim/crdroid/signed-735r3` (`dd30a857…`; restore `signed-735r2`), pushed (b4a0ad229f61). Previous build: `out-before-adc`, `kernel.config.before-adc`. PMIH0108 channels left out: ADC5 Gen4 is not decoded by the driver, so that zone stays at 37.0 °C. `qcom-vadc-common` moved from module to built-in: `linux-y700` 7.3.5-3 installed; it still ships a stale `qcom-vadc-common.ko` because makepkg reused `src/` (not loaded; use `makepkg -Cf`).
- `y700-pkgs` (installed 2026-11-22, recipes committed f14fcd9, local only; sandboxes 1.5–2.3 in systemd-analyze, DSU gating verified: gyro off 9 s after a 5 s client, all zones step_wise): `tb322fc-sensors` 20261001-2.1 (DSU on 127.0.0.1, gyro/accel only while used, sandboxed services, non-root bridges), `y700-thermal` 1-1 (battery caps; replaces thermald). Install: `sudo bash ~/y700-pkgs/setup-repo.sh`.
- The bridge finds readers with inotify IN_ACCESS on its event node plus a timestamp event every 500 ms: iio-sensor-proxy only uses ioctls, games read(). Opens cannot be counted (inotify merges equal events) and directory watches do not report device-node reads.
- Compass: `rotv` (DSP fusion) settles within seconds and is then stable to ±0.003°; raw `mag` is uncalibrated (179 µT includes the tablet's own field). Absolute heading not verified.
- SSC sensors are not exclusive: several clients can read one sensor.
- Light/proximity missing at boot (§18 OPEN): SSC drivers probe once at discovery and were never retried. Fixed in `iio-sensor-proxy-y700` 3.9-3.1 (`retry-ssc-sensors.patch`, every 1 s up to 60 times). First boot: light, proximity, compass all present; more boots needed to confirm. als-bridge still fails once at boot, then recovers.
- The ADC is now `iio:device0` and `als` moved to `iio:device1` (Steam auto-brightness not checked). Bridge CPU unchanged (~0.65%) with the gyro off; sensor power not measured.
- Same boot race: HasProximity=false while `ssccli --sensor proximity` works; the proxy starts ~0.9 s before the SSC sensors answer (hall opened at +0.9 s).

## 20. Kernel bug: ADSP heap still given to Linux (2026-11-22)

- 7.3.5 `fastrpc` (unmodified upstream) assigns the whole `adsp-rpc-remote-heap` to the DSP at probe (`fastrpc_init_reserved_mem`), but upstream `sm8750.dtsi` marks it `reusable` (CMA), so the buddy allocator still hands its pages (0xf2c00000-0xf37fffff) to programs. First touch = "synchronous external abort" in clear_page, the task dies holding its VMA lock, others hang in D state (`vma_start_exclude_readers`); only a reboot clears it.
- Seen once (6 aborts, 2026-11-22 15:46, two compile jobs), never in the 12 boots before. All 7.3.5 builds are affected, including the flashed 735r2/735r3. Sibling `hamoa.dtsi` uses `no-map`.
- Fix: 7f7188ef5481 on `y700-gen4-12g-7.3.5` (branch renamed from y700-7.3): `&adsp_rpc_remote_heap_mem` no-map, no reusable/compatible. `fastboot boot` verified 2026-11-22 (boot log `nomap non-reusable`, sensors/audio OK, 6 x 8 GB THP fill clean). FLASHED to boot_b as `kshim/crdroid/signed-735r4` (`8a5542dc…`; restore `signed-735r3`, which has the bug) and pushed. Previous build: `out-before-heapfix`.
- StashFlow aborts on video with Flutter 3.50.1 (engine exports `_Unwind_*`): fixed on `dev` 01f41a15 (libgcc_s linked first), x64 and arm64 verified (unfixed nightly aborts with irisva::Error on H.264, fixed build plays H.264/AV1 vaapi-copy). Flutter 3.50.1 at tablet `~/.local/opt/flutter-3.50.1`; `flutter` still 3.47.9. Package in `~/stashflow-local`.

## 20. Noctalia: charge toggle and lost top bar (2026-11-22)

- Charge toggle: `y700-charge` 20261006-2.2 mirrors its on/off state into `/var/lib/upower/charging-threshold-status` and sets `charge_control_start_threshold` to 0400, else Noctalia locks the toggle as externally managed.
- Top bar lost on rotation: Noctalia recreated the bars, and zink caches swapchains by `wl_surface` address, so the new bar could present to the destroyed one. `y700-pkgs/noctalia` 5.6.0-1.1 keeps the bars on a size-only change. Rotation loop: stock 3 of 4 lost, patched 26 of 26 fine, same process.
- fastrpc heap: 7.3.5 gave the ADSP the whole `adsp-rpc-remote-heap` while the DT had it `reusable`, so heavy memory use oopsed in clear_page. Fixed by `7f7188ef5481` (no-map); the full Noctalia build then ran without an abort.

## 21. Mesa 26.3.1 (2026-11-22)

- `y700-pkgs/mesa-y700-gen4` (mesa-y700-gen4 + vulkan-freedreno-y700-gen4 1:26.3.1-1), cross-compiled with clang on the PC in ~2 min; sysroot copied from the tablet in `~/.cache/y700-cross`. Other `*-y700-gen4` splits stay at 26.2.4.
- Patches: sparse-sync (refreshed) and ir3 bindless UBO (as is); the A830 chip id is upstream in 26.3.1.
- Tested from a side directory: turnip, zink, freedreno, llvmpipe, nested Hyprland, ghostty, mpv, Noctalia. Not tested: as the main compositor's driver (KMS), games. zink's lost-bar bug is still there (needs the patched Noctalia). Rollback: 26.2.4 in /var/cache/pacman/pkg.
- `vkcube` shows no window with the lsfg-vk layer active, on 26.2.4 too (its shader DLL is missing).

## 22. CDSP / NPU (2026-11-22, `fastboot boot` tested, not flashed)

- DT only (committed as `fe4c8f77b63a` on `y700-gen4-12g-7.3.5`, not pushed): h0cheung `4f0310a` change, `&remoteproc_cdsp` okay with stock split firmware, context bank 1 with exact SIDs and 8 sessions, other banks off. The driver (`fastrpc`, `qcom_q6v5_pas`) needed nothing.
- Firmware must be in the initramfs (PAS probes at ~1.2 s, before rootfs): `inputs/initramfs-cdsp.cpio` = old initramfs + `cdsp*`/`cdsp_dtb*` from `modem_b` (`modem_a` has a different build; both DSP shells equal h0cheung's hash). `build.sh` now uses it.
- Build: `out/boot.img` sha256 `b09813f7…`, 1.5 MB of the 100.66 MB partition free. Previous build: `out-before-cdsp`.
- Verified 2026-11-22 with `fastboot boot` on slot b (retry count 4 before): `remote processor cdsp is now up`, cdsp and adsp running, `/dev/fastrpc-cdsp` + `/dev/fastrpc-cdsp-secure` (root only), no new kernel warning or error types vs the previous boot, no failed units, Wi-Fi/BT/audio sink present.
- NPU workload 2026-11-22 (`~/y700/npu/run.sh`, log `run.log`; FastRPC 1.0.9, onnxruntime 1.32.0 + onnxruntime-qnn 2.8.0 for Python 3.14, unsigned PD, shell + libc++ from `dsp_b`): MobileNetV2 int8 QDQ on HTP v79 with CPU fallback disabled, 1000 runs, median 0.25 ms vs 1.89 ms on the CPU (ORT default threads), cosine vs CPU >= 0.980 (x86 HTP emulator gives the same range). `fastrpc_test`: calculator and multithreading pass; hap_example fails in `hap_example_mem_dmahandle` (0x4e, cause unknown). `unmmap … ERROR` in the kernel log comes from fastrpc_test exit (listener gone before the munmap). QNN logs 0x80000414 from dspqueue method 3 at start, inference works anyway. Models need static shapes (dynamic batch is rejected: "Cannot get shape").
- Access: run.sh does `sudo setfacl -m u:$USER:rw /dev/fastrpc-cdsp`, gone after a reboot. Tablet copy in `~/npu` (about 340 MB). Not done: suspend, long runs, flashing (no kShimC menu image built; the user will flash boot_b later).
- Package `y700-pkgs/fastrpc-y700` 1.0.9-1 (libcdsprpc + default listener, `70-y700-cdsp.rules` uaccess on `/dev/fastrpc-cdsp`, `/usr/share/qcom` config and DSP files; QNN not included): committed locally, built on the tablet, NOT installed or tested. `collect.sh` extracts the gitignored DSP files from the dsp_b backup. Install with `sudo pacman -U` (user), then a reboot or `udevadm trigger`.
- Test: `fastboot boot out/boot.img`, then `/sys/class/remoteproc/*/name` = cdsp, state running, and `/dev/fastrpc-cdsp`, `/dev/fastrpc-cdsp-secure`. QNN is not packaged.

## 21. All tb322fc packages moved to y700-pkgs (2026-11-22)

- Recipes for the 19 remaining installed `[tb322fc]` packages imported from `src-master` history at the installed versions (`pkgrel` + `.1`), built on the tablet, same files/deps/install scripts as installed. Not from src-master HEAD: that is newer for armada-control, armada-decky-plugins, armada-powerd, gamescope-armada, gamescope-session, gamescope-session-steam, y700-g9. `mesa-docs-y700-gen4` not moved.
- `armada-rgb` crate lives in `crate/` (a top-level `src/` is deleted by `makepkg -C`); `.gitignore` is anchored (`/*/src/`).
- Mesa 26.3.1-2 (5 splits) cross-built, `opencl-mesa-y700-gen4` native; rusticl needs the zink variables unset. thermald and the 10 other-GPU Vulkan drivers removed.
- Noctalia CPU temperature "40" is a placeholder: no known sensor name. Use `[system.monitor] cpu_temp_sensor_path` (a `temp*_input` path).

## 23. Dock / MST, headphone + DP audio, UFS MCQ (2026-11-22, built, NOT booted)

- Dock = ThinkPad Thunderbolt 3 Dock Gen 2 (40AN) in USB-C DP alt-mode mode. On 7.3.5-elden DP-1 works (AOC 24G1WG3, 1080p60); both monitors mirror because msm DP has no MST.
- `y700-gen4-12g-7.3.5` (not pushed): `fe4c8f77b63a` CDSP DTS, `d6b686607529` WCD playback + DP audio links, `4524f16c5279` + `6a8119cc5c16` UFS MCQ/ESI fixes from 7.4, `2aabe57ad26b` UFS MCQ resources (addresses and ITS ID 0x60 match stock vendor_boot_b SunP v2).
- `y700-dp-mst` (not pushed) = that + 48: 10 msm/dp commits from 7.4, IRQ_HPD v8 (9), msm MST v9 (29, lore 20261119-msm-dp-mst-v9, not merged upstream). Hand-resolved: drm_connector.h, drm_bridge_connector.c (7.3 has `.detect`, not `.detect_ctx`), an include in dp_display.c; the omapdrm hdmi5 hunk was dropped. Limits: SM8750 has 2 DP pixel clocks = 2 MST streams; 3 CRTCs = panel + 2.
- Config (`kernel.config.before-dock` = old): USB gadget mass storage/HID/UVC/MIDI/UAC2, CAKE, IFB, zswap, UFS hwmon, BPF LSM, PM_DEBUG, DP AUX chardev. EDAC_QCOM left off (could touch firmware-protected LLCC registers at boot).
- `REL=-elden2 bash run.sh` sets the release name (default -elden), so test modules do not overwrite the flashed kernel's. Builds: `out-elden2` and `out-elden2mst`; the last CDSP build is `out-before-dock`. There is no `out` now.
- `y700-pkgs/y700-audio` 1-1 (commit 2aa98e6): topology with RX_CODEC_DMA_RX_0 and DISPLAY_PORT_RX_0 (m4 from audioreach-topology `4212f5eee2b6`, which reproduces the old .conf exactly) and a UCM that hides the new devices on older kernels.
- Test: tablet `sudo bash ~/dock-test/install.sh` (undo: `install.sh undo` from the old kernel), then `fastboot boot out-elden2mst/boot.img`.
- Open: unplugging/plugging USB-C while suspending warns `i2c i2c-5: Transfer while suspended` (UCSI -> fsa4480).
- 2026-11-22 23:13 follow-up: `fastboot boot` of `out/boot.img` (sha256 `2ad50a27…`, 7.3.5-elden2mst, branch `y700-dp-mst` `e601e871190e`) shows both dock monitors as separate outputs (DP-2 AOC 24G1WG3, DP-4 AOC 24G1WG4, 1080p60, 3 CRTCs busy). Two extra fixes were needed: (1) `e601e871190e`, a local patch that keeps MST streams on one layer mixer (otherwise panel + first stream use all 4 DSPP mixers and the second gets "unable to find appropriate mixers"); (2) the old topology inside the embedded initramfs: build.sh now uses `inputs/initramfs-cdsp-audio.cpio` = initramfs-cdsp.cpio + appended `inputs/tplg-overlay.cpio` (new tplg). Audio: 4 PCMs, HiFi profile with Speaker/Headphones/HDMI/Mic. One boot showed only off/pro-audio until `systemctl --user restart wireplumber` (race, unfixed). Earlier MST builds: `out-elden2mst` (no fixes), `out-elden2mst-r2` (wrong retry fix). Harmless: of_i2c warnings on the MST aux buses i2c-14/15. Not tested: sound output, suspend with the dock, unplug/replug.
- 2026-11-22 23:20: menu `~/y700/kshim/crdroid/signed-735r5/boot.img` (sha256 `054d381c…`, crDroid base `6f388368…`, Image `05a007e9…` = 7.3.5-elden2mst, built in `~/build/kshim-out-crdroid-735r5` on the tablet with venv python, `--cmdline console=tty0`) FLASHED to boot_b with `flash-735r5.sh`; booted through the menu: HiFi profile, MCQ 9 queues, ADSP+CDSP running, no failed units. Restore: `signed-735r4` (`8a5542dc…`). Pushed: `y700-gen4-12g-7.3.5` 2aabe57ad26b, new `y700-dp-mst` e601e871190e. Modules for 7.3.5-elden2mst come from `~/dock-test/install.sh` (not owned by pacman; linux-y700 is still 7.3.5-elden).
- 2026-11-22: `y700-dp-mst` fast-forwarded into the default branch `y700-gen4-12g-7.3.5` and pushed (both at e601e871190e). The worktree is on `y700-gen4-12g-7.3.5` again.

## 24. Shared USB 2 port: short-edge peripheral wins (2026-11-23)

- Hardware: one DWC3, one eUSB2 PHY. GPIO 29 (`port-select-gpios`) steers only the USB 2 lines between the connectors; SuperSpeed is wired to the long edge only. Host and device mode cannot run at once, so MTP/NCM to a PC and a gamepad on the tablet are mutually exclusive (USB/IP over NCM would be the workaround: `CONFIG_USBIP_*` is off).
- `735d4790293c` (pushed, default branch): `dwc3_mux_role_set` gives the mux to port 1 (short edge) whenever it wants host. Long edge dock/drive (host): host-to-host only flips the GPIO, so its SuperSpeed stays up and its USB 2-only devices drop. Long edge PC (device): the PC loses data but keeps charging.
- Verified: GameSir X5 Lite + dock: controller on USB 2, dock USB 3 hubs at 10 Gbps, both monitors, charging. Dock RTL8153 Ethernet only enumerates if the dock got USB 2 at plug-in (unplug/replug the controller once); it then survives the controller taking USB 2. Controller + PC: controller works, PC charges, no gadget. Replug shows two `-71` descriptor errors and a port power cycle (~1.6 s) before the controller enumerates. Not tested: PC data coming back after unplugging the controller.
- PC link to the tablet was 480 Mbit/s: the PC port is USB 3 (peer usb2-port1), so the cable is the likely limit.
- FLASHED to boot_b 2026-11-23 as `~/y700/kshim/crdroid/signed-735r6/boot.img` (`e38d5378…`, Image `393a129b…`, built in `~/build/kshim-out-crdroid-735r6`; restore `signed-735r5`). Booted through the menu: HiFi profile, MCQ, ADSP/CDSP OK. `y700-dp-mst` on origin is still at e601e871190e (one commit behind the default branch).
- 2026-11-23 cleanup: deleted elden-7.3.5 `out-before-{adc,cdsp,dock,fixes,heapfix}`, `out-elden2*`, `out-usbsplit-v1`, `boot-before-vaapi.img`, and elden-7.2.8 `build`/`stage`/`out` (7.2.8-elden was never flashed). Earlier "previous build: out-before-…" references above are gone; rebuild from git if needed. Kept: elden-7.3.5 `out` (= flashed r6) and `build`, elden-7.2.8/linux (shared git store), inputs/kshim/Image-7.2.8-y700-12g (slot a's Linux).
- 2026-11-23 tablet cleanup: `~/build` now holds only crdroid/, lineage-boot.img, stock-boot_b.img, Image-7.2.8-y700-12g (slot a), Image-7.3.5-elden2mst-usb + kshim-out-crdroid-735r6 (boot_b), kshim-out-lineage (slot a), tools/venv/dtbs/initrds. Deleted the older Image-7.3.5-elden*, kshim-out{,-crdroid,-crdroid-735…r5} and the kshim-freedom build tree; `~/dock-test` keeps install.sh + audio-before.tar. Old module dirs 7.2.8-elden and 7.3.5-elden2 (unowned, unused) need sudo to remove.

## 25. Kernel 7.3.5-elden r7 tweaks & new y700-pkgs (2026-11-23)

- `y700-gen4-12g-7.3.5` (`735d4790293c..bb3ae5ed570b`, +18 commits, local, not pushed):
  - **PMIC / GPU / Wi-Fi**: PMIC5 Gen4 ADC mailing-list series (`ba6663fec9fb`), whole-GPU busy time (`0e8b7030e71f`, Armada `0226`), `ath12k` send computed scan priority (`9cbe25059e65`).
  - **Display / DPU / DP**: command-mode vblank timestamps (`b729c7e68f5c`), DP PHY/link status error handling (`baee2fea3a2c`), inline rotation (`e42097c7f9a3`), QSEED v11 rotation boundaries & reflected fetch (`cdaaca9a8324`, `3519cb67d095`), source-split order (`385deb609cbc`), Elden atomic bandwidth & candidate performance (`32c4c1dfd9cd`, `bb3ae5ed570b`).
  - **s2idle & Audio suspend**: `qcom-rpmh` SLEEP/WAKE TCS suspend states + `regulator-core` `regulator-state-mem` in s2idle for opted-in drivers (`93adaa1ccf05`..`6ef9b8aed0f8`); ASoC wait for deferred resume before unbind (`7248456a3087`), `sc8280xp` clear `ignore_suspend` (`c42488ae1373`), `qdsp6` release AudioReach graphs across suspend (`d6357d2d8925`).
- Build (`7.3.5-elden`): `kernel/elden-7.3.5/out/` (`boot.img` `f3d5cd84…`, `Image` `d6b38ecf…`, `modules-7.3.5-elden.tar.gz` `8c116c99…`). Menu: `~/y700/kshim/crdroid/signed-735r7/boot.img` (`8d3883e5…`, `flash-735r7.sh`; restore `signed-735r6`).
- `y700-pkgs` (`a71546cc`, `559424ed`):
  - `linux-y700` + `linux-y700-headers` `7.3.5-4`.
  - `mesa-y700-gen4` `1:26.3.1-3`: added `0004` (ir3 half-wave subgroups), `0005` (ir3 sanitize a8xx cube-map directions), `0006` (tu invalidate a8xx bindless descriptors), `0007` (tu emulate mesh shaders).
  - `networkmanager` `1.58.1-3.1`: Armada resume patches (`0001` keep devices active on suspend, `0002` scan only last associated freq after resume).
  - `wpa_supplicant` `2:2.12-2.1`: resume/driver patches (`0007` nl80211 extra IEs only if allowed, `0008` revert mark-auth-completed, `0009` avoid redundant 6 GHz rescan after resume, `0010` no forced rescan after restricted scan).

## 26. ArmadaOS-Freedom pull & 7.3.5-elden patch audit (2026-11-23)

- `kernel/armadaos-freedom` (`main`) fast-forwarded `2f1d2eb6..455c0f89` (1,487 commits, tag `20261122.8a01bc5`).
- Candidate patches missing from `y700-gen4-12g-7.3.5` (`bb3ae5ed570b`, not applied yet):
  - **New in pull**: `1030` (Iris H.264 POC type — `iris_hfi_gen2_command.c` still hardcodes `poc = 0`), `1031` (Iris `TIER_AV1` drops `.set = iris_set_u32` so it stops overwriting High-tier HEVC), `0221a` (`fsa4480`: keep USB 2.0 switch enabled in DP-only pin assignments C/E — elden uses two `fcs,fsa4480` muxes), optional `0221c`/`0221e` (`dwc3-qcom` UTMI-as-PIPE clock on resume / DP-only mode), config `CONFIG_USB_NET_RNDIS_HOST=m`. (`sm8750-lenovo-elden.dts.patch` also sets `&iris` `firmware-name = "qcom/sm8750/lenovo/elden/vpu35_4v.mbn"`.)
  - **Earlier Armada patches**: `0540` (arm64 `rt_sigreturn`: reapply SSBS policy on Oryon so Wine doesn't trigger Spectre-v4 slowdown; was in 7.2.8), `0505-msm_gem` (lock before `put_iova_spaces` to fix `msm_gem_close` / `msm_gem_vma_put` race), `0504` (`qcom-ipcc`: mask summary IRQ during s2ram only), optional `0505`/`0505a` (FEX arm64 unaligned atomics) and `0068`/`0069`/`0070`/`0076`/`0077` (DPU LUTDMA / HDR color pipelines).
- Already present in `elden-7.3.5`: `1021` (ath12k scan timeout), `0204` (tsens lower IRQ suspend), `0205` (msm RCU-free ring/vm), `0206` (adreno autosuspend cleanup), `0207` (thermal `step_wise` stale vote), `0219` (DP reset sink link caps), `0513`/`0521` (PCIe suspend OPP), `0529`–`0531` (AudioReach suspend), `0537` (UFS clk scaling), `0618`–`0622` (DP audio & GMU HFI IRQ), `0226`–`0234` (GPU busy time, Elden DPU rotation/bandwidth). Other new pull commits (`0191a`, `0208a–g`, `0209a`, `0212a`, `0221b`) are SM8850 Kaanapali / TB323FU only.

## 27. Freedom patches on 7.3.5 = r8 (2026-11-23, FLASHED to boot_b, not pushed)

- `y700-gen4-12g-7.3.5` at `950447492612` = `bb3ae5ed570b` + 25 ArmadaOS-Freedom patches (`packages/kernel/patches`): camera power 0245/0248/0252, wcd939x jack + HPH HiFi 0063/0064/0603/0072-0074, gcc-sm8750 PCIe GDSC 0044, PCI d3cold 0522, UFS 0066/0510/0511/0535/0536, Elden display 0154 (dispcc reset) + 0155 (DSI PLL digital power), dpu 0076 (10-bit planes) + 0049 (8bpc dither, inert without the DT property), msm_gem 0505, clk-branch 0213, qmp-combo 0216, iris 1030/1031. Dropped 0221a (fsa4480 DP-only USB2, written for TB323FU).
- Config: ZRAM_DEF_COMP_ZSTD, DEVFREQ_GOV_PERFORMANCE, BPF_JIT_ALWAYS_ON, NFT_LIMIT/LOG=m, SND_SEQUENCER=m, USB_NET_RNDIS_HOST=m (checked in build.sh). Old: `kernel.config.before-freedom`, `build.sh.before-freedom`, `out-before-freedom` (= r7 build, `f3d5cd84…`).
- Build: `/home/user/y700` no longer exists (tree is at ~/y700), so run.sh/pack.sh fail as is; built with `-v ~/y700:/home/user/y700` and pack.sh with the path sed-replaced. Release 7.3.5-elden3, `out/boot.img` sha256 `21ad7ce2…`. Modules on the tablet via `~/freedom-test/install.sh` (undo: `install.sh undo` from another kernel).
- Verified: no new kernel warning types vs 7.3.5-elden; gone: DSI PLL lock failed (×4), disp_cc byte/pclk orphan reparent failed. Wi-Fi, BT, ADSP/CDSP, UFS MCQ (2.0 GB/s direct read), 3 audio sinks, HPH PCM Switch present, zram zstd, VA-API decode bit-exact (H.264/HEVC/HEVC10/VP9) + encode. Not tested: sound output by ear, headphones, camera, suspend.
- Dock test (fastboot boot): unplug/replug OK (both MST monitors, USB 2+3, Ethernet, dock audio back in ~5 s; dock + DP audio playback OK). Controller plugged into the short edge after the dock: USB 2 moved to it as designed, but 13 s later the dock's USB 3 hub dropped, DP link training failed (-6, vblank timeouts), and the dock did not come back after the controller was unplugged (replug of the dock needed). Not compared on r7 yet: none of the 25 patches touch typec/ucsi/dwc3/MST; suspects if it is a regression are 0216 (qmp-combo) and 0213 (clk-branch).
- Menu r8: `~/y700/kshim/crdroid/signed-735r8/boot.img` sha256 `c4b07158…` (Image `c47e94bf…` = 7.3.5-elden3, crDroid base `6f388368…`, `--cmdline console=tty0`, built in tablet `~/build/kshim-out-crdroid-735r8`, signing params identical to r7). Test-booted through the menu, then FLASHED to boot_b 2026-11-23 with `flash-735r8.sh`; flashed boot verified (0 failed units, no new warning types, VA-API, UFS, Wi-Fi, audio sinks). Restore: `signed-735r7` (`flash-735r7.sh`). boot_b held r7 before (not r6).
- Modules for 7.3.5-elden3 are in `/usr/lib/modules/7.3.5-elden3`, installed by `~/freedom-test/install.sh` (not owned by pacman; `linux-y700` 7.3.5-4 is still the -elden build). Do not run `install.sh undo` while elden3 is the boot_b default.

## 28. Kernel 7.4-rc5 port (2026-11-29, `fastboot boot` tested, NOT flashed)

- Branch `y700-gen4-12g-7.4-rc5` (renamed `y700-gen4-12g-linux-latest` on 2026-12-02, now the GitHub default branch; pushed, `a6dcc1ae6d10`) = `y700-gen4-12g-7.3.5` (`950447492612`, pushed first) rebased onto v7.4-rc5. Worktree `kernel/elden-7.4/linux` (git store of elden-7.3.5). ~21 commits dropped as upstream in 7.4: first 8 DP MST patches (newer revisions merged), msm submitqueue priority, DSPP GC sblk, GPU reg range, plus ~10 identical ones; A830 GPU entry + GPU/GMU/gpucc/adreno-SMMU DT nodes now come from upstream (chip id `44050001`, upstream speedbin/OPP map, GMU at `3d6c000`).
- Fixes on top: `f1ffa6e48219` (gc08a8/s5kjns v4l2 `client_info` arg; qcom_battmgr USB_ADAP_TYPE merged with upstream's), `a6dcc1ae6d10` (Elden DTS sets `&gpu_zap_shader` firmware-name; 7.4's dtsi leaves it to boards; without it: `gpu hw init failed: -2` + GMU OOB timeout, no Hyprland).
- Build: host clang 23, LTO off (BTI off because clang ≥ 21), config = elden-7.3.5 `kernel.config`; build dir `kernel/elden-7.4/build`, output `kernel/elden-7.4/out/` (`boot.img` `2e216ac5…`, Image `8e1f8d93…`, `modules-7.4.0-rc5-elden.tar.gz`). Release `7.4.0-rc5-elden`; modules installed by hand in `/usr/lib/modules/7.4.0-rc5-elden`. The Docker build (run.sh/build.sh) was not used.
- Config losses in 7.4: C Binder removed (only `ANDROID_BINDER_IPC_RUST`, needs CONFIG_RUST + bindgen); PROC_SYSCTL merged into SYSCTL.
- Verified 2026-11-29 (`fastboot boot`, second image): Hyprland + Noctalia, Adreno 830 / turnip, GPU devfreq 160 MHz–1.1 GHz, 0 failed units, ADSP + CDSP running (0 crashes), audio card (speaker/headphones/DP/mic sinks), Wi-Fi 32.5 MB/s, BT powered, cameras + Iris probe, VA-API decode bit-exact (H.264/HEVC/HEVC10/VP9/AV1 8/10-bit/AV1 60) + encode. New vs 7.3.5: one `qcom-apm CMD timeout for [1001021]` at boot (audio works anyway). Not tested: sound by ear, suspend, dock/MST, camera capture, sustained GPU load.
- CDSP crash loop (`rcinit_worker` fatal, BADVA 0x82600101) also hit the flashed 7.3.5-elden3 on 2026-11-29 (926 + 97 crashes on two boots; 0 on the Nov 23 boots, same build, no package changes): not a 7.4 regression, cause unknown. The first 7.4 boot (zap bug + this crash loop) hard-reset at ~95 s; the second boot had no CDSP crashes and stayed up.
- 2026-11-29 linux-next picks: 61 commits from next-20261127 cherry-picked with `-x` onto `y700-gen4-12g-7.4-rc5` (pushed, adbc8f79d143; tag `pre-next-picks` = before): sm8750 DT (ADSP heap no-map, USB resume-hs-terminations, watchdog node), eUSB2 PHY type series, eUSB2 repeater leak, qmp-combo clamps, rpmhpd gfx clamp, 2 msm VM_BIND fixes, ~13 audio (q6apm-dai, LPASS macro runtime PM, wcd939x USB-C NULL deref, GPR/APR, lpass-lpi suspend), 5 fastrpc, battmgr threshold errors, 3 ath12k, tsens/pinctrl/smp2p/smem/mdt_loader/cmd-db, 3 UFS suspend. Skipped (conflict with local rewrites or missing upstream prep): dwc3-qcom eUSB2 IRQ, battmgr UAF + connector temp, UFS early link recovery, leds-qcom-flash release, q6apm PCM-reset, ath12k BA 1024, msm VM_BIND resident-BO order (needs 7.5 drm_gpuvm API). Not picked: battmgr USB current limit (local version exists), fastrpc ADSP heap IOMMU mapping series. Candidate list: `kernel/elden-7.4/next-candidates.txt`.
- Verified (`fastboot boot`, boot.img `89b9b5fc…`, modules reinstalled): same warning types as before the picks, 0 failed units, Hyprland, GPU, ADSP/CDSP (0 crashes), 3 sinks, Wi-Fi, BT, VA-API bit-exact. Not tested: suspend, dock, fastrpc workload.
- 2026-11-29 speaker regression from the picks: linux-next `b610f9cd00f4` (Headphone Jack pin also matches SND_JACK_LINEOUT) made `Headphone Jack` read on with an empty USB-C port (WCD939x MBHC reports it as LINEOUT), so audio defaulted to "Headphones (USB-C analog)". Reverted as `fd2df58884ea` (pushed). Speaker default + tone verified.
- **7.4 menu FLASHED to boot_b 2026-11-29**: `~/y700/kshim/crdroid/signed-74r1/boot.img` sha256 `85873923…` (Image `2b837b15…` = 7.4.0-rc5-elden #4, crDroid base `6f388368…`, `--cmdline console=tty0`, built in tablet `~/build/kshim-out-crdroid-74r1`, signing params identical to r8), with `flash-74r1.sh`. Test-booted through the menu with `fastboot boot` first, then booted from flash: 0 failed units, ADSP/CDSP (0 crashes), Hyprland, Adreno 830, speaker default, Wi-Fi, BT, 22 warning types (same as before). Restore: `flash-735r8.sh` (7.3.5-elden3; its modules are still in `/usr/lib/modules/7.3.5-elden3`). 7.4 modules are hand-installed in `/usr/lib/modules/7.4.0-rc5-elden` (not pacman; `linux-y700` is still a 7.3.5 build). Slot a unchanged.

## 29. Plain portrait English kShimC menu (2026-12-02, FLASHED to boot_b)

- Menu is now portrait (camera on top, same as fastboot and the Linux console), green-text TERMINAL style, English only, monospace font. Entries: `Android` / `Linux`.
- Source: `~/y700/kernel/armadaos-freedom`, local branch `y700-plain-menu` (`3065c9ca`, not pushed), profile `devices/lenovo-tb323fu/boot/kshim-success-source/configs/tb322fc_plain_defconfig` (rotation 0, TERMINAL, Chinese and language switch off). Same commit: English-only builds embed a 17 KiB DejaVu Sans Mono subset (the 788 KiB Noto CJK font overflows the 4 MiB slot with any style except STAR_CHART); countdown is English only; English entry names say Linux, not ArmadaOS; TERMINAL text roughly 2x larger.
- Runtime build (PC, no host cross toolchain): Ubuntu 24.04 Docker container following the snapshot's `DEPENDENCIES.md`, then `python3 tools/build_runtime.py --config configs/tb322fc_plain_defconfig --out build/tb322fc-plain`. Output kept in `~/y700/kshim/runtime-plain/kShimC.bin` (`d04aea12…`).
- Repack (tablet): `~/build/kshim-tools-plain` = copy of `kshim-tools-local` with the new `kShimC.bin`, and `arch-explicit-layout.patch` edited to set `BASE_NAME = "Android"` and `LINUX_NAME = "Linux"`. Same command as §4 with `L=~/build/kshim-tools-plain`, `--stock-boot/--header-template crdroid/boot.img`, `--image Image-7.4.0-rc5-elden`, `--cmdline "console=tty0"`, out `~/build/kshim-out-crdroid-74r1-plain`.
- **Never edit `kshim-build-boot.py`**: `build-kshim-arch.py` refuses it unless its sha256 is the pinned `01f698ba…`. Rename entries in the patch instead.
- Signing (PC): `~/y700/kshim/crdroid/plain-74r1/` holds `sign-kshim-boot.py` and `avbtool.py` copied from the tablet; `--stock-boot/--header-template ~/y700/kshim/crdroid/stockref/boot.img`, key `~/y700/kshim/keys/testkey_rsa4096.pem`. The key is AOSP `external/avb/test/data/testkey_rsa4096.pem`; re-downloaded 2026-12-02 (the old `arch/src-master` copy was gone), public-key sha1 checked = `2597c218aae470a130f61162feaae70afd97f011`.
- Image `~/y700/kshim/crdroid/plain-74r1/signed/boot.img` sha256 `d6360c3d…` (Image `2b837b15…` = same kernel as 74r1, rollback 1788220800). Test-booted with `fastboot boot`, then FLASHED to boot_b 2026-12-02 with `flash-plain-74r1.sh`; booted into 7.4.0-rc5-elden. Restore: `flash-74r1.sh` (old fancy menu).
- Not done: slot a (Lineage) menu and the 735r8 restore image keep the old landscape STAR_CHART menu.

## 30. Upstream and related-repo check (2026-12-02)

- **Mainline**: still v7.4-rc5 (no rc6 yet); stable is v7.3.7. Only SM8750-relevant mainline commit since rc5: `89625a08484d` "pmdomain: qcom: rpmhpd: don't clamp gfx and gmxc before sync_state" (Cc stable; GMU CLX calibration fails when gfx is pinned at top corner, seen on Glymur/A8xx). Does not apply cleanly to `y700-gen4-12g-7.4-rc5`.
- **linux-next** next-20261127 → next-20261202, relevant and not in our tree:
  - `afe52f52d645` arm64: dts: qcom: sm8750: Fix iommu stream ID masks for CDSP compute CBs (compute-cb@12/@14 fail to probe without it; applies cleanly). **Best pick.**
  - `eedf01508d86` ASoC: codecs: wcd-common: bound interrupt status retries (WCD939x; applies).
  - `c24a092390a2` + `0cb5ffa9eb0c` pinctrl sm8750 gp_mn function; `a3030483145c` SM8750 watchdog binding (we already have the watchdog node).
  - drm/msm a8xx series (devcoredump, CP_PROTECT_PIPE, IFPC reglist, generated headers), fastrpc lock-free put_work, camss VFE/CSID 1080, ath12k cleanups. Larger, take with the next rebase.
- **ArmadaOS-Freedom** (`main` 455c0f89 → 06d4485c): new kernel patches `0255-clk-qcom-gcc-sm8750-retain-usb-power-domains` (USB GDSCs `PWRSTS_RET_ON`, fixes xHCI SMMU fault after s2idle in host mode; [lore](https://lore.kernel.org/r/20261110213346.1359-1-tvlad744@gmail.com), not in linux-next, our `gcc-sm8750.c` still `PWRSTS_OFF_ON`), `0569-soc-qcom-smp2p-reset-inbound-state-only-on-restart` (our tree has the bug; no "Handover signaled" spam on the tablet, so low priority), `0904-power-supply-qcom-battmgr-report-charge-threshold-set-failures`. Rest is userspace (Mesa a8xx, Steam/gamescope, updater, TB710FU).
- **xiaquwan**: daily kernel stable 7.3.6; upstream sends this week: aw88461 amp v3, battmgr SDP v3 (patchwork series 1225623), NT36536 touch prep (extend `novatek-nvt-ts`).
- **5aaee9**: moved to 7.2.15; WCD939x mic enable, libcamera, ADSP remote heap fix, `qbootctl -m` slot marking.
- **yzddmr6/linux-sm8750**: new source of generic SM8750 fixes (see §7).

## 31. Variable refresh rate (VRR) on the panel (2026-12-02, FLASHED to boot_b)

- **What**: MDSS INTF AVR (downstream "qsync", video mode) drives the DSI panel at a variable rate: the INTF stretches VFP after each frame until the next commit, up to a 24 Hz frame. Hyprland `misc.vrr = 1` in `~/.config/hypr/hyprland.lua` (backup `hyprland.lua.bak-pre-vrr-20261202`). Idle refresh 24 Hz; content runs at its own rate in whole 120 Hz frame steps (120/60/40/30/24 Hz).
- **Kernel**: on `y700-gen4-12g-linux-latest` (formerly `y700-gen4-12g-7.4-rc5`; pushed 2026-12-02, `0dec170dfc4c`; the `vrr` work branch was fast-forwarded in and deleted) = 3 picks (`a185f4c68bd2` CDSP SID masks, `e505b8d35d07` wcd-common retry bound, `c1dde7e7ca2d` gcc-sm8750 USB GDSC retention; tag `pre-1202-picks` = before) + `3b7ccca00202` panel VRR range, `36b3b11bc909` DSI AVR support + vrr_capable, `c8ee39d89297` DPU AVR, `0dec170dfc4c` whole-frame AVR steps. Registers from Qualcomm display-drivers `LE.PRODUCT.11.0.r2-04200-pakala.0` (`~/y700/reference/display-drivers-pakala`): INTF_AVR_CONTROL/MODE/TRIGGER/VTOTAL 0x270..0x27c, DSI VID_CFG0 bit 29. Debug history: deleted branch `vrr-phase0` (unpushed; commits `d8a467590cdb`, `3f1c9c13be74`, `ed29a9e7eea6`, reflog only).
- **Lessons**: (1) AVR_VTOTAL/MODE latch only with an INTF flush; enabling AVR_CONTROL first stops scanout (panel frozen, slowly darkens). (2) Read a register between the CTL flush and the AVR trigger. (3) Take fps from `cached_mode`, not the half-width copy used for bonded DSI (that doubles vrefresh). (4) **Touch**: the NT36536 is a TDDI (touch scans 3x per display frame, "360 Hz"); with free-running frame lengths its touch firmware locks up after ~20 s of use (~180-740 IRQ/s with no finger, needs a reboot; DPMS off/on does not reset it). Whole-frame steps (AVR_MODE step = VTOTAL) fixed it. The stock `nvt_36xxx.ko` (vendor_boot) only logs DRM_PANEL_EVENT_FPS_CHANGE, it sends nothing to the firmware. Untested: 1/3-frame steps (smoother VRR), suspend/resume and dock with VRR on.
- **Image**: kernel `out-vrr3/Image` `645a9491…`, repacked on the tablet (`~/build/kshim-out-crdroid-74r2-vrr`, plain menu runtime, crDroid base) and signed → `~/y700/kshim/crdroid/vrr-74r2/signed/boot.img` sha256 `33035071…`, FLASHED to boot_b with `flash-vrr-74r2.sh`. The first boot hung at "A start job is running for Authorization Manager" (journal lost after 2.7 s, cause unknown); a forced restart booted normally. Restore: `flash-plain-74r1.sh`.
- **Not installed**: the new `snd-soc-wcd-common.ko` (staged `~/build/snd-soc-wcd-common-1202.ko`, needs sudo).
- **Test tools**: `~/build/vblank-intervals.py` (vblank interval spread via DRM_IOCTL_WAIT_VBLANK), `vrr-test.sh`, `avr-clip-{30,48}.mkv`. Touch IRQ = `/proc/interrupts` line `spi0.0` (0 when idle and untouched). Sudoers rule `/etc/sudoers.d/90-avr-test` (knob tee, dmesg, reboot to bootloader).
- **2026-12-02 update, VRR limited to the 120 Hz group** (`199afce25bcb` on `y700-gen4-12g-linux-latest`, pushed): switching to 165 Hz at runtime with VRR on stretched the 165 Hz timing, lost the DSI link (65x `dsi_err_worker: status=4`) and blanked the screen. The panel now reports the VRR range of its slowest mode's timing group (24-120 Hz), the DPU enables AVR only in the top mode of that range (120 Hz) and caps frames at a whole number of nominal frames (5). Verified by RAM boot: 165 and 90 Hz run fixed with no DSI errors, 120 Hz idles at 24 Hz. FLASHED to boot_b as `~/y700/kshim/crdroid/vrr-74r3/signed/boot.img` sha256 `28a07ada…` (Image `aca19711…`) with `flash-vrr-74r3.sh`. Restore: `flash-vrr-74r2.sh` (VRR without the limit) or `flash-plain-74r1.sh` (no VRR).
- **Status bar refresh rate**: tablet-m3 Settings > Status bar > "Screen refresh rate" shows the measured scanout rate (`bin/tablet-m3-refresh` batch-waits DRM vblanks, never commits). tablet-m3 commit `df6e42b` on `main` (pushed); deployed to the tablet by rsync.

## 32. kShimC disk boot, last-known-good slot and boot counting (2026-12-03)

### Design

```
stock ABL ── slot b (active) ── boot_b: kShimC disk-boot menu (rarely changes)
                                  ├─ "Android" → crDroid kernel embedded in boot_b
                                  └─ "Linux"   → kShimC reads ARMADA_BOOT (/dev/sda14, ext4):
                                                  signed manifest → kernel.img + initramfs.img + board.dtb
         └─ slot a (fallback) ─ boot_a: last-known-good self-contained kShimC image (kernel #12 embedded)
```

- **Kernels live on disk.** Installing a kernel writes files to `ARMADA_BOOT` and re-signs a manifest. `boot_b` is only rebuilt when kShimC itself (menu, runtime) changes.
- **boot_a is the last-known-good image.** It is a complete, self-contained kShimC image (menu + embedded kernel), so it does not depend on `ARMADA_BOOT` or the disk-boot code at all.
- **Boot counting (Qualcomm A/B).** ABL decrements the retry count of a slot that is not marked successful on every boot and switches to the other slot at 0. `y700-slot-mark-good.timer` marks the active slot successful 90 s after boot. `armada-boot-install` clears "successful" on the active slot (7 retries), so a new kernel is on trial until it reaches a good boot.
- **What triggers which fallback:**
  - Kernel loads but never reaches a good boot (panic → reboot, hang → forced restart): ABL counts down 7 attempts, then boots **slot a** (last-known-good kernel #12).
  - kShimC cannot load the disk set (missing/corrupt files, bad signature, wrong UUID): kShimC itself falls back to menu entry 0, **Android**. Android's boot-control HAL then marks slot b successful, so slot a is not used. Recover with `fastboot boot ~/y700/kshim/crdroid/vrr-74r3/signed/boot.img` or `fastboot set_active a`, then reinstall a kernel.

### What kShimC checks (upstream ArmadaOS runtime + our patches)

- **Partition**: GPT **name** `ARMADA_BOOT` on LUN 0; its ext4 **filesystem UUID** must equal the `boot_uuid` in the boot image's 64-byte `ARMDSK1` descriptor (`<armada-boot-fs-uuid>`, fixed at `mkfs -U`, recorded in `armada-boot.env`). The `root_uuid` (rootfs `<rootfs-fs-uuid>`) only feeds `root=UUID=` in bootargs.
- **ext4 reader**: 4 KiB blocks, 256-byte inodes, extents required; allowed incompat: filetype, extents, recover, 64bit, flex_bg, csum_seed. No inline_data, meta_bg, MMP, bigalloc. No journal replay, so writes must be synced (the installer does).
- **Files** (`/armada/boot/` on the partition): `binding.bin` (152 B `ARMDEP1`), `kernel.img` (raw ARM64 Image, ≤128 MiB, load footprint ≤130 MiB), `initramfs.img` (must be non-empty; we use a 512-byte empty cpio because the Image embeds its initramfs), `TB322FC/board.dtb` (≤256 KiB), `TB322FC/manifest.bin` (160 B `ARMBTV1`: board 1, sizes and SHA-256 of the three payloads) and `TB322FC/manifest.sig` (DER ECDSA P-256 over the manifest, verified against the public key compiled into kShimC). `/armada/recovery/` has the same layout.
- **DTB**: `/chosen/armada,release-commit` must equal the binding's commit string (we use the kernel's SHA-256 for both).
- **Kernel arguments**: kShimC appends `root=UUID=… boot=UUID=… ostree=… armada.deployment=…`; this kernel ignores bootloader arguments (`CMDLINE_FORCE`, `root=PARTLABEL=rootfs`), so the ostree values are placeholders.
- **Our kShimC patches** (worktree `~/y700/kernel/kshim-disk`, branch `y700-disk-boot` on top of upstream ArmadaOS `06d4485c`, local only):
  - `d7595f04` plain portrait English menu profile (§29, re-applied on the newer upstream).
  - `924e51fc` packer accepts `Type=DiskLinux` (entry type 7); upstream ships no tool that writes the disk entry.
  - `5f0f4779` disk boot without an `ARMADA_BACKUP` settings store. Upstream only reads `ARMADA_BOOT` through the settings backend, which needs ArmadaOS's 2 GiB `ARMADA_BACKUP` partition; without it the Linux entry silently fell back to Android. Side effect: kShimC writes no boot log (that also lives in `ARMADA_BACKUP`).

### Write protection

The kernel's built-in initramfs (`/init`) runs `blockdev --setro` on every partition except the rootfs, so `ARMADA_BOOT` (`sda14`) and the boot LUN (`sde`) are read-only at runtime. fstab mounts `ARMADA_BOOT` `ro,noatime,nofail 0 0` (no boot fsck: it cannot open a write-protected device). `armada-boot-install` and `y700-slot-mark` lift the protection only for their write and restore it on any exit.

### Files

| Where | What |
| --- | --- |
| PC `~/y700/kshim/build-disk/build-runtime.sh` | Docker (Ubuntu 24.04) build of the disk-boot runtime: pinned CrDK/picolibc/LVGL/libfdt + BearSSL `7bea48e5`, profile `tb322fc_plain_defconfig`, `-DKSHIM_DISK_BOOT_BEARSSL/KEY_HEADER` |
| PC `~/y700/kshim/build-disk/src/` | build copy of the worktree's `kshim-success-source`; runtime at `src/build/tb322fc-plain-disk/kShimC.bin` (`5394d632…`) |
| PC `~/y700/kshim/build-disk/packer/` | DiskLinux-aware `MultiBootKernelPatcher` + `UnpackTool` (x86-64), built from the worktree's `packages/kshim-tools/vendor/packer` with `-DBUILD_SHIMS=OFF` |
| PC `~/y700/kshim/build-disk/build-boot-image.py` | builds the boot image: stock crDroid kernel + `ARMDSK1` descriptor + runtime → pack → repack into stock boot.img → AVB-sign (test key, stock rollback/properties) |
| PC `~/y700/kshim/build-disk/armada-boot.env` | `BOOT_UUID` / `ROOT_UUID` baked into the boot image |
| PC `~/y700/kshim/build-disk/out-r2/boot.img` | **flashed boot_b**, sha256 `737fa963…` |
| PC `~/y700/kshim/crdroid/vrr-74r3/signed/boot.img` | **flashed boot_a** (last-known-good), sha256 `28a07ada…` |
| PC `~/y700/kshim/build-disk/flash-disk-r2.sh`, `test-boot.sh` | flash both slots / RAM-boot an image |
| PC `~/y700/kshim/keys/armada-boot-p256.{pem,pub}`, `armada_disk_boot_key.h` | manifest signing key (P-256) and the header compiled into kShimC (pubkey sha256 `d428baef…`). Losing the private key means rebuilding kShimC with a new key. |
| PC `~/y700/kshim/build-disk/tablet/` | source of the tablet scripts below |
| tablet `/usr/local/lib/y700-boot/` | `armada-boot-install` (symlinked to `/usr/local/sbin`), `armada-boot-prep`, `y700-slot-mark`, `boot-disk-manifest.py`, `armada-boot-p256.pub`, `elden-kshim.dtb`, `empty-initrd.cpio`, `armada-boot.env` |
| tablet `/etc/y700-boot/armada-boot-p256.pem` | signing key, root only |
| tablet `/etc/systemd/system/y700-slot-mark-good.{service,timer}` | boot counting (enabled) |
| tablet `~/y700-boot-backup/` | `rawdump-sda14.img.zst` (was all zeros), `gpt-sda-before-armada.sfdisk`, `gpt-sde.sfdisk` |
| `/dev/sda14` | `ARMADA_BOOT`: was the Qualcomm `rawdump` (256 MiB, never written); GPT name changed and type changed to Linux filesystem so crash-dump firmware never finds it |

### Guide: install a new kernel (the normal case)

1. Build the Image (§28 build commands; output `kernel/elden-7.4/out-*/Image`) and copy it to the tablet, e.g. `scp Image y700:build/Image-<tag>`.
2. If modules changed, install them into `/usr/lib/modules/<release>` (same release name → the running and the fallback kernel share them).
3. On the tablet: `sudo armada-boot-install ~/build/Image-<tag>`. It signs and installs the set, keeps the previous kernel as `/armada/recovery`, and puts slot b on trial.
4. Reboot. After 90 s the timer marks the slot good. Check with `sudo /usr/local/lib/y700-boot/y700-slot-mark show` (expect `boot_b: active=y retries=7 successful=y`) and `uname -v`.
5. Before installing an untested kernel, RAM-boot is still the safest test: `fastboot boot` a self-contained image (§28/§31 pack steps) or test the installed set and keep slot a ready.

### Guide: go back to the previous disk kernel

The menu has no entry for `/armada/recovery`. Either reinstall the previous Image with `armada-boot-install`, or swap the directories by hand: `sudo blockdev --setrw /dev/sda14 && sudo mount -o remount,rw /boot/armada`, `cd /boot/armada/armada && sudo mv boot boot.bad && sudo mv recovery boot`, `sync`, then remount read-only and `blockdev --setro`.

### Guide: rebuild kShimC (menu or runtime change)

1. Edit and commit in `~/y700/kernel/kshim-disk` (branch `y700-disk-boot`).
2. `rsync -a --exclude build --exclude lib/CrDK --exclude lib/picolibc --exclude lib/libfdt --exclude third_party/lvgl <worktree>/devices/lenovo-tb323fu/boot/kshim-success-source/ ~/y700/kshim/build-disk/src/`
3. `docker run --rm -e HOST_UID=$(id -u) -v ~/y700/kshim/build-disk/src:/src -v ~/y700/kshim/keys:/keys:ro -v ~/y700/kshim/build-disk/build-runtime.sh:/build.sh:ro ubuntu:24.04 bash /build.sh`
4. `. armada-boot.env && python3 -I build-boot-image.py --runtime src/build/tb322fc-plain-disk/kShimC.bin --boot-uuid $BOOT_UUID --root-uuid $ROOT_UUID --out out-rN`
5. RAM-boot it with `test-boot.sh out-rN/boot.img <sha256>`, check Linux comes up from disk, then flash `boot_b` (adapt `flash-disk-r2.sh`).
6. Packer changes: rebuild with `cmake -S <worktree>/packages/kshim-tools/vendor/packer -B packer -G Ninja -DBUILD_SHIMS=OFF && ninja -C packer`; its tests need `dtc` on PATH (`build-disk/bin/dtc` links the kernel build's).

### Guide: refresh the last-known-good slot

`boot_a` should hold an image that does not depend on `ARMADA_BOOT`. To promote a newer kernel: pack it as a self-contained kShimC image (the §31 repack on the tablet with `kshim-tools-plain`, then sign on the PC), test it with `fastboot boot`, then `fastboot flash boot_a <image>` while slot b stays active. Slot a's Android entry boots crDroid's kernel against slot a's Lineage system: not useful, only the Linux entry matters there.

### Cautions

- **Android OTA** writes the *inactive* slot's partitions (slot a → the last-known-good image is lost) and switches slots. Keep automatic updates off.
- `fastboot set_active b` resets slot b's retries but does not mark it successful; the timer does that on the next good boot.
- The partition table of `sde` holds all boot firmware partitions. `y700-slot-mark` only changes the attribute bits of the active boot partition and verifies that every other GPT entry is unchanged; the backup is `~/y700-boot-backup/gpt-sde.sfdisk`.
- Fish aliases `grep` to `rg` on the tablet: use `/usr/bin/grep` in pasted commands.

### Lessons learned

1. **Upstream disk boot needs ArmadaOS's `ARMADA_BACKUP`**: without our patch the Linux entry silently booted Android. kShimC's boot log lives in that partition too, so there was no log; the failure was found by reading the source.
2. **`armada,release-commit`** in the board DTB must match the binding, or the stage fails the same silent way.
3. The **initramfs write-protects** every non-root partition, which made the first install fail with "Read-only file system" and boot-time fsck fail with exit 8.
4. `set -e` and a `for` loop whose last iteration is a false `cond && action` exit the script silently: use `if`.
5. `rawdump` was never written (0 non-zero bytes), so repurposing it cost nothing; changing its type GUID keeps crash-dump firmware away from it.



## 33. Charge limit and battery thermal moved into the kernel (2026-12-05)

- **Kernel** `02f6249cdc99` on `y700-gen4-12g-linux-latest` (fast-forward from f625b2e, not pushed), installed with `armada-boot-install` (#18, Image sha256 `008ed73f…`). Only built-in code changed, so the modules stay.
- **Charge limit** (`qcom_battmgr`, enabled by the new pmic-glink property `qcom,charge-control-in-software`, set in the elden DTS): the firmware takes `BATTMGR_CHG_CTRL_LIMIT_EN` and ignores it, so the driver sets `BATT_CHG_CTRL_LIM` to 0 from the end threshold down to the start threshold (same hysteresis as `y700-charged`). Re-checked on battery/USB notifications, the 30 s poll and threshold writes; the limit is **resent every time**, because the firmware drops it while still reading back the old value (seen: "held" but charging at 1.6 A). Thresholds are kept by the driver, 0–100, booting as 0/100: Noctalia 5.6.0 blocks its toggle when UPower says "off" but sysfs shows start 1–99 or end < 100 (`chargeLimitIsExternallyManaged`), which is what the firmware's 50 minimum and the old `chmod 0400` were about. Any threshold write resets the hold decision, so a limit set (or restored by UPower at boot) while between start and end holds until the start threshold. `constant_charge_current` reports the user's value; 0 = bypass.
- **Battery thermal** (DTS only): `batt-pack-thermal` (PMK8550 ADC, within ~1 °C of the battmgr value) gets passive trips 42/45/48 °C, 2 °C hysteresis, and one cooling map per trip pinning cpu0/cpu6/GPU at 3/3/2, 6/6/5, 10/10/8 (the highest active map wins).
- **Tested** (RAM boot, then installed): hold/resume, bypass, Noctalia on/off, UPower restores 70/80 after reboot and the battery holds at 82 % (0 A), `emul_temp` 43/46/49/44/39 °C → expected caps and release; 0 failed units, 20–22 warning types (baseline 22), adsp/cdsp running, touch idle 0, VRR idle 24 Hz. Not tested: suspend (no hold while suspended, as before).
- **Packages**: `y700-charge` (daemon + Decky plugin) and `y700-thermal` removed from the tablet and from `y700-pkgs`; new `y700-upower-charge-limit` carries only the hwdb entry `battery:qcom-battmgr-bat:*:` `CHARGE_LIMIT=70,80` (UPower's rule needs a DMI modalias this DT tablet lacks). Bypass is no longer persistent. The `networkmanager` and `wpa_supplicant` recipes were also dropped from `y700-pkgs` (the tablet still runs 1.58.1-3.1 / 2:2.12-2.1 until `sudo pacman -S networkmanager wpa_supplicant`).

## 34. Public image build: firmware from the Lenovo ROM, kernel split, package CI (2026-12-05)

- **Firmware** (`firmware/fetch-firmware.sh`): all 99 device firmware files and the hexagonrpcd data come from Lenovo's official QFIL ROM `TB322FC_CN_OPEN_USER_Q00041.1_W_ZUXOS_1.5.10.259_ST_260611.7z`: `NON-HLOS.bin`, `BTFM.bin` (FAT, `mcopy`), `dspso.bin` and `vendor` (ext4, `debugfs`, no root). QFIL splits `super` into `super_1..8.img`; `lpdump super_1.img` gives vendor_a at 512-byte sector 27205632, which is exactly the start of `super_7.img` (rawprogram start sectors, 4096-byte sectors). The old private initramfs cpio turned out to be **four concatenated cpio archives** (base+firmware, CDSP, newer tplg); `bsdtar` lists only the first, which is why CDSP was missing from the first public build until the 20 `qcom/sm8750/cdsp*` files were added to the manifest.
- **Kernel** (`kernel/build-kernel.sh`): pinned commit + `kernel/config`, initramfs from a `gen_init_cpio` list (ALARM static busybox 1.36.1 and wireless-regdb, package signatures checked; `kernel/initramfs-init`; ROM firmware). 2.5 min; DTB identical to the installed one. RAM-boot test passed: CDSP/ADSP up, fastrpc nodes, Wi-Fi, BT, speakers, touch idle 0, 0 failed units.
- **Rejected: external initrd** (to make the Image publishable): a patch keeping the bootloader initrd alongside the built-in DTB hung at the logo (FDT fixmap remapped to another physical address), and a second version using the kernel image mapping for the DTB died early with no journal or pstore. ABL's `fastboot boot` path also hands over the vendor_boot ramdisk, which has no `/init`. Abandoned: the Image stays local.
- **CI** (`.github/workflows/packages.yml`, `ci/`): `ubuntu-24.04-arm`, ALARM tarball imported as a docker image after its signature check; root installs the dependencies from `.SRCINFO` and `makepkg` runs as an unprivileged user via `runuser` (no sudo inside the container); unsigned repo `[tb322fc-archlinux]` on the release `repository` (database copied as real files, release assets cannot be symlinks). The kernel package builds modules and headers only. Image design: [IMAGE.md](IMAGE.md).

## 36. Linux 7.4-rc6 RAM boot and Tablet M3 startup (2026-12-07)

- Rebased the Y700 kernel onto v7.4-rc6 at `d2e411b2b9a1`; four local Qualcomm fixes had landed upstream. The kernel fork's default branch merged it at `549e86658aec` without a force-push; its tree matches the tested pin. The initial CI package run got a 404 until the commit was published on `y700-gen4-12g-7.4-rc6`.
- Fastboot RAM test: `7.4.0-rc6-elden`, 120 Hz desktop, USB and Wi‑Fi SSH, Bluetooth controller, ADSP/CDSP running, no DSP crash or timeout, no failed units, and no idle touch IRQs over the sample. Camera nodes enumerated; capture, sleep and dock were not exercised. No audio sinks without matching rc6 modules. The installed `ARMADA_BOOT` Image still reported rc5.
- A black desktop on rc5 was not a kernel boot failure. The Tablet M3 launcher rolled Quickshell back because `/usr/bin/qs` gave the D-Bus notification owner the process name `qs`. Launching `/usr/bin/quickshell` restored the desktop. The fix is in `tablet-m3` commit `ffbfcf7`, packaged as `1:r19.ffbfcf7-1`.
- The rc6 test held at 93% with USB online, thresholds 70/80 and battery current 0 A. This verifies a charging hold, not a drop to 80% or enforcement across suspend and charger reconnect.
