# Y700 Gen 4 kernel

Building, testing and installing the Linux kernel for the TB322FC (SM8750, "elden").
State as of 2026-12-03 (history: [RESEARCH-LOG.md](RESEARCH-LOG.md) §5, §13–§14, §28, §30–§31).

## Source

| | |
| --- | --- |
| Tree | `~/y700/kernel/elden-7.4/linux` (git worktree of the bare store `kernel/linux.git`) |
| Branch | **`y700-gen4-12g-linux-latest`** (formerly `y700-gen4-12g-7.4-rc5`), base v7.4-rc5 |
| GitHub | `origin` = `Alchemist-Aloha/tb322fc-linux-kernel` (this branch is the default branch). Other remotes: `torvalds` (mainline: the branch is based on its tags), `next` (linux-next), `stable`, `h0cheung` (source of the original device patches, push disabled). `gh` defaults to `origin` |
| Lineage | h0cheung `v7.2.8-elden` → `y700-gen4-12g-7.3.5` → rebased onto v7.4-rc5; linux-next picks (tag `pre-next-picks`), 3 picks on 2026-12-02 (tag `pre-1202-picks`), VRR series |
| Board DTS | `arch/arm64/boot/dts/qcom/sm8750-lenovo-elden.dts` (12 GB memory map, panel, CDSP bank 1 only, sensors, thermals) |
| Release | `7.4.0-rc5-elden` (`CONFIG_LOCALVERSION="-elden"`, built with `LOCALVERSION=` so no `+`) |

Notable local work on the branch: VRR on the DSI panel (DPU INTF AVR, whole-frame steps, 120 Hz group only), NT36536 panel VRR range, camera sensors gc08a8/s5kjns (flips, frame intervals), camss fixes, PMK8550 ADC thermals, watchdog fixes, q6apm/audio fixes, A830 GPU, Iris VA-API patches, DP MST.

## Build (PC, host toolchain)

Host clang 23 (`LLVM=1`), LTO off, out-of-tree in `elden-7.4/build` (its `.config` is the kernel config). Use an **absolute** `O=` path (a relative one is resolved inside `linux/`).

```sh
cd ~/y700/kernel/elden-7.4
export KBUILD_BUILD_USER=builder KBUILD_BUILD_HOST=builder
make -C linux O=$PWD/build ARCH=arm64 LLVM=1 LOCALVERSION= -j$(nproc) Image qcom/sm8750-lenovo-elden.dtb modules > build-<tag>.log 2>&1
grep -E 'error|warning:' build-<tag>.log
mkdir -p out-<tag> && cp build/arch/arm64/boot/Image build/arch/arm64/boot/dts/qcom/sm8750-lenovo-elden.dtb out-<tag>/
```

- The Image embeds the DTB (`BUILTIN_DTB`), the command line (`CMDLINE_FORCE`) and the initramfs `kernel/inputs/initramfs-cdsp-audio.cpio` (BusyBox `/init`: mounts `PARTLABEL=rootfs`, write-protects every other partition, keeps early firmware in `/run/firmware`). Firmware built in from `kernel/inputs/fw` (`EXTRA_FIRMWARE_DIR`).
- Config options that must stay on (checked by the old 7.3.5 `build.sh`): `BUILTIN_DTB CMDLINE_FORCE INITRAMFS_COMPRESSION_ZSTD DEBUG_INFO_BTF SCHED_CLASS_EXT RTC_HCTOSYS RTC_SYSTOHC USB_CONFIGFS_NCM USB_CONFIGFS_ACM USB_CONFIGFS_MASS_STORAGE USB_CONFIGFS_F_HID USB_CONFIGFS_F_UVC USB_CONFIGFS_F_MIDI USB_CONFIGFS_F_UAC2 PSTORE_RAM QCOM_FASTRPC DMABUF_HEAPS_SYSTEM QCOM_SPMI_ADC5_GEN3 QCOM_SPMI_ADC_TM5_GEN3 ZSWAP SCSI_UFS_HWMON BPF_LSM PM_DEBUG DRM_DISPLAY_DP_AUX_CHARDEV SND_SOC_HDMI_CODEC ZRAM_DEF_COMP_ZSTD DEVFREQ_GOV_PERFORMANCE BPF_JIT_ALWAYS_ON` =y; `NET_SCH_CAKE IFB NFT_LIMIT NFT_LOG SND_SEQUENCER USB_NET_RNDIS_HOST` =m. (7.3.5 also had `LTO_CLANG_THIN`; the 7.4 build has LTO off.)
- Out-of-tree module: `als-bridge` (`kernel/elden-7.4/packages/als-bridge`), built with `M=`.
- Which drivers are modules matters for deployment: e.g. camera sensors, camss, ADC are built in; `pm8916_wdt`, `snd-soc-wcd-common`, `wcd939x` are modules.

## Test without installing (RAM boot)

Pack the bare Image as an Android boot image (no kShimC) and `fastboot boot` it:

```sh
O=out-<tag>; : > $O/empty-ramdisk
CMD=$(python3 -c "print(open('out/boot.img','rb').read()[44:44+1536].split(b'\0')[0].decode())")
mkbootimg --header_version 4 --kernel $O/Image --ramdisk $O/empty-ramdisk --os_version 15.0.0 --os_patch_level 2026-08 --cmdline "$CMD" --output $O/boot.img
python3 ~/y700/kshim/crdroid/plain-74r1/avbtool.py add_hash_footer --image $O/boot.img --partition_size 100663296 \
  --partition_name boot --rollback_index 1738713600 --algorithm SHA256_RSA4096 --key ~/y700/kshim/keys/testkey_rsa4096.pem
```

Then put the tablet in fastboot and `fastboot boot $O/boot.img` (see `out-*/test-boot.sh`). Nothing is written; a reboot returns to the installed kernel.

**Test checklist** (compare against a baseline from the current kernel): `systemctl --failed` (0), kernel warning types (`journalctl -k -p warning`, ~21–22 known types), `/sys/class/remoteproc/*/state` (adsp, cdsp running; no `fatal`/crash in the log), Hyprland up, GPU devfreq, audio sinks (speaker default), Wi-Fi, BT, touch (idle IRQ count of `spi0.0` in `/proc/interrupts` must stay 0 without a finger), VRR idle 24 Hz (`~/build/vblank-intervals.py`), cameras (`/dev/video*`). Not covered by RAM boot: suspend, dock.

## Install

1. Modules (if any changed): `make … INSTALL_MOD_PATH=<stage> INSTALL_MOD_STRIP=1 modules_install`, copy to the tablet's `/usr/lib/modules/7.4.0-rc5-elden` (or a single `.ko`, stripped with `llvm-strip --strip-debug`). Same release name → the fallback kernel on slot a uses the same modules.
2. Kernel: `scp out-<tag>/Image y700:build/Image-<tag>`, then on the tablet `sudo armada-boot-install ~/build/Image-<tag>` (see [BOOT.md](BOOT.md)). No flashing.
3. Reboot; after 90 s `y700-slot-mark show` should report `boot_b … successful=y`.
4. Package (optional, for pacman-managed modules/headers): `y700-pkgs/linux-y700` (`collect.sh` on the PC, bump `pkgver`/`pkgrel`, `makepkg -Cf` on the tablet, `setup-repo.sh publish`). Installed: `linux-y700 7.4rc5-1`.

## Upstream tracking

- Check mainline, linux-next and device repos per [RESEARCH-LOG.md](RESEARCH-LOG.md) §7 / §30 (xiaquwan1001 elden-linux, ArmadaOS-Freedom kernel patch queue, yzddmr6/linux-sm8750, 5aaee9).
- linux-next is rebuilt daily: compare by subject, not hash. Cherry-pick with `-x`, tag the branch before a batch.
- In zsh, put pathspec lists in an array or run under `bash`; a plain variable is not word-split.
- lore.kernel.org blocks scripted fetches.
