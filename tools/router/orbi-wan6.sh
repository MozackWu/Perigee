#!/bin/sh
# orbi-wan6 v3 - keep IPv6 that arrives on the internet port away from the
# router's own services (the admin pages above all).
#
#   sh orbi-wan6.sh status       read-only
#   sh orbi-wan6.sh on           add the rules now and keep them in place
#   sh orbi-wan6.sh on eth5      the same, with the internet port named by hand
#   sh orbi-wan6.sh off          end the background check and remove the rules
#   sh orbi-wan6.sh install      also at every boot: copies this script to
#                                /etc/orbi-wan6 and adds a boot script that starts
#                                the background check ("install eth5" names the port)
#   sh orbi-wan6.sh uninstall    remove those two again
#
# Why: the stock IPv6 input list ends in "accept everything"; the IPv4 list ends
# in "drop". The web server listens on IPv6 on every interface. So a device on
# the cable between this router and the modem or upstream router can open the
# admin pages (ports 80 and 443) over IPv6, through the router's link-local
# address. The login still applies, but that side has no business reaching it.
#
# What "on" adds, in the IPv6 filter table only (RAM: a reboot removes it):
#   chain ORBI_WAN6   replies to the router's own traffic    -> stock rules as before
#                     ICMPv6 (neighbour and router discovery) -> stock rules as before
#                     DHCPv6 answers (udp port 546)           -> stock rules as before
#                     any other TCP or UDP                    -> drop
#   first rule of INPUT: "came in on the internet port" -> ORBI_WAN6
# Nothing changes for traffic that passes THROUGH the router, for the LAN or the
# guest network, or for IPv4. (If remote management over IPv6 is ever switched
# on in the admin pages, turn this off first: it would block that too.)
#
# The stock firewall rebuilds its lists when the connection or a setting
# changes, which removes these rules. A background check puts them back.
#
# At boot the internet port is usually not known yet, so the boot script only
# starts the background check ("boot"); it adds the rules as soon as the port
# is there (it looks every 5 s for the first five minutes, then every 20 s).
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands first
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
SELF=$HERE/$(basename "$0")
RUN=${ORBI_WAN6_RUN:-/tmp/orbi-wan6}
TICK=${ORBI_WAN6_TICK:-20}
LOOPS=${ORBI_WAN6_LOOPS:-0}
FAST=${ORBI_WAN6_FAST:-5}
ETC=${ORBI_WAN6_ETC:-/etc/orbi-wan6}
INIT=${ORBI_WAN6_INIT:-/etc/init.d/orbi-wan6}
RCLINK=${ORBI_WAN6_RCLINK:-/etc/rc.d/S99zzy-orbi-wan6}
CH=ORBI_WAN6
NRULES=5
if ip6tables -w -S INPUT >/dev/null 2>&1; then T="ip6tables -w"; else T=ip6tables; fi

log() {
    echo "$(date '+%m-%d %H:%M:%S') $*" >> "$RUN/log"
    if [ "$(wc -c < "$RUN/log" 2>/dev/null || echo 0)" -gt 32768 ]; then
        tail -n 100 "$RUN/log" > "$RUN/log.new" && cat "$RUN/log.new" > "$RUN/log"
        rm -f "$RUN/log.new"
    fi
}

# a name we are willing to treat as the internet port: plain characters, and
# never the loopback, a bridge (LAN, guest) or a WiFi interface
good_name() {
    case "$1" in
        ''|*[!A-Za-z0-9._-]*) return 1 ;;
        lo|br-*|br[0-9]*|ath*|mld*|wifi*|wlan*) return 1 ;;
    esac
    return 0
}

# where the default routes leave (IPv4 and IPv6), one name per line
detect() {
    { ip -4 route show default 2>/dev/null; ip -6 route show default 2>/dev/null; } |
        awk '{ for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }' | sort -u |
        while read -r n; do good_name "$n" && echo "$n"; done
}

# the ports to cover now: the hand-given ones, else detected, else the last known
ports() {
    if [ -s "$RUN/fixed" ]; then cat "$RUN/fixed"; return; fi
    d=$(detect)
    if [ -n "$d" ]; then echo "$d"; else cat "$RUN/last" 2>/dev/null; fi
}
# the same, and remember what was detected (not used by "status", which writes nothing)
pick() {
    w0=$(ports)
    [ -s "$RUN/fixed" ] || [ -z "$w0" ] || echo "$w0" > "$RUN/last"
    echo "$w0"
}

unjump() {
    $T -S INPUT 2>/dev/null | grep -- "-j $CH\$" | while read -r a c rest; do
        [ "$a" = -A ] && [ "$c" = INPUT ] || continue
        set -f
        # shellcheck disable=SC2086
        $T -D INPUT $rest 2>/dev/null
        set +f
    done
}

remove_all() {
    unjump
    $T -F "$CH" 2>/dev/null
    $T -X "$CH" 2>/dev/null
    return 0
}

# true when the chain is complete and its jumps are the first INPUT rules, for
# exactly the given ports
in_place() {
    [ "$($T -S "$CH" 2>/dev/null | grep -c "^-A $CH ")" = "$NRULES" ] || return 1
    n=1
    for i in "$@"; do
        n=$((n + 1))
        [ "$($T -S INPUT 2>/dev/null | sed -n "${n}p")" = "-A INPUT -i $i -j $CH" ] || return 1
    done
    [ "$($T -S INPUT 2>/dev/null | grep -c -- "-j $CH\$")" = "$#" ]
}

# The jump goes in only after the chain is complete, and the two drop rules only
# after the three "leave it to stock" rules, so no half-built state can block
# anything it should not.
build() {
    unjump
    $T -N "$CH" 2>/dev/null || $T -F "$CH" 2>/dev/null || return 1
    $T -A "$CH" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null &&
    $T -A "$CH" -p ipv6-icmp -j RETURN 2>/dev/null &&
    $T -A "$CH" -p udp --dport 546 -j RETURN 2>/dev/null &&
    $T -A "$CH" -p tcp -j DROP 2>/dev/null &&
    $T -A "$CH" -p udp -j DROP 2>/dev/null || { remove_all; return 1; }
    n=0
    for i in "$@"; do
        n=$((n + 1))
        $T -I INPUT "$n" -i "$i" -j "$CH" 2>/dev/null || { remove_all; return 1; }
    done
    return 0
}

running_pid() {
    p=$(cat "$RUN/pid" 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'orbi-wan6.sh keep' || return 1
    echo "$p"
}

# "$RUN/readded" exists once the rules have gone in: by "on", or here the first
# time after "boot". From then on it counts how often they had to be put back.
keep() {
    trap '' HUP
    SLP=""
    trap '[ -z "$SLP" ] || kill "$SLP" 2>/dev/null; log "background check ended"; exit 0' TERM INT
    log "background check started"
    k=0; bad=0
    while :; do
        w=$(pick)
        if [ -n "$w" ]; then
            # shellcheck disable=SC2086
            if ! in_place $w; then
                if build $w; then
                    bad=0
                    if [ -f "$RUN/readded" ]; then
                        c=$(($(cat "$RUN/readded" 2>/dev/null || echo 0) + 1)); echo "$c" > "$RUN/readded"
                        log "rules were missing or moved: put back for $(echo $w | tr '\n' ' ')(time $c)"
                    else
                        echo 0 > "$RUN/readded"
                        log "rules added for $(echo $w | tr '\n' ' ')"
                    fi
                else
                    bad=$((bad + 1))
                    # say it the first time and then every 15th, not at every look
                    [ $((bad % 15)) = 1 ] && log "rules are missing and could not be put back (try $bad)"
                fi
            fi
        fi
        k=$((k + 1))
        [ "$LOOPS" != 0 ] && [ "$k" -ge "$LOOPS" ] && break
        if [ ! -f "$RUN/readded" ] && [ "$k" -le 60 ]; then pause=$FAST; else pause=$TICK; fi
        # the pause runs in the background so that "off" takes effect at once
        sleep "$pause" &
        SLP=$!
        wait "$SLP"
        SLP=""
    done
}

at_boot() { [ -f "$ETC/orbi-wan6.sh" ] && { [ -L "$RCLINK" ] || [ -e "$RCLINK" ]; }; }

kinds6() {
    ip -6 addr show dev "$1" 2>/dev/null | awk '
        $1 == "inet6" {
            a = tolower($2)
            if (a ~ /^fe[89ab]/) l++; else if (a ~ /^f[cd]/) u++; else if (a !~ /^::1\//) p++
        }
        END { printf "link-local %d, home-only %d, public %d", l + 0, u + 0, p + 0 }'
}

show() {
    w=$(ports)
    echo "   internet port:            $(echo $w | tr '\n' ' ')$([ -s "$RUN/fixed" ] && echo '(named by hand)')"
    for i in $w; do echo "   IPv6 addresses on $i:   $(kinds6 "$i")"; done
    echo "   stock IPv6 input list ends in: $($T -S INPUT 2>/dev/null | tail -n 1 | sed 's/^-A INPUT //')"
    # shellcheck disable=SC2086
    if [ -n "$w" ] && in_place $w; then
        echo "   closing rules:            IN PLACE, first in the IPv6 input list"
        $T -L "$CH" -v -n -x 2>/dev/null | awk '
            $3 == "DROP" && ($4 == "tcp" || $4 == "6") { t = $1 }
            $3 == "DROP" && ($4 == "udp" || $4 == "17") { u = $1 }
            END { printf "   dropped so far:           tcp %d, udp %d (packets)\n", t + 0, u + 0 }'
    else
        echo "   closing rules:            NOT in place"
    fi
    if running_pid >/dev/null; then
        echo "   background check:         running, has put the rules back $(cat "$RUN/readded" 2>/dev/null || echo 0) time(s)"
    else
        echo "   background check:         not running"
    fi
    if at_boot; then
        echo "   added at every boot:      yes (installed in $ETC)$([ -s "$ETC/fixed" ] && echo ', port named by hand')"
    else
        echo "   added at every boot:      no"
    fi
    echo "   listening on IPv6 on every interface:"
    netstat -lntup 2>/dev/null | awk '
        ($1 == "tcp" || $1 == "udp") && $4 ~ /^:::[0-9]+$/ {
            port = $4; sub(/^:::/, "", port); prog = $NF; sub(/^[0-9]+\//, "", prog)
            printf "      %s %s  %s\n", $1, port, prog; n++
        }
        END { if (!n) print "      (none seen)" }'
}

rundir() { mkdir -p "$RUN" 2>/dev/null && chmod 700 "$RUN" 2>/dev/null; }

case "${1:-status}" in
    keep)
        rundir
        keep
        ;;
    on)
        echo "==== orbi-wan6 v3: on ===="
        command -v ip6tables >/dev/null 2>&1 || { echo "PROBLEM: no ip6tables on this firmware. Nothing was changed."; exit 1; }
        rundir || { echo "PROBLEM: cannot create $RUN. Nothing was changed."; exit 1; }
        # All checks come first and the present state is read first; only then
        # is a running background check ended. So "Nothing was changed" is true,
        # and "before" shows what was there.
        shift
        for i in "$@"; do
            good_name "$i" || { echo "PROBLEM: \"$i\" is not accepted as an internet port (the LAN, guest and WiFi interfaces are refused on purpose). Nothing was changed."; exit 1; }
        done
        if [ "$#" = 0 ] && [ -z "$(detect)" ] && [ ! -s "$RUN/last" ]; then
            echo "PROBLEM: no internet port found (no default route, or it leaves through the LAN bridge as in access-point mode). Nothing was changed."
            echo "         If you know its name: sh $SELF on eth5"
            exit 1
        fi
        BEFORE=$(show)
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; fi
        rm -f "$RUN/fixed" "$RUN/pid"
        [ "$#" = 0 ] || printf '%s\n' "$@" > "$RUN/fixed"
        w=$(pick)
        echo "-- before"; echo "$BEFORE"
        # shellcheck disable=SC2086
        if [ -n "$w" ] && build $w && in_place $w; then
            echo 0 > "$RUN/readded"
            sh "$SELF" keep </dev/null >/dev/null 2>&1 &
            echo $! > "$RUN/pid"
            sleep 1
            echo "-- after"; show
            echo "-- the rules as the firewall lists them"
            $T -S INPUT 2>/dev/null | sed -n '2,3p' | sed 's/^/   /'
            $T -S "$CH" 2>/dev/null | grep '^-A' | sed 's/^/   /'
            log "on: rules added for $(echo $w | tr '\n' ' ')"
            echo "RESULT: IPv6 that comes in on $(echo $w | tr '\n' ' ')can no longer open the router's own TCP or UDP services. Replies, ICMPv6 and DHCPv6 are left to the stock rules; the LAN, the guest network and IPv4 are untouched. $(at_boot && echo 'Installed: it is added again at every boot.' || echo 'RAM only: a reboot removes it.') Undo now: sh $SELF off"
        else
            remove_all
            echo "PROBLEM: the rules could not be added completely, so all of them were taken out again: the IPv6 firewall is the stock one and the background check is not running."
            echo "RESULT: NOT in place."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    off)
        echo "==== orbi-wan6 v3: off ===="
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; echo "   background check ended"; else echo "   background check was not running"; fi
        rundir
        rm -f "$RUN/pid" "$RUN/fixed"
        remove_all
        if $T -S INPUT 2>/dev/null | grep -q -- "-j $CH\$" || $T -S "$CH" >/dev/null 2>&1; then
            echo "PROBLEM: something of $CH is still listed; see: ip6tables -S | grep $CH"
        else
            echo "RESULT: the rules are gone; the IPv6 firewall is the stock one again."
        fi
        log "off"
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    boot)
        # run by the boot script: start the background check only (see the top)
        command -v ip6tables >/dev/null 2>&1 || exit 1
        rundir || exit 1
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; fi
        rm -f "$RUN/pid" "$RUN/fixed" "$RUN/readded" "$RUN/last"
        if [ -s "$HERE/fixed" ]; then
            while read -r n; do good_name "$n" && echo "$n"; done < "$HERE/fixed" > "$RUN/fixed"
            [ -s "$RUN/fixed" ] || rm -f "$RUN/fixed"
        fi
        log "boot: the rules follow as soon as the internet port is known"
        sh "$SELF" keep </dev/null >/dev/null 2>&1 &
        echo $! > "$RUN/pid"
        ;;
    install)
        echo "==== orbi-wan6 v3: install ===="
        shift
        for i in "$@"; do
            good_name "$i" || { echo "PROBLEM: \"$i\" is not accepted as an internet port (the LAN, guest and WiFi interfaces are refused on purpose). Nothing was changed."; exit 1; }
        done
        mkdir -p "$ETC" || { echo "PROBLEM: cannot create $ETC. Nothing was changed."; exit 1; }
        if [ "$HERE" != "$ETC" ]; then
            cp "$SELF" "$ETC/orbi-wan6.sh" || { echo "PROBLEM: copy to $ETC failed. Nothing else was changed."; exit 1; }
        fi
        chmod 755 "$ETC/orbi-wan6.sh"
        rm -f "$ETC/fixed"
        [ "$#" = 0 ] || printf '%s\n' "$@" > "$ETC/fixed"
        cat > "$INIT" <<'EOT'
#!/bin/sh /etc/rc.common
# orbi-wan6: keep IPv6 that arrives on the internet port away from the router's
# own services, see /etc/orbi-wan6/orbi-wan6.sh. RAM-only firewall rules.
# Remove with: sh /etc/orbi-wan6/orbi-wan6.sh uninstall
START=99
STOP=10

boot() {
    start
}

start() {
    [ -f /etc/orbi-wan6/orbi-wan6.sh ] || return 0
    sh /etc/orbi-wan6/orbi-wan6.sh boot >/dev/null 2>&1 </dev/null &
}

stop() {
    [ -f /etc/orbi-wan6/orbi-wan6.sh ] || return 0
    sh /etc/orbi-wan6/orbi-wan6.sh off >/dev/null 2>&1
}
EOT
        chmod 755 "$INIT"
        ln -sf ../init.d/orbi-wan6 "$RCLINK"
        ls -l "$ETC" "$INIT" "$RCLINK" 2>&1 | sed 's/^/   /'
        echo "RESULT: installed. From the next boot on the rules are added by themselves, as soon as the internet port is known. The rules in place right now were not touched. Remove: sh $ETC/orbi-wan6.sh uninstall"
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    uninstall)
        echo "==== orbi-wan6 v3: uninstall ===="
        rm -f "$RCLINK" "$INIT" "$ETC/orbi-wan6.sh" "$ETC/fixed"
        rmdir "$ETC" 2>/dev/null
        if [ -e "$INIT" ] || [ -e "$RCLINK" ] || [ -e "$ETC/orbi-wan6.sh" ]; then
            echo "PROBLEM: something could not be removed; see: ls -l $ETC $INIT $RCLINK"
        else
            echo "RESULT: no longer added at boot. Rules that are in place now stay until a reboot; to take them out now, run \"off\" from a copy of this script."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    status)
        echo "==== orbi-wan6 v3 status ===="
        show
        echo "-- last lines of the log"
        tail -n 12 "$RUN/log" 2>/dev/null | sed 's/^/   /'
        echo "==== DONE ===="
        ;;
    *)
        echo "usage: sh $0 status|on [port]|off|install [port]|uninstall"
        ;;
esac
