"""Writes skin/page-LGO_logout.html: the new look of the log-out page, with its
zh-TW texts as numeric character references so the file stays ASCII.
Edit the texts or the styles here, then run:

  python -I tools/gen_logout_page.py

The page it goes into is shown when the login is over, so the piece is styles
and plain markup only - no script, and no file of its own to load (the router
script refuses a piece for such a page that holds a script).
"""
import os, re

TEXT = {
    "head": "已登出",
    "idle": "閒置時間已到，系統已自動將你登出。",
    "go": "重新登入",
    "tip": "為了安全，離開前請關閉這個分頁。",
}

HTML = r'''<style>
/* orbi-skin: log-out page. Styles and plain markup only, no script, nothing
   loaded from another file: the login is over when this page shows.
   The card is body::before, laid under three rows of one grid: the head and
   the foot from this piece, and between them the stock message (the firmware's
   own text, in the language chosen on the router). The line about the idle time
   is shown only when the address ends in #os-idle, which is how the countdown
   in the header opens this page. */
html,body.page-body{height:100%;margin:0;padding:0;background:#f2f4f8}
body.page-body{display:grid;grid-template-columns:minmax(0,400px);grid-template-rows:auto auto auto;justify-content:center;align-content:center;padding:24px 16px;font-family:"Segoe UI","Microsoft JhengHei UI","Microsoft JhengHei","PingFang TC","Noto Sans TC",system-ui,-apple-system,Arial,sans-serif;color:#344054;-webkit-font-smoothing:antialiased}
body.page-body::before{content:"";grid-column:1;grid-row:1/4;background:#fff;border:1px solid #e4e7ec;border-radius:18px;box-shadow:0 1px 2px rgba(16,24,40,.05),0 16px 40px rgba(16,24,40,.08)}
body.page-body>.os-out-head,body.page-body>#full-page-container,body.page-body>.os-out-foot{grid-column:1;position:relative;z-index:1;text-align:center}
body.page-body>.os-out-head{grid-row:1;padding:36px 32px 0}
.os-out-ic{display:flex;align-items:center;justify-content:center;width:56px;height:56px;margin:0 auto 16px;border-radius:50%;background:#e6f6ec;color:#157f3c}
.os-out-ic svg{width:28px;height:28px;fill:none;stroke:currentColor;stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round}
.os-out-head h1{margin:0;font-size:22px;line-height:1.3;font-weight:600;letter-spacing:.02em;color:#18212f}
.os-out-why{display:none;margin:14px 0 0;padding:8px 12px;border-radius:10px;background:#fff6e5;color:#8a4b00;font-size:13px;line-height:1.5}
.os-out-why:target{display:block}
body.page-body>#full-page-container{grid-row:2;width:auto;height:auto;padding:10px 32px 0}
#full-page-container table{display:block;width:auto;height:auto;margin:0;border:0;background:none}
#full-page-container tbody,#full-page-container tr,#full-page-container td{display:block;padding:0}
#full-page-container .logout-message{font-family:inherit;font-size:13.5px;font-weight:400;line-height:1.65;color:#667085}
#full-page-container .logout-message p{margin:0}
body.page-body>.os-out-foot{grid-row:3;padding:22px 32px 30px}
a.os-out-go{display:inline-block;box-sizing:border-box;min-width:168px;height:42px;padding:0 22px;border-radius:10px;background:#2563eb;color:#fff;font-size:15px;font-weight:600;line-height:42px;text-decoration:none;transition:background-color .15s}
a.os-out-go:hover{background:#1d4ed8}
a.os-out-go:focus-visible{outline:2px solid #2563eb;outline-offset:3px}
.os-out-tip{margin:14px 0 0;font-size:12px;line-height:1.5;color:#98a2b3}
</style>
<div class="os-out-head"><div class="os-out-ic" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></div><h1>@head@</h1><p class="os-out-why" id="os-idle">@idle@</p></div>
<div class="os-out-foot"><a class="os-out-go" href="start.htm">@go@</a><p class="os-out-tip">@tip@</p></div>
'''


def ref(text):
    return "".join(c if ord(c) < 128 else "&#x%X;" % ord(c) for c in text)


def main():
    out = HTML
    for k, v in TEXT.items():
        assert out.count("@" + k + "@") == 1, k
        assert not set(v) & set("<>&\"'"), k
        out = out.replace("@" + k + "@", ref(v))
    assert "@" not in out, "placeholder left"
    out.encode("ascii")
    low = out.lower()
    assert "<%" not in out, "would be read as a template tag by the router's web server"
    # nothing that runs and nothing that is fetched
    for bad in ("<script", "javascript:", "url(", "@import", "<link", "<img", "<iframe", "<form", "<input", "http:", "https:", "//"):
        assert bad not in low, bad
    assert not re.search(r"\son[a-z]+\s*=", low), "inline handler"
    dst = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "skin", "page-LGO_logout.html")
    with open(dst, "w", encoding="ascii", newline="\n") as f:
        f.write(out)
    print("wrote", os.path.normpath(dst), len(out), "bytes")


if __name__ == "__main__":
    main()
