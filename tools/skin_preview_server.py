"""Local stand-in for the router's web server, for pages whose rows come from a request.

  python -I tools/skin_preview_server.py [port]        (default 8766, 127.0.0.1 only)

Serves build-out/skin-preview (made by tools/skin_preview.py --scripts); a file
that is not there is taken from the unpacked stock firmware (extract-v12/rootfs/www),
so the page's own pictures, scripts and lists load. tools/browser-tests is
served under /__tests/ (the checks that run in a browser against these pages).

Answers the two requests the attached-devices page (DEV_device2.htm) makes, from
the made-up data in tools/fixtures/attached_devices.json:
  POST ajax/get_attached_devices      the whole list of the current scenario
  POST ajax/get_attached_device       one device, by its "mac" field
  GET  platform/config.js             the one value the page reads from the file the
                                      router writes itself (hwver)
Every other POST is answered with 204 and noted (path and field names), so a
form that is sent is seen and nothing leaves this machine.

Switches for the checks (all optional, they stay until changed):
  GET  __scenario?name=<name>         which list is served (see the fixture file)
                 &acl=0|1             what DEV_device2.htm is told about access control
                 &variant=<name>      serve DEV_device2.htm with one deliberate fault from
                                      tools/browser-tests/device-page.variants.json
                                      (empty name: none). A fault whose text is not found
                                      exactly once makes the page answer 500.
  GET  __posts[?clear=1]              the noted POSTs
"""
import http.server, json, os, sys, urllib.parse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PREVIEW = os.path.join(ROOT, "build-out", "skin-preview")
STOCK = os.path.join(ROOT, "extract-v12", "rootfs", "www")
TESTS = os.path.join(ROOT, "tools", "browser-tests")
FIXTURE = os.path.join(ROOT, "tools", "fixtures", "attached_devices.json")
VARIANTS = os.path.join(TESTS, "device-page.variants.json")
STATE = {"scenario": "base", "acl": "1", "variant": "", "posts": []}
ACL_ON = "var isAccessControlMode = '1' == \"1\";"


def scenarios():
    return json.load(open(FIXTURE, encoding="ascii"))["scenarios"]


def variants():
    if not os.path.isfile(VARIANTS):
        return {}
    return {v["name"]: v for v in json.load(open(VARIANTS, encoding="ascii"))["variants"]}


class Handler(http.server.SimpleHTTPRequestHandler):
    def translate_path(self, path):
        clean = urllib.parse.urlsplit(path).path
        if clean.startswith("/__tests/"):
            self.directory = TESTS
            return super().translate_path(clean[len("/__tests"):])
        # the preview copy first, the stock file otherwise (both stay inside their folder)
        for base in (PREVIEW, STOCK):
            self.directory = base
            p = super().translate_path(path)
            if os.path.isfile(p):
                return p
        self.directory = PREVIEW
        return super().translate_path(path)

    def send_bytes(self, body, ctype, code=200):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_json(self, obj, code=200):
        self.send_bytes(json.dumps(obj).encode("utf-8"), "application/json; charset=utf-8", code)

    def device_page(self):
        text = open(os.path.join(PREVIEW, "DEV_device2.htm"), encoding="utf-8", newline="").read()
        edits = []
        if STATE["acl"] != "1":
            edits.append((ACL_ON, ACL_ON.replace("'1'", "'0'")))
        if STATE["variant"]:
            v = variants().get(STATE["variant"])
            if not v:
                return self.send_bytes(b"unknown variant", "text/plain", 500)
            edits.append((v["find"], v["replace"]))
        for find, repl in edits:
            if text.count(find) != 1:
                return self.send_bytes(("text to change not found exactly once: " + find).encode("utf-8"), "text/plain; charset=utf-8", 500)
            text = text.replace(find, repl)
        self.send_bytes(text.encode("utf-8"), "text/html; charset=utf-8")

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        q = urllib.parse.parse_qs(url.query, keep_blank_values=True)
        if url.path == "/__scenario":
            if q.get("name", [""])[0] in scenarios():
                STATE["scenario"] = q["name"][0]
            if q.get("acl", [""])[0] in ("0", "1"):
                STATE["acl"] = q["acl"][0]
            if "variant" in q and (q["variant"][0] == "" or q["variant"][0] in variants()):
                STATE["variant"] = q["variant"][0]
            return self.send_json({"scenario": STATE["scenario"], "acl": STATE["acl"], "variant": STATE["variant"],
                                   "scenarios": sorted(scenarios()), "variants": list(variants())})
        if url.path == "/__posts":
            if "clear" in q:
                STATE["posts"] = []
            return self.send_json(STATE["posts"])
        if url.path == "/platform/config.js":
            return self.send_bytes(b'var platform_config = {"hwver": "RBE971"};\n', "application/javascript")
        if url.path == "/DEV_device2.htm" and os.path.isfile(os.path.join(PREVIEW, "DEV_device2.htm")):
            return self.device_page()
        return super().do_GET()

    def do_POST(self):
        url = urllib.parse.urlsplit(self.path)
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        form = urllib.parse.parse_qs(raw, keep_blank_values=True)
        cur = scenarios()[STATE["scenario"]]
        if url.path.endswith("/ajax/get_attached_devices"):
            return self.send_json(cur)
        if url.path.endswith("/ajax/get_attached_device"):
            want = form.get("mac", [""])[0].replace(":", "").upper()
            for d in cur["devices"]:
                if d["mac"].replace(":", "").upper() == want:
                    return self.send_json(d)
            return self.send_json({}, 404)
        STATE["posts"].append({"path": url.path, "fields": sorted(form), "hid_mac": form.get("hid_mac", [""])[0]})
        self.send_response(204)
        self.end_headers()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
    with http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler) as srv:
        print("serving %s (then %s) on http://127.0.0.1:%d" % (PREVIEW, STOCK, port), flush=True)
        srv.serve_forever()
