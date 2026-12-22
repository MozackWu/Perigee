#!/bin/bash
# Local test of skin/orbi-skin.sh's page building (dry run: nothing is mounted).
# No network, no sudo.   bash tools/wsl-test-skin.sh
P=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROM=$P/extract-v12/rootfs/www
W=$(mktemp -d /tmp/skintest.XXXXXX) || exit 1
case "$W" in /tmp/skintest.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; fi; }

mkdir -p "$W/bin" "$W/pages"
cp "$P"/skin/page-*.html "$W/pages/"
cat > "$W/bin/fnvram" <<S
#!/bin/sh
echo "\$*" >> "$W/reader-calls"
[ "\$1 \$2" = "get http_timeout" ] && cat "$W/tmo" 2>/dev/null
exit 0
S
chmod +x "$W/bin/fnvram"
skin() {
    PATH="$W/bin:$PATH" ORBI_SKIN_DRY=1 ORBI_SKIN_ROM="${ROMDIR:-$ROM}" ORBI_SKIN_OUT="$W/out" ORBI_SKIN_PAGES="${PAGES:-$W/pages}" \
    ORBI_SKIN_CSS="$P/skin/orbi-skin.css" ORBI_SKIN_HELP="$P/skin/orbi-skin-help.css" ORBI_SKIN_TIMEOUT="${TIMEOUT:-}" dash "$P/skin/orbi-skin.sh" "$@"
}
without_snippet() { awk -v f="$2" 'BEGIN { while ((getline l < f) > 0) n++ } /<body[ >]/ && !done { print; for (i = 0; i < n; i++) getline; done = 1; next } { print }' "$1"; }

CASE="on, dry"; echo 7 > "$W/tmo"; O=$(skin on)
ok "sixteen files prepared" '[ "$(echo "$O" | grep -c "^dry: ")" = 16 ]'
ok "both shell templates among them" 'echo "$O" | grep -q "start_repeater.htm" && echo "$O" | grep -q "/start.htm"'
ok "says which limit it counts" 'echo "$O" | grep -q "automatic log-out countdown: 7 min"'
ok "reader asked once, only to get the limit" '[ "$(cat "$W/reader-calls")" = "get http_timeout" ]'
S=$W/out/start_repeater.htm
ok "shell: script sits right after the body line" '[ "$(grep -n "<body class=\"white\">" "$S" | cut -d: -f1)" = "$(($(grep -n "orbi-skin: shell page" "$S" | cut -d: -f1) - 2))" ]'
ok "shell: everything else is the stock file" 'without_snippet "$S" "$W/pages/page-shell.html" | cmp -s - "$ROM/start_repeater.htm"'
ok "shell: limit written in, placeholder gone" 'grep -q "parseInt(.7., 10)" "$S" && ! grep -q "@OS_TIMEOUT_MIN@" "$S"'
ok "shell: one script, template tags as in stock" '[ "$(grep -c "orbi-skin: shell page" "$S")" = 1 ] && [ "$(grep -o "<%" "$S" | wc -l)" = "$(grep -o "<%" "$ROM/start_repeater.htm" | wc -l)" ]'
ok "other shell template too" 'without_snippet "$W/out/start.htm" "$W/pages/page-shell.html" | cmp -s - "$ROM/start.htm"'
ok "home page still built with its own script" 'grep -q "orbi-skin: Armor tile" "$W/out/DashBoard.htm" && grep -q "href=\"css/button.css\"" "$W/out/DashBoard.htm" && ! grep -q "shell page" "$W/out/DashBoard.htm"'
ok "stylesheets end with the skin" 'tail -c 200 "$W/out/css/button.css" | cmp -s - <(tail -c 200 "$P/skin/orbi-skin.css")'
V=$W/out/DEV_device2.htm
ok "device page: script sits right after the body line" '[ "$(grep -n "<body class=\"page-body\"" "$V" | cut -d: -f1)" = "$(($(grep -n "orbi-skin: attached devices" "$V" | cut -d: -f1) - 2))" ]'
ok "device page: everything else is the stock file" 'without_snippet "$V" "$W/pages/page-DEV_device2.html" | cmp -s - <(awk 1 "$ROM/DEV_device2.htm")'
ok "device page: one script of ours, template tags as in stock" '[ "$(grep -c "orbi-skin: attached devices" "$V")" = 1 ] && [ "$(grep -o "<%" "$V" | wc -l)" = "$(grep -o "<%" "$ROM/DEV_device2.htm" | wc -l)" ]'
ok "device page: the script is ASCII, asks for nothing and writes no markup" '! LC_ALL=C grep -q "[^ -~]" "$W/pages/page-DEV_device2.html" && ! grep -q -e "innerHTML" -e "outerHTML" -e "insertAdjacent" -e "document.write" -e "eval(" -e "Function(" -e "XMLHttpRequest" -e "fetch(" -e "ajax" -e "\.post(" -e "\.get(" -e "sendBeacon" -e "WebSocket" -e "EventSource" -e "import(" -e "Storage" -e "cookie" -e "://" -e "\.src *=" -e "\.href *=" -e "location" -e "submit" "$W/pages/page-DEV_device2.html"'
for q in "ADVANCED_home2:ADVANCED home" "WLG_wireless2:quick change handed over" "WLG_wireless2_2:quick change handed over" "traffic_meter:traffic page" "traffic_meter_cable:traffic page"; do
    n=${q%%:*}; Q=$W/out/$n.htm
    ok "$n: one script of ours, right after the body line" '[ "$(grep -c "orbi-skin: ${q#*:}" "$Q")" = 1 ] && [ "$(grep -n "<body" "$Q" | head -n 1 | cut -d: -f1)" = "$(($(grep -n "<script" "$W/pages/page-$n.html" | head -n 1 | cut -d: -f1) + $(grep -n "orbi-skin: ${q#*:}" "$Q" | cut -d: -f1) - $(grep -n "orbi-skin: ${q#*:}" "$W/pages/page-$n.html" | cut -d: -f1) - 1))" ]'
    ok "$n: everything else is the stock file, template tags as in stock" 'without_snippet "$Q" "$W/pages/page-$n.html" | cmp -s - <(awk 1 "$ROM/$n.htm") && [ "$(grep -o "<%" "$Q" | wc -l)" = "$(grep -o "<%" "$ROM/$n.htm" | wc -l)" ]'
    ok "$n: the script is ASCII and writes no markup" '! LC_ALL=C grep -q "[^ -~]" "$W/pages/page-$n.html" && ! grep -q -e "innerHTML" -e "outerHTML" -e "insertAdjacent" -e "document.write" -e "eval(" -e "Function(" -e "fetch(" -e "sendBeacon" -e "WebSocket" -e "EventSource" -e "import(" -e "cookie" -e "://" -e "localStorage" "$W/pages/page-$n.html"'
done
ok "hand-over scripts ask for nothing themselves" '! grep -q -e "XMLHttpRequest" -e "ajax" -e "\.post(" -e "\.get(" "$W/pages/page-WLG_wireless2.html" "$W/pages/page-WLG_wireless2_2.html"'
ok "home script: one read, of a stock page name only, and no timer" '[ "$(grep -c "XMLHttpRequest" "$W/pages/page-ADVANCED_home2.html")" = 1 ] && grep -q "x.open(.GET., wpage, true)" "$W/pages/page-ADVANCED_home2.html" && ! grep -q -e "setInterval" -e "setTimeout" "$W/pages/page-ADVANCED_home2.html"'
ok "traffic page: asks for nothing, no timer, one empty data line the collector can find" '! grep -q -e "XMLHttpRequest" -e "ajax" -e "setInterval" -e "setTimeout" "$W/pages/page-traffic_meter.html" && [ "$(grep -c "id=\"orbi-traffic-data\"" "$W/out/traffic_meter.htm")" = 1 ] && grep -qx "<script type=\"application/json\" id=\"orbi-traffic-data\">{}</script>" "$W/out/traffic_meter.htm"'
ok "no work files left" '! ls "$W/out" | grep -q "tmp$"'
L=$W/out/LGO_logout.htm
ok "log-out page: piece sits right after the body line" '[ "$(grep -n "<body class=\"page-body\"" "$L" | cut -d: -f1)" = "$(($(grep -n "orbi-skin: log-out page" "$L" | cut -d: -f1) - 2))" ]'
ok "log-out page: everything else is the stock file" 'without_snippet "$L" "$W/pages/page-LGO_logout.html" | cmp -s - <(awk 1 "$ROM/LGO_logout.htm")'
ok "log-out page: no script added, no file to load" '[ "$(grep -ci "<script" "$L")" = "$(grep -ci "<script" "$ROM/LGO_logout.htm")" ] && ! grep -q -e "css/button.css" -e "<link" -e "url(" -e "@import" -e "<img" "$L"'
ok "log-out page: template tags as in stock" '[ "$(grep -o "<%" "$L" | wc -l)" = "$(grep -o "<%" "$ROM/LGO_logout.htm" | wc -l)" ]'
ok "log-out page: the piece itself is ASCII and holds no script or handler" '! LC_ALL=C grep -q "[^ -~]" "$W/pages/page-LGO_logout.html" && ! grep -qi -e "<script" -e "javascript:" -e "[[:space:]]on[a-z]*[[:space:]]*=" "$W/pages/page-LGO_logout.html"'
ok "log-out page: back to the login through a plain link on this router" '[ "$(grep -o "href=\"[^\"]*\"" "$W/pages/page-LGO_logout.html" | sort -u)" = "href=\"start.htm\"" ]'
if command -v python3 >/dev/null 2>&1; then
    ok "same bytes as the pack builder makes" '[ "$(cd "$P/tools" && python3 -I -c "
import hashlib, sys; sys.path.insert(0, \".\"); import build_skin as b
s = b.lf(b.os.path.join(b.SKIN, \"orbi-skin.css\")); h = b.lf(b.os.path.join(b.SKIN, \"orbi-skin-help.css\"))
print(\" \".join(hashlib.sha256(b.built(r, s, h, 7)).hexdigest()[:16] for r in b.CSS_FILES + b.HELP_FILES + b.HTM_FILES + b.SHELL_FILES + b.PLAIN_FILES))")" = "$(for f in css/button.css form.css css/custom.css CDL.css css/help.css DashBoard.htm DEV_control.htm DEV_device2.htm ADVANCED_home2.htm WLG_wireless2.htm WLG_wireless2_2.htm traffic_meter.htm traffic_meter_cable.htm start_repeater.htm start.htm LGO_logout.htm; do sha256sum "$W/out/$f" | cut -c1-16; done | tr "\n" " " | sed "s/ $//")" ]'
fi

for v in "" abc 0 121 999 "5;touch $W/pwned" '$(touch '"$W"'/pwned)' "-1" "3 4" "0x10"; do
    CASE="limit value: [$v]"; printf '%s\n' "$v" > "$W/tmo"; O=$(skin on)
    ok "falls back to 5, nothing run" 'echo "$O" | grep -q "countdown: 5 min" && grep -q "parseInt(.5., 10)" "$W/out/start_repeater.htm" && [ ! -e "$W/pwned" ]'
done
for v in 1 5 30 120; do
    CASE="limit value: $v"; echo "$v" > "$W/tmo"; O=$(skin on)
    ok "used as it is" 'echo "$O" | grep -q "countdown: $v min" && grep -q "parseInt(.$v., 10)" "$W/out/start_repeater.htm"'
done
CASE="no reader on this firmware"; mv "$W/bin/fnvram" "$W/fnvram.off"; O=$(skin on)
ok "5 minutes" 'echo "$O" | grep -q "countdown: 5 min"'
mv "$W/fnvram.off" "$W/bin/fnvram"

CASE="no shell script in the pack"; mkdir -p "$W/pages2"; cp "$W"/pages/page-D*.html "$W/pages2/"; O=$(PAGES="$W/pages2" skin on)
ok "shell left stock, the rest built" '[ ! -e "$W/out/start_repeater.htm" ] && [ ! -e "$W/out/start.htm" ] && [ -s "$W/out/DashBoard.htm" ] && [ "$(echo "$O" | grep -c "^dry: ")" = 13 ]'

for bad in '<script>x()</script>' '<SCRIPT src=a.js></SCRIPT>' '<a href="javascript:x()">y</a>' '<p onclick="x()">y</p>' '<p ONLOAD = "x()">y</p>' '<svg onload=x()></svg>'; do
    CASE="log-out piece holding: $bad"; mkdir -p "$W/pages3"; cp "$W"/pages/page-*.html "$W/pages3/"; printf '%s\n' "$bad" >> "$W/pages3/page-LGO_logout.html"; O=$(PAGES="$W/pages3" skin on)
    ok "refused, stock log-out page stays, the rest built" 'echo "$O" | grep -q "^refused (holds a script)" && [ ! -e "$W/out/LGO_logout.htm" ] && echo "$O" | grep -q "skipped (not in this firmware): LGO_logout.htm" && [ "$(echo "$O" | grep -c "^dry: ")" = 15 ]'
done
CASE="no log-out piece in the pack"; O=$(PAGES="$W/pages2" skin on)
ok "log-out page left stock" '[ ! -e "$W/out/LGO_logout.htm" ]'

CASE="body tag over two lines"; mkdir -p "$W/rom/css"; cp "$ROM/css/button.css" "$W/rom/css/"; cp "$ROM/form.css" "$W/rom/"
printf '<html><head><link rel="stylesheet" href="css/button.css"></head>\n<body class="white"\n      onload="x()">\n<p>stock</p>\n</body></html>\n' > "$W/rom/start_repeater.htm"
printf '<html><head><link rel="stylesheet" href="css/button.css"></head>\n<body>\n<p>stock</p>\n<pre><body ></pre>\n</body></html>\n' > "$W/rom/start.htm"
echo 5 > "$W/tmo"; O=$(ROMDIR="$W/rom" skin on)
ok "not touched (script would land inside the tag)" '[ ! -e "$W/out/start_repeater.htm" ]'
ok "two body lines: not touched either" '[ ! -e "$W/out/start.htm" ]'
printf '<html><head></head>\n<body class="page-body"\n onLoad="logout();">\n<p>bye</p>\n</body></html>\n' > "$W/rom/LGO_logout.htm"; O2=$(ROMDIR="$W/rom" skin on)
ok "log-out page with such a body tag: not touched" '[ ! -e "$W/out/LGO_logout.htm" ]'
printf '<html><head></head>\n<body class="page-body">\n<p>bye</p>\n<pre><body ></pre>\n</body></html>\n' > "$W/rom/LGO_logout.htm"; O2=$(ROMDIR="$W/rom" skin on)
ok "log-out page with two body lines: not touched" '[ ! -e "$W/out/LGO_logout.htm" ]'
ok "said so, stylesheets still built" 'echo "$O" | grep -q "skipped (not in this firmware): start_repeater.htm" && [ -s "$W/out/css/button.css" ]'

echo "$PASS passed, $FAIL failed"
