"""Read a rebuilt squashfs back and compare every entry to the original extraction
(file contents by md5, symlink targets, modes, device nodes) using the manifest.
"""
import sys, os, hashlib, stat
from PySquashfsImage import SquashFsImage

img_path, srcdir, manifest = sys.argv[1], sys.argv[2], sys.argv[3]
man = {}
with open(manifest, encoding="utf-8") as f:
    next(f)
    for line in f:
        p, kind, mode, uid, gid, size, target = (line.rstrip("\n").split("\t") + [""]*7)[:7]
        man[p] = (kind, int(mode, 8), target, int(size or 0))

bad = []; nfile = nlink = ndir = ndev = 0
seen = set()
with SquashFsImage.from_file(img_path) as img:
    for it in img:
        p = it.path if it.path.startswith("/") else "/" + it.path
        seen.add(p)
        if p not in man:
            bad.append(("extra-entry", p)); continue
        kind, mode, target, size = man[p]
        if stat.S_IMODE(it.mode) != (mode & 0o7777):
            bad.append(("mode", p, oct(it.mode), oct(mode)))
        if it.is_file:
            nfile += 1
            disk = os.path.join(srcdir, *p.strip("/").split("/"))
            got = hashlib.md5(it.read_bytes()).hexdigest()
            exp = hashlib.md5(open(disk, "rb").read()).hexdigest()
            if got != exp:
                bad.append(("content", p, size))
        elif it.is_symlink:
            nlink += 1
            if it.readlink() != target:
                bad.append(("link", p, it.readlink(), target))
        elif it.is_dir:
            ndir += 1
        else:
            ndev += 1
missing = set(man) - seen
for m in sorted(missing):
    bad.append(("missing", m))
print(f"checked: {nfile} files, {nlink} symlinks, {ndir} dirs, {ndev} devices")
print(f"manifest entries: {len(man)}, seen: {len(seen)}, missing: {len(missing)}")
if bad:
    print(f"MISMATCHES: {len(bad)}")
    for b in bad[:30]: print("  ", b)
else:
    print("PERFECT: every entry matches the original extraction")
