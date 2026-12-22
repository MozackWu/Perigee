"""Give a squashfs image the same tail the stock RBE971 rootfs image has.

The stock rootfs FIT image is not a bare squashfs. After the filesystem
(superblock bytes_used, built with -nopad) it carries OpenWrt's padjffs2
padding - 0xFF up to each of the 4/8/16/64/128/256 KiB boundaries, with a
0xDEADC0DE end marker written after each padding step - and is finally
zero-padded to a multiple of 2048 bytes (dd bs=2k conv=sync).

A plain mksquashfs output has none of that, so this tool cuts the image back to
bytes_used and re-creates the stock tail byte for byte.

usage:
  python -I tools/pad_rootfs.py <in.squashfs> <out.img>
  python -I tools/pad_rootfs.py --selftest <stock-rootfs-image>
      strips the stock tail, rebuilds it and checks the result is identical
"""
import struct
import sys

PAD_KIB = (4, 8, 16, 64, 128, 256)
EOF_MARK = b"\xde\xad\xc0\xde"
FINAL_ALIGN = 2048
SQFS_MAGIC = 0x73717368


def bytes_used(img):
    magic = struct.unpack_from("<I", img, 0)[0]
    if magic != SQFS_MAGIC:
        raise SystemExit("not a little-endian squashfs image")
    return struct.unpack_from("<Q", img, 40)[0]


def pad(img):
    used = bytes_used(img)
    if used > len(img):
        raise SystemExit("image is shorter than its bytes_used")
    out = bytearray(img[:used])
    # padjffs2: repeatedly align to the smallest boundary still pending, drop
    # every boundary that alignment already satisfies, then write the marker.
    pending = sorted(k * 1024 for k in PAD_KIB)
    while pending:
        size = pending[0]
        target = (len(out) + size - 1) // size * size
        pending = [s for s in pending if target % s]
        out += b"\xff" * (target - len(out))
        out += EOF_MARK
    out += b"\x00" * (-len(out) % FINAL_ALIGN)
    return bytes(out), used


def main(argv):
    if len(argv) == 3 and argv[1] == "--selftest":
        stock = open(argv[2], "rb").read()
        rebuilt, used = pad(stock)
        ok = rebuilt == stock
        print(f"bytes_used {used:,}  stock {len(stock):,}  rebuilt {len(rebuilt):,}  identical: {ok}")
        return 0 if ok else 1
    if len(argv) != 3:
        print(__doc__)
        return 2
    src = open(argv[1], "rb").read()
    out, used = pad(src)
    with open(argv[2], "wb") as f:
        f.write(out)
    sectors = (len(out) + 511) // 512
    print(f"bytes_used {used:,}  ->  {len(out):,} bytes  ({sectors} sectors, 0x{sectors:x})")
    marks = [i for i in range(used, len(out) - 3) if out[i:i + 4] == EOF_MARK]
    print("end markers at:", ", ".join(str(m) for m in marks))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
