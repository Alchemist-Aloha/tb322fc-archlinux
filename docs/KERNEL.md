# Y700 Gen 4 kernel

Building, testing and installing the Linux kernel for the TB322FC (SM8750, "elden").
State as of 2026-12-07. See the [research log](RESEARCH-LOG.md#36-linux-74-rc6-ram-boot-and-tablet-m3-startup-2026-12-07) for the rc6 test.

## Source

| | |
| --- | --- |
| Tree | Kernel fork checkout; set `--src` to the exact commit in [`kernel/kernel.env`](../kernel/kernel.env) when building the Image locally |
| Branch | **`y700-gen4-12g-linux-latest`**, onto v7.4-rc6 via merge [`549e86658aec`](https://github.com/Alchemist-Aloha/tb322fc-linux-kernel/commit/549e86658aec); the Image and package still pin the tested `d2e411b2b9a1`, also published on `y700-gen4-12g-7.4-rc6` |
| GitHub | `origin` = `Alchemist-Aloha/tb322fc-linux-kernel` (this branch is the default branch). Other remotes: `torvalds` (mainline: the branch is based on its tags), `next` (linux-next), `stable`, `h0cheung` (source of the original device patches, push disabled). `gh` defaults to `origin` |
| Lineage | h0cheung `v7.2.8-elden` → `y700-gen4-12g-7.3.5` → v7.4-rc5 with linux-next picks (`pre-next-picks`, `pre-1202-picks`) and VRR → v7.4-rc6 |
| Board DTS | `arch/arm64/boot/dts/qcom/sm8750-lenovo-elden.dts` (12 GB memory map, panel, CDSP bank 1 only, sensors, thermals) |
| Release | `7.4.0-rc6-elden` (`CONFIG_LOCALVERSION="-elden"`, built with `LOCALVERSION=` so no `+`) |

Notable local work on the branch: VRR on the DSI panel (DPU INTF AVR, whole-frame steps, 120 Hz group only), NT36536 panel VRR range, camera sensors gc08a8/s5kjns (flips, frame intervals), camss fixes, PMK8550 ADC thermals, watchdog fixes, q6apm/audio fixes, A830 GPU, Iris VA-API patches, DP MST.

## Build (PC, host toolchain)

Host clang 23 (`LLVM=1`), LTO off, out-of-tree in `elden-7.4/build` (its `.config` is the kernel config). Use an **absolute** `O=` path (a relative one is resolved inside `linux/`).

Use [`kernel/build-kernel.sh`](../kernel/build-kernel.sh) with the ROM firmware output for the pinned Image. The manual build below uses an existing local build configuration and initramfs.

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

Then put the tablet in fastboot and run `kshimc/test-boot.sh <boot.img> <sha256>` (or `fastboot boot <boot.img>`). This does not install the kernel; a normal reboot returns to the kernel on `ARMADA_BOOT`. Stage matching modules first if the test needs audio or another modular driver.

**Test checklist** (compare against a baseline from the current kernel): `systemctl --failed` (0), kernel warning types (`journalctl -k -p warning`, ~21–22 known types), `/sys/class/remoteproc/*/state` (adsp, cdsp running; no `fatal`/crash in the log), Hyprland up, GPU devfreq, audio sinks (speaker default), Wi-Fi, BT, touch (idle IRQ count of `spi0.0` in `/proc/interrupts` must stay 0 without a finger), VRR idle 24 Hz (`~/build/vblank-intervals.py`), cameras (`/dev/video*`). Not covered by RAM boot: suspend, dock.

**rc6 result:** the tablet RAM-booted `7.4.0-rc6-elden` with no failed units. USB and Wi‑Fi SSH worked, Tablet M3 rendered at 120 Hz, Bluetooth enumerated, ADSP/CDSP were running, and the idle touch IRQ count did not increase. Camera nodes appeared, but capture was not tested. There were no audio sinks without matching rc6 modules.

## Install

Follow the [kernel upgrade sequence](IMAGE.md#moving-to-a-newer-kernel) for CI-built modules. For a manual build, stage modules with `make … INSTALL_MOD_PATH=<stage> INSTALL_MOD_STRIP=1 modules_install` and install them under `/usr/lib/modules/<release>` before switching the Image. Keep the previous release's modules for rollback.

`sudo armada-boot-install <Image>` updates the disk-boot set without flashing either Android boot partition. After reboot, check `uname -r`, then check the **active** slot with `sudo /usr/local/lib/y700-boot/y700-slot-mark show` after the 90-second timer.

## Upstream tracking

- Check mainline, linux-next and device repos per [RESEARCH-LOG.md](RESEARCH-LOG.md) §7 / §30 (xiaquwan1001 elden-linux, ArmadaOS-Freedom kernel patch queue, yzddmr6/linux-sm8750, 5aaee9).
- linux-next is rebuilt daily: compare by subject, not hash. Cherry-pick with `-x`, tag the branch before a batch.
- In zsh, put pathspec lists in an array or run under `bash`; a plain variable is not word-split.
- lore.kernel.org blocks scripted fetches.
