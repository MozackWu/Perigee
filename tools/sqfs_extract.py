"""Extract a squashfs image on Windows: regular files are written out, symlinks / device
nodes / modes are recorded in <outdir>.manifest.tsv (Windows can't represent them natively).

usage: python sqfs_extract.py <image> <outdir>
"""
import os, sys, stat
from PySquashfsImage import SquashFsImage

img_path, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
nfiles = nlinks = nother = 0
with SquashFsImage.from_file(img_path) as img, open(out + ".manifest.tsv", "w", encoding="utf-8") as man:
    man.write("path\ttype\tmode\tuid\tgid\tsize\ttarget\n")
    for item in img:
        p = item.path.lstrip("/")
        mode = item.mode
        kind = ("dir" if item.is_dir else "link" if item.is_symlink else
                "file" if item.is_file else "other")
        target = item.readlink() if item.is_symlink else ""
        size = item.size if item.is_file else 0
        man.write(f"/{p}\t{kind}\t{oct(stat.S_IMODE(mode))}\t{item.uid}\t{item.gid}\t{size}\t{target}\n")
        dst = os.path.join(out, *p.split("/")) if p else out
        if item.is_dir:
            os.makedirs(dst, exist_ok=True)
        elif item.is_file:
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(dst, "wb") as f:
                f.write(item.read_bytes())
            nfiles += 1
        elif item.is_symlink:
            nlinks += 1
        else:
            nother += 1
print(f"files={nfiles} symlinks={nlinks} other={nother}")
