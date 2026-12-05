# Y700 Gen 4 components

Hardware support and the userspace stack on the tablet, with where each piece is configured.
State as of 2026-12-03. Section numbers (§) refer to [RESEARCH-LOG.md](RESEARCH-LOG.md).

## Hardware

| Component | Status | Notes |
| --- | --- | --- |
| Display | works | NT36536 TDDI panel (CSOT PP8807HB1-1), 1904×3040, bonded dual DSI + DSC. Modes 165/144/120/90/60/40/30/24 Hz |
| VRR | works at 120 Hz | DPU INTF AVR ("qsync" video mode). Range 24–120 Hz, frames stretch in whole 120 Hz frames (whole steps keep the TDDI touch firmware alive; free-running frames lock it up). Off in 165/144/90 Hz modes (165 Hz + VRR lost the DSI link). Hyprland `misc.vrr = 1`. §31 |
| Touch | works | Novatek NT36536 over SPI (`spi0.0`, IRQ 243, driver `novatek-nvt36xxx-spi`, firmware uploaded on panel prepare). Idle IRQ count must be 0; continuous IRQs without a finger = stuck firmware (reboot) |
| GPU | works | Adreno 830, Mesa 26.3.1 (`mesa-y700-gen4`: freedreno, turnip, zink), devfreq 160 MHz–1.1 GHz |
| Video decode/encode | works | Iris VA-API (`qcom-va-driver`, `libva-v4l2`), H.264/HEVC/VP9/AV1. §15, §17 |
| Audio | works | q6apm/AudioReach, WCD939x (headphones/mic), speakers, DP audio. Speaker default (line-out pin revert `fd2df58884ea`). §23, §28 |
| ADSP / CDSP | work | Firmware from the initramfs; CDSP compute bank 1 only. NPU via FastRPC + QNN (`fastrpc-y700`). §22 |
| Sensors | work | SSC through hexagonrpcd (`hexagonrpcd-sensors.service`, data from `/persist` in `/var/lib/hexagonrpc`), `tb322fc-sensors` (gyro bridge, hall lid), `iio-sensor-proxy-y700`, `als-bridge`. §19 |
| Cameras | stills/streams | gc08a8 and s5kjns (rear, autofocus needs a lens map in `/etc/libcamera/ipa/softisp/s5kjns.yaml`) with flips and frame intervals, camss, `libcamera-y700` SoftISP. Logs in `kernel/elden-7.4/out-thermal-camera/` |
| Thermal | works | tsens + PMK8550/PMIH0108 ADC thermal zones in the DTS; the battery pack zone caps CPU/GPU at 42/45/48 °C (replaced `y700-thermal`). §19, §20, §33 |
| Charging | works | `qcom_battmgr` enforces the thresholds itself (`qcom,charge-control-in-software`: limit 0 from end down to start); UPower/KDE/Noctalia set them, `y700-upower-charge-limit` supplies the hwdb preset. Replaced `y700-charged`. §18, §33 |
| USB | works | Host + gadget; USB GDSCs kept in retention across s2idle (`c1dde7e7ca2d`). SSH over USB-C: `ssh y700-usb` (tablet 10.55.0.1, PC 10.55.0.2, `y700-usb-net`). §18 |
| DisplayPort / dock | built | DP MST, dock audio. §23 |
| Wi-Fi / BT | work | ath12k WCN7861 (firmware path `ath12k/WCN7860`), QCA BT (`brhbtnv20.bin`) |
| Suspend | s2idle | Not retested with VRR on |

## Userspace

| Piece | Where | Notes |
| --- | --- | --- |
| Distro | Arch Linux ARM on `/dev/sda17` | Hostname `y700-gen4`, user `<user>`, login shell **fish** |
| Login | SDDM autologin → Hyprland 0.57 | Config is **Lua**: `~/.config/hypr/hyprland.lua` (monitor DSI-1 1904x3040@120, scale 2.666667, transform 1, `misc.vrr = 1`), `tablet.lua`, `binds.lua`. `hyprctl keyword` does not work; use `hyprctl eval "hl.config({...})"` / `hl.monitor({...})` |
| Shell | Quickshell `tablet-m3` | Source `~/y700/tablet-m3` (git, `main`), deployed with `rsync -rc --exclude .git ./ y700:.config/quickshell/tablet-m3/`. File watching is off: restart with `qs ipc -c tablet-m3 call shell quit` then `~/.config/quickshell/tablet-m3/bin/tablet-m3-mode tablet-m3`. Status bar can show the measured refresh rate (Settings → Status bar; `bin/tablet-m3-refresh`) |
| Rotation | `tablet-m3-rotate` / autorotate | Rotates DSI-1 and syncs touch orientation |
| Packages | `[y700]` local repo `/srv/y700-repo` | Built from `~/y700-pkgs` (PC copy `~/y700/y700-pkgs`, git): `linux-y700`, `mesa-y700-gen4`, `qcom-va-driver`, `libcamera-y700`, `fastrpc-y700`, `tb322fc-sensors`, `iio-sensor-proxy-y700`, `y700-charge`, `y700-thermal`, `y700-usb-net`, `y700-audio`, `noctalia`, Steam/gamescope/Decky (h0cheung). README in the repo |
| Enabled services | systemd | `armada-control`, `armada-decky-sync`, `armada-powerd`, `hexagonrpcd-sensors`, `tb322fc-gyro-bridge`, `tb322fc-hall-lid`, `y700-slot-mark-good.timer` |
| Boot tooling | `/usr/local/lib/y700-boot` | `armada-boot-install`, `y700-slot-mark` ([BOOT.md](BOOT.md)) |
| Test tools | `~/build` | `vblank-intervals.py` (real refresh intervals via DRM vblank waits), `vrr-test.sh`, `avr-clip-{30,48}.mkv` |

## Android side (slot b, crDroid 16)

- Rooted with KernelSU (`crdroid/init_boot-ksu.img` on `init_boot_b`). Modules from this repo: `elden-fixes` (daemon spam, SELinux label, fingerprint length), `orientation-fix` (landscape games rotate the display), `perapp-limiter` (per-app CPU/GPU caps, touch report rate, charge limit; WebUI). §12
- crDroid 13 (Android 17) GSI runs as a one-shot DSU image from `/data/gsi` (needs the dalvik heap fix; pick Android in the kShimC menu). §33
- crDroid 13 flashable device build (`lineage_elden`, stock vendor side from crDroid 16, A/B OTA zip for recovery/TWRP). §34
- No fingerprint sensor in the hardware; face unlock (ParanoidSense/Megvii, `co.aospa.sense`) is the only biometric. §34
- Android and Linux share no partitions except firmware; Linux reads DSP/modem/GPU firmware from Android's partitions and the initramfs. An Android firmware update can change Linux behaviour.

## Upstream and related projects

See §7 for the table (h0cheung, xiaquwan1001, ArmadaOS-Freedom, 5aaee9 NixOS, yzddmr6 linux-sm8750, retro98boy sensors, sunflower2333 kShimC) and §30 for the last check.
