#!/bin/bash
# Wait for the tablet in fastboot, then RAM-boot a boot image (no flashing): test-boot.sh <boot.img> <sha256>
set -euo pipefail
I=$1; echo "$2  $I" | sha256sum -c
for ((i = 0; i < 1800; i++)); do n=$(fastboot devices | wc -l); ((n)) && break; sleep 2; done
[[ $n == 1 ]] || { echo "expected one fastboot device, found $n"; exit 1; }
p=$(timeout 10 fastboot getvar product 2>&1 | sed -n 's/^product: *//p' | tr -d '\r'); echo "product=$p"
[[ ${p,,} =~ elden|tb322|sun ]] || { echo 'unexpected product'; exit 1; }
fastboot boot "$I"
echo BOOTED
