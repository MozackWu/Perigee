"""Compare a repacked .chk with the stock .chk it was made from.

usage: python -I tools/check_image.py <stock.chk> <new.chk>

Passes (exit 0) only when the header checksums are right, the board id and version
are the stock ones, every image's crc32 is right, and no image differs from stock
except the root filesystem and the flashing script that carries its length.
"""
import os, struct, sys, zlib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fit as FIT
from ngchk import build_header

MAY_DIFFER = ("rootfs-", "script")


def load(path):
    buf = open(path, "rb").read()
    if buf[:4] != b"*#$^":
        raise SystemExit(f"FAIL: {path} is not a NETGEAR .chk file")
    hlen = struct.unpack(">I", buf[4:8])[0]
    head, body = buf[:hlen], buf[hlen:]
    if build_header(body, head[40:], head[8], reserved7=head[9:16]) != head:
        raise SystemExit(f"FAIL: header checksum of {path}")
    root, _meta = FIT.parse(body)
    images = {}
    for node in root.child("images").children:
        data = node.props.get("data", b"")
        crc = next((h.props["value"] for h in node.children
                    if h.props.get("algo", b"").rstrip(b"\0") == b"crc32"), None)
        if crc is None or struct.unpack(">I", crc)[0] != zlib.crc32(data):
            raise SystemExit(f"FAIL: crc32 of image {node.name} in {path}")
        images[node.name] = data
    return head, images


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    (h0, stock), (h1, new) = load(sys.argv[1]), load(sys.argv[2])
    if h0[8:16] != h1[8:16] or h0[40:] != h1[40:]:
        raise SystemExit("FAIL: board id, region or version differs from stock")
    if list(stock) != list(new):
        raise SystemExit("FAIL: the list of images differs from stock")
    changed = [n for n in stock if stock[n] != new[n]]
    wrong = [n for n in changed if not n.startswith(MAY_DIFFER)]
    if wrong:
        raise SystemExit("FAIL: images that must be stock were changed: " + ", ".join(wrong))
    if not any(n.startswith("rootfs-") for n in changed):
        raise SystemExit("FAIL: the root filesystem is still the stock one")
    print(f"OK: {len(new)} images, all crc32 right; changed: {', '.join(changed)}")


main()
