#!/bin/bash
# Run on the tablet: sudo bash iris-swap.sh [undo]. Swaps qcom-iris.ko for the VA-API-patched build (or back).
set -e; cd "$(dirname "$0")"
K=/usr/lib/modules/7.3.5-elden/kernel/drivers/media/platform/qcom/iris/qcom-iris.ko
[[ $(uname -r) == 7.3.5-elden ]] || { echo "boot 7.3.5-elden first (running $(uname -r))"; exit 1; }
[[ -f qcom-iris.orig.ko ]] || cp "$K" qcom-iris.orig.ko
src=qcom-iris.new.ko; [[ $1 == undo ]] && src=qcom-iris.orig.ko
[[ $(modinfo -F vermagic "$src") == "$(modinfo -F vermagic "$K")" ]] || { echo "vermagic mismatch"; exit 1; }
install -m644 "$src" "$K"; depmod 7.3.5-elden
modprobe -r qcom-iris || { echo "Iris is in use; the new module loads at the next boot of 7.3.5-elden"; exit 0; }
modprobe qcom-iris; sleep 2
grep -l iris /sys/class/video4linux/*/name | xargs grep -H . ; dmesg | grep -iE 'iris' | tail -5
