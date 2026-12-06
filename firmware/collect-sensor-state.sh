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
[[ ! -e $out ]] || { echo "$out exists"; exit 1; }
t=$(mktemp -d)
debugfs -R "rdump /sensors/registry $t" "$dev" 2>/dev/null   # debugfs opens read-only unless -w
# hexagonrpcd's sensors/state is the registry directory itself (sns_reg_version, registry/...)
[[ -f $t/registry/sns_reg_version ]] || { rm -rf "$t"; echo "no sns_reg_version in persist:/sensors/registry"; exit 1; }
mv "$t/registry" "$out"; rmdir "$t"
echo "sensor state: $(find "$out" -type f | wc -l) files in $out"
