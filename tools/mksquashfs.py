"""Pure-Python squashfs 4.0 writer (XZ), Windows-native, no external tools.

Rebuilds a mountable squashfs image from an extracted directory plus the
manifest.tsv produced by sqfs_extract.py (which records symlinks, device
nodes, and unix permissions that a Windows filesystem cannot hold).

Design choices kept deliberately simple but kernel-valid:
  * XZ (LZMA2) compression, dict = block_size, CRC32 check
  * no fragments  (NO_FRAGMENTS); every file is whole 256 KiB blocks + tail
  * no xattrs, no export/lookup table
  * single shared compressor for data and metadata

usage:
  python -I mksquashfs.py <srcdir> <manifest.tsv> <out.img> [block_size]
"""
import os, sys, struct, lzma

MAGIC = 0x73717368
BLOCK = 256 * 1024
NO_FRAG = 0xFFFFFFFF
U64_MAX = 0xFFFFFFFFFFFFFFFF
# inode types
T_DIR, T_FILE, T_SYMLINK, T_BLK, T_CHR, T_FIFO, T_SOCK = 1, 2, 3, 4, 5, 6, 7
T_EXT_DIR = 8
# directory-entry type codes mirror the basic inode types
DENT = {"dir": T_DIR, "file": T_FILE, "link": T_SYMLINK, "chr": T_CHR,
        "blk": T_BLK, "fifo": T_FIFO, "sock": T_SOCK}


PRESET = int(os.environ.get("SQFS_PRESET", "6"))   # 0..9; |0x80000000 for -e

def xz(data, block):
    preset = (9 | lzma.PRESET_EXTREME) if PRESET >= 10 else PRESET
    flt = [{"id": lzma.FILTER_LZMA2, "preset": preset, "dict_size": block}]
    return lzma.compress(data, format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC32,
                         filters=flt)


class Meta:
    """A squashfs metadata stream: 8 KiB uncompressed blocks, each length-prefixed."""
    def __init__(self, block):
        self.out = bytearray(); self.buf = bytearray(); self.block = block

    def ref(self):
        # position of the next byte to be written: (relative block start, offset)
        return len(self.out), len(self.buf)

    def _emit(self, chunk):
        comp = xz(chunk, self.block)
        if len(comp) < len(chunk):
            self.out += struct.pack("<H", len(comp)) + comp
        else:
            self.out += struct.pack("<H", 0x8000 | len(chunk)) + chunk

    def write(self, b):
        self.buf += b
        while len(self.buf) >= 8192:
            self._emit(bytes(self.buf[:8192])); self.buf = self.buf[8192:]

    def finish(self):
        if self.buf:
            self._emit(bytes(self.buf)); self.buf = bytearray()
        return bytes(self.out)


class Node:
    __slots__ = ("name", "kind", "mode", "target", "size", "path",
                 "children", "inode", "ref")
    def __init__(self, name, kind, mode):
        self.name = name; self.kind = kind; self.mode = mode
        self.target = ""; self.size = 0; self.path = ""
        self.children = {}; self.inode = 0; self.ref = (0, 0)


def load_tree(manifest):
    root = Node("", "dir", 0o755)
    with open(manifest, encoding="utf-8") as f:
        next(f)
        for line in f:
            p, kind, mode, uid, gid, size, target = (line.rstrip("\n").split("\t") + [""] * 7)[:7]
            if p == "/" or not p:
                root.mode = int(mode, 8); continue
            parts = p.strip("/").split("/")
            cur = root
            for seg in parts[:-1]:
                cur = cur.children[seg]
            n = Node(parts[-1], {"dir": "dir", "file": "file", "link": "link",
                                 "other": "chr"}.get(kind, kind), int(mode, 8))
            n.path = p; n.target = target; n.size = int(size or 0)
            cur.children[parts[-1]] = n
    return root


def dev_encode(major, minor):
    return (major << 8) | (minor & 0xFF) | ((minor & ~0xFF) << 12)


def build(srcdir, manifest, block=BLOCK):
    root = load_tree(manifest)
    data = bytearray()                 # data-block region (starts at file offset 96)
    inodes = Meta(block); dirs = Meta(block)
    counter = [0]

    # pass 1: assign inode numbers pre-order so every parent number precedes its
    # children (parent_inode is then always known when a child dir is emitted)
    def number(node):
        counter[0] += 1; node.inode = counter[0]
        for c in sorted(node.children.values(), key=lambda c: c.name.encode()):
            number(c)
    number(root)

    def special_dev(path):
        # the one device node in this image; extend here if more appear
        return (5, 1) if path == "/dev/console" else (1, 3)

    overlay = os.environ.get("SQFS_OVERLAY")   # optional dir that shadows srcdir

    def src_of(node):
        rel = node.path.strip("/").split("/")
        if overlay:
            o = os.path.join(overlay, *rel)
            if os.path.isfile(o):
                return o
        return os.path.join(srcdir, *rel)

    def write_file(node):
        full = src_of(node)
        node.size = os.path.getsize(full)      # trust the bytes, not the manifest
        bsizes = []
        with open(full, "rb") as fh:
            start = 96 + len(data)
            while True:
                chunk = fh.read(block)
                if not chunk:
                    break
                comp = xz(chunk, block)
                if len(comp) < len(chunk):
                    data.extend(comp); bsizes.append(len(comp))
                else:
                    data.extend(chunk); bsizes.append(0x01000000 | len(chunk))
        return start, bsizes

    def emit(node, parent_inode):
        # pass 2, post-order: children first so their inode refs are known
        if node.kind == "dir":
            kids = sorted(node.children.values(), key=lambda c: c.name.encode())
            for c in kids:
                emit(c, node.inode)
            # directory listing: group entries sharing an inode metablock
            dstart_ref = dirs.ref()
            listing = bytearray()
            i = 0
            while i < len(kids):
                blk = kids[i].ref[0]; base = kids[i].inode
                group = []
                while i < len(kids) and kids[i].ref[0] == blk and \
                        -32768 <= kids[i].inode - base <= 32767 and len(group) < 256:
                    group.append(kids[i]); i += 1
                listing += struct.pack("<III", len(group) - 1, blk, base)
                for c in group:
                    nm = c.name.encode()
                    listing += struct.pack("<HhHH", c.ref[1], c.inode - base,
                                            DENT[c.kind], len(nm) - 1)
                    listing += nm
            dirs.write(bytes(listing))
            fsize = len(listing) + 3
            node.ref = inodes.ref()
            common = struct.pack("<HHHHII", T_DIR if fsize <= 0xFFFF else T_EXT_DIR,
                                 node.mode & 0xFFF, 0, 0, 0, node.inode)
            if fsize <= 0xFFFF:
                body = struct.pack("<IIHHI", dstart_ref[0], 2, fsize,
                                   dstart_ref[1], parent_inode)
            else:
                body = struct.pack("<IIIIHHI", 2, fsize, dstart_ref[0],
                                   parent_inode, 0, dstart_ref[1], 0xFFFFFFFF)
            inodes.write(common + body)
        elif node.kind == "file":
            start, bsizes = write_file(node)
            node.ref = inodes.ref()
            common = struct.pack("<HHHHII", T_FILE, node.mode & 0xFFF, 0, 0, 0, node.inode)
            body = struct.pack("<IIII", start, NO_FRAG, 0, node.size)
            inodes.write(common + body + b"".join(struct.pack("<I", s) for s in bsizes))
        elif node.kind == "link":
            t = node.target.encode()
            node.ref = inodes.ref()
            common = struct.pack("<HHHHII", T_SYMLINK, node.mode & 0xFFF, 0, 0, 0, node.inode)
            inodes.write(common + struct.pack("<II", 1, len(t)) + t)
        else:  # chr/blk device node
            maj, minr = special_dev(node.path)
            node.ref = inodes.ref()
            typ = T_CHR if node.kind == "chr" else T_BLK
            common = struct.pack("<HHHHII", typ, node.mode & 0xFFF, 0, 0, 0, node.inode)
            inodes.write(common + struct.pack("<II", 1, dev_encode(maj, minr)))

    emit(root, root.inode)             # root's parent is itself, by convention

    inode_tbl = inodes.finish(); dir_tbl = dirs.finish()
    inode_start = 96 + len(data)
    dir_start = inode_start + len(inode_tbl)
    # id table: one metadata block holding the single id 0, then a u64 index
    idm = Meta(block); idm.write(struct.pack("<I", 0)); id_meta = idm.finish()
    id_meta_start = dir_start + len(dir_tbl)
    id_index_start = id_meta_start + len(id_meta)
    id_index = struct.pack("<Q", id_meta_start)
    bytes_used = id_index_start + len(id_index)

    root_ref = (root.ref[0] << 16) | root.ref[1]
    flags = 0x0010 | 0x0200          # NO_FRAGMENTS | NO_XATTRS
    block_log = block.bit_length() - 1
    sb = struct.pack("<IIIIIHHHHHHQQQQQQQQ",
                     MAGIC, counter[0], 0, block, 0, 4, block_log, flags, 1, 4, 0,
                     root_ref, bytes_used, id_index_start, U64_MAX,
                     inode_start, dir_start, U64_MAX, U64_MAX)
    assert len(sb) == 96, len(sb)
    img = bytearray(sb); img += data; img += inode_tbl; img += dir_tbl
    img += id_meta; img += id_index
    # squashfs images are padded to a 4 KiB boundary
    if len(img) % 4096:
        img += b"\0" * (4096 - len(img) % 4096)
    return bytes(img)


if __name__ == "__main__":
    srcdir, manifest, out = sys.argv[1], sys.argv[2], sys.argv[3]
    block = int(sys.argv[4]) if len(sys.argv) > 4 else BLOCK
    img = build(srcdir, manifest, block)
    open(out, "wb").write(img)
    print(f"wrote {out}: {len(img)} bytes, block={block}")
