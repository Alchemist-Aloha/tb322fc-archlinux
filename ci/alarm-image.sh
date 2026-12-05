#!/bin/bash
# Import the Arch Linux ARM aarch64 tarball (signature checked against the ALARM build key) as docker image "alarm".
set -euo pipefail
URL=http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
KEY=68B3537F39A313B3E574D06777193F152BDBE6A6   # Arch Linux ARM Build System
T=${1:-$PWD/ArchLinuxARM-aarch64-latest.tar.gz}
[[ -f $T ]] || curl -fsSL -o "$T" "$URL"
curl -fsSL -o "$T.sig" "$URL.sig"
G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
gpg -q --homedir "$G" --keyserver hkps://keyserver.ubuntu.com --recv-keys "$KEY"
gpg -q --homedir "$G" --status-fd 1 --verify "$T.sig" "$T" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG $KEY " \
    || { echo "tarball signature check failed"; exit 1; }
docker import --platform linux/arm64 "$T" alarm
