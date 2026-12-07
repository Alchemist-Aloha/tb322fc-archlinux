# Arch Linux image design

How a TB322FC Arch Linux image is put together from public sources. Status 2026-12-05: firmware and kernel scripts tested (RAM boot); package CI publishing; `rootfs/build-rootfs.sh` implements the design below; its in-image setup ran clean in an ALARM container against the published repo (all packages, services, SDDM, skel), the full image is not yet built or booted.

## Principle

Everything open source is built here (or by CI); everything proprietary is extracted on your PC from Lenovo's official full ROM. Nothing proprietary is published, and no build step reads your own device except the per-device sensor calibration.

## Pipeline

```
firmware/fetch-firmware.sh   Lenovo ROM (10.2 GB 7z, sha256 pinned) → out-firmware/
                               lib/firmware/  99 files, each sha256-checked (manifest.tsv)
                               hexagonrpc/    acdb, dsp, sensors/config, sensors/sns_reg.conf
kernel/build-kernel.sh       pinned commit + kernel/config + out-firmware → out-kernel/Image (+ DTB)
                               built-in initramfs: ALARM static busybox, wireless-regdb, ROM firmware
GitHub CI (packages.yml)     packages/* → unsigned pacman repo [tb322fc-archlinux] on release "repository"
rootfs/build-rootfs.sh       ALARM tarball + CI repo + out-firmware + Image → rootfs.img / rootfs.simg
kshimc/build-kshimc-image.sh stock boot.img + kShimC runtime → boot.img signed with the AOSP test key
```

## Kernel: split between CI and your PC

The kernel Image carries a built-in initramfs with the device firmware (remoteproc, Wi-Fi, BT, GPU, touch, haptics and speaker drivers are built in and load firmware at probe, before the rootfs is mounted). So the Image cannot be published.

- **CI** builds `linux-y700` (modules) and `linux-y700-headers` from the same commit (`kernel/kernel.env`) and config (`kernel/config`), with an empty initramfs. A kernel build is fine on GitHub's free `ubuntu-24.04-arm` runners (native arm64, no emulation).
- **Your PC** builds the Image with `kernel/build-kernel.sh`. Same commit and config, so `vermagic` and the module symbol versions match.
- The image pins both with `IgnorePkg = linux-y700 linux-y700-headers`: a new Image goes in through `armada-boot-install` together with the matching package, never by a plain `pacman -Syu`.

A prebuilt Image in a release of the kernel fork was considered and rejected for the same firmware reason. Loading firmware from an external initrd instead (so the Image could be public) was tried and did not boot (RESEARCH-LOG §33).

### Moving to a newer kernel

1. Publish the kernel commit to the public kernel fork before pushing new pins. CI downloads its archive by SHA; a local-only commit makes the download return 404. Keep `kernel/kernel.env`, `packages/linux-y700/PKGBUILD`, and the shared `kernel/config` in sync.
2. Build the raw Image locally with `kernel/build-kernel.sh --firmware out-firmware` and [RAM-test it](KERNEL.md#test-without-installing-ram-boot). CI publishes the matching `linux-y700` / `linux-y700-headers` on the [`repository` release](https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/tag/repository).
3. On the tablet, check the published `linux-y700` version ends in `.r<first eight hex digits of the Image commit>` before the package release suffix. Keep a copy of the old `/usr/lib/modules/<release>` if you need the previous Image as a fallback. Run `sudo pacman -Syu linux-y700` to explicitly upgrade the held package; include `linux-y700-headers` if installed or needed.
4. Install the **raw `Image`**, not the Android `boot.img`, with `sudo armada-boot-install Image`, then reboot and check `uname -r`. A package upgrade alone does not change the kernel on `ARMADA_BOOT`. For a new rootfs, `rootfs/build-rootfs.sh` checks the package pin before building.

## Rootfs

| | |
| --- | --- |
| Base | Arch Linux ARM aarch64 tarball, signature checked against the ALARM build key; `linux-aarch64` removed (the kernel comes from ARMADA_BOOT) |
| Repos | ALARM core/extra/alarm + `[tb322fc-archlinux]` (`SigLevel = Optional TrustAll`, `Server = https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/download/repository`) |
| Device packages | `linux-y700`, `hexagonrpc-y700`, `tablet-m3`, `y700-audio`, `tb322fc-sensors`, `iio-sensor-proxy-y700`, `als-bridge`, `mesa-y700-gen4`, `qcom-va-driver`, `fastrpc-y700`, `y700-upower-charge-limit`, `y700-usb-net`, `y700-power-key` (power button: s2idle on battery, screen off on the charger) |
| Desktop (default) | **tablet-m3**: Hyprland + the Quickshell tablet shell (from the `tablet-m3` package) |
| Desktop (second session) | **KDE Plasma**: `plasma-desktop konsole dolphin kscreen plasma-nm plasma-pa powerdevil bluedevil xdg-desktop-portal-kde plasma-keyboard` |
| Login | SDDM on Wayland (KWin greeter, `qtvirtualkeyboard`, Breeze), autologin of `alarm` into `hyprland.desktop`; Plasma selectable at the greeter after logout |
| Accounts | `alarm` / `alarm` (wheel, sudo), not expired; `root` locked |
| Firmware | `out-firmware/lib/firmware` → `/usr/lib/firmware` (Iris video and the sound card are modules and load it from here); `hexagonrpc/` → `/var/lib/hexagonrpc` (0700), `--sensor-state` → `sensors/state`; `hexagonrpc/dsp/cdsp` → `/usr/share/qcom/y700/dsp/cdsp` (fastrpc-y700) |
| Disk boot | Pre-applied: `armada-boot-install` (+ `/usr/local/lib/y700-boot`), manifest key in `/etc/y700-boot`, ARMADA_BOOT in fstab (`nofail`), `y700-slot-mark-good.timer` enabled. `/root/y700-boot-setup` keeps `armada-boot-prep` and the Image for a device without ARMADA_BOOT |
| Swap | zram: `zram-generator`, `zram-size = ram / 2`, zstd (no swap partition or file) |
| Network | NetworkManager (ALARM's), OpenSSH, `y700-usb-net` (USB-C gadget network) |

## kShimC

`kshimc/` reproduces the boot menu in use on the author's tablet: ArmadaOS-Freedom `06d4485c` + the 3 patches in `kshimc/patches/`, signed with the AOSP test key and the stock rollback index. A rebuild differs from the installed image only by the random AVB salt.

## Known gaps

- `qcom/vpu/vpu35_p4.mbn` (hardware video decode) is not in the ROM; pass it with `build-kernel.sh --extra-firmware` / copy it into the rootfs if you have it.
- Sensor calibration (`persist/sensors`, per device) must be read from your own tablet (`firmware/collect-sensor-state.sh`, then `build-rootfs.sh --sensor-state`); without it hexagonrpcd starts with empty state.
- No charge-limit hold during suspend (kernel software charge control runs only while awake).
- The kernel package build needs the pinned commit to be on the public kernel fork.
