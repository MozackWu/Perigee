#!/bin/sh
# orbi-skin - put the new look on the admin UI without changing any stock file.
#
# For each target it builds "<this firmware's own file> + skin" in RAM and
# bind-mounts the result over /www/<file>. Because the base is always the file
# that the running firmware ships (/rom/www), it keeps working after an official
# firmware update. Nothing is written to flash: "off" or a reboot brings the
# stock look back.
#
#   sh orbi-skin.sh on | off | status
#   sh orbi-skin.sh install     keep it across reboots: copies this script and the
#                               two css files to /etc/orbi-skin and adds a boot
#                               script that runs "on" (still RAM-only mounts)
#   sh orbi-skin.sh uninstall   remove those again
#
# "on" also starts orbi-ctl.sh when it lies next to this script (the Armor
# switch on the home page, see that file); "off" ends it.
#
# The shell page (the frame around every admin page) gets page-shell.html: the
# account area at the top right with the countdown to the automatic log-out.
# The idle limit it counts is the router's own setting, read here at "on".
#
# The log-out page gets page-LGO_logout.html. It is shown when the login is
# over, so its piece must bring its whole look itself and must not hold a
# script; a piece with one is refused here and the stock page stays.
HERE=$(cd "$(dirname "$0")" && pwd)
SKIN=${ORBI_SKIN_CSS:-$HERE/skin.css}
HELP=${ORBI_SKIN_HELP:-$HERE/skin-help.css}
PAGES=${ORBI_SKIN_PAGES:-$HERE}
ROM=${ORBI_SKIN_ROM:-/rom/www}
WWW=${ORBI_SKIN_WWW:-/www}
OUT=${ORBI_SKIN_OUT:-/tmp/orbi-skin-run}
DRY=${ORBI_SKIN_DRY:-0}
ETC=${ORBI_SKIN_ETC:-/etc/orbi-skin}
INIT=${ORBI_SKIN_INIT:-/etc/init.d/orbi-skin}
RCLINK=${ORBI_SKIN_RCLINK:-/etc/rc.d/S99zzz-orbi-skin}

CSS_FILES="css/button.css form.css css/custom.css CDL.css"
HELP_FILES="css/help.css"
HTM_FILES="DashBoard.htm DEV_control.htm DEV_device2.htm ADVANCED_home2.htm WLG_wireless2.htm WLG_wireless2_2.htm traffic_meter.htm traffic_meter_cable.htm"
# the shell: this firmware serves start.htm from the start_repeater.htm template;
# both are prepared, the script inside does nothing where its elements are absent
SHELL_FILES="start_repeater.htm start.htm"
# pages shown without a login: styles and plain markup only, no stylesheet link
PLAIN_FILES="LGO_logout.htm"
# files the first preview pack mounted; unmounted here so the two never stack
LEGACY="main.css css/mainpage.css css/menu.css css/table.css css/tabs.css"
ALL="$CSS_FILES $HELP_FILES $HTM_FILES $SHELL_FILES $PLAIN_FILES $LEGACY"

# the script that goes into a page: page-<name>.html, or page-shell.html for the shell
snippet() {
    case " $SHELL_FILES " in *" $1 "*) echo "$PAGES/page-shell.html"; return ;; esac
    echo "$PAGES/page-${1%.htm}.html"
}

# minutes of idle time after which the router ends a web login. "fnvram" reads
# the web server's settings store ("param" is the same program); 5 when it
# cannot be read or looks wrong. Only ever called with "get".
web_timeout() {
    t=${ORBI_SKIN_TIMEOUT:-}
    if [ -z "$t" ]; then
        for r in fnvram param; do
            command -v "$r" >/dev/null 2>&1 || continue
            t=$("$r" get http_timeout 2>/dev/null | head -n 1)
            break
        done
    fi
    case "$t" in ''|*[!0-9]*) t=5 ;; esac
    [ "${#t}" -le 3 ] && [ "$t" -ge 1 ] && [ "$t" -le 120 ] || t=5
    echo "$t"
}

# the watcher behind the Armor switch; absent files simply mean no switch
ctl() {
    [ "$DRY" = 1 ] && return 0
    [ -f "$HERE/orbi-ctl.sh" ] && [ -f "$HERE/orbi-armor.sh" ] || return 0
    sh "$HERE/orbi-ctl.sh" "$1"
}

is_on() {
    grep -q " $WWW/$1 " /proc/mounts
}

unmount_all() {
    [ "$DRY" = 1 ] && return 0
    for f in $ALL; do
        n=0
        while is_on "$f" && [ "$n" -lt 5 ]; do
            umount "$WWW/$f" || break
            n=$((n + 1))
        done
    done
}

build() {
    rm -rf "$OUT"
    mkdir -p "$OUT/css" || return 1
    for f in $CSS_FILES; do
        [ -f "$ROM/$f" ] || continue
        { cat "$ROM/$f"; echo; cat "$SKIN"; } > "$OUT/$f"
    done
    for f in $HELP_FILES; do
        [ -f "$ROM/$f" ] && [ -s "$HELP" ] || continue
        { cat "$ROM/$f"; echo; cat "$HELP"; } > "$OUT/$f"
    done
    # pages: one without a stylesheet link of its own (the BASIC home) gets
    # css/button.css; its script (a small inline one, see snippet) goes in right
    # after the line that holds the <body> tag, and only when that tag is there
    # once and complete on its line. A page whose script did not land is dropped
    # here, so the stock page stays in place. The shell is only touched when it
    # has a script to get.
    TMO=$(web_timeout)
    for f in $HTM_FILES $SHELL_FILES; do
        [ -f "$ROM/$f" ] || continue
        pg=$(snippet "$f")
        case " $SHELL_FILES " in *" $f "*) [ -s "$pg" ] || continue ;; esac
        if grep -q 'href="css/button.css"' "$ROM/$f"; then
            cat "$ROM/$f"
        else
            sed 's#</style>#</style><link rel="stylesheet" href="css/button.css">#' "$ROM/$f"
        fi > "$OUT/$f.tmp"
        if [ -s "$pg" ]; then
            if [ "$(grep -c '<body[ >]' "$OUT/$f.tmp")" = 1 ] && grep -q '<body[^>]*>' "$OUT/$f.tmp"; then
                sed "s/@OS_TIMEOUT_MIN@/$TMO/" "$pg" > "$OUT/snippet.tmp"
                sed "/<body[ >]/r $OUT/snippet.tmp" "$OUT/$f.tmp" > "$OUT/$f"
                rm -f "$OUT/snippet.tmp"
                grep -q 'orbi-skin:' "$OUT/$f" || rm -f "$OUT/$f"
            fi
        else
            cat "$OUT/$f.tmp" > "$OUT/$f"
        fi
        rm -f "$OUT/$f.tmp"
        [ -f "$OUT/$f" ] || continue
        grep -q 'href="css/button.css"' "$OUT/$f" || rm -f "$OUT/$f"
    done
    # pages shown without a login: the piece goes in after the line with the
    # <body> tag under the same rule, and nothing else is changed. No script
    # ever: a piece that holds one, or an inline handler, is not used.
    for f in $PLAIN_FILES; do
        [ -f "$ROM/$f" ] || continue
        pg=$(snippet "$f")
        [ -s "$pg" ] || continue
        if grep -qi -e '<script' -e 'javascript:' -e '[[:space:]]on[a-z]*[[:space:]]*=' "$pg"; then
            echo "refused (holds a script): $pg"
            continue
        fi
        [ "$(grep -c '<body[ >]' "$ROM/$f")" = 1 ] && grep -q '<body[^>]*>' "$ROM/$f" || continue
        sed "/<body[ >]/r $pg" "$ROM/$f" > "$OUT/$f"
        grep -q 'orbi-skin:' "$OUT/$f" || rm -f "$OUT/$f"
    done
    return 0
}

case "$1" in
on)
    [ -s "$SKIN" ] || { echo "skin.css not found next to this script"; exit 1; }
    [ -d "$ROM" ] || { echo "stock web files not found at $ROM"; exit 1; }
    unmount_all
    build || { echo "could not build in $OUT"; exit 1; }
    for f in $CSS_FILES $HELP_FILES $HTM_FILES $SHELL_FILES $PLAIN_FILES; do
        [ -f "$OUT/$f" ] || { echo "skipped (not in this firmware): $f"; continue; }
        if [ "$DRY" = 1 ]; then echo "dry: $OUT/$f -> $WWW/$f"; continue; fi
        [ -f "$WWW/$f" ] || { echo "skipped (not on router): $f"; continue; }
        if mount -o bind "$OUT/$f" "$WWW/$f"; then
            echo "on:  $WWW/$f"
        else
            echo "FAILED: $WWW/$f"
        fi
    done
    echo "automatic log-out countdown: $TMO min (the router's web login idle limit)"
    ctl start
    ;;
install)
    [ -s "$SKIN" ] || { echo "skin.css not found next to this script"; exit 1; }
    mkdir -p "$ETC" || { echo "cannot create $ETC"; exit 1; }
    if [ "$HERE" != "$ETC" ]; then
        cp "$0" "$ETC/orbi-skin.sh" && cp "$SKIN" "$ETC/skin.css" || { echo "copy to $ETC failed"; exit 1; }
        [ -s "$HELP" ] && cp "$HELP" "$ETC/skin-help.css"
        for pg in "$PAGES"/page-*.html; do
            [ -s "$pg" ] && cp "$pg" "$ETC/"
        done
        for x in orbi-ctl.sh orbi-armor.sh; do
            [ -s "$HERE/$x" ] && cp "$HERE/$x" "$ETC/$x" && chmod 755 "$ETC/$x"
        done
    fi
    chmod 755 "$ETC/orbi-skin.sh"
    cat > "$INIT" <<'EOT'
#!/bin/sh /etc/rc.common
# orbi-skin: put the UI skin on at boot. RAM-only bind mounts, see
# /etc/orbi-skin/orbi-skin.sh. Remove with: sh /etc/orbi-skin/orbi-skin.sh uninstall
START=99
STOP=10

boot() {
    start
}

start() {
    [ -f /etc/orbi-skin/orbi-skin.sh ] || return 0
    sh /etc/orbi-skin/orbi-skin.sh on >/dev/null 2>&1 </dev/null &
}

stop() {
    [ -f /etc/orbi-skin/orbi-skin.sh ] || return 0
    sh /etc/orbi-skin/orbi-skin.sh off >/dev/null 2>&1
}
EOT
    chmod 755 "$INIT"
    ln -sf ../init.d/orbi-skin "$RCLINK"
    echo "installed: the skin will be applied at every boot"
    ls -l "$ETC" "$INIT" "$RCLINK"
    ;;
uninstall)
    ctl stop
    rm -f "$RCLINK" "$INIT"
    rm -rf "$ETC"
    echo "boot-time skin removed (the current look stays until 'off' or a reboot)"
    ;;
off)
    ctl stop
    unmount_all
    left=0
    for f in $ALL; do
        if is_on "$f"; then echo "still mounted: $WWW/$f"; left=$((left + 1)); fi
    done
    [ "$left" = 0 ] && echo "skin off, stock look restored"
    ;;
*)
    n=0
    for f in $ALL; do
        if is_on "$f"; then n=$((n + 1)); echo "mounted: $WWW/$f"; fi
    done
    echo "skin active on $n file(s)"
    if [ -f "$HERE/orbi-ctl.sh" ]; then
        if { tr '\0' ' ' < "/proc/$(cat /tmp/orbi-ctl/pid 2>/dev/null)/cmdline"; } 2>/dev/null | grep -q 'orbi-ctl.sh run'; then
            echo "Armor switch watcher: running"
        else
            echo "Armor switch watcher: not running"
        fi
    fi
    ;;
esac
