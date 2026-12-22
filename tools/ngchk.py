"""NETGEAR .chk checksum (authoritative, from OpenWrt firmware-utils mkchkimg.c)
plus a round-trip: rebuild the full header for the existing payload and compare
to the original file byte-for-byte.  Reusable for repacking.
"""
import struct, sys

def _fini(c0, c1):
    b = (c0 & 0xffff) + ((c0 >> 16) & 0xffff); c0 = ((b >> 16) + b) & 0xffff
    b = (c1 & 0xffff) + ((c1 >> 16) & 0xffff); c1 = ((b >> 16) + b) & 0xffff
    return ((c1 << 16) | c0) & 0xffffffff

def ng_cksum(data: bytes) -> int:
    c0 = c1 = 0
    for x in data:
        c0 += x; c1 += c0
    return _fini(c0, c1)

def build_header(payload: bytes, board_id: bytes, region: int = 1,
                 kernel_len=None, rootfs=b"", reserved7: bytes = b'c'*7) -> bytes:
    """Build a 40+len(board_id) chk header. payload = kernel(+rootfs) concatenated."""
    klen = len(payload) if kernel_len is None else kernel_len
    kpart = payload[:klen]; rpart = payload[klen:] if rootfs == b"" else rootfs
    kchk = ng_cksum(kpart)
    rchk = ng_cksum(rpart) if rpart else 0
    ichk = ng_cksum(kpart + rpart)
    hlen = 40 + len(board_id)
    hdr = bytearray(40)
    struct.pack_into(">I", hdr, 0, 0x2a23245e)
    struct.pack_into(">I", hdr, 4, hlen)
    hdr[8] = region & 0xff
    hdr[9:16] = (reserved7 + b'c'*7)[:7]   # NETGEAR stores FW version bytes here
    struct.pack_into(">I", hdr, 16, kchk)
    struct.pack_into(">I", hdr, 20, rchk)
    struct.pack_into(">I", hdr, 24, klen)
    struct.pack_into(">I", hdr, 28, len(rpart))
    struct.pack_into(">I", hdr, 32, ichk)
    # header_chksum field (offset 36) stays 0 while summing
    hchk = ng_cksum(bytes(hdr) + board_id)
    struct.pack_into(">I", hdr, 36, hchk)
    return bytes(hdr) + board_id

if __name__ == "__main__":
    orig = open(sys.argv[1], "rb").read()
    hlen = struct.unpack(">I", orig[4:8])[0]
    board = orig[40:hlen]
    region = orig[8]
    payload = orig[hlen:]
    rebuilt = build_header(payload, board, region, reserved7=orig[9:16]) + payload
    print("board_id   :", board.decode())
    print("orig  header:", orig[:hlen].hex())
    print("rebuilt hdr :", rebuilt[:hlen].hex())
    print("header match:", orig[:hlen] == rebuilt[:hlen])
    print("FULL file match:", orig == rebuilt, f"({len(orig)} bytes)")
