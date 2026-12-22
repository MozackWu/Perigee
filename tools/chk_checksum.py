"""Verify we can reproduce the NETGEAR .chk header checksums.

NETGEAR's mkchkimg uses a one's-complement additive checksum over the data,
with the checksum field treated as zero while computing. If we can reproduce
the stored image_chksum and header_chksum, we can rebuild a valid .chk.
"""
import struct, sys

def ng_checksum(data: bytes) -> int:
    # NETGEAR mkchkimg checksum: running 32-bit sum, final one's-complement.
    c = 0
    for b in data:
        c += b
    # fold not used; mkchkimg stores ~sum with carries accumulated in 32-bit
    return (~c) & 0xFFFFFFFF

def ng_checksum_v2(data: bytes) -> int:
    # Variant actually used by NETGEAR: 32-bit accumulate with carry fold then invert
    s = 0
    # process as big-endian 16-bit words
    for i in range(0, len(data) - 1, 2):
        s += (data[i] << 8) | data[i+1]
    if len(data) & 1:
        s += data[-1] << 8
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return (~s) & 0xFFFF

buf = open(sys.argv[1], "rb").read()
hlen = struct.unpack(">I", buf[4:8])[0]
img_chk = struct.unpack(">I", buf[0x20:0x24])[0]
hdr_chk = struct.unpack(">I", buf[0x24:0x28])[0]
payload = buf[hlen:]
# header with the header-checksum field (0x24..0x28) zeroed
hdr0 = bytearray(buf[:hlen]); hdr0[0x24:0x28] = b"\0\0\0\0"

print(f"stored image_chksum  = {img_chk:#010x}")
print(f"stored header_chksum = {hdr_chk:#010x}")
print(f"  ng_checksum(payload)       = {ng_checksum(payload):#010x}")
print(f"  ng_checksum_v2(payload)    = {ng_checksum_v2(payload):#06x}")
print(f"  ng_checksum(hdr0)          = {ng_checksum(bytes(hdr0)):#010x}")
