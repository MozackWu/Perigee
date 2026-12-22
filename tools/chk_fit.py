"""Parse a NETGEAR .chk header and the QSDK FIT (flattened device tree) image inside it.

usage: python -I chk_fit.py <file.chk> [outdir]
Lists every image node in the FIT; if outdir is given, extracts each image's data.
"""
import struct, sys, os, zlib

def parse_chk(buf):
    magic, hlen = struct.unpack(">4sI", buf[:8])
    assert magic == b"*#$^", "not a NETGEAR chk"
    region = buf[8]
    ver = buf[9:16]
    kchk, rchk, klen, rlen, ichk, hchk = struct.unpack(">IIIIII", buf[16:40])
    board = buf[40:hlen].rstrip(b"\0").decode(errors="replace")
    return dict(hlen=hlen, region=region, version="V%d.%d.%d.%d_%d.%d.%d" % tuple(ver),
                kernel_cksum=hex(kchk), rootfs_cksum=hex(rchk), kernel_len=klen,
                rootfs_len=rlen, image_cksum=hex(ichk), header_cksum=hex(hchk), board_id=board)

def parse_fdt(blob):
    (magic, totalsize, off_struct, off_strings, off_rsvmap, version, lcv,
     boot_cpu, size_strings, size_struct) = struct.unpack(">10I", blob[:40])
    assert magic == 0xd00dfeed
    strings = blob[off_strings:off_strings + size_strings]
    def name_at(o):
        return strings[o:strings.index(b"\0", o)].decode()
    p = off_struct
    root = {"__props__": {}, "__children__": {}}
    stack = [root]
    while True:
        tok, = struct.unpack(">I", blob[p:p+4]); p += 4
        if tok == 1:  # BEGIN_NODE
            e = blob.index(b"\0", p); nm = blob[p:e].decode(); p = (e + 4) & ~3
            node = {"__props__": {}, "__children__": {}}
            stack[-1]["__children__"][nm] = node; stack.append(node)
        elif tok == 2:
            stack.pop()
        elif tok == 3:
            ln, no = struct.unpack(">II", blob[p:p+8]); p += 8
            stack[-1]["__props__"][name_at(no)] = blob[p:p+ln]; p = (p + ln + 3) & ~3
        elif tok == 4:
            continue
        elif tok == 9:
            break
    return root["__children__"][""], totalsize

def s(v):
    try:
        t = v.rstrip(b"\0").decode()
        if t.isascii() and t.isprintable(): return t
    except Exception: pass
    return v[:16].hex() + ("..." if len(v) > 16 else "")

def main():
    path = sys.argv[1]; out = sys.argv[2] if len(sys.argv) > 2 else None
    buf = open(path, "rb").read()
    hdr = parse_chk(buf)
    for k, v in hdr.items(): print(f"{k:14}: {v}")
    blob = buf[hdr["hlen"]:]
    print("payload crc32:", hex(zlib.crc32(blob)), "payload len:", len(blob))
    root, total = parse_fdt(blob)
    print("FIT totalsize:", total)
    for k, v in root["__props__"].items(): print("/", k, "=", s(v))
    imgs = root["__children__"].get("images", {}).get("__children__", {})
    if out: os.makedirs(out, exist_ok=True)
    for nm, node in imgs.items():
        pr = node["__props__"]
        data = pr.get("data", b"")
        meta = {k: s(v) for k, v in pr.items() if k != "data"}
        h = node["__children__"].get("hash@1", {}).get("__props__", {})
        ok = ""
        if h.get("algo", b"").rstrip(b"\0") == b"crc32":
            ok = "crc OK" if struct.unpack(">I", h["value"])[0] == zlib.crc32(data) else "CRC MISMATCH"
        print(f"  {nm:28} {len(data):>10}  {ok}  {meta}")
        if out:
            open(os.path.join(out, nm), "wb").write(data)

main()
