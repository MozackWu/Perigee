"""Pure-Python FIT (U-Boot flattened-image-tree / FDT) reader+writer.

Faithful enough to round-trip NETGEAR/QSDK FIT images byte-for-byte, and to
rebuild a valid FIT after replacing any image's data. No external tools needed.
"""
import struct, zlib

MAGIC = 0xd00dfeed
BEGIN, END, PROP, NOP, ENDTREE = 1, 2, 3, 4, 9

class Node:
    __slots__ = ("name", "props", "children")
    def __init__(self, name):
        self.name = name; self.props = {}; self.children = []
    def child(self, name):
        for c in self.children:
            if c.name == name: return c
        return None

def parse(blob):
    (magic, total, off_s, off_str, off_rsv, ver, lcv, bcpu,
     sz_str, sz_s) = struct.unpack(">10I", blob[:40])
    assert magic == MAGIC, "bad FDT magic"
    strings = blob[off_str:off_str + sz_str]
    rsv = blob[off_rsv:off_s]
    def nm(o): return strings[o:strings.index(b"\0", o)].decode()
    p = off_s; stack = []; root = None
    while True:
        tok, = struct.unpack(">I", blob[p:p+4]); p += 4
        if tok == BEGIN:
            e = blob.index(b"\0", p); node = Node(blob[p:e].decode()); p = (e + 4) & ~3
            if stack: stack[-1].children.append(node)
            else: root = node
            stack.append(node)
        elif tok == END:
            stack.pop()
        elif tok == PROP:
            ln, no = struct.unpack(">II", blob[p:p+8]); p += 8
            stack[-1].props[nm(no)] = blob[p:p+ln]; p = (p + ln + 3) & ~3
        elif tok == NOP:
            continue
        elif tok == ENDTREE:
            break
    # mkimage leaves unused dtc padding after the strings block; remember how much
    # so a repack with replaced images keeps the same amount of trailing slack.
    slack = max(0, total - (off_str + sz_str)) if off_str > off_s else 0
    return root, dict(version=ver, last_comp=lcv, boot_cpu=bcpu, rsvmap=rsv, total=total,
                      strtab=bytes(strings), slack=slack)

def build(root, meta):
    # strings block: reuse the original layout when given (byte-exact repack);
    # otherwise append in first-use order. Either way nameoffs stay consistent.
    strtab = bytearray(meta.get("strtab", b"")); stroff = {}
    o = 0
    while o < len(strtab):
        e = strtab.index(b"\0", o); stroff[strtab[o:e].decode()] = o; o = e + 1
    def soff(name):
        if name not in stroff:
            stroff[name] = len(strtab); strtab.extend(name.encode() + b"\0")
        return stroff[name]
    st = bytearray()
    def emit(node):
        st.extend(struct.pack(">I", BEGIN))
        nb = node.name.encode() + b"\0"
        nb += b"\0" * ((-len(nb)) & 3); st.extend(nb)
        for k, v in node.props.items():
            st.extend(struct.pack(">III", PROP, len(v), soff(k)))
            st.extend(v); st.extend(b"\0" * ((-len(v)) & 3))
        for c in node.children: emit(c)
        st.extend(struct.pack(">I", END))
    emit(root); st.extend(struct.pack(">I", ENDTREE))
    rsv = meta.get("rsvmap", b"\0" * 16)
    off_rsv = 40
    off_s = off_rsv + len(rsv)
    off_str = off_s + len(st)
    content = off_str + len(strtab)
    total = meta.get("total", content + meta.get("slack", 0))
    if total < content: total = content
    hdr = struct.pack(">10I", MAGIC, total, off_s, off_str, off_rsv,
                      meta.get("version", 17), meta.get("last_comp", 16),
                      meta.get("boot_cpu", 0), len(strtab), len(st))
    out = bytearray(hdr); out.extend(rsv); out.extend(st); out.extend(strtab)
    out.extend(b"\0" * (total - len(out)))
    return bytes(out)

def set_image_data(root, img_name, data):
    """Replace an image node's data and refresh its crc32 hash@1 value."""
    img = root.child("images").child(img_name)
    img.props["data"] = data
    h = img.child("hash@1")
    if h is not None and h.props.get("algo", b"").rstrip(b"\0") == b"crc32":
        h.props["value"] = struct.pack(">I", zlib.crc32(data))

if __name__ == "__main__":
    import sys
    blob = open(sys.argv[1], "rb").read()[58:] if sys.argv[1].endswith(".chk") else open(sys.argv[1], "rb").read()
    root, meta = parse(blob)
    rebuilt = build(root, meta)
    print("version", meta["version"], "last_comp", meta["last_comp"], "total", meta["total"])
    print("round-trip byte-exact:", rebuilt == blob, f"(orig {len(blob)}, rebuilt {len(rebuilt)})")
    if rebuilt != blob:
        n = min(len(rebuilt), len(blob))
        d = next((i for i in range(n) if rebuilt[i] != blob[i]), n)
        print("first diff at", d, "orig", blob[d:d+16].hex(), "new", rebuilt[d:d+16].hex())
