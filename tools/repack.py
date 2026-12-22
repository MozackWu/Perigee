"""End-to-end NETGEAR RBE971 firmware repacker (pure Python, Windows-native).

Takes the original .chk plus one or more replacement images and produces a new,
checksum-correct, flashable .chk. The FIT is rebuilt byte-exactly except for the
images you replace (and their crc32 hashes, which are refreshed automatically).

usage:
  python -I repack.py <orig.chk> <out.chk> [name=path ...]

  name is a FIT image node name (prefix match ok), e.g.:
    rootfs=extract/rootfs-rebuilt.img
    hlos=extract/new-kernel.itb
    wififw=extract/new-wififw.img

With no name=path pairs it just round-trips (handy as a self-test: the output
must be byte-identical to the input).
"""
import sys, struct, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fit as FIT
from ngchk import build_header


def resolve(root, prefix):
    names = [c.name for c in root.child("images").children]
    hit = [n for n in names if n == prefix or n.startswith(prefix)]
    if len(hit) != 1:
        raise SystemExit(f"image '{prefix}' matched {hit or 'nothing'}; images are {names}")
    return hit[0]


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    orig_path, out_path = sys.argv[1], sys.argv[2]
    repl = dict(a.split("=", 1) for a in sys.argv[3:])

    orig = open(orig_path, "rb").read()
    hlen = struct.unpack(">I", orig[4:8])[0]
    board, region, reserved7 = orig[40:hlen], orig[8], orig[9:16]
    root, meta = FIT.parse(orig[hlen:])

    replaced = {}  # node name -> new length
    for prefix, path in repl.items():
        name = resolve(root, prefix)
        data = open(path, "rb").read()
        FIT.set_image_data(root, name, data)
        replaced[name] = len(data)
        print(f"  replaced {name}  <- {path}  ({len(data):,} bytes)")

    # Patch flash.scr: the U-Boot 'script' image writes each partition with a
    # HARDCODED sector count sized for the stock image. If our image is a
    # different size, that 'mmc write ... <sectors>' must be updated to
    # ceil(len/512) or the flash truncates/overflows. flash.scr is raw shell
    # text and contains MULTIPLE copies of the whole flashing sequence (one per
    # eMMC layout, chosen at runtime by machid) — so every copy must be patched.
    # For each replaced image, find every 'imxtract $imgaddr <node>' and patch
    # the 'mmc write $fileaddr <off> <sectors>' that follows it; the matching
    # 'mmc erase <off> <erasesectors>' is the partition ceiling (abort if over).
    # Edits are applied last-to-first so earlier byte offsets stay valid.
    if replaced:
        images = root.child("images")
        snode = next((c for c in images.children if c.name == "script"), None)
        if snode is not None:
            import re as _re
            scr = bytearray(snode.props["data"])
            edits = []  # (start, end, newbytes) in script bytes
            for node, newlen in replaced.items():
                sectors = (newlen + 511) // 512
                new_sec = format(sectors, "x").encode()
                hits = 0
                for mi in _re.finditer(
                        rb"imxtract\s+\$imgaddr\s+" + _re.escape(node.encode()), scr):
                    # search only the block that follows this imxtract (bounded)
                    window = scr[mi.end():mi.end() + 600]
                    we = _re.search(
                        rb"mmc\s+write\s+\$fileaddr\s+(0x[0-9a-fA-F]+)\s+([0-9a-fA-F]+)", window)
                    ee = _re.search(
                        rb"mmc\s+erase\s+(0x[0-9a-fA-F]+)\s+([0-9a-fA-F]+)", window)
                    if not we:
                        continue
                    if ee:
                        erase_sec = int(ee.group(2), 16)
                        if sectors > erase_sec:
                            raise SystemExit(
                                f"{node}: image {newlen}B needs {sectors} sectors but "
                                f"partition erase is only {erase_sec} sectors "
                                f"({erase_sec*512:,}B). Image too large for partition.")
                    s = mi.end() + we.start(2)
                    e = mi.end() + we.end(2)
                    if scr[s:e] != new_sec:
                        edits.append((s, e, new_sec))
                    hits += 1
                print(f"  flash.scr: {node} -> {new_sec.decode()} sectors "
                      f"({sectors*512:,}B), {hits} write site(s)")
                if hits == 0:
                    print(f"  flash.scr: WARNING no imxtract for {node}; NOT patched")
            for s, e, nb in sorted(edits, reverse=True):
                scr[s:e] = nb
            if edits:
                FIT.set_image_data(root, "script", bytes(scr))

    # when images change size the FIT grows/shrinks; drop the fixed total so the
    # builder recomputes it (byte-exact only matters for the untouched round-trip)
    if repl:
        meta = dict(meta); meta.pop("total", None)
    payload = FIT.build(root, meta)
    header = build_header(payload, board, region, reserved7=reserved7)
    out = header + payload
    open(out_path, "wb").write(out)

    print(f"wrote {out_path}: {len(out):,} bytes")
    if not repl:
        print("round-trip byte-exact:", out == orig)


if __name__ == "__main__":
    main()
