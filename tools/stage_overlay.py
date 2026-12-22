"""Merge an overlay's manifest into the base rootfs manifest.

The combined manifest + SQFS_OVERLAY=<overlay dir> lets mksquashfs build
base-rootfs + overlay without copying the 161 MB extraction. Overlay entries
override base entries of the same path; new entries are appended.

usage: python -I stage_overlay.py <base.manifest.tsv> <overlay.manifest.tsv> <out.manifest.tsv>
"""
import sys

def load(path):
    rows = {}
    with open(path, encoding="utf-8") as f:
        header = next(f)
        for line in f:
            if line.strip():
                rows[line.split("\t", 1)[0]] = line.rstrip("\n")
    return header, rows

base_path, ov_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
header, base = load(base_path)
_, ov = load(ov_path)
base.update(ov)                       # overlay wins on conflicts
with open(out_path, "w", encoding="utf-8", newline="") as f:
    f.write(header)
    for path in sorted(base):
        f.write(base[path] + "\n")
print(f"merged {len(base)} entries ({len(ov)} from overlay) -> {out_path}")
