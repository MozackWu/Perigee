"""Regenerate overlay/overlay.manifest.tsv by scanning overlay/.

Rules:
  - exclude overlay.manifest.tsv itself. (The skin sources live in skin/ and are
    baked into overlay/www by tools/build_skin.py --overlay.)
  - mode: *.conf / *.css / *.htm -> 0644, everything else -> 0755 (scripts + binaries).
  - append the two rc.d boot symlinks (S99zzz-orbi-rf, S99zzz-orbi-iot).

usage:  python -I tools/gen_overlay_manifest.py
"""
import os, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "overlay")
ROOT = os.path.normpath(ROOT)
OUT = os.path.join(ROOT, "overlay.manifest.tsv")
EXCLUDE = {"overlay.manifest.tsv", "README.md"}

LINKS = [
    ("/etc/rc.d/S99zzz-orbi-rf", "../init.d/orbi-rf"),
    ("/etc/rc.d/S99zzz-orbi-iot", "../init.d/orbi-iot"),
]


def main():
    rows = []
    for dirpath, _dirs, files in os.walk(ROOT):
        for fn in sorted(files):
            full = os.path.join(dirpath, fn)
            rel = os.path.relpath(full, ROOT).replace("\\", "/")
            if rel in (e.replace("\\", "/") for e in EXCLUDE):
                continue
            mode = "0o644" if rel.endswith((".conf", ".css", ".htm")) else "0o755"
            size = os.path.getsize(full)
            rows.append(("/" + rel, "file", mode, "0", "0", str(size), ""))
    rows.sort()
    lines = ["\t".join(("path", "type", "mode", "uid", "gid", "size", "target"))]
    for r in rows:
        lines.append("\t".join(r))
    for path, target in LINKS:
        lines.append("\t".join((path, "link", "0o777", "0", "0", "0", target)))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"wrote {OUT}: {len(rows)} files + {len(LINKS)} links")
    for r in rows:
        print(" ", r[0], r[2], r[5])


if __name__ == "__main__":
    main()
