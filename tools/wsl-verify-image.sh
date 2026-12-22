#!/usr/bin/env bash
# wsl-verify-image.sh - prove a rebuilt rootfs differs from the stock rootfs ONLY
# by the files its overlay adds or replaces. Uses real squashfs-tools, no sudo.
#
# Run in the Ubuntu (WSL) shell:
#     cd <this repository>
#     ORBI_IMG=$PWD/build-out/rootfs-stockssh-v12.sqfs bash tools/wsl-verify-image.sh
set -euo pipefail

PROJ="${2:-$(pwd)}"
STOCK="$PROJ/extract-v12/fit/rootfs-d0cc9af1ee8bbbad8c504da6fe9d49440e25a63b"
NEW="${ORBI_IMG:?set ORBI_IMG to the rebuilt squashfs}"
NATIVE="${TMPDIR:-/tmp}/orbi-img-verify"

[ -f "$STOCK" ] || { echo "missing stock rootfs: $STOCK"; exit 1; }
[ -f "$NEW" ]   || { echo "missing rebuilt image: $NEW"; exit 1; }
rm -rf "$NATIVE"; mkdir -p "$NATIVE"

echo "== superblock =="
for f in "$STOCK" "$NEW"; do
    echo "-- $(basename "$f")"
    unsquashfs -s "$f" | grep -E "Compression|Block size|Dictionary|Filters|Number of (inodes|fragments|ids)|flags|Filesystem size|duplicates|exportable|Xattrs|always.used" || true
done

# Listing without timestamps. Directory sizes are dropped too: they describe the
# on-disk directory table, not content.
listing() {
    unsquashfs -lln "$1" \
      | sed -E 's/ [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} / /' \
      | awk '/^d/ { $3 = "-" } { print }' \
      | sort -k4
}
echo "== listing diff (type, mode, owner, size, name, link target, device numbers) =="
listing "$STOCK" > "$NATIVE/stock.lst"
listing "$NEW"   > "$NATIVE/new.lst"
echo "   entries: stock $(wc -l < "$NATIVE/stock.lst")  new $(wc -l < "$NATIVE/new.lst")"
diff "$NATIVE/stock.lst" "$NATIVE/new.lst" > "$NATIVE/lst.diff" || true
echo "   differing lines: $(grep -c '^[<>]' "$NATIVE/lst.diff" || true)"
sed -n '1,40p' "$NATIVE/lst.diff"

echo "== timestamps of non-directories =="
ts() { unsquashfs -lln "$1" | grep -v '^d' | sort -k6; }
ts "$STOCK" > "$NATIVE/stock.ts"; ts "$NEW" > "$NATIVE/new.ts"
echo "   lines only in stock: $(comm -23 <(sort "$NATIVE/stock.ts") <(sort "$NATIVE/new.ts") | wc -l)"
echo "   lines only in new:   $(comm -13 <(sort "$NATIVE/stock.ts") <(sort "$NATIVE/new.ts") | wc -l)"

echo "== content diff (every file, byte for byte) =="
( umask 000; unsquashfs -n -d "$NATIVE/stock" "$STOCK" >/dev/null 2>&1 ) || true
( umask 000; unsquashfs -n -d "$NATIVE/new"   "$NEW"   >/dev/null 2>&1 ) || true
diff -r -q --no-dereference "$NATIVE/stock" "$NATIVE/new" > "$NATIVE/content.diff" 2>&1 || true
echo "   differences: $(wc -l < "$NATIVE/content.diff")"
sed -n '1,60p' "$NATIVE/content.diff"

# ORBI_STRICT=1: fail unless the new image is stock plus exactly the entries of the
# overlay's manifest (used by build.ps1).
rc=0
if [ "${ORBI_STRICT:-0}" = 1 ]; then
    awk -F'\t' 'NR > 1 && $1 != "" { print $1 }' "${ORBI_OVERLAY:-$PROJ/overlay-ssh}/overlay.manifest.tsv" | sort > "$NATIVE/want"
    sed -n 's/^> [^ ]* [^ ]* *[^ ]* squashfs-root\([^ ]*\).*/\1/p' "$NATIVE/lst.diff" | sort > "$NATIVE/got"
    if [ "$(wc -l < "$NATIVE/stock.lst")" -lt 7000 ]; then echo "STRICT: the stock image could not be read"; rc=1; fi
    if grep -q '^<' "$NATIVE/lst.diff"; then echo "STRICT: a stock entry is missing or changed"; rc=1; fi
    if ! cmp -s "$NATIVE/want" "$NATIVE/got"; then echo "STRICT: added entries are not those of the overlay"; diff "$NATIVE/want" "$NATIVE/got" || true; rc=1; fi
    if [ ! -d "$NATIVE/new/etc" ] || grep -v "^Only in $NATIVE/new" "$NATIVE/content.diff" | grep -q .; then echo "STRICT: file contents differ from stock"; rc=1; fi
    [ "$rc" = 0 ] && echo "STRICT OK: stock plus $(wc -l < "$NATIVE/want") overlay entries"
fi

rm -rf "$NATIVE"
echo "== verify done =="
exit "$rc"
