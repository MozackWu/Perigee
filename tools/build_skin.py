"""Build the UI skin deliverables from skin/ and the stock web files.

  python -I tools/build_skin.py            -> build-out/orbi-skin-v2.tar.gz
  python -I tools/build_skin.py --overlay  -> also refresh overlay/www/* (full image)

The tarball holds orbi-skin.sh + skin.css + skin-help.css + page-*.html, plus orbi-ctl.sh
and orbi-armor.sh (the router side of the Armor switch on the home page) and orbi-wan6.sh
(carried along only: it is run by hand and has its own install). On the router the
script builds "<stock file> + skin" in RAM and bind-mounts it over /www, so the
pack carries no copy of any stock file.  --overlay writes the same result as
static files for the full custom image (stock + skin appended).
"""
import io, os, re, sys, tarfile, time

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
STOCK = os.path.join(ROOT, "extract-v12", "rootfs", "www")
SKIN = os.path.join(ROOT, "skin")
OUT = os.path.join(ROOT, "build-out", "orbi-skin-v2.tar.gz")
CSS_FILES = ["css/button.css", "form.css", "css/custom.css", "CDL.css"]
HELP_FILES = ["css/help.css"]
HTM_FILES = ["DashBoard.htm", "DEV_control.htm", "DEV_device2.htm", "ADVANCED_home2.htm", "WLG_wireless2.htm", "WLG_wireless2_2.htm", "traffic_meter.htm", "traffic_meter_cable.htm"]
SHELL_FILES = ["start_repeater.htm", "start.htm"]    # both get skin/page-shell.html
PLAIN_FILES = ["LGO_logout.htm"]    # shown without a login: styles and markup only, no stylesheet link
OBSOLETE = ["main.css", "css/mainpage.css", "css/menu.css", "css/table.css", "css/tabs.css",
            "css/orbi-skin.css", "css/orbi-skin-help.css"]
LINK = b'</style><link rel="stylesheet" href="css/button.css">'


def lf(path):
    return open(path, "rb").read().replace(b"\r\n", b"\n")


def snippet(rel):
    name = "shell" if rel in SHELL_FILES else os.path.splitext(os.path.basename(rel))[0]
    return os.path.join(SKIN, "page-" + name + ".html")


def built(rel, skin, help_css, timeout=None):
    """Same bytes the router script produces for /www/<rel> (None: the page is left stock).
    timeout: minutes written into the shell script; None leaves the placeholder, which the
    script reads as 5."""
    stock = open(os.path.join(STOCK, rel), "rb").read()
    if rel in CSS_FILES:
        return stock + b"\n" + skin
    if rel in HELP_FILES:
        return stock + b"\n" + help_css
    out = stock
    if rel in PLAIN_FILES:
        page = snippet(rel)
        if not os.path.exists(page) or re.search(rb"<script|javascript:|\son[a-z]*\s*=", lf(page), re.I):
            return None
    elif b'href="css/button.css"' not in stock:
        assert stock.count(b"</style>") == 1, rel
        out = stock.replace(b"</style>", LINK)
    page = snippet(rel)
    if rel in SHELL_FILES and not os.path.exists(page):
        return None
    if os.path.exists(page):
        # like sed "/<body[ >]/r file": the snippet follows the line that holds the <body> tag,
        # and only when that tag is there once and complete on its line
        tags = [m.start() for m in re.finditer(rb"<body[ >]", out)]
        if len(tags) != 1:
            return None
        eol = out.index(b"\n", tags[0]) + 1
        if not re.search(rb"<body[^>\n]*>", out[tags[0]:eol]):
            return None
        snip = lf(page)
        if timeout is not None:
            snip = snip.replace(b"@OS_TIMEOUT_MIN@", str(int(timeout)).encode())
        out = out[:eol] + snip + out[eol:]
    return out


def main():
    skin = lf(os.path.join(SKIN, "orbi-skin.css"))
    help_css = lf(os.path.join(SKIN, "orbi-skin-help.css"))
    script = lf(os.path.join(SKIN, "orbi-skin.sh"))
    ctl = lf(os.path.join(SKIN, "orbi-ctl.sh"))
    armor = lf(os.path.join(ROOT, "tools", "router", "orbi-armor.sh"))
    wan6 = lf(os.path.join(ROOT, "tools", "router", "orbi-wan6.sh"))
    pages = [(n, lf(os.path.join(SKIN, n))) for n in sorted(os.listdir(SKIN))
             if n.startswith("page-") and n.endswith(".html")]
    for name, data in [("skin", skin), ("help", help_css), ("script", script), ("ctl", ctl), ("armor", armor), ("wan6", wan6)] + pages:
        assert b"\r" not in data and data.endswith(b"\n"), name
        assert b"<%" not in data, name      # would be read as a template tag by the router's web server
    assert skin.count(b"{") == skin.count(b"}"), "unbalanced braces in skin"
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    now = int(time.time())
    with tarfile.open(OUT, "w:gz", format=tarfile.GNU_FORMAT) as tar:
        for name, data, mode in [("orbi-skin.sh", script, 0o755), ("orbi-ctl.sh", ctl, 0o755),
                                 ("orbi-armor.sh", armor, 0o755), ("orbi-wan6.sh", wan6, 0o755), ("skin.css", skin, 0o644),
                                 ("skin-help.css", help_css, 0o644)] + [(n, d, 0o644) for n, d in pages]:
            ti = tarfile.TarInfo(name)
            ti.size, ti.mode, ti.mtime, ti.uid, ti.gid, ti.uname, ti.gname = len(data), mode, now, 0, 0, "root", "root"
            tar.addfile(ti, io.BytesIO(data))
    print("wrote", OUT, os.path.getsize(OUT), "bytes")
    if "--overlay" in sys.argv:
        www = os.path.join(ROOT, "overlay", "www")
        for rel in CSS_FILES + HELP_FILES + HTM_FILES + SHELL_FILES + PLAIN_FILES:
            dst = os.path.join(www, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            data = built(rel, skin, help_css)
            if data is None:
                print("overlay: left stock", rel)
                continue
            open(dst, "wb").write(data)
            print("overlay", rel, len(data))
        for rel in OBSOLETE:
            p = os.path.join(www, rel)
            if os.path.exists(p):
                os.remove(p)
                print("removed obsolete overlay/www/" + rel)


if __name__ == "__main__":
    main()
