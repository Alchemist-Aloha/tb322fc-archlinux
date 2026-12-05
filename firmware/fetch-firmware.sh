#!/bin/bash
# Extract the TB322FC device firmware from Lenovo's official full ROM (QFIL package, public lolinet mirror).
#   firmware/fetch-firmware.sh [--rom <TB322FC_CN_OPEN_USER_...7z>] [--out <dir>]
# Without --rom the 10.2 GB archive is downloaded to <out>/cache (resumed if interrupted). Either way its
# sha256 is checked. Nothing here is redistributed: everything comes from Lenovo's own image.
# Output (<out>):
#   lib/firmware/   79 files for /usr/lib/firmware and the kernel's initramfs, each checked against manifest.tsv
#   hexagonrpc/     sensor DSP data for hexagonrpcd: acdb, dsp, sensors/config, sensors/sns_reg.conf
#                   (sensors/state is per-device calibration, not in the ROM: see collect-sensor-state.sh)
# Not in the ROM: regulatory.db (wireless-regdb), the audio topology (y700-audio), qcom/vpu/vpu35_p4.mbn.
# Needs: 7z, mcopy (mtools), debugfs (e2fsprogs), lpdump (android-tools), curl. No root, no loop mounts.
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
URL=https://mirrors.lolinet.com/firmware/lenowow/2025/Y700_4th_Gen/TB322FC_CN/TB322FC_CN_OPEN_USER_Q00041.1_W_ZUXOS_1.5.10.259_ST_260611.7z
ROM_SHA256=49efb73e836bdf4159ff0e9291491c327018955726e46017a4f07b8be64219ad
rom= out=$PWD/out-firmware
while (( $# )); do
    case $1 in
        --rom) rom=$(readlink -f "$2"); shift 2 ;;
        --out) out=$(readlink -m "$2"); shift 2 ;;
        *) sed -n '2,11p' "$0"; exit 1 ;;
    esac
done
for t in 7z mcopy debugfs lpdump curl sha256sum; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
W=$out/work; rm -rf "$W" "$out/lib" "$out/hexagonrpc"; mkdir -p "$W" "$out/cache"

if [[ -z $rom ]]; then
    rom=$out/cache/${URL##*/}
    curl -fL -C - -o "$rom" "$URL"
fi
echo "checking $rom"
echo "$ROM_SHA256  $rom" | sha256sum -c --quiet

7z e -y -o"$W" "$rom" image/NON-HLOS.bin image/BTFM.bin image/dspso.bin image/super_1.img image/rawprogram_unsparse0.xml >/dev/null

# vendor_a: QFIL splits super into chunks placed by rawprogram; take the chunk that is exactly vendor_a's extent.
read -r off len < <(lpdump "$W/super_1.img" | awk '/^  Name: vendor_a$/ {f = 1} f && /linear super/ {print $6 * 512, ($3 + 1) * 512; exit}')
[[ -n ${off:-} ]] || { echo "vendor_a not found in the super metadata"; exit 1; }
chunk=$(grep -o '<program [^>]*label="super"[^>]*>' "$W/rawprogram_unsparse0.xml" \
    | sed -E 's/.*SECTOR_SIZE_IN_BYTES="([0-9]+)".*/\1 &/; s/^([0-9]+) .*start_sector="([0-9]+)".*filename="([^"]+)".*/\1 \2 \3/' \
    | sort -k2,2n | awk -v off="$off" 'NR == 1 {base = $2} ($2 - base) * $1 == off {print $3}')
[[ -n $chunk ]] || { echo "no super chunk starts at vendor_a (offset $off)"; exit 1; }
7z e -y -o"$W" "$rom" "image/$chunk" >/dev/null
mv "$W/$chunk" "$W/vendor"
[[ $(stat -c %s "$W/vendor") == "$len" ]] || { echo "$chunk is not the size of vendor_a"; exit 1; }

# Firmware files, by manifest.
F=$out/lib/firmware; : > "$W/check"
while IFS=$'\t' read -r dest sha img path; do
    [[ $dest == \#* ]] && continue
    mkdir -p "$(dirname "$F/$dest")"
    case $img in
        NON-HLOS.bin|BTFM.bin) mcopy -n -i "$W/$img" "::$path" "$F/$dest" ;;
        vendor|dspso.bin) debugfs -R "dump /$path $F/$dest" "$W/$img" 2>/dev/null ;;
        *) echo "unknown image $img"; exit 1 ;;
    esac
    echo "$sha  $F/$dest" >> "$W/check"
done < "$here/manifest.tsv"
sha256sum -c --quiet "$W/check"
chmod -R a+rX,go-w "$F"

# hexagonrpcd data (paths as hexagonrpcd -R expects them).
H=$out/hexagonrpc; mkdir -p "$H/sensors" "$W/vendor-etc"
debugfs -R "rdump /etc/acdbdata /etc/sensors $W/vendor-etc" "$W/vendor" 2>/dev/null
mv "$W/vendor-etc/acdbdata" "$H/acdb"
mv "$W/vendor-etc/sensors/config" "$H/sensors/config"
mv "$W/vendor-etc/sensors/sns_reg_config" "$H/sensors/sns_reg.conf"
mkdir "$H/dsp"; debugfs -R "rdump / $H/dsp" "$W/dspso.bin" 2>/dev/null; rm -rf "$H/dsp/lost+found"
for d in acdb dsp sensors/config; do [[ -n $(ls -A "$H/$d") ]] || { echo "empty $d"; exit 1; }; done
chmod -R a+rX,go-w "$H"

rm -rf "$W"
echo "firmware: $(find "$F" -type f | wc -l) files in $F; hexagonrpc data in $H"
