"""Local look-alike of one stock admin page with the current skin.

  python -I tools/skin_preview.py BAS_ether.htm [more.htm ...] [N=text ...]

Writes build-out/skin-preview/<page> plus the stylesheets, built exactly as the
router script builds them ("stock + skin"). It is for judging the layout and
styling of a skin change without logging in to the router.

Limits: scripts, inline handlers and iframes are removed (images that stock
ships under img/ are kept), and template tags (<%N%>) are
dropped unless a text is given as N=text (N=@file reads the text from a file).
So behaviour, real values, and rows that the page's own script shows or hides
cannot be judged here. The main stylesheet link is a template tag too;
css/table_noh.css is assumed for it.

  --scripts   keep the page's scripts and handlers, copy script/, and build
              pages that have a skin script (skin/page-<Name>.html) the way the
              router does. Form submissions are caught, not sent: each one is
              appended to window.__sub as an object of the fields that would
              have gone out. Needs the data tags filled, e.g. the device rows
              from tools/fixtures/.

  --skin-script   without --scripts: stock scripts are still removed, but the
              page's own skin script (skin/page-<Name>.html, or page-shell.html
              for the shell) is put in, so what it builds can be looked at.
  --timeout=N     minutes written into the shell script (as orbi-skin.sh does
              from the router's setting); default: left for the script's 5.

Serve the result with: python -I tools/skin_preview_server.py 8766
"""
import os, re, shutil, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_skin as b


STUB = ("<script>window.__sub=[];window.addEventListener('submit',function(e){e.preventDefault();"
        "var o={};new FormData(e.target).forEach(function(v,k){o[k]=v});window.__sub.push(o)},false);</script>")


def main():
    args = sys.argv[1:]
    scripts = "--scripts" in args
    own = "--skin-script" in args
    tmo = [a.split("=", 1)[1] for a in args if a.startswith("--timeout=")]
    args = [a for a in args if a not in ("--scripts", "--skin-script") and not a.startswith("--timeout=")]
    if not args:
        sys.exit(__doc__)
    pages = [a for a in args if "=" not in a]
    labels = {}
    for a in args:
        if "=" in a:
            k, v = a.split("=", 1)
            labels[k] = open(v[1:], encoding="utf-8").read() if v.startswith("@") else v
    out = os.path.join(b.ROOT, "build-out", "skin-preview")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(os.path.join(out, "css"))

    for sub in ("", "css"):
        src = os.path.join(b.STOCK, sub)
        for name in sorted(os.listdir(src)):
            if name.endswith(".css"):
                shutil.copyfile(os.path.join(src, name), os.path.join(out, sub, name))
    if scripts:
        shutil.copytree(os.path.join(b.STOCK, "script"), os.path.join(out, "script"))
    skin = b.lf(os.path.join(b.SKIN, "orbi-skin.css"))
    help_css = b.lf(os.path.join(b.SKIN, "orbi-skin-help.css"))
    for rel in b.CSS_FILES + b.HELP_FILES:
        with open(os.path.join(out, rel), "wb") as f:
            f.write(b.built(rel, skin, help_css))

    for page in pages:
        if page in b.PLAIN_FILES:
            raw = b.built(page, skin, help_css) or open(os.path.join(b.STOCK, page), "rb").read()   # as on the router
        elif scripts and page in b.HTM_FILES + b.SHELL_FILES:
            raw = b.built(page, skin, help_css, tmo[0] if tmo else None)   # with the page script, as on the router
        else:
            raw = open(os.path.join(b.STOCK, page), "rb").read()
        html = raw.decode("utf-8", "replace")
        if not scripts:
            html = re.sub(r"<script\b.*?</script>", "", html, flags=re.S | re.I)
            html = re.sub(r"<iframe\b[^>]*>(</iframe>)?", "", html, flags=re.I)
            # images: keep the ones stock ships under img/ (copied below), drop the rest
            def img(m):
                src = re.search(r'src="(img/[A-Za-z0-9_.-]+)"', m.group(0))
                if not src or not os.path.isfile(os.path.join(b.STOCK, src.group(1))):
                    return ""
                os.makedirs(os.path.join(out, "img"), exist_ok=True)
                shutil.copyfile(os.path.join(b.STOCK, src.group(1)), os.path.join(out, src.group(1)))
                return m.group(0)
            html = re.sub(r"<img\b[^>]*>", img, html, flags=re.I)
            html = re.sub(r"\son[a-zA-Z]+=\"[^\"]*\"", "", html)
            if own and page in b.HTM_FILES and 'href="css/button.css"' not in html:
                # a page without a stylesheet link of its own gets the skin the way the router gives it
                html = html.replace("</style>", '</style><link rel="stylesheet" href="css/button.css">')
            if own and page not in b.PLAIN_FILES and os.path.exists(b.snippet(page)):
                snip = b.lf(b.snippet(page)).decode("ascii")
                if tmo:
                    snip = snip.replace("@OS_TIMEOUT_MIN@", tmo[0])
                html = re.sub(r"(<body[^>]*>[^\n]*\n)", lambda m: m.group(1) + snip, html, count=1)
        html = re.sub(r'(<link[^>]*href=")<%\d+%>(")', r"\1css/table_noh.css\2", html)
        html = re.sub(r"<%(\d+)%>", lambda m: labels.get(m.group(1), ""), html)
        html = html.replace("<head>", '<head><meta charset="utf-8">', 1)
        if scripts:
            html = html.replace("</body>", STUB + "</body>", 1)
        with open(os.path.join(out, page), "w", encoding="utf-8", newline="\n") as f:
            f.write(html)
        print("%s -> %s (%d bytes, %d label(s) filled%s)" % (page, out, len(html), len(labels), ", scripts kept" if scripts else ""))


if __name__ == "__main__":
    main()
