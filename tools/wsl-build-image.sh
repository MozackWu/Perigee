#!/usr/bin/env bash
# wsl-build-image.sh - build the authoritative, flashable custom rootfs for the
# Orbi RBE971 (V12.1.11.24 base) using real squashfs-tools, so the image is
# guaranteed kernel-valid and compact (BCJ+fragments), matching the stock format.
#
# NO SUDO NEEDED. Device nodes, setuid bits and root ownership are injected with
# mksquashfs pseudo-files + -all-root (the standard OpenWrt non-root method), so
# this runs entirely as your normal user.
#
# Run in your Ubuntu (WSL) shell:
#     cd <this repository>
#     bash tools/wsl-build-image.sh
#
# A different overlay / output can be chosen with two environment variables
# (used for the minimal "stock + SSH" image):
#     ORBI_OVERLAY=$PWD/overlay \
#     ORBI_OUT=$PWD/build-out/rootfs-experimental.sqfs \
#     bash tools/wsl-build-image.sh
#
# It does NOT touch your device. Afterwards, on Windows:
#     python -I tools/pad_rootfs.py build-out/rootfs-stockssh-v12.sqfs build-out/rootfs-stockssh-v12.img
#     python -I tools/repack.py RBE971-V12.1.11.24_5.4.17.chk \
#            extract/RBE971-STOCKSSH-v12.1.11.24.chk rootfs=build-out/rootfs-stockssh-v12.img
# then verify with tools/chk_fit.py. pad_rootfs.py gives the squashfs the same
# tail (0xFF padding + end markers) the stock rootfs image has.
set -euo pipefail

PROJ="${1:-$(pwd)}"
STOCK_ROOTFS="$PROJ/extract-v12/fit/rootfs-d0cc9af1ee8bbbad8c504da6fe9d49440e25a63b"
OVERLAY="${ORBI_OVERLAY:-$PROJ/overlay-ssh}"
MANIFEST="$OVERLAY/overlay.manifest.tsv"
OUT="${ORBI_OUT:-$PROJ/build-out/rootfs-stockssh-v12.sqfs}"
# The rootfs tree MUST be built on WSL's native filesystem, not /mnt/d: the
# Windows DrvFs mount cannot store symlinks, device nodes or restrictive perms,
# which silently breaks unsquashfs. Build natively, copy only the final image back.
NATIVE="${TMPDIR:-/tmp}/orbi-img-build"
WORK="$NATIVE/_rootfs-work"
PSEUDO="$NATIVE/_pseudo.txt"
NATIVE_OUT="$NATIVE/rootfs-stockssh-v12.img"
PART_CEIL_SECTORS=$((0x3d800))   # rootfs partition erase size from flash.scr

echo "== orbi image build (sudo-free) =="
[ -f "$STOCK_ROOTFS" ] || { echo "missing stock rootfs: $STOCK_ROOTFS"; exit 1; }
[ -f "$MANIFEST" ]     || { echo "missing manifest: $MANIFEST"; exit 1; }

command -v mksquashfs >/dev/null || { echo "need squashfs-tools (sudo apt install -y squashfs-tools)"; exit 1; }
mksquashfs -version | head -1

# 1. fresh unsquashfs of the stock rootfs (non-root: the /dev/console node is
#    skipped with a warning, re-added below via pseudo-file; everything else,
#    incl. symlinks and perms, is restored).
echo "-- unsquashfs stock rootfs (native fs: $NATIVE)"
mkdir -p "$NATIVE"
rm -rf "$WORK"
# umask 000 for the extraction only: a non-root unsquashfs creates files with
# open(mode) and never chmods them, so the default umask 022 silently strips the
# group-write bit from every 0664/0775 stock file.
( umask 000; unsquashfs -n -d "$WORK" "$STOCK_ROOTFS" >/dev/null 2>&1 ) || true
nfiles=$(find "$WORK" | wc -l)
[ "$nfiles" -ge 7000 ] || { echo "unsquashfs under-extracted ($nfiles entries) - not on native fs?"; exit 1; }
echo "   entries: $nfiles"

# 2. apply the overlay strictly from the manifest (single source of truth)
echo "-- apply overlay"
while IFS=$'\t' read -r path type mode uid gid size target; do
    [ "$path" = "path" ] && continue
    [ -z "$path" ] && continue
    dst="$WORK$path"
    case "$type" in
      file)
        src="$OVERLAY$path"
        [ -f "$src" ] || { echo "   MISSING overlay file: $src"; exit 1; }
        mkdir -p "$(dirname "$dst")"
        cp -f "$src" "$dst"
        chmod "${mode#0o}" "$dst"
        ;;
      link)
        mkdir -p "$(dirname "$dst")"
        rm -f "$dst"
        ln -s "$target" "$dst"
        ;;
      dir)
        mkdir -p "$dst"
        chmod "${mode#0o}" "$dst"
        ;;
      *) echo "   unknown manifest type: $type ($path)"; exit 1;;
    esac
done < "$MANIFEST"
if grep -q "^/www/css/menu.css" "$MANIFEST"; then
    grep -q "orbi-skin (appended)" "$WORK/www/css/menu.css" || { echo "   ERROR: skin not baked"; exit 1; }
fi
echo "   overlay applied"

# 3. pseudo-file: re-create the char device node and re-assert setuid bits that a
#    non-root unsquashfs cannot. (-all-root below forces uid/gid 0 everywhere.)
cat > "$PSEUDO" <<'EOF'
/dev/console c 600 0 0 5 1
usr/bin/fusermount m 4755 0 0
usr/bin/newuidmap m 4755 0 0
usr/bin/newgidmap m 4755 0 0
EOF

# 4. mksquashfs with stock-matching params (xz, 256K blocks, ARM BCJ filter)
echo "-- mksquashfs"
rm -f "$NATIVE_OUT"
mksquashfs "$WORK" "$NATIVE_OUT" \
    -comp xz -b 262144 -Xbcj arm -no-xattrs -all-root -noappend -no-progress \
    -pf "$PSEUDO"

sz=$(stat -c%s "$NATIVE_OUT")
sectors=$(( (sz + 511) / 512 ))
echo "   size: $sz bytes ($sectors sectors; partition ceiling $PART_CEIL_SECTORS sectors)"
if [ "$sectors" -gt "$PART_CEIL_SECTORS" ]; then
    echo "   ERROR: image exceeds rootfs partition size!"; exit 1
fi
# verify the device node + a setuid bit made it in
echo "-- verify squashfs metadata"
unsquashfs -ll "$NATIVE_OUT" 2>/dev/null | grep -E "dev/console|usr/bin/fusermount" || true

# 5. copy the finished image back to the project (a plain file is fine on /mnt/d)
mkdir -p "$(dirname "$OUT")"
cp -f "$NATIVE_OUT" "$OUT"
echo "== done: $OUT ($sz bytes)"
echo "   OK - now run tools/pad_rootfs.py and tools/repack.py on Windows (see header)."
rm -rf "$NATIVE"
