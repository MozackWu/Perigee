#!/bin/sh
# orbi-armor v2 - look at, stop or start the NETGEAR Armor (Bitdefender) service.
#
#   sh /tmp/orbi-armor.sh            show its state (read-only)
#   sh /tmp/orbi-armor.sh stop       stop it now; it comes back at the next reboot
#   sh /tmp/orbi-armor.sh start      start it again now
#   sh /tmp/orbi-armor.sh disable    stop it and keep it off across reboots
#   sh /tmp/orbi-armor.sh enable     undo "disable" and start it
#
# Every change goes through the firmware's own "ssvc" tool, the path the
# firmware itself uses. "stop" and "start" write nothing to permanent storage.
# After a stop the script checks that the service's programs are gone and that
# no rule is left in its firewall chains; if anything is off it starts the
# service again and says so.
#
# Fast path: while the acceleration engine's Armor flag is 1 it only hands a
# connection to the hardware once Armor has marked it. The stock tool leaves
# the flag at 1 when the service stops, so nothing would be marked any more.
# With the service stopped this script writes 0 to the flag (the value stock
# uses when protection is off; RAM only) and shows the engine's counters
# before and after. "start" puts the flag back to what stock would set.
#
# Output holds states, counts, chain names and rule targets: no addresses.
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands and a stand-in /proc
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
PROC=${ORBI_TEST_PROC:-/proc}
ECM=${ORBI_TEST_ECM:-/sys/kernel/debug/ecm}
FLAG=$PROC/sys/net/ecm/armor_status
SVC=armor-bd
CHAINS="BD_FILTER BD_INPUT BD_OUTPUT GUSTER WHITELIST IGNORED_DEVICES"

cstate() { lxc-info -n "$SVC" -s 2>/dev/null | awk '{ print $2; exit }'; }

# "count megabytes" of the service's programs
procs() {
    cat "$PROC"/[0-9]*/stat 2>/dev/null | awk '
        {
            p = index($0, "("); q = 0
            for (i = length($0); i > 0; i--) if (substr($0, i, 1) == ")") { q = i; break }
            if (!p || !q) next
            name = substr($0, p + 1, q - p - 1); split(substr($0, q + 2), f, " ")
            if (f[22] > 0 && name ~ /^(bd|guster|boxbdnc|dal_ash)/) { c++; kb += f[22] * 4 }
        }
        END { printf "%d %.0f\n", c, kb / 1024 }'
}

# line 1: "rules-inside jumps-into"; line 2: a description
hooks() {
    for t in filter mangle nat raw; do "$1" -t "$t" -S 2>/dev/null; done | awk -v list="$CHAINS" '
        BEGIN { n = split(list, a, " "); for (i = 1; i <= n; i++) mine[a[i]] = 1 }
        $1 == "-A" {
            t = ""; for (k = 3; k < NF; k++) if ($k == "-j" || $k == "-g") t = $(k + 1)
            if ($2 in mine) { r++; per[$2]++; if (t != "") tg[t]++ }
            else if (t in mine) j++
        }
        END {
            printf "%d %d\n", r, j
            s = ""; for (i = 1; i <= n; i++) if (a[i] in per) s = s " " a[i] "=" per[a[i]]
            u = ""; for (c in tg) u = u " " c "=" tg[c]
            printf "%d rules inside its chains [%s ], %d jumps into them, rule targets [%s ]\n", r, s, j, u
        }'
}

simple() {
    v=$(d2 -s "$1" 2>/dev/null | head -n 1)
    case "$v" in ''|*[!A-Za-z0-9_.-]*) v="(no simple value)" ;; esac
    echo "$v"
}

gwcheck() {
    g=$(ip -4 route show default 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "via") { print $(i + 1); exit } }')
    if [ -z "$g" ]; then echo skipped; return; fi
    if ping -c 2 -W 2 "$g" >/dev/null 2>&1; then echo ok; else echo failed; fi
}

# one line: connections the engine tracks and how many it handed to the hardware
ecm() {
    if [ ! -d "$ECM" ]; then echo "counters not available"; return; fi
    t=$(cat "$ECM/ecm_db/connection_count" 2>/dev/null)
    a=""; sum=0
    for d in ppe_ipv4 sfe_ipv4 nss_ipv4 ppe_ipv6 sfe_ipv6 nss_ipv6; do
        f=$ECM/ecm_$d/accelerated_count
        [ -r "$f" ] || continue
        v=$(cat "$f" 2>/dev/null); case "$v" in ''|*[!0-9]*) continue ;; esac
        a="$a $d=$v"; sum=$((sum + v))
    done
    echo "tracked ${t:-?}, accelerated $sum [$a ]"
}

# with the service stopped, a flag left at 1 keeps new connections off the hardware
flag_off() {
    [ "$FL" = 1 ] || return 0
    echo "-- fast-path flag is 1 although Armor is stopped: writing 0 (RAM only)"
    echo "   before:  $(ecm)"
    echo 0 > "$FLAG" 2>/dev/null
    FL=$(cat "$FLAG" 2>/dev/null)
    echo "   flag is now: ${FL:-unreadable}"
    sleep 15
    echo "   15 s later: $(ecm)"
    [ "$FL" = 0 ]
}

# prints the state and leaves CS PC H4 H6 FL set
show() {
    CS=$(cstate); CS=${CS:-unknown}
    set -- $(procs); PC=${1:-0}; PM=${2:-0}
    O4=$(hooks iptables); O6=$(hooks ip6tables)
    H4=$(printf '%s\n' "$O4" | awk 'NR == 1 { print $1 + 0 }'); H4=${H4:-0}
    H6=$(printf '%s\n' "$O6" | awk 'NR == 1 { print $1 + 0 }'); H6=${H6:-0}
    M=$(monit summary 2>/dev/null | grep "seal-service-$SVC")
    if [ -n "$M" ]; then
        ESC=$(printf '\033')
        MW=$(printf '%s\n' "$M" | head -n 1 | sed "s/${ESC}\[[0-9;]*m//g; s/.*seal-service-$SVC//" | tr -c 'A-Za-z0-9\n' ' ' | tr -s ' ' | sed 's/^ //; s/ $//' | cut -c1-40)
        MS="listed (${MW:-no state text})"
    else
        MS="not listed"
    fi
    echo "   container:              $CS"
    echo "   its programs:           $PC running, about $PM MB"
    echo "   supervisor (monit):     $MS"
    echo "   will start at boot:     $(monit_gen.lua is_enabled "$SVC" 2>/dev/null | grep -oE 'not enabled|enabled' | head -n 1 | sed 's/^not enabled$/no/; s/^enabled$/yes/')"
    echo "   service flag:           $(simple 'armorcfg[0].BDService')"
    echo "   protection active:      $(simple 'armorstatus.protectionStatus')"
    FL=$(cat "$FLAG" 2>/dev/null); FL=${FL:-none}
    echo "   fast-path flag (ecm):   armor=$FL circle=$(cat "$PROC/sys/net/ecm/circle_status" 2>/dev/null || echo none)"
    echo "   fast path now:          $(ecm)"
    echo "   firewall IPv4:          $(printf '%s\n' "$O4" | sed -n 2p)"
    echo "   firewall IPv6:          $(printf '%s\n' "$O6" | sed -n 2p)"
}

run_ssvc() {
    echo "-- running: ssvc $*"
    OUT=$(ssvc "$@" 2>&1); RC=$?
    printf '%s\n' "$OUT" | grep . | tail -n 5 | cut -c1-140 | sed 's/^/      /'
    echo "   exit code: $RC"
}

# 0 = stopped cleanly (or was not running), 1 = put back
do_stop() {
    echo "-- before"; show
    if [ "$CS" != RUNNING ] && [ "$PC" = 0 ]; then
        echo "   the service is not running; nothing to stop."
        flag_off
        return 0
    fi
    B_GW=$(gwcheck); echo "   router to its gateway:  $B_GW"
    echo "   (stopping can take up to 90 s)"
    run_ssvc stop "$SVC" sync 90
    i=0
    while [ $i -lt 20 ]; do
        set -- $(procs); [ "${1:-0}" = 0 ] && break
        sleep 1; i=$((i + 1))
    done
    echo "-- after"; show
    A_GW=$(gwcheck); echo "   router to its gateway:  $A_GW"
    why=""
    [ "$CS" = RUNNING ] && why="the container is still running"
    [ "$PC" != 0 ] && why="${why:+$why; }$PC of its programs are still running"
    [ $((H4 + H6)) != 0 ] && why="${why:+$why; }$((H4 + H6)) rules were left in its firewall chains"
    [ "$B_GW" = ok ] && [ "$A_GW" = failed ] && why="${why:+$why; }the router lost its path to the gateway"
    if [ -z "$why" ]; then
        flag_off
        return 0
    fi
    echo "PROBLEM: $why"
    run_ssvc start "$SVC" sync 120
    flag_stock
    echo "-- after putting it back"; show
    return 1
}

# after a start: the value stock would have set
flag_stock() {
    if [ "$(simple 'armorstatus.protectionStatus')" = true ] && [ "$(cat "$FLAG" 2>/dev/null)" = 0 ]; then
        echo 1 > "$FLAG" 2>/dev/null
        echo "   fast-path flag put back to 1 (protection is active)"
    fi
}

echo "==== orbi-armor v2: ${1:-status} ===="
case "${1:-status}" in
    status)
        show
        ;;
    stop)
        if do_stop; then
            echo "RESULT: Armor is stopped, its firewall chains are empty and the fast-path flag reads ${FL}. It returns at the next reboot. Undo now: sh /tmp/orbi-armor.sh start"
        else
            echo "RESULT: NOT stopped. The service was started again. Paste this whole output."
        fi
        ;;
    start)
        run_ssvc start "$SVC" sync 120
        flag_stock
        echo "-- after"; show
        echo "RESULT: start requested; the container should read RUNNING above."
        ;;
    disable)
        if do_stop; then
            run_ssvc disable "$SVC"
            echo "-- after"; show
            echo "RESULT: Armor is stopped and marked as disabled; see 'will start at boot' above. Undo: sh /tmp/orbi-armor.sh enable"
        else
            echo "RESULT: NOT disabled. The service was started again. Paste this whole output."
        fi
        ;;
    enable)
        run_ssvc start "$SVC" sync 120
        flag_stock
        echo "-- after"; show
        echo "RESULT: enable and start requested; see 'will start at boot' above."
        ;;
    *)
        echo "usage: sh $0 [status|stop|start|disable|enable]"
        ;;
esac
echo "==== DONE at $(date +%H:%M:%S) ===="
