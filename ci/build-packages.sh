#!/bin/bash
# Runs as root inside the "alarm" container with the repo at /w: builds every package under packages/ whose
# files are not yet in the release (repo/assets.txt), into repo/new, and updates the pacman database there.
#   REBUILD=true  build everything;  ONLY="a b"  limit to these package directories (local testing)
set -euo pipefail
REPO=tb322fc-archlinux
cd /w
# the linux-y700 modules must come from the commit kernel/build-kernel.sh builds the Image from
. kernel/kernel.env
grep -qx "_commit=$KERNEL_COMMIT" packages/linux-y700/PKGBUILD && grep -qx "_kver=$KERNEL_RELEASE" packages/linux-y700/PKGBUILD \
    || { echo "packages/linux-y700/PKGBUILD does not match kernel/kernel.env"; exit 1; }
sed -i 's/^CheckSpace/#CheckSpace/; /^\[options\]/a DisableSandbox' /etc/pacman.conf   # no mounts or Landlock in docker
sed -i 's/^OPTIONS=(\(.*\) debug/OPTIONS=(\1 !debug/' /etc/makepkg.conf
pacman-key --init >/dev/null; pacman-key --populate archlinuxarm >/dev/null
pacman -Rdd --noconfirm linux-aarch64 >/dev/null 2>&1 || true
pacman -Syu --noconfirm --needed base-devel git
id builder >/dev/null 2>&1 || useradd -m builder
mkdir -p repo/new; touch repo/assets.txt
chown -R builder: repo packages
# root installs the dependencies, so the builder needs no sudo (setuid does not work under qemu-user either)
as_builder() { runuser -u builder -- env PKGDEST=/w/repo/new MAKEFLAGS="-j$(nproc)" "$@"; }

failed=()
for d in packages/*/; do
    n=$(basename "$d")
    [[ -z ${ONLY:-} || " $ONLY " == *" $n "* ]] || continue
    todo=0
    while read -r f; do f=${f##*/}; grep -qxF "${f//:/.}" repo/assets.txt || todo=1; done < <(cd "$d" && as_builder makepkg --packagelist)
    [[ ${REBUILD:-false} == true ]] && todo=1
    ((todo)) || { echo "== $n: up to date"; continue; }
    echo "== $n: building"
    if [[ -d $d/keys/pgp ]]; then as_builder gpg -q --import "$d"/keys/pgp/*.asc; fi
    srcinfo=$(cd "$d" && as_builder makepkg --printsrcinfo)
    # dependencies, minus the recipe's own split packages (mesa's depend on each other)
    mapfile -t deps < <(comm -23 <(sed -n 's/^\t\(make\|check\)\?depends = \([^<>=]*\).*/\2/p' <<<"$srcinfo" | sort -u) \
        <(sed -n 's/^pkgname = //p' <<<"$srcinfo" | sort -u))
    # one failed package does not stop the others; the job still fails at the end
    if ! { ((${#deps[@]} == 0)) || pacman -S --noconfirm --needed --asdeps "${deps[@]}"; } \
        || ! (cd "$d" && as_builder makepkg --noconfirm --cleanbuild); then
        echo "== $n: FAILED"; failed+=("$n")
    fi
done

cd repo/new
shopt -s nullglob
for f in *:*.pkg.tar.*; do mv "$f" "${f//:/.}"; done   # GitHub turns ':' (epoch) into '.' in asset names
pkgs=(*.pkg.tar.*)
((${#pkgs[@]})) || { echo "nothing new"; ((${#failed[@]} == 0)); exit; }
# continue the published database (downloaded as plain $REPO.db / $REPO.files)
for x in db files; do [[ -f ../$REPO.$x ]] && cp "../$REPO.$x" "$REPO.$x.tar.gz"; done
repo-add -q "$REPO.db.tar.gz" "${pkgs[@]}"
for x in db files; do rm -f "$REPO.$x" "$REPO.$x.tar.gz.old"; cp "$REPO.$x.tar.gz" "$REPO.$x"; done   # release assets cannot be symlinks
ls -l
((${#failed[@]} == 0)) || { echo "failed: ${failed[*]}"; exit 1; }
