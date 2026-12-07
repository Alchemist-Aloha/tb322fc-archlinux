# Device packages (`[tb322fc-archlinux]`)

Arch Linux ARM (`aarch64`) package recipes for the Lenovo Legion Y700 Gen 4 (TB322FC, SM8750).

All open-source device packages are built natively on `ubuntu-24.04-arm` by [`.github/workflows/packages.yml`](../.github/workflows/packages.yml) ([`ci/build-packages.sh`](../ci/build-packages.sh)) and published as an unsigned pacman repository on the [`repository`](https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/tag/repository) release:

```ini
[tb322fc-archlinux]
SigLevel = Optional TrustAll
Server = https://github.com/Alchemist-Aloha/tb322fc-archlinux/releases/download/repository
```

Nothing proprietary is packaged here. Device firmware, ADSP/CDSP files, and sensor calibration come from [`firmware/fetch-firmware.sh`](../firmware/fetch-firmware.sh) and [`firmware/collect-sensor-state.sh`](../firmware/collect-sensor-state.sh).

## Recipes

| Recipe | Output packages | Purpose |
| --- | --- | --- |
| `linux-y700` | `linux-y700`, `linux-y700-headers` | Kernel modules (including h0cheung's out-of-tree `als-bridge` module) and headers built from the same commit and config as [`kernel/build-kernel.sh`](../kernel/build-kernel.sh). Held by `IgnorePkg` because modules must match the locally built `Image` on `ARMADA_BOOT`. |
| `mesa-y700-gen4` | `mesa-y700-gen4`, `vulkan-freedreno-y700-gen4`, `vulkan-swrast-y700-gen4`, `vulkan-mesa-layers-y700-gen4`, `vulkan-mesa-implicit-layers-y700-gen4` | Mesa 26.3.1 for Adreno 830 (`freedreno`, `zink`, `llvmpipe`, `turnip`, `lavapipe`, Vulkan layers) with A8xx patches. |
| `opencl-mesa-y700-gen4` | `opencl-mesa-y700-gen4` | OpenCL (`rusticl`) at the same Mesa version. Enable at runtime with `RUSTICL_ENABLE=freedreno`. |
| `qcom-va-driver` | `qcom-va-driver` | VA-API backend (`libva-v4l2`, without CDSP VPP) for Qualcomm Iris stateful V4L2 decode (H.264/HEVC/VP9/AV1) and H.264/HEVC encode. Needs the Iris decode-order patches in `linux-y700` and `qcom/vpu/vpu35_p4.mbn`. |
| `y700-audio` | `y700-audio` | AudioReach topology (`Lenovo-Y700-Gen4-tplg.bin`) and ALSA UCM profile for built-in speakers, microphones, USB-C analog headphones, and DisplayPort audio. |
| `hexagonrpc-y700` | `hexagonrpc-y700` | Qualcomm Hexagon FastRPC daemon (`hexagonrpcd-sensors.service`) for the ADSP sensor registry (SSC). Expects device data in `/var/lib/hexagonrpc`. |
| `iio-sensor-proxy-y700` | `iio-sensor-proxy-y700` | Patched `iio-sensor-proxy` (fixes startup-claim and udev hotplug races) exposing orientation, ambient light, and proximity over D-Bus. |
| `tb322fc-sensors` | `tb322fc-sensors` | Sandboxed, on-demand sensor bridges: gyroscope DSU/uinput (`tb322fc-gyro-bridge`, localhost only, active only while read) and folio Hall lid switch (`tb322fc-hall-lid`), plus systemd hardening drop-ins for the sensor daemons. |
| `als-bridge` | `als-bridge` | Mirrors `iio-sensor-proxy` ambient light into the `als-bridge` IIO device (for adaptive brightness consumers). Kernel module is shipped by `linux-y700`. |
| `fastrpc-y700` | `fastrpc-y700` | Qualcomm CDSP (Hexagon v79 NPU) FastRPC client library (`libcdsprpc`), default listener, config, and uaccess udev rule for `/dev/fastrpc-cdsp`. Proprietary DSP files live in `/usr/share/qcom/y700/dsp/cdsp` (from `fetch-firmware.sh`). |
| `y700-upower-charge-limit` | `y700-upower-charge-limit` | UPower hwdb preset (`CHARGE_LIMIT=70,80`) for `qcom-battmgr-bat` (device-tree tablets lack the DMI modalias UPower's default rules match). The limit itself is enforced in the kernel (`qcom_battmgr`). |
| `y700-power-key` | `y700-power-key` | Logind drop-in and power-key inhibitor service: suspends (`s2idle`) on battery, and yields the power key to the session (`tablet-m3` screen blanking) while on a charger. |
| `y700-usb-net` | `y700-usb-net` | USB-C NCM network gadget (`usb0` at `10.55.0.1/24` on the tablet; configure the host interface as `10.55.0.2/24` for SSH over USB-C). Needs `USB_CONFIGFS_NCM` in the kernel. |
| `tablet-m3` | `tablet-m3` | Touch-first Material 3 Quickshell shell for Hyprland (`tablet-m3`), native helpers (`tablet-m3-haptics`, `tablet-m3-check-unlocked`, fcitx5 focus addon), and `/etc/skel` defaults. |

## Building and updating

- **CI builds**: Pushing changes under `packages/` (or `kernel/kernel.env`, `kernel/config`, `ci/`) triggers `.github/workflows/packages.yml`. `ci/build-packages.sh` skips any recipe whose output package filenames are already present in the `repository` release, so bump `pkgver` or `pkgrel` when changing a recipe (or trigger the workflow manually with `rebuild=true`).
- **Kernel updates**: Publish the kernel SHA before pushing new pins in [`kernel/kernel.env`](../kernel/kernel.env) and `packages/linux-y700/PKGBUILD`. Wait for CI to publish the matching modules, then follow the [kernel upgrade sequence](../docs/IMAGE.md#moving-to-a-newer-kernel). `pacman` does not install the raw Image.
- **Tablet M3 updates**: Bump the upstream `_commit` and `pkgver` in `packages/tablet-m3/PKGBUILD`; the package updates `/usr/share/tablet-m3`, not a separate copy under `~/.config/quickshell/tablet-m3`. See [black-screen troubleshooting](../docs/COMPONENTS.md#black-desktop-with-the-panel-on).
- **Local test build** (on an arm64 host or with `qemu-user-static` binfmt):
  ```sh
  ci/alarm-image.sh /tmp/alarm.tar.gz
  docker run --rm --platform linux/arm64 -v "$PWD:/w" -e ONLY="y700-audio" -e REBUILD=true alarm bash /w/ci/build-packages.sh
  ```
  Or directly on the tablet inside a recipe directory: `makepkg -Cf`.
