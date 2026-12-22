#!/bin/sh
# orbi-iotwall v2 - keep the devices of the IoT WiFi network from opening
# connections to the rest of the home network and to the router's own pages.
#
#   sh orbi-iotwall.sh status          read-only
#   sh orbi-iotwall.sh on              add the rules now and keep them in place
#   sh orbi-iotwall.sh off             end the background check and remove the rules
#   sh orbi-iotwall.sh selftest eth0   for 20 s treat the wired port eth0 like an IoT
#                                      port (home side only), to see the rules refuse
#                                      real traffic; needs "on" first
#   sh orbi-iotwall.sh install         also at every boot: copies this script to
#                                      /etc/orbi-iotwall and adds a boot script that
#                                      starts the background check
#   sh orbi-iotwall.sh uninstall       remove those two again
#
# Why: the stock "IoT network" is a second WiFi name on the same LAN. Its
# devices and the computers, phones and NAS reach each other freely.
#
# The IoT ports are found by themselves: the bridge ports of the wireless
# sections FhA1_* (the stock IoT network), as long as they sit in br-lan.
#
# What "on" adds, IPv4 and IPv6 alike (in RAM: a reboot removes it, and after
# "install" the boot script has it added again):
#   chain ORBI_IOT      traffic that came in on an IoT port and is passed on
#                       inside the home network:
#                         replies to connections opened from the main side -> stock
#                         broadcast and multicast (discovery, mDNS, SSDP)    -> stock
#                         IPv6 neighbour and router discovery                -> stock
#                         an answer to a discovery broadcast, to the very
#                         address and port that sent it, for 20 s            -> stock
#                         anything else (a new connection to a home device)  -> logged, dropped
#   chain ORBI_IOT_LRN  remembers who sent a discovery broadcast (never learns
#                       from an IoT port, so a device cannot open its own door)
#   chain ORBI_IOT_IN   traffic from an IoT port to the router itself:
#                         replies, broadcast, multicast, address hand-out,
#                         DNS, time, ping                                    -> stock
#                         anything else (admin pages, SSH, ...)              -> logged, dropped
# Untouched: IoT devices to the internet (routed, not bridged), IoT devices
# among themselves on one WiFi network (the radio passes that on by itself),
# everything that starts on the main network, the guest network.
#
# Limits, said plainly: this filters IP traffic. It does not stop a device from
# lying in ARP (pretending to be another address). And it covers devices
# attached to THIS router; a device attached to a satellite arrives over the
# backhaul port and is outside these rules.
#
# The stock firewall rebuilds its lists when the connection or a setting
# changes, which removes these rules. A background check puts them back.
#
# "install" writes three things outside /tmp and nothing else: the copy
# /etc/orbi-iotwall/orbi-iotwall.sh, the boot script /etc/init.d/orbi-iotwall
# and its link /etc/rc.d/S99zzy-orbi-iotwall. The boot script only starts the
# background check, in the background, so it cannot hold up a boot; the check
# adds the rules once the IoT WiFi ports have joined the home bridge. The
# rules themselves always live in RAM.
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands first
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
SELF=$HERE/$(basename "$0")
RUN=${ORBI_IOT_RUN:-/tmp/orbi-iotwall}
TICK=${ORBI_IOT_TICK:-10}
LOOPS=${ORBI_IOT_LOOPS:-0}
ROOT=${ORBI_IOT_ROOT:-}
ETC=${ORBI_IOT_ETC:-/etc/orbi-iotwall}
INIT=${ORBI_IOT_INIT:-/etc/init.d/orbi-iotwall}
RCLINK=${ORBI_IOT_RCLINK:-/etc/rc.d/S99zzy-orbi-iotwall}
NET=$ROOT/sys/class/net
LAN=br-lan
CF=ORBI_IOT
CL=ORBI_IOT_LRN
CI=ORBI_IOT_IN
S4=orbi_iot_w4
S6=orbi_iot_w6
WIN=20
if iptables -w -S FORWARD >/dev/null 2>&1; then WF=-w; else WF=; fi

# fw 4|6 args: the IPv4 or the IPv6 filter table
fw() {
    _f=$1; shift
    # shellcheck disable=SC2086
    if [ "$_f" = 6 ]; then ip6tables $WF "$@"; else iptables $WF "$@"; fi
}

log() {
    echo "$(date '+%m-%d %H:%M:%S') $*" >> "$RUN/log"
    if [ "$(wc -c < "$RUN/log" 2>/dev/null || echo 0)" -gt 32768 ]; then
        tail -n 100 "$RUN/log" > "$RUN/log.new" && cat "$RUN/log.new" > "$RUN/log"
        rm -f "$RUN/log.new"
    fi
}

# a WiFi bridge port name: ath... or mld..., plain characters, no VLAN part
good_name() {
    case "$1" in
        ''|*[!A-Za-z0-9_-]*) return 1 ;;
        ath[0-9]*|mld[0-9]*) return 0 ;;
    esac
    return 1
}
# a wired LAN port name, for the self-test only
wired_name() {
    case "$1" in
        eth[0-9]) return 0 ;;
    esac
    return 1
}
lan_port() { [ "$(basename "$(readlink "$NET/$1/brport/bridge" 2>/dev/null)" 2>/dev/null)" = "$LAN" ]; }

# the wireless sections whose name starts with $1
secs() { uci show wireless 2>/dev/null | sed -n "s/^wireless\.\($1[A-Za-z0-9_]*\)=wifi-iface\$/\1/p"; }
# section -> its bridge port: the multi-link device if it has one, else the interface
port_of() {
    _m=$(uci -q get "wireless.$1.mld" 2>/dev/null)
    _i=$(uci -q -P /var/state get "wireless.$1.ifname" 2>/dev/null)
    _p=${_m:-$_i}
    good_name "$_p" && echo "$_p"
}
# the IoT ports: of the FhA1_* sections, in br-lan, and never a port that the
# main network (Fh0_*), the guest network (Fh1_*) or the backhaul (Bh_*) uses
detect() {
    _others=$(for s in $(secs Fh0_) $(secs Fh1_) $(secs Bh_); do port_of "$s"; done)
    for s in $(secs FhA1_); do
        p=$(port_of "$s") || continue
        [ -n "$p" ] || continue
        lan_port "$p" || continue
        echo "$_others" | grep -qx "$p" && continue
        echo "$p"
    done | sort -u
}
ports() {
    d=$(detect)
    if [ -n "$d" ]; then echo "$d"; else cat "$RUN/last" 2>/dev/null; fi
}
# the same, and remember what was detected (not used by "status", which writes nothing)
pick() {
    w0=$(ports)
    [ -z "$w0" ] || echo "$w0" > "$RUN/last"
    echo "$w0"
}

setname() { if [ "$1" = 6 ]; then echo "$S6"; else echo "$S4"; fi; }
nrules() { fw "$1" -S "$2" 2>/dev/null | grep -c "^-A $2 "; }
# the leading run of ORBI_ jumps of a stock list (ours and orbi-wan6's)
lead() {
    fw "$1" -S "$2" 2>/dev/null | awk 'NR == 1 && /^-P / { next } / -j ORBI_[A-Z0-9_]*$/ { print; next } { exit }'
}
# where our jumps go: right after leading jumps of other ORBI_ tools, which
# insist on being first (orbi-wan6 does)
pos() {
    fw "$1" -S "$2" 2>/dev/null | awk 'NR == 1 && /^-P / { next }
        / -j ORBI_[A-Z0-9_]*$/ && !/ -j ORBI_IOT/ { n++; next } { exit } END { print n + 1 }'
}

unjump() {
    fw "$1" -S "$2" 2>/dev/null | grep -- " -j $3\$" | while read -r a c rest; do
        [ "$a" = -A ] && [ "$c" = "$2" ] || continue
        set -f
        # shellcheck disable=SC2086
        fw "$1" -D "$2" $rest 2>/dev/null
        set +f
    done
}
remove_fam() {
    unjump "$1" FORWARD "$CF"; unjump "$1" FORWARD "$CL"; unjump "$1" INPUT "$CI"
    for ch in "$CF" "$CL" "$CI"; do
        fw "$1" -F "$ch" 2>/dev/null
        fw "$1" -X "$ch" 2>/dev/null
    done
    return 0
}
remove_all() {
    remove_fam 4; remove_fam 6
    ipset destroy "$S4" 2>/dev/null
    ipset destroy "$S6" 2>/dev/null
    return 0
}
left_over() {
    for f in 4 6; do
        fw "$f" -S FORWARD 2>/dev/null | grep -q -- " -j $CF\(_LRN\)\{0,1\}\$" && return 0
        fw "$f" -S INPUT 2>/dev/null | grep -q -- " -j $CI\$" && return 0
        for ch in "$CF" "$CL" "$CI"; do fw "$f" -S "$ch" >/dev/null 2>&1 && return 0; done
    done
    ipset list -n 2>/dev/null | grep -q -x -e "$S4" -e "$S6" && return 0
    return 1
}

# true when, for this family, the three chains are complete, the set exists and
# the jumps sit in the leading block of FORWARD and INPUT for exactly these ports
in_place() {
    f=$1; shift
    np=$#
    if [ "$f" = 6 ]; then nf=9; ni=7; nl=$((np + 1)); else nf=6; ni=8; nl=$((np + 2)); fi
    [ "$(nrules "$f" "$CF")" = "$nf" ] && [ "$(nrules "$f" "$CL")" = "$nl" ] && [ "$(nrules "$f" "$CI")" = "$ni" ] || return 1
    ipset list -n 2>/dev/null | grep -q -x "$(setname "$f")" || return 1
    LF=$(lead "$f" FORWARD); LI=$(lead "$f" INPUT)
    for p in "$@"; do
        [ "$(echo "$LF" | grep -c -- "--physdev-in $p --physdev-is-bridged -j $CF\$")" = 1 ] || return 1
        [ "$(echo "$LI" | grep -c -- "--physdev-in $p -j $CI\$")" = 1 ] || return 1
    done
    [ "$(echo "$LF" | grep -c -- "--physdev-is-bridged -j $CL\$")" = 1 ] || return 1
    # and no jump of ours anywhere else or for any other port
    [ "$(fw "$f" -S FORWARD 2>/dev/null | grep -c -- " -j $CF\$")" = "$np" ] &&
    [ "$(fw "$f" -S FORWARD 2>/dev/null | grep -c -- " -j $CL\$")" = 1 ] &&
    [ "$(fw "$f" -S INPUT 2>/dev/null | grep -c -- " -j $CI\$")" = "$np" ]
}

# The chains are filled completely before any jump points at them, and inside
# each chain the "leave it to stock" rules come before the drop, so no
# half-built state can block anything it should not. On any refusal by the
# firewall everything of this family is taken out again.
build() {
    f=$1; shift
    s=$(setname "$f")
    remove_fam "$f"
    if [ "$f" = 6 ]; then ipfam=inet6; else ipfam=inet; fi
    ipset create "$s" hash:ip,port family "$ipfam" timeout "$WIN" -exist 2>/dev/null || return 1
    fw "$f" -N "$CF" 2>/dev/null && fw "$f" -N "$CL" 2>/dev/null && fw "$f" -N "$CI" 2>/dev/null || { remove_fam "$f"; return 1; }
    ok=1
    for p in "$@"; do
        fw "$f" -A "$CL" -m physdev --physdev-in "$p" -j RETURN 2>/dev/null || ok=0
    done
    if [ "$f" = 6 ]; then
        fw 6 -A "$CL" -d ff00::/8 -j SET --add-set "$s" src,src --exist 2>/dev/null &&
        fw 6 -A "$CF" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -p ipv6-icmp --icmpv6-type 133 -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -p ipv6-icmp --icmpv6-type 134 -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -p ipv6-icmp --icmpv6-type 135 -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -p ipv6-icmp --icmpv6-type 136 -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -d ff00::/8 -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -p udp -m set --match-set "$s" dst,dst -j RETURN 2>/dev/null &&
        fw 6 -A "$CF" -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT drop6: " --log-level 6 2>/dev/null &&
        fw 6 -A "$CF" -j DROP 2>/dev/null &&
        fw 6 -A "$CI" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null &&
        fw 6 -A "$CI" -p ipv6-icmp -j RETURN 2>/dev/null &&
        fw 6 -A "$CI" -d ff00::/8 -j RETURN 2>/dev/null &&
        fw 6 -A "$CI" -p udp -m multiport --dports 53,123,547 -j RETURN 2>/dev/null &&
        fw 6 -A "$CI" -p tcp --dport 53 -j RETURN 2>/dev/null &&
        fw 6 -A "$CI" -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT rdrop6: " --log-level 6 2>/dev/null &&
        fw 6 -A "$CI" -j DROP 2>/dev/null || ok=0
    else
        fw 4 -A "$CL" -m addrtype --dst-type BROADCAST -j SET --add-set "$s" src,src --exist 2>/dev/null &&
        fw 4 -A "$CL" -m addrtype --dst-type MULTICAST -j SET --add-set "$s" src,src --exist 2>/dev/null &&
        fw 4 -A "$CF" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null &&
        fw 4 -A "$CF" -m addrtype --dst-type BROADCAST -j RETURN 2>/dev/null &&
        fw 4 -A "$CF" -m addrtype --dst-type MULTICAST -j RETURN 2>/dev/null &&
        fw 4 -A "$CF" -p udp -m set --match-set "$s" dst,dst -j RETURN 2>/dev/null &&
        fw 4 -A "$CF" -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT drop: " --log-level 6 2>/dev/null &&
        fw 4 -A "$CF" -j DROP 2>/dev/null &&
        fw 4 -A "$CI" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -m addrtype --dst-type BROADCAST -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -m addrtype --dst-type MULTICAST -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -p udp -m multiport --dports 53,67,123 -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -p tcp --dport 53 -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -p icmp -j RETURN 2>/dev/null &&
        fw 4 -A "$CI" -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT rdrop: " --log-level 6 2>/dev/null &&
        fw 4 -A "$CI" -j DROP 2>/dev/null || ok=0
    fi
    [ "$ok" = 1 ] || { remove_fam "$f"; return 1; }
    # the jumps: the harmless one first, the refusing ones last
    fw "$f" -I FORWARD "$(pos "$f" FORWARD)" -p udp -m physdev --physdev-is-bridged -j "$CL" 2>/dev/null || { remove_fam "$f"; return 1; }
    for p in "$@"; do
        fw "$f" -I FORWARD "$(pos "$f" FORWARD)" -m physdev --physdev-in "$p" --physdev-is-bridged -j "$CF" 2>/dev/null &&
        fw "$f" -I INPUT "$(pos "$f" INPUT)" -m physdev --physdev-in "$p" -j "$CI" 2>/dev/null || { remove_fam "$f"; return 1; }
    done
    return 0
}

running_pid() {
    p=$(cat "$RUN/pid" 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'orbi-iotwall.sh keep' || return 1
    echo "$p"
}

# a self-test in progress (its mark is not older than 90 s)
testing() {
    t=$(cat "$RUN/selftest" 2>/dev/null)
    case "$t" in ''|*[!0-9]*) return 1 ;; esac
    [ $(($(date +%s) - t)) -lt 90 ]
}

keep() {
    trap '' HUP
    SLP=""
    trap '[ -z "$SLP" ] || kill "$SLP" 2>/dev/null; log "background check ended"; exit 0' TERM INT
    log "background check started"
    k=0; bad=0
    while :; do
        if ! testing; then
            rm -f "$RUN/selftest"
            w=$(pick)
            if [ -n "$w" ]; then
                # shellcheck disable=SC2086
                now=$(echo $w | tr '\n' ' ')
                for fam in 4 6; do
                    # shellcheck disable=SC2086
                    if ! in_place "$fam" $w; then
                        # a self-test may have begun while this look was under way
                        testing && continue
                        if build "$fam" $w; then
                            bad=0
                            was=$(cat "$RUN/built$fam" 2>/dev/null)
                            echo "$now" > "$RUN/built$fam"
                            if [ -z "$was" ]; then
                                # the first time after a boot
                                log "IPv$fam rules added for $now"
                            elif [ "$was" != "$now" ]; then
                                log "the IoT ports are now $now: IPv$fam rules rebuilt"
                            else
                                # the same ports as before: somebody took the rules out or moved them
                                c=$(($(cat "$RUN/readded" 2>/dev/null || echo 0) + 1)); echo "$c" > "$RUN/readded"
                                log "IPv$fam rules were missing or moved: put back for $now(time $c)"
                            fi
                        else
                            bad=$((bad + 1))
                            # say it the first time and then every 15th, not at every look
                            [ $((bad % 15)) = 1 ] && log "IPv$fam rules are missing and could not be put back (try $bad)"
                        fi
                    elif [ ! -s "$RUN/built$fam" ]; then
                        echo "$now" > "$RUN/built$fam"
                    fi
                done
            fi
        fi
        k=$((k + 1))
        [ "$LOOPS" != 0 ] && [ "$k" -ge "$LOOPS" ] && break
        # the pause runs in the background so that "off" takes effect at once
        sleep "$TICK" &
        SLP=$!
        wait "$SLP"
        SLP=""
    done
}

# packets counted by rule number $3 of chain $2
pk() {
    fw "$1" -L "$2" -v -n -x 2>/dev/null | awk -v n="$3" 'NR == n + 2 { print $1 + 0; f = 1 } END { if (!f) print 0 }'
}
clients() {
    case "$1" in
        ath*) wlanconfig "$1" list sta 2>/dev/null | grep -c -E '^[0-9a-fA-F]{2}:' ;;
        *) echo "-" ;;
    esac
}
# what was refused lately, by protocol and port only (never an address)
logsum() {
    logread 2>/dev/null | awk '
        / ORBI_IOT r?drop6?: / {
            kind = ($0 ~ / ORBI_IOT rdrop/) ? "to the router" : "to main"
            pr = "other"; dp = "-"
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^PROTO=[A-Za-z0-9]+$/) pr = tolower(substr($i, 7))
                if ($i ~ /^DPT=[0-9]+$/) dp = substr($i, 5)
            }
            c[kind "|" pr " " dp]++; n[kind]++
        }
        END {
            split("to main,to the router", K, ",")
            for (q = 1; q <= 2; q++) {
                kind = K[q]; line = ""
                for (r = 1; r <= 8; r++) {
                    best = ""; bn = 0
                    for (x in c) { split(x, y, "|"); if (y[1] == kind && c[x] > bn) { bn = c[x]; best = x } }
                    if (best == "") break
                    split(best, y, "|"); line = line (line == "" ? "" : ", ") y[2] " x" bn; delete c[best]
                }
                printf "      %-14s %d logged%s\n", kind ":", n[kind] + 0, (line == "" ? "" : " (" line ")")
            }
        }'
}

at_boot() { [ -f "$ETC/orbi-iotwall.sh" ] && { [ -L "$RCLINK" ] || [ -e "$RCLINK" ]; }; }

show() {
    w=$(ports)
    if [ -n "$w" ]; then
        echo "   IoT ports:                $(for p in $w; do printf '%s (%s clients) ' "$p" "$(clients "$p")"; done)"
    else
        echo "   IoT ports:                none found (no FhA1_* network in $LAN)"
    fi
    allin=1
    for fam in 4 6; do
        # shellcheck disable=SC2086
        if [ -n "$w" ] && in_place "$fam" $w; then
            echo "   IPv$fam rules:               IN PLACE"
        else
            echo "   IPv$fam rules:               NOT in place"; allin=0
        fi
    done
    if running_pid >/dev/null; then
        echo "   background check:         running, has put the rules back $(cat "$RUN/readded" 2>/dev/null || echo 0) time(s)"
    else
        echo "   background check:         not running"
    fi
    if at_boot; then
        echo "   added at every boot:      yes (installed in $ETC)"
    else
        echo "   added at every boot:      no"
    fi
    if [ "$allin" = 1 ]; then
        echo "   packets since the rules went in (IPv4 / IPv6):"
        echo "      IoT -> home devices, refused:                 $(pk 4 "$CF" 6) / $(pk 6 "$CF" 9)"
        echo "      IoT -> home devices, replies let through:      $(pk 4 "$CF" 1) / $(pk 6 "$CF" 1)"
        echo "      IoT -> home devices, discovery answers let through: $(pk 4 "$CF" 4) / $(pk 6 "$CF" 7)"
        echo "      IoT -> the router itself, refused:             $(pk 4 "$CI" 8) / $(pk 6 "$CI" 7)"
        echo "   refused lately, by protocol and port (the log takes at most 10 lines a minute):"
        logsum
    fi
}

rundir() { mkdir -p "$RUN" 2>/dev/null && chmod 700 "$RUN" 2>/dev/null; }

case "${1:-status}" in
    keep)
        rundir
        keep
        ;;
    on)
        echo "==== orbi-iotwall v2: on ===="
        for t in iptables ip6tables ipset uci; do
            command -v "$t" >/dev/null 2>&1 || { echo "PROBLEM: no $t on this firmware. Nothing was changed."; exit 1; }
        done
        rundir || { echo "PROBLEM: cannot create $RUN. Nothing was changed."; exit 1; }
        if [ -z "$(detect)" ]; then
            echo "PROBLEM: no IoT port found (no FhA1_* wireless network whose port sits in $LAN). Nothing was changed."
            exit 1
        fi
        # the present state is read first; only then is a running check ended
        BEFORE=$(show)
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; fi
        rm -f "$RUN/pid" "$RUN/selftest"
        w=$(pick)
        echo "-- before"; echo "$BEFORE"
        # shellcheck disable=SC2086
        if build 4 $w && build 6 $w && in_place 4 $w && in_place 6 $w; then
            echo 0 > "$RUN/readded"
            # what the rules were built for, so that the check can tell a change
            # of ports from rules that somebody else removed
            # shellcheck disable=SC2086
            echo $w | tr '\n' ' ' > "$RUN/built4"; echo >> "$RUN/built4"; cat "$RUN/built4" > "$RUN/built6"
            sh "$SELF" keep </dev/null >/dev/null 2>&1 &
            echo $! > "$RUN/pid"
            sleep 1
            echo "-- after"; show
            echo "-- the rules as the firewall lists them (IPv4)"
            for ch in FORWARD INPUT; do fw 4 -S "$ch" 2>/dev/null | grep -- ' -j ORBI_IOT' | sed 's/^/   /'; done
            for ch in "$CF" "$CL" "$CI"; do fw 4 -S "$ch" 2>/dev/null | grep '^-A' | sed 's/^/   /'; done
            log "on: rules added for $(echo $w | tr '\n' ' ')"
            echo "RESULT: devices on the IoT WiFi network ($(echo $w | tr '\n' ' ' | sed 's/ $//')) can no longer open connections to devices on the main network or to the router's own pages. They still reach the internet, each other, and DNS, address hand-out and time on the router. The main network still reaches them, and answers to a discovery broadcast get through for $WIN s. $(at_boot && echo 'Installed: it is added again at every boot.' || echo 'RAM only: a reboot removes it.') Undo now: sh $SELF off"
        else
            remove_all
            echo "PROBLEM: the rules could not be added completely, so all of them were taken out again: the firewall is the stock one and the background check is not running."
            echo "RESULT: NOT in place."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    off)
        echo "==== orbi-iotwall v2: off ===="
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; echo "   background check ended"; else echo "   background check was not running"; fi
        rundir
        rm -f "$RUN/pid" "$RUN/selftest" "$RUN/built4" "$RUN/built6"
        remove_all
        if left_over; then
            echo "PROBLEM: something of ORBI_IOT is still listed; see: iptables -S | grep ORBI_IOT ; ip6tables -S | grep ORBI_IOT ; ipset list -n"
        else
            echo "RESULT: the rules are gone; the firewall is the stock one again. IoT devices and the main network reach each other freely."
        fi
        log "off"
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    selftest)
        echo "==== orbi-iotwall v2: selftest ===="
        tp=${2:-}
        secs_=${3:-20}
        case "$secs_" in ''|*[!0-9]*) secs_=20 ;; esac
        [ "$secs_" -lt 5 ] && secs_=5
        [ "$secs_" -gt 40 ] && secs_=40
        wired_name "$tp" && lan_port "$tp" || { echo "PROBLEM: \"$tp\" is not accepted: the self-test takes one wired home port (eth0 to eth9) that sits in $LAN. Nothing was changed."; exit 1; }
        w=$(ports)
        # shellcheck disable=SC2086
        if [ -z "$w" ] || ! in_place 4 $w; then
            echo "PROBLEM: the rules are not in place; run \"on\" first. Nothing was changed."
            exit 1
        fi
        rundir
        undo_test() {
            fw 4 -D FORWARD -m physdev --physdev-in "$tp" --physdev-is-bridged -j "$CF" 2>/dev/null
            rm -f "$RUN/selftest"
        }
        SLP=""
        trap '[ -z "$SLP" ] || kill "$SLP" 2>/dev/null; undo_test; exit 1' HUP INT TERM
        date +%s > "$RUN/selftest"
        # give a look of the background check that is under way time to finish;
        # the next one sees the mark and leaves the lists alone
        sleep 2
        # shellcheck disable=SC2086
        in_place 4 $w || { undo_test; echo "PROBLEM: the rules changed just now; try again in a moment. Nothing was changed."; exit 1; }
        b=$(pk 4 "$CF" 6)
        if fw 4 -I FORWARD "$(pos 4 FORWARD)" -m physdev --physdev-in "$tp" --physdev-is-bridged -j "$CF" 2>/dev/null; then
            echo ">>> for $secs_ s the wired port $tp is treated like an IoT port: a computer on it cannot open new connections to other home devices. The router and the internet stay reachable."
            # the pause runs in the background so that an interruption undoes the test at once
            sleep "$secs_" &
            SLP=$!
            wait "$SLP"
            SLP=""
            undo_test
            a=$(pk 4 "$CF" 6)
            if fw 4 -S FORWARD 2>/dev/null | grep -q -- "--physdev-in $tp "; then
                echo "PROBLEM: the test rule for $tp is still listed; remove everything with: sh $SELF off"
            else
                echo "RESULT: test rule removed again. Refused during the test: $((a - b)) packet(s)."
            fi
        else
            undo_test
            echo "PROBLEM: the test rule could not be added. Nothing was changed."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    boot)
        # run by the boot script: start the background check only. It adds the
        # rules once the IoT WiFi ports have joined the home bridge.
        for t in iptables ip6tables ipset uci; do
            command -v "$t" >/dev/null 2>&1 || exit 1
        done
        rundir || exit 1
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; fi
        rm -f "$RUN/pid" "$RUN/selftest" "$RUN/built4" "$RUN/built6" "$RUN/last"
        echo 0 > "$RUN/readded"
        log "boot: the rules follow as soon as the IoT WiFi ports are in $LAN"
        sh "$SELF" keep </dev/null >/dev/null 2>&1 &
        echo $! > "$RUN/pid"
        ;;
    install)
        echo "==== orbi-iotwall v2: install ===="
        for t in iptables ip6tables ipset uci; do
            command -v "$t" >/dev/null 2>&1 || { echo "PROBLEM: no $t on this firmware. Nothing was changed."; exit 1; }
        done
        mkdir -p "$ETC" 2>/dev/null || { echo "PROBLEM: cannot create $ETC. Nothing was changed."; exit 1; }
        if [ "$HERE" != "$ETC" ]; then
            cp "$SELF" "$ETC/orbi-iotwall.sh" || { echo "PROBLEM: copy to $ETC failed. Nothing else was changed."; exit 1; }
        fi
        chmod 755 "$ETC/orbi-iotwall.sh"
        cat > "$INIT" <<'EOT'
#!/bin/sh /etc/rc.common
# orbi-iotwall: keep the devices of the IoT WiFi network from opening
# connections to the rest of the home network and to the router's own pages,
# see /etc/orbi-iotwall/orbi-iotwall.sh. RAM-only firewall rules.
# Remove with: sh /etc/orbi-iotwall/orbi-iotwall.sh uninstall
START=99
STOP=10

boot() {
    start
}

start() {
    [ -f /etc/orbi-iotwall/orbi-iotwall.sh ] || return 0
    sh /etc/orbi-iotwall/orbi-iotwall.sh boot >/dev/null 2>&1 </dev/null &
}

stop() {
    [ -f /etc/orbi-iotwall/orbi-iotwall.sh ] || return 0
    sh /etc/orbi-iotwall/orbi-iotwall.sh off >/dev/null 2>&1
}
EOT
        chmod 755 "$INIT"
        ln -sf ../init.d/orbi-iotwall "$RCLINK"
        if [ ! -s "$INIT" ] || [ ! -L "$RCLINK" ]; then
            echo "PROBLEM: the boot script or its link could not be written; see: ls -l $INIT $RCLINK"
            exit 1
        fi
        ls -l "$ETC" "$INIT" "$RCLINK" 2>&1 | sed 's/^/   /'
        echo "RESULT: installed. From the next boot on the rules are added by themselves, as soon as the IoT WiFi network is up. The rules in place right now were not touched. Remove: sh $ETC/orbi-iotwall.sh uninstall"
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    uninstall)
        echo "==== orbi-iotwall v2: uninstall ===="
        rm -f "$RCLINK" "$INIT" "$ETC/orbi-iotwall.sh"
        rmdir "$ETC" 2>/dev/null
        if [ -e "$INIT" ] || [ -L "$RCLINK" ] || [ -e "$RCLINK" ] || [ -e "$ETC/orbi-iotwall.sh" ]; then
            echo "PROBLEM: something could not be removed; see: ls -l $ETC $INIT $RCLINK"
        else
            echo "RESULT: no longer added at boot. Rules that are in place now stay until a reboot; to take them out at once, run \"off\" before \"uninstall\", or from another copy of this script."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    status)
        echo "==== orbi-iotwall v2 status ===="
        show
        echo "-- last lines of the log"
        tail -n 12 "$RUN/log" 2>/dev/null | sed 's/^/   /'
        echo "==== DONE ===="
        ;;
    *)
        echo "usage: sh $0 status|on|off|selftest eth0|install|uninstall"
        ;;
esac
