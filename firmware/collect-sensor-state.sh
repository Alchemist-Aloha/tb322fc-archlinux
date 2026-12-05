#!/bin/bash
# Copy this tablet's own sensor calibration (Android persist partition, /sensors/registry) for hexagonrpcd.
# Run on the tablet (Linux, or any shell with debugfs and the UFS visible), as root. Read-only: persist is opened
# by debugfs without mounting it.
#   sudo firmware/collect-sensor-state.sh <out-dir>
# Then: rootfs/build-rootfs.sh --sensor-state <out-dir>, or on a running system copy <out-dir>/. into
# /var/lib/hexagonrpc/sensors/state/ and restart hexagonrpcd-sensors.service.
set -euo pipefail
out=$(readlink -m "${1:?usage: collect-sensor-state.sh <out-dir>}")
dev=/dev/disk/by-partlabel/persist
[[ $EUID == 0 ]] || { echo "run as root"; exit 1; }
[[ -b $dev ]] || { echo "no persist partition ($dev)"; exit 1; }
mkdir -p "$out"
debugfs -R "rdump /sensors/registry $out" "$dev" 2>/dev/null   # debugfs opens read-only unless -w
[[ -n $(ls -A "$out/registry" 2>/dev/null) ]] || { echo "nothing in persist:/sensors/registry"; exit 1; }
echo "sensor state: $(find "$out" -type f | wc -l) files in $out"
