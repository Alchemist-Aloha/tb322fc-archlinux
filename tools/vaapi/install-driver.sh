#!/bin/bash
# Run on the tablet: sudo bash install-driver.sh [undo]
# Installs the Radxa VA-API driver. libva picks msm_drv_video.so by itself on Qualcomm, so no env var is needed.
set -e; cd "$(dirname "$0")"
if [[ $1 == undo ]]; then rm -f /usr/lib/dri/{qcom,msm}_drv_video.so; echo removed; exit; fi
for f in qcom msm; do pacman -Qo /usr/lib/dri/${f}_drv_video.so 2>/dev/null && { echo "owned by a package, not touching it"; exit 1; }; done
install -m755 libva-v4l2/build/qcom_drv_video.so /usr/lib/dri/qcom_drv_video.so
ln -sf qcom_drv_video.so /usr/lib/dri/msm_drv_video.so
ls -l /usr/lib/dri/{qcom,msm}_drv_video.so
