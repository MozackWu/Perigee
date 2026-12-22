#!/bin/bash
# Local test of tools/router/orbi-traffic.sh with stand-in conntrack and ip, a
# made-up /sys and /proc and a clock file. No network, no sudo.
#   bash tools/wsl-test-traffic.sh
#   VARIANTS=1 ... also runs deliberately broken copies (each must fail the test)
#   ONLY=dash | router-busybox     SHOW=1 prints the failing section's files
# The connection lines below follow what the router printed
# (addresses made up): name padded to 8, protocol number, seconds left, state
# for tcp only, [UNREPLIED] between the two halves, [ASSURED] after them;
# "unknown  2" (IGMP) has no ports; icmp has type= code= id= in place of ports.
# Two forms were NOT seen on the router and are here as odd input only: a
# FAILED neighbour line and the 0.0.0.0 -> 255.255.255.255 line.
P=${P:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
SRC=${TRAF_SCRIPT:-$P/tools/router/orbi-traffic.sh}
W=$(mktemp -d /tmp/traftest.XXXXXX) || exit 1
case "$W" in /tmp/traftest.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'pkill -f "$W/s/orbi-traffic.sh" 2>/dev/null; rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); [ -n "${QUIET:-}" ] || { echo "FAIL [$CASE] $1"; [ -z "${SHOW:-}" ] || { echo "--- cur"; cat "$W/run/cur" 2>/dev/null; echo "--- last output"; printf '%s\n' "$O"; }; }; fi; }
bail() { [ -n "${QUIET:-}" ] && [ "$FAIL" -gt 0 ]; }

mkdir -p "$W/bin" "$W/s"
mk() { sed "s|@W@|$W|g" > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
mk conntrack <<'S'
#!/bin/sh
echo "conntrack $*" >> @W@/calls
[ -e @W@/ctfail ] && exit 1
case "$*" in
  "-L") cat @W@/ct4; echo "conntrack v1.4.8 (conntrack-tools): $(wc -l < @W@/ct4) flow entries have been shown." >&2 ;;
  "-L -f ipv6") cat @W@/ct6; echo "conntrack v1.4.8 (conntrack-tools): $(wc -l < @W@/ct6) flow entries have been shown." >&2 ;;
  *) exit 2 ;;
esac
S
mk ip <<'S'
#!/bin/sh
echo "ip $*" >> @W@/calls
case "$*" in
  "-4 addr show") cat @W@/ip4addr ;;
  "-6 addr show") cat @W@/ip6addr ;;
  "-4 addr show dev "*) awk -v d="$5:" '/^[0-9]+: / { on = ($2 == d) } on' @W@/ip4addr ;;
  "-4 neigh show") cat @W@/neigh4 ;;
  "-6 neigh show") cat @W@/neigh6 ;;
  "-4 route show default") echo "default via 192.168.50.1 dev eth5" ;;
  *) exit 2 ;;
esac
S

MA=02:00:00:00:00:0a; MB=02:00:00:00:00:0b; MC=02:00:00:00:00:0c; MG=02:00:00:00:00:0d
T0=1798000200          # 2026-12-23 04:30:00 with TZ=UTC0
DAY2=1798070400        # 2026-12-24 00:00:00
NEWYEAR=1798761600     # 2027-01-01 00:00:00
home() {
    cat > "$W/ip4addr" <<'E'
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN group default qlen 1000
    inet 127.0.0.1/8 scope host lo
       valid_lft forever preferred_lft forever
9: eth5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    inet 192.168.50.2/24 brd 192.168.50.255 scope global eth5
       valid_lft forever preferred_lft forever
26: br-lan: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    inet 10.0.0.1/24 brd 10.0.0.255 scope global br-lan
       valid_lft forever preferred_lft forever
49: br-guest: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    inet 192.168.2.1/24 brd 192.168.2.255 scope global br-guest
       valid_lft forever preferred_lft forever
E
    cat > "$W/ip6addr" <<'E'
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 state UNKNOWN qlen 1000
    inet6 ::1/128 scope host
9: eth5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 state UP qlen 1000
    inet6 fe80::50:2/64 scope link
26: br-lan: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 state UP qlen 1000
    inet6 2001:db8:1::1/64 scope global noprefixroute
    inet6 fe80::1/64 scope link
E
    cat > "$W/neigh4" <<E
10.0.0.11 dev br-lan lladdr $MA REACHABLE
10.0.0.12 dev br-lan lladdr $MB REACHABLE
10.0.0.13 dev br-lan lladdr $MC REACHABLE
192.168.2.20 dev br-guest lladdr $MG REACHABLE
192.168.50.1 dev eth5 lladdr 02:00:00:00:50:01 REACHABLE
10.0.0.99 dev br-lan  FAILED
E
    cat > "$W/neigh6" <<E
fe80::a dev br-lan lladdr $MA STALE
2001:db8:1::a dev br-lan lladdr $MA STALE
fe80::50:1 dev eth5 lladdr 02:00:00:00:50:01 STALE
E
}
portc() { echo "$1" > "$W/root/sys/class/net/eth5/statistics/rx_bytes"; echo "$2" > "$W/root/sys/class/net/eth5/statistics/tx_bytes"; }
# a connection towards the internet (the reply comes back to the router's internet address)
o_tcp() { echo "tcp      6 7439 ESTABLISHED src=$1 dst=$3 sport=$2 dport=$4 packets=9 bytes=$5 src=$3 dst=192.168.50.2 sport=$4 dport=$2 packets=9 bytes=$6 [ASSURED] mark=0 use=1"; }
o_udp() { echo "udp      17 90 src=$1 dst=$3 sport=$2 dport=$4 packets=12 bytes=$5 src=$3 dst=192.168.50.2 sport=$4 dport=$2 packets=13 bytes=$6 [ASSURED] mark=0 use=1"; }
# a connection that is not translated
l_tcp() { echo "tcp      6 7439 ESTABLISHED src=$1 dst=$3 sport=$2 dport=$4 packets=9 bytes=$5 src=$3 dst=$1 sport=$4 dport=$2 packets=9 bytes=$6 [ASSURED] mark=0 use=1"; }
l_udp() { echo "udp      17 90 src=$1 dst=$3 sport=$2 dport=$4 packets=12 bytes=$5 src=$3 dst=$1 sport=$4 dport=$2 packets=13 bytes=$6 [ASSURED] mark=0 use=1"; }
a6() { echo "tcp      6 7439 ESTABLISHED src=2001:db8:1::a dst=2001:db8:ffff::1 sport=50040 dport=443 packets=9 bytes=$1 src=2001:db8:ffff::1 dst=2001:db8:1::a sport=443 dport=50040 packets=9 bytes=$2 [ASSURED] mark=0 use=1"; }
# the two tables, from A1 B1 G1 U1 A6 (each "sent received", empty = no such connection), REST and MANY
table() {
    {
        echo "tcp      6 115 TIME_WAIT src=127.0.0.1 dst=127.0.0.1 sport=46636 dport=9000 packets=7 bytes=1128 src=127.0.0.1 dst=127.0.0.1 sport=9000 dport=46636 packets=7 bytes=62576 [ASSURED] mark=0 use=1"
        [ -z "$A1" ] || o_tcp 10.0.0.11 50000 203.0.113.5 443 $A1
        [ -z "$B1" ] || o_tcp 10.0.0.12 50001 203.0.113.6 443 $B1
        [ -z "$G1" ] || o_udp 192.168.2.20 50030 203.0.113.10 443 $G1
        [ -z "$U1" ] || o_tcp 10.0.0.77 50020 203.0.113.8 443 $U1
        if [ -n "$MANY" ]; then for i in 1 2 3 4 5; do o_tcp 10.0.0.11 5100$i 203.0.113.10$i 443 10 20; done; fi
        if [ -n "$REST" ]; then
            l_tcp 10.0.0.11 50002 10.0.0.12 445 300 500
            l_udp 10.0.0.11 40000 10.0.0.1 53 80 120
            echo "tcp      6 7439 ESTABLISHED src=10.0.0.11 dst=192.168.50.2 sport=50003 dport=80 packets=9 bytes=40 src=192.168.50.2 dst=10.0.0.11 sport=80 dport=50003 packets=9 bytes=60 [ASSURED] mark=0 use=1"
            echo "udp      17 28 src=10.0.0.12 dst=224.0.0.251 sport=5353 dport=5353 packets=13 bytes=200 [UNREPLIED] src=224.0.0.251 dst=10.0.0.12 sport=5353 dport=5353 packets=0 bytes=0 mark=0 use=2"
            echo "unknown  2 525 src=10.0.0.13 dst=224.0.0.22 packets=2 bytes=64 [UNREPLIED] src=224.0.0.22 dst=10.0.0.13 packets=0 bytes=0 mark=0 use=1"
            echo "udp      17 20 src=192.168.50.2 dst=203.0.113.53 sport=41000 dport=53 packets=1 bytes=90 src=203.0.113.53 dst=192.168.50.2 sport=53 dport=41000 packets=1 bytes=150 mark=0 use=1"
            echo "tcp      6 7439 ESTABLISHED src=198.51.100.9 dst=192.168.50.2 sport=40000 dport=8080 packets=9 bytes=600 src=10.0.0.13 dst=198.51.100.9 sport=80 dport=40000 packets=9 bytes=4000 [ASSURED] mark=0 use=1"
            echo "tcp      6 100 SYN_SENT src=10.0.0.13 dst=203.0.113.77 sport=50010 dport=23 packets=1 bytes=60 [UNREPLIED] src=203.0.113.77 dst=192.168.50.2 sport=23 dport=50010 packets=0 bytes=0 mark=0 use=1"
            echo "icmp     1 29 src=10.0.0.11 dst=203.0.113.9 type=8 code=0 id=7 packets=2 bytes=168 src=203.0.113.9 dst=192.168.50.2 type=0 code=0 id=7 packets=2 bytes=168 mark=0 use=1"
            echo "icmp     1 29 src=10.0.0.11 dst=203.0.113.9 type=8 code=0 id=8 packets=1 bytes=84 src=203.0.113.9 dst=192.168.50.2 type=0 code=0 id=8 packets=1 bytes=84 mark=0 use=1"
            echo "icmp     1 29 src=10.0.0.1 dst=10.0.0.11 type=8 code=0 id=9 packets=1 bytes=84 src=10.0.0.11 dst=10.0.0.1 type=0 code=0 id=9 packets=1 bytes=84 mark=0 use=1"
            echo "udp      17 20 src=0.0.0.0 dst=255.255.255.255 sport=68 dport=67 packets=1 bytes=328 [UNREPLIED] src=255.255.255.255 dst=0.0.0.0 sport=67 dport=68 packets=0 bytes=0 mark=0 use=1"
            echo "conntrack: a line that is no connection"
            echo "tcp      6 100 ESTABLISHED src=10.0.0.11 dst=203.0.113.5 sport=50000 dpo"
        fi
    } > "$W/ct4.new"; mv "$W/ct4.new" "$W/ct4"
    {
        [ -z "$A6" ] || a6 $A6
        [ -z "$REST" ] || echo "udp      17 28 src=fe80::a dst=ff02::fb sport=5353 dport=5353 packets=13 bytes=100 [UNREPLIED] src=ff02::fb dst=fe80::a sport=5353 dport=5353 packets=0 bytes=0 mark=0 use=1"
    } > "$W/ct6.new"; mv "$W/ct6.new" "$W/ct6"
}
reset() {
    pkill -f "$W/s/orbi-traffic.sh" 2>/dev/null; pkill -f "$W/etc/orbi-traffic/orbi-traffic.sh" 2>/dev/null; sleep 0.2
    rm -rf "${W:?}/run" "${W:?}/root" "${W:?}/etc"
    rm -f "${W:?}/calls" "${W:?}/ctfail" "${W:?}/ct4" "${W:?}/ct6" "${W:?}/names.xml" "${W:?}/devices.cfg" "${W:?}/leases"; rm -rf "${W:?}/page"
    mkdir -p "$W/root/sys/class/net/eth5/statistics" "$W/root/proc/sys/net/netfilter"
    echo 1 > "$W/root/proc/sys/net/netfilter/nf_conntrack_acct"
    portc 1000000000 500000000
    home
    A1=""; B1=""; G1=""; U1=""; A6=""; REST=""; MANY=""; O=""
    echo "$T0" > "$W/clock"; : > "$W/calls"
    table
}
tf() { ORBI_TEST_BIN="$W/bin:$UTIL" ORBI_TRAF_RUN="$W/run" ORBI_TRAF_ETC="$W/etc/orbi-traffic" ORBI_TRAF_RCLINK="$W/etc/rc.d/S99zzy-orbi-traffic" \
       ORBI_TRAF_INIT="$W/etc/init.d/orbi-traffic" ORBI_TRAF_SAVE="${SAVE:-120}" \
       ORBI_TRAF_PAGE="${ORBI_TRAF_PAGE:-$W/page/traffic_meter.htm}" ORBI_TRAF_NAMES="$W/names.xml" ORBI_TRAF_DEVLIST="$W/devices.cfg" ORBI_TRAF_LEASES="$W/leases" ORBI_TRAF_PUB="${PUB:-12}" \
       ORBI_TRAF_ROOT="$W/root" ORBI_TRAF_CLOCK="$W/clock" ORBI_TRAF_TICK="${TICK:-1}" ORBI_TRAF_LOOPS="${LOOPS:-0}" ORBI_TRAF_HCAP="${HC:-3000}" \
       TZ=UTC0 $RUN "${COPY:-$W/s/orbi-traffic.sh}" "$@" 2>&1; }
look() { echo "$1" > "$W/clock"; table; tf cycle >/dev/null; }      # one look at the given time
row() { awk -v m="$1" '$1 == m' "$2" 2>/dev/null; }
cur() { row "$1" "$W/run/cur"; }
has() { printf '%s\n' "$O" | grep -q -- "$1"; }
keeps() { ps -eo pid=,ppid=,args= | awk -v a="$W/" -v b="/orbi-traffic.sh" -v c=keep 'index($0, a) && index($0, b " " c) { p[$1] = $2 } END { n = 0; for (k in p) if (!(p[k] in p)) n++; print n }'; }
waitfor() { for _i in $(seq 1 120); do eval "$1" && return 0; sleep 0.25; done; return 1; }
nlooks() { grep -c '^conntrack -L -f ipv6' "$W/calls"; }
noaddr() { ! grep -rqE '203\.0\.113|198\.51\.100|2001:db8:ffff' "$1"; }
noaddr_out() { ! printf '%s\n' "$O" | grep -qE '203\.0\.113|198\.51\.100|2001:db8:ffff'; }
D="$W/run/data"
# after the first look and one look 5 s later with everything in it
filled() {
    reset; A1="1000000 50000000"; look $T0
    A1="1004000 52000000"; B1="700 9000"; G1="50 60"; U1="100 200"; A6="1000 3000"; REST=1; portc 1002100000 500012000
    look $((T0 + 5))
}

suite() {
    CASE="status before anything ($SH)"; reset; O=$(tf status)
    ok "says not running and creates nothing" 'has "collector: *not running" && has "started at every boot: no" && [ ! -e "$W/run" ]'
    CASE="wrong word ($SH)"; O=$(tf frobnicate)
    ok "usage, nothing created" 'has "^usage: sh .* status|start|stop|report \[hour|full\]|install|uninstall$" && [ ! -e "$W/run" ]'

    CASE="the first look ($SH)"; reset; A1="1000000 50000000"; look $T0
    ok "what the connections carried before is not counted" '[ ! -s "$W/run/cur" ] && [ "$(grep -c . "$W/run/flows")" = 2 ]'
    ok "the working files are private" '[ "$(stat -c %a "$W/run")" = 700 ] && [ "$(stat -c %a "$D")" = 700 ]'
    bail && return

    CASE="one look later ($SH)"; filled
    ok "a device's growth, ping and IPv6 are its internet traffic; home, router and multicast traffic is local" '[ "$(cur $MA)" = "$MA 5252 2003252 604 764 3" ]'
    ok "a new connection counts from zero; home-to-home counts on both sides" '[ "$(cur $MB)" = "$MB 700 9000 700 300 1" ]'
    ok "a connection that came in from outside: its bytes are the device's down and up" '[ "$(cur $MC)" = "$MC 4060 600 64 0 1" ]'
    ok "a guest-network device is counted" '[ "$(cur $MG)" = "$MG 50 60 0 0 1" ]'
    ok "the router's own traffic has its own row" '[ "$(cur router)" = "router 90 150 0 0 1" ]'
    ok "a home address without a known device is not dropped" '[ "$(cur unknown)" = "unknown 100 200 0 0 1" ] && grep -q "unknown_src=1" "$W/run/last"'
    ok "the internet port's own counters are kept beside it" '[ "$(cur _port)" = "_port 12000 2100000 0 0 0" ] && [ "$(cur _un)" = "_un 328 0 0 0 0" ]'
    ok "risky port and inbound connection are noted" 'grep -qx "$MC R 23 1" "$W/run/ports" && grep -qx "$MC I 80 1" "$W/run/ports" && [ "$(grep -c . "$W/run/ports")" = 2 ]'
    ok "outside addresses are counted per device (in RAM)" '[ "$(grep -c "^$MA " "$W/run/hosts")" = 2 ] && [ "$(grep -c "^$MC " "$W/run/hosts")" = 1 ]'
    ok "the device list has the four devices with a home IPv4 address" '[ "$(grep -c . "$W/run/devs")" = 4 ] && [ "$(row $MA "$W/run/devs")" = "$MA $((T0 + 5)) $((T0 + 5)) 10.0.0.11" ] && cmp -s "$W/run/devs" "$D/devices"'
    bail && return
    cp "$W/run/cur" "$W/cur.was"; look $((T0 + 10))
    ok "a look with no change adds nothing" 'cmp -s "$W/run/cur" "$W/cur.was"'

    CASE="report ($SH)"; O=$(tf report)
    ok "per device, largest first, hardware addresses cut short" 'has "device \.\.00:0a  *1\.9 MB  *5 KB" && ! has "02:00:00:00:00" && has "(the router itself)" && has "(no device known)"'
    ok "no outside address in it, the port check and the unattributable rest are shown" 'noaddr_out && has "95\.8 % accounted to devices" && has "not attributable  *328 B"'
    O=$(tf report full); ok "full shows the address and the home IP" 'has "$MA 10\.0\.0\.11"'
    O=$(tf report hour); ok "hour says so" 'has "the hour now running"'
    O=$(tf status); ok "status sums the hour" 'has "this hour so far: *internet down 1\.9 MB, up 10 KB" && has "95\.8 % of it is accounted" && has "devices seen so far: *4"'
    bail && return

    CASE="connections ending and coming back ($SH)"
    A1=""; B1="900 19000"; look $((T0 + 15))
    ok "a connection that is gone adds nothing; another one grows" '[ "$(cur $MA)" = "$MA 5252 2003252 604 764 3" ] && [ "$(cur $MB)" = "$MB 900 19000 700 300 1" ]'
    B1="100 100"; look $((T0 + 20))
    ok "the same ports with smaller counts are a new connection from zero" '[ "$(cur $MB)" = "$MB 1000 19100 700 300 1" ]'
    B1=""; look $((T0 + 25)); B1="70 80"; look $((T0 + 30))
    ok "ports that come back after being gone count as opened again" '[ "$(cur $MB)" = "$MB 1070 19180 700 300 2" ]'
    bail && return

    CASE="the hour ends ($SH)"
    A6="1500 4000"; look $((T0 + 1800))
    ok "a look at the full hour still belongs to the hour that ends" '[ "$(cur $MA)" = "$MA 5752 2004252 604 764 3" ] && [ ! -e "$D/hours" ]'
    G1="150 260"; look $((T0 + 1805))
    ok "the hour is written with its counts" 'grep -qx "2026122304 $MA 5752 2004252 604 764 3 2 0 0 - -" "$D/hours" && grep -qx "2026122304 $MB 1070 19180 700 300 2 1 0 0 - -" "$D/hours" && grep -qx "2026122304 $MC 4060 600 64 0 1 1 1 1 23x1 80x1" "$D/hours"'
    ok "router, port and unknown rows are in it too" 'grep -qx "2026122304 router 90 150 0 0 1 0 0 0 - -" "$D/hours" && grep -qx "2026122304 _port 12000 2100000 0 0 0 0 0 0 - -" "$D/hours" && grep -q "^2026122304 unknown 100 200 " "$D/hours"'
    ok "the new hour starts from nothing" '[ "$(cat "$W/run/cur")" = "$MG 100 200 0 0 0" ] && [ "$(cat "$W/run/curhour")" = 2026122305 ]'
    ok "the outside addresses of the hour are dropped and none is in the history" '[ ! -s "$W/run/hosts" ] && [ ! -s "$W/run/ports" ] && noaddr "$D"'
    bail && return

    CASE="days and months ($SH)"
    G1="250 460"; look $((DAY2 + 5))
    ok "a day that is over is summed up" 'grep -qx "20261223 $MA 5752 2004252 604 764 3 2 0 0" "$D/days" && grep -qx "20261223 $MG 150 260 0 0 1 1 0 0" "$D/days" && grep -qx "20261223 $MC 4060 600 64 0 1 1 1 1" "$D/days"'
    ok "its hours stay for now" 'grep -q "^2026122304 " "$D/hours" && grep -qx "2026122305 $MG 100 200 0 0 0 0 0 0 - -" "$D/hours" && [ ! -s "$D/months" ]'
    look $((NEWYEAR + 5))
    ok "a month that is over is summed up" 'grep -qx "202612 $MG 250 460 0 0" "$D/months" && grep -qx "202612 $MA 5752 2004252 604 764" "$D/months" && grep -qx "20261224 $MG 100 200 0 0 0 0 0 0" "$D/days"'
    ok "hours older than 8 days are gone" '! grep -q "^20261223" "$D/hours" && grep -q "^2026122400 $MG 100 200 " "$D/hours"'
    cp "$D/days" "$W/days.was"; cp "$D/months" "$W/months.was"; look $((NEWYEAR + 3605))
    ok "nothing is summed up twice" 'cmp -s "$D/days" "$W/days.was" && cmp -s "$D/months" "$W/months.was"'
    ok "still no outside address anywhere in the history" 'noaddr "$D"'
    bail && return

    CASE="the clock is not set ($SH)"; reset; A1="1000 1000"; look 100000; A1="2000 2000"; look 100005
    ok "nothing is counted and nothing is filed under 1970" '[ ! -e "$W/run/flows" ] && [ ! -s "$W/run/cur" ] && [ ! -e "$D/hours" ] && [ "$(grep -c "clock is not set" "$W/run/log")" = 1 ]'
    look $T0; A1="2500 2600"; look $((T0 + 5))
    ok "once it is set, counting starts from a fresh first look" '[ "$(cur $MA)" = "$MA 500 600 0 0 0" ] && [ "$(cat "$W/run/curhour")" = 2026122304 ] && ! ls "$D" | grep -q hours'
    bail && return

    CASE="a device leaves the neighbour list ($SH)"; reset; A1="1000 1000"; look $T0
    grep -v '^10\.0\.0\.11 ' "$W/neigh4" > "$W/n.t"; cat "$W/n.t" > "$W/neigh4"; A1="1100 1200"; look $((T0 + 5))
    ok "its address is remembered" '[ "$(cur $MA)" = "$MA 100 200 0 0 0" ]'
    A1="1150 1250"; look $((T0 + 21700))
    ok "but not for ever" '[ -z "$(cur $MA)" ] && [ "$(cur unknown)" = "unknown 50 50 0 0 0" ]'
    bail && return

    CASE="the connection table cannot be read ($SH)"; reset; A1="1000 1000"; look $T0; cp "$W/run/flows" "$W/flows.was"
    : > "$W/ctfail"; A1="2000 3000"; look $((T0 + 5)); look $((T0 + 10)); look $((T0 + 15))
    ok "the state stays and the log gets one line" 'cmp -s "$W/run/flows" "$W/flows.was" && [ ! -s "$W/run/cur" ] && [ "$(grep -c "could not be read" "$W/run/log")" = 1 ]'
    rm -f "$W/ctfail"; look $((T0 + 20))
    ok "what grew meanwhile is counted once" '[ "$(cur $MA)" = "$MA 1000 2000 0 0 0" ]'
    bail && return

    CASE="a look that fails ($SH)"; FAILSEC=1; reset; A1="1000 1000"; look $T0; A1="1100 1300"; look $((T0 + 5))
    cp "$W/run/cur" "$W/cur.was"; cp "$W/run/flows" "$W/flows.was"; mkdir "$W/run/n/devs"; A1="1200 1600"; look $((T0 + 10))
    ok "the state of the look before stays, and the log says so" 'cmp -s "$W/run/cur" "$W/cur.was" && cmp -s "$W/run/flows" "$W/flows.was" && grep -q "a look failed" "$W/run/log"'
    rmdir "$W/run/n/devs"; look $((T0 + 15))
    ok "the next look counts what grew, once" '[ "$(cur $MA)" = "$MA 200 600 0 0 0" ]'
    bail && return

    CASE="very many outside addresses ($SH)"; reset; look $T0; MANY=1; echo $((T0 + 5)) > "$W/clock"; table; HC=3 tf cycle >/dev/null
    ok "the list of addresses is capped, the count of connections is not" '[ "$(grep -c "^$MA " "$W/run/hosts")" = 3 ] && [ "$(cur $MA)" = "$MA 50 100 0 0 5" ]'
    bail && return

    CASE="who is who is not read at every look ($SH)"; reset; A1="1000 1000"; table; LOOPS=7 TICK=1 tf keep >/dev/null
    ok "7 looks, the neighbour list read twice" '[ "$(nlooks)" = 7 ] && [ "$(grep -c "^ip -4 neigh show" "$W/calls")" = 2 ]'
    bail && return

    CASE="start and stop ($SH)"; reset; A1="1000 1000"; table; O=$(tf start)
    ok "start: one collector, said so" 'has "RESULT: the collector runs" && [ "$(keeps)" = 1 ] && kill -0 "$(cat "$W/run/pid")"'
    waitfor '[ -s "$W/run/live" ]'; A1="1500 3000"; table
    ok "it counts while it runs" 'waitfor "[ \"\$(cur $MA)\" = \"$MA 500 2000 0 0 0\" ]"'
    O=$(tf status); ok "status: running, RAM, processor time" 'has "collector: *running" && has "processor time used" && has "RAM (" && has "started at every boot: no"'
    P1=$(cat "$W/run/pid"); O=$(tf start); N0=$(nlooks); waitfor '[ "$(nlooks)" -ge $((N0 + 3)) ]'
    ok "start again: still one collector, a new one, nothing counted twice" '[ "$(keeps)" = 1 ] && ! kill -0 "$P1" 2>/dev/null && [ "$(cat "$W/run/pid")" != "$P1" ] && [ "$(cur $MA)" = "$MA 500 2000 0 0 0" ]'
    O=$(tf stop)
    ok "stop: no collector, the running hour is saved" 'has "RESULT: the collector does not run any more" && [ "$(keeps)" = 0 ] && [ "$(head -n 1 "$D/partial")" = "H 2026122304" ] && grep -qx "$MA 500 2000 0 0 0" "$D/partial" && [ ! -e "$W/run/flows" ]'
    echo "6|10.0.0.11|203.0.113.5|50000|443 100 100" > "$W/run/flows"; rm -f "$W/run/cur"; : > "$W/calls"; O=$(tf start); waitfor '[ "$(nlooks)" -ge 3 ]'
    ok "start after a stop: the hour is back, old connection counts are not used" '[ "$(cur $MA)" = "$MA 500 2000 0 0 0" ] && [ ! -e "$D/partial" ] && [ "$(keeps)" = 1 ]'
    tf stop >/dev/null; O=$(tf stop)
    ok "stop when nothing runs" 'has "collector was not running" && has "RESULT: the collector does not run any more" && [ "$(keeps)" = 0 ]'
    bail && return

    CASE="the page data ($SH)"; filled; look $((T0 + 3600 + 5)); A1="1005000 52500000"; look $((T0 + 3600 + 10)); PG="$W/page/traffic_meter.htm"
    O=$(tf publish); ok "no page, nothing written" '[ ! -e "$W/page" ] && [ -z "$O" ]'
    mkdir -p "$W/page"; { echo "<html><body class=x>"; echo "<p>stock text that is long enough</p>"; for i in $(seq 1 40); do echo "<tr><td>stock row $i of the page that must stay</td></tr>"; done; echo "</body></html>"; } > "$PG"; cp "$PG" "$W/page.was"
    O=$(tf publish); ok "a page without the data line is left alone" 'cmp -s "$PG" "$W/page.was"'
    sed -i 's|^<p>stock text.*|&\n<script type="application/json" id="orbi-traffic-data">{}</script>|' "$PG"
    printf '<?xml version="1.0"?>\n<NewAttachDevice>\n  <device>\n    <IP>10.0.0.11</IP>\n    <Name>Bad</script><b onx="1">\\\047 N\303\244me</Name>\n    <MAC>%s</MAC>\n    <ConnectionType>5GHz Wireless</ConnectionType>\n  </device>\n  <device>\n    <IP>10.0.0.12</IP>\n    <Name>Plain-PC</Name>\n    <MAC>%s</MAC>\n    <ConnectionType>wired<i></ConnectionType>\n  </device>\n</NewAttachDevice>\n' "$(echo $MA | tr a-f A-F)" "$MB" > "$W/names.xml"
    INO=$(ls -i "$PG" | cut -d" " -f1); O=$(tf publish)
    ok "the data line is filled in place, the rest of the page is as it was" '[ -z "$O" ] && [ "$(ls -i "$PG" | cut -d" " -f1)" = "$INO" ] && [ "$(grep -c "orbi-traffic-data" "$PG")" = 1 ] && grep -v "orbi-traffic-data" "$PG" | cmp -s - "$W/page.was"'
    J=$(sed -n 's|^<script type="application/json" id="orbi-traffic-data">\(.*\)</script>$|\1|p' "$PG")
    ok "one line of valid JSON with every part" 'printf "%s" "$J" | python3 -I -c "
import json, sys
d = json.load(sys.stdin)
assert d[\"v\"] == 1 and d[\"hour\"] == \"2026122305\" and d[\"t\"] == $((T0 + 3600 + 10)) and d[\"since\"] == \"20261223\"
c = {r[0]: r for r in d[\"cur\"]}; assert c[\"$MA\"][1:3] == [1000, 500000], c[\"$MA\"]
h = [r for r in d[\"hours\"] if r[1] == \"$MA\"]; assert len(h) == 1 and h[0][0] == \"2026122304\" and h[0][2:4] == [5252, 2003252] and h[0][5:7] == [3, 2], h
assert d[\"dev\"][\"$MA\"][2] == \"10.0.0.11\" and d[\"dev\"][\"$MA\"][4] == \"5GHz Wireless\"
assert d[\"dev\"][\"$MA\"][3] == \"Bad</script><b onx=\\\"1\\\">\\\\\\x27 N\\u00e4me\", d[\"dev\"][\"$MA\"][3]
assert d[\"dev\"][\"$MB\"][3] == \"Plain-PC\" and d[\"dev\"][\"$MB\"][4] == \"\"
assert any(r[0] == \"$MA\" for r in d[\"live\"]) and d[\"days\"] == []
"'
    ok "nothing in the line can end the script block or start markup; no outside address" '! printf "%s" "$J" | grep -q -e "<" -e ">" -e "&" && noaddr "$PG"'
    ok "names and networks are remembered next to the history" 'grep -q "^$MB		Plain-PC\$" "$D/names" && grep -q "^$MA	5GHz Wireless	Bad" "$D/names"'
    rm -f "$W/names.xml"; cp "$D/names" "$W/names.was"; sleep 1.1; O=$(tf publish)
    ok "a device that is away keeps its name and network; the memory is not rewritten when nothing changed" 'grep -q "\"$MB\":\[[0-9]*,[0-9]*,\"10.0.0.12\",\"Plain-PC\",\"\"\]" "$PG" && [ ! "$D/names" -nt "$W/names.was" ] && cmp -s "$D/names" "$W/names.was"'
    printf '<NewAttachDevice>\n<device>\n<IP>10.0.0.12</IP>\n<Name>Lamp&#x6E2C;&#x8A66;&#x71C8;-1 &amp; &#65;</Name>\n<MAC>%s</MAC>\n<ConnectionType>2.4GHz IOT Wireless</ConnectionType>\n</device>\n</NewAttachDevice>\n' "$MB" > "$W/names.xml"
    printf "config devices 'x1'\n\toption name 'from-the-list'\n\toption mac '%s'\n\toption connection '5GHz+6GHz'\n\toption devNameUser 'Owner\303\244 name'\n\nconfig devices 'x2'\n\toption name 'list-only'\n\toption mac '%s'\n\toption connection 'Guest<b>'\n" "$MA" "$MC" > "$W/devices.cfg"
    printf '1798000000 %s 192.168.2.50 guest-phone 01:aa\n1798000000 %s 10.0.0.11 lease-name *\n1798000000 02:00:00:00:00:77 10.0.0.77 * *\n' "$MG" "$MA" > "$W/leases"
    O=$(tf publish); J=$(sed -n 's|^<script type="application/json" id="orbi-traffic-data">\(.*\)</script>$|\1|p' "$PG")
    ok "names: written-out characters decoded, the name the owner gave first, then the lists, then the host name" 'printf "%s" "$J" | python3 -I -c "
import json, sys
d = json.load(sys.stdin)[\"dev\"]
assert d[\"$MB\"][3:5] == [\"Lamp\u6e2c\u8a66\u71c8-1 & A\", \"2.4GHz IOT Wireless\"], d[\"$MB\"]
assert d[\"$MA\"][3:5] == [\"Owner\u00e4 name\", \"5GHz+6GHz\"], d[\"$MA\"]
assert d[\"$MC\"][3:5] == [\"list-only\", \"\"], d[\"$MC\"]
assert d[\"$MG\"][3:5] == [\"guest-phone\", \"\"], d[\"$MG\"]
" && ! printf "%s" "$J" | grep -q -e "<" -e ">" -e "&"'
    reset; mkdir -p "$W/page"; cp "$W/page.was" "$PG"; sed -i 's|^<p>stock text.*|&\n<script type="application/json" id="orbi-traffic-data">{}</script>|' "$PG"; A1="1000 1000"; table
    LOOPS=3 TICK=1 PUB=2 tf keep >/dev/null
    ok "the collector writes it by itself" 'grep -q "orbi-traffic-data\">{\"v\":1," "$PG"'
    reset; mkdir -p "$W/page"; for x in a b; do cp "$W/page.was" "$W/page/$x.htm"; sed -i 's|^<p>stock text.*|&\n<script type="application/json" id="orbi-traffic-data">{}</script>|' "$W/page/$x.htm"; done; A1="1000 1000"; look $T0
    O=$(ORBI_TRAF_PAGE="$W/page/a.htm $W/page/none.htm $W/page/b.htm" tf publish)
    ok "two copies of the page: both filled, a missing one is passed over" 'grep -q "orbi-traffic-data\">{\"v\":1," "$W/page/a.htm" && cmp -s "$W/page/a.htm" "$W/page/b.htm" && [ ! -e "$W/page/none.htm" ]'
    bail && return

    CASE="install, boot, uninstall ($SH)"; filled; E="$W/etc/orbi-traffic"; look $((T0 + 3600 + 5)); mkdir -p "$W/etc/init.d" "$W/etc/rc.d"
    O=$(tf install)
    ok "install: the copy, the boot script and its link; nothing started" 'has "RESULT: installed" && cmp -s "$W/s/orbi-traffic.sh" "$E/orbi-traffic.sh" && grep -q "orbi-traffic.sh boot" "$W/etc/init.d/orbi-traffic" && [ -L "$W/etc/rc.d/S99zzy-orbi-traffic" ] && [ "$(keeps)" = 0 ]'
    ok "the history counted so far goes along" 'cmp -s "$D/hours" "$E/data/hours" && [ -s "$E/data/hours" ]'
    echo "extra" >> "$E/data/hours"; O=$(tf install)
    ok "a second install leaves the installed history alone" 'has "left as it is" && grep -qx extra "$E/data/hours"'
    sed -i '/^extra$/d' "$E/data/hours"
    O=$(COPY="$E/orbi-traffic.sh" tf status); ok "status of the installed copy: at boot, flash" 'has "started at every boot: yes" && has "(flash)"'
    rm -rf "${W:?}/run"; A1="1000 1000"; echo $((T0 + 3700)) > "$W/clock"; table
    O=$(COPY="$E/orbi-traffic.sh" SAVE=2 tf boot)
    ok "boot: says nothing, one collector" '[ -z "$O" ] && waitfor "[ -s \"$W/run/live\" ]" && [ "$(keeps)" = 1 ]'
    A1="1500 3000"; table
    ok "it counts, and saves the running hour to the installed history by itself" 'waitfor "[ \"\$(cur $MA)\" = \"$MA 500 2000 0 0 0\" ]" && waitfor "grep -qx \"$MA 500 2000 0 0 0\" \"$E/data/partial\"" && [ ! -e "$W/run/data" ]'
    pkill -9 -f "$E/orbi-traffic.sh" 2>/dev/null; sleep 0.3; rm -rf "${W:?}/run"; A1="1600 3100"; table
    O=$(COPY="$E/orbi-traffic.sh" tf boot); waitfor '[ -s "$W/run/live" ]'; A1="1700 3300"; table
    ok "after a power cut the saved part of the hour is back" 'waitfor "[ \"\$(cur $MA)\" = \"$MA 600 2200 0 0 0\" ]"'
    O=$(COPY="$E/orbi-traffic.sh" tf stop); O=$(COPY="$E/orbi-traffic.sh" tf uninstall)
    ok "uninstall: boot script, link and copy gone, the history stays" 'has "RESULT: no longer started at boot" && [ ! -e "$W/etc/init.d/orbi-traffic" ] && [ ! -L "$W/etc/rc.d/S99zzy-orbi-traffic" ] && [ ! -e "$E/orbi-traffic.sh" ] && [ -s "$E/data/hours" ]'
    O=$(tf status); ok "status after uninstall" 'has "started at every boot: no"'
    bail && return

    CASE="start refuses ($SH)"; reset; echo 0 > "$W/root/proc/sys/net/netfilter/nf_conntrack_acct"; O=$(tf start)
    ok "when the table does not count bytes" 'has "PROBLEM: the connection table does not count bytes" && [ ! -e "$W/run" ] && [ "$(keeps)" = 0 ]'
    if [ -z "$HOSTLUA" ]; then
        reset; mv "$W/bin/lua" "$W/bin/lua.off"; O=$(tf start); mv "$W/bin/lua.off" "$W/bin/lua"
        ok "when lua is missing" 'has "PROBLEM: no lua on this firmware" && [ ! -e "$W/run" ] && [ "$(keeps)" = 0 ]'
    fi
    if [ -z "$HOSTCT" ]; then
        reset; mv "$W/bin/conntrack" "$W/bin/conntrack.off"; O=$(tf start); mv "$W/bin/conntrack.off" "$W/bin/conntrack"
        ok "when a tool is missing" 'has "PROBLEM: no conntrack on this firmware" && [ ! -e "$W/run" ] && [ "$(keeps)" = 0 ]'
    fi
}

HOSTCT=$(command -v conntrack)
HOSTLUA=$(command -v lua)
[ -z "$HOSTLUA" ] || echo "note: this machine has its own lua, the missing-lua check is skipped"
[ -z "$HOSTCT" ] || echo "note: this machine has its own conntrack, the missing-tool check is skipped"
UTILS="sh awk sed grep cat tail head tr wc sort basename dirname date sleep mkdir chmod rm cp mv cut ln ls"
command -v python3 >/dev/null 2>&1 || { echo "python3 is needed for the page-data check: nothing was tested"; exit 1; }
FWROOT=$P/extract-v12/rootfs
QEMU=$(command -v qemu-arm)
mkdir -p "$W/gnu" "$W/fw" "$W/sys/bin" "$W/sys/lib" "$W/sys/usr/lib"
for a in $UTILS; do ln -s "$(command -v "$a")" "$W/gnu/$a"; done
# The look itself is a Lua program. Both passes run it with the router's own
# lua (ARM, from the unpacked firmware) through qemu-arm, so no lua is needed here.
cp "$FWROOT/lib/libc.so" "$W/sys/lib/" 2>/dev/null && ln -sf libc.so "$W/sys/lib/ld-musl-armhf.so.1"
if [ -f "$FWROOT/lib/libgcc_s.so.1" ]; then cp "$FWROOT/lib/libgcc_s.so.1" "$W/sys/lib/"; fi
cp "$FWROOT/usr/bin/lua" "$W/sys/bin/lua" 2>/dev/null; cp "$FWROOT"/usr/lib/liblua.so* "$W/sys/usr/lib/" 2>/dev/null; chmod +x "$W/sys/bin/lua" 2>/dev/null
printf '#!/bin/sh\nexec %s -L %s %s/bin/lua "$@"\n' "$QEMU" "$W/sys" "$W/sys" > "$W/bin/lua"; chmod +x "$W/bin/lua"
if [ -z "$QEMU" ] || [ "$("$W/bin/lua" -e 'print(1 + 1)' 2>/dev/null)" != 2 ]; then echo "the router's lua cannot be run here: nothing was tested"; exit 1; fi
RAN=""
for SH in dash router-busybox; do
    [ -z "${ONLY:-}" ] || [ "$ONLY" = "$SH" ] || continue
    case "$SH" in
    dash) RUN=dash; UTIL="$W/gnu" ;;
    router-busybox)
        # the router's own BusyBox (ARM, from the unpacked firmware) through qemu-arm
        cp "$FWROOT/bin/busybox" "$W/sys/bin/" 2>/dev/null; chmod +x "$W/sys/bin/busybox" 2>/dev/null
        if [ -z "$QEMU" ] || [ "$("$QEMU" -L "$W/sys" "$W/sys/bin/busybox" echo works 2>/dev/null)" != works ]; then
            echo "note: the router's BusyBox cannot be run here, that pass is skipped"; continue
        fi
        for a in $UTILS; do printf '#!/bin/sh\nexec %s -L %s %s/bin/busybox %s "$@"\n' "$QEMU" "$W/sys" "$W/sys" "$a" > "$W/fw/$a"; chmod +x "$W/fw/$a"; done
        export QEMU_LD_PREFIX="$W/sys"
        RUN="$QEMU -L $W/sys $W/sys/bin/busybox sh"; UTIL="$W/fw" ;;
    esac
    RAN="$RAN $SH"
    cp "$SRC" "$W/s/orbi-traffic.sh"
    suite
done
echo "passes run:$RAN"
echo "$PASS passed, $FAIL failed"
TOTALFAIL=$FAIL

if [ "${VARIANTS:-0}" = 1 ]; then
    echo "---- deliberately broken copies (each must fail the test)"
    CAUGHT=0; MISSED=0; INVALID=0
    variant() { # name, sed program
        sed "$2" "$SRC" > "$W/s/orbi-traffic.sh"
        if cmp -s "$SRC" "$W/s/orbi-traffic.sh"; then INVALID=$((INVALID + 1)); echo "INVALID (the change did not apply): $1"; return; fi
        if ! dash -n "$W/s/orbi-traffic.sh" 2>/dev/null; then INVALID=$((INVALID + 1)); echo "INVALID (no longer a valid script): $1"; return; fi
        PASS=0; FAIL=0; SH=dash; RUN=dash; UTIL="$W/gnu"; QUIET=1; FAILSEC=""
        suite
        unset QUIET
        # a copy whose looks all fail was not broken in the way its name says
        # (not asked once the suite got as far as the section that makes a look fail on purpose)
        if [ -z "$FAILSEC" ] && grep -q "a look failed" "$W/run/log" 2>/dev/null; then INVALID=$((INVALID + 1)); echo "INVALID (the look itself no longer runs): $1"; return; fi
        if [ "$FAIL" -gt 0 ]; then CAUGHT=$((CAUGHT + 1)); echo "caught ($FAIL checks): $1"; else MISSED=$((MISSED + 1)); echo "NOT CAUGHT: $1"; fi
    }
    variant "what the connections carried before the start is counted" 's/^    if BASE then x1, x2, isnew = 0, 0, false$/    if false then x1, x2, isnew = 0, 0, false/'
    variant "every look counts a connection from zero" 's/x1 = b1 - p\[1\]; x2 = b2 - p\[2\]; isnew = false/x1 = b1; x2 = b2; isnew = false/'
    variant "up and down are swapped" 's/^        add(a, "wu", x1); add(a, "wd", x2)$/        add(a, "wd", x1); add(a, "wu", x2)/'
    variant "home-to-home traffic is counted as internet" 's/if b then add(a, "lt", x1); add(a, "lr", x2);/if b then add(a, "wu", x1); add(a, "wd", x2);/'
    variant "home-to-home traffic is counted on one side only" 's/if b ~= a then add(b, "lr", x1)/if false then add(b, "lr", x1)/'
    variant "traffic to the router itself is counted as internet" 's/if self\[d1\] or self\[s2\] then add(a, "lt", x1)/if false then add(a, "lt", x1)/'
    variant "multicast is counted as internet" 's/if x and x >= 3758096384 then return true end/if false then return true end/'
    variant "smaller counts on the same ports are ignored" 's/if x1 < 0 or x2 < 0 then x1, x2 = b1, b2 end/if x1 < 0 or x2 < 0 then x1, x2 = 0, 0 end/'
    variant "the outside addresses are written into the history" 's/^    : > "\$RUN\/cur"; : > "\$RUN\/hosts"; : > "\$RUN\/ports"$/    cat "$RUN\/hosts" >> "$DATA\/seen"; : > "$RUN\/cur"; : > "$RUN\/hosts"; : > "$RUN\/ports"/'
    variant "the outside addresses of an hour are never dropped" 's/^    : > "\$RUN\/cur"; : > "\$RUN\/hosts"; : > "\$RUN\/ports"$/    : > "$RUN\/cur"; : > "$RUN\/ports"/'
    variant "the hour never closes" 's/^    if \[ -n "\$CH" \] && \[ "\$CH" != "\$H" \]; then$/    if false; then/'
    variant "a look at the full hour goes to the new hour" 's/H=\$(hkey \$((T - 1)))/H=$(hkey $T)/'
    variant "the hour is written but not emptied" 's/^    : > "\$RUN\/cur"; : > "\$RUN\/hosts"; : > "\$RUN\/ports"$/    : > "$RUN\/hosts"; : > "$RUN\/ports"/'
    variant "days are summed up again at every hour" 's/if (d + 0 <= LAST + 0 || d + 0 >= TODAY + 0) next/if (d + 0 >= TODAY + 0) next/'
    variant "old hours are never removed" 's/substr(\$1, 1, 8) + 0 >= C + 0/1/'
    variant "report prints whole hardware addresses" 's/lab = (FULL == 1) ? m " " ip\[m\] : "device \.\." substr(m, length(m) - 4)/lab = m " " ip[m]/'
    variant "a device that leaves the neighbour list loses its traffic" 's/M == "old" { if (T >= \$3 \&\& T - \$3 <= TTL) { m\[\$1\] = \$2; t\[\$1\] = \$3 } next }/M == "old" { next }/'
    variant "an address stays with a device for ever" 's/if (T >= \$3 \&\& T - \$3 <= TTL)/if (1)/'
    variant "connections from outside are not noted" 's/if isnew then port(b, "I", sp2) end/if false then port(b, "I", sp2) end/'
    variant "risky ports are not noted" 's/if rk\[dp1\] then port(a, "R", dp1) end/if false then port(a, "R", dp1) end/'
    variant "a clock that is not set is used" 's/^    if \[ "\${H%??????}" -lt 2024 \]; then$/    if false; then/'
    variant "stop does not end the collector properly" '/^    stop)$/,/^        ;;$/s/^            kill "\$p" 2>\/dev\/null$/            :/'
    variant "the running hour is lost at stop" 's/kill "\$SLP" 2>\/dev\/null; save_partial; log "collector ended"/kill "$SLP" 2>\/dev\/null; log "collector ended"/'
    variant "start goes on from old connection counts" 's/rm -f "\$RUN\/pid" "\$RUN\/flows" "\$RUN\/lastt"/rm -f "$RUN\/pid" "$RUN\/lastt"/'
    variant "start leaves the collector that already runs" '/^    start)$/,/^        ;;$/s/^            kill "\$p" 2>\/dev\/null$/            :/'
    variant "the working files can be read by others" 's/chmod 700 "\$RUN" "\$DATA"/chmod 755 "$RUN" "$DATA"/'
    variant "status creates files" '/^    status)$/,/^        ;;$/s/^        show$/        rundir; show/'
    variant "the list of outside addresses has no limit" '/^    if hc\[m\] >= HCAP then return end$/d'
    variant "home addresses without a device are dropped" 's/add("unknown", "wu", x1); add("unknown", "wd", x2); if isnew then add("unknown", "nc", 1) end/unk = unk/'
    variant "who is who is read at every look" 's/^    GN=\$((GN - 1))$/    GN=0/'
    variant "the router's own traffic is charged to nobody" 's/add("router", "wu", x1); add("router", "wd", x2); if isnew then add("router", "nc", 1) end/unk = unk/'
    variant "guest-network devices are not counted" 's/^HOMEIF="br-lan br-guest"$/HOMEIF="br-lan"/'
    variant "IPv6 neighbours are not read" 's/{ ip -4 neigh show 2>\/dev\/null; ip -6 neigh show 2>\/dev\/null; }/{ ip -4 neigh show 2>\/dev\/null; }/'
    variant "a table that cannot be read wipes the state" 's/^        return 1    # the state stays as it is$/        rm -f "$RUN\/flows"; return 1/'
    variant "the internet port check is left out" 's/add("_port", "wd", WRX - PRX); add("_port", "wu", WTX - PTX)/unk = unk/'
    variant "ping is not told apart by its id" 's/ex = ex \.\. "," \.\. k \.\. "=" \.\. v$/ex = ex/'
    variant "each file of a look goes in place as soon as it is written" '/^local function out(name, lines)$/,/^end$/s/^    assert(f:close())$/    assert(f:close()); os.rename(R .. "\/n\/" .. name, R .. "\/" .. name)/;s/^for _, n in ipairs({ "flows", "cur", "ports", "devs", "live", "last" }) do assert(os.rename(R .. "\/n\/" .. n, R .. "\/" .. n)) end$//'
    variant "install does not link the boot script" 's/^        ln -sf \.\.\/init\.d\/orbi-traffic "\$RCLINK"$/        :/'
    variant "install starts the collector" 's/^        ls -l "\$ETC" "\$INIT" "\$RCLINK" 2>&1 | sed .*$/        sh "$SELF" keep <\/dev\/null >\/dev\/null 2>\&1 \&/'
    variant "install drops what was counted so far" 's/^                    \[ ! -s "\$DATA\/\$f" \] || cp "\$DATA\/\$f" "\$ETC\/data\/\$f"$/                    :/'
    variant "install overwrites an installed history" 's/^            if \[ ! -s "\$ETC\/data\/hours" \] && \[ ! -s "\$ETC\/data\/days" \] && \[ ! -s "\$ETC\/data\/partial" \]; then$/            if true; then/'
    variant "the installed copy keeps its history in RAM" 's/^elif \[ "\$HERE" = "\$ETC" \]; then DATA=\$ETC\/data$/elif false; then DATA=$ETC\/data/'
    variant "the running hour is only saved at stop" 's/^        \[ "\$((k % SAVE_EVERY))" != 0 \] || save_partial$/        :/'
    variant "boot prints" 's/^        log "boot"$/        echo boot/'
    variant "uninstall removes the history" 's/^        rm -f "\$RCLINK" "\$INIT" "\$ETC\/orbi-traffic.sh"$/        rm -rf "$RCLINK" "$INIT" "$ETC\/orbi-traffic.sh" "$ETC\/data"/'
    variant "uninstall leaves the boot link" 's/^        rm -f "\$RCLINK" "\$INIT" "\$ETC\/orbi-traffic.sh"$/        rm -f "$INIT" "$ETC\/orbi-traffic.sh"/'
    variant "names go into the page as they come" 's/^    s = s:gsub(.\[\\\\"<>&\/\\.\]., function(c) return fmt("\\\\u%04x", c:byte()) end)$/    s = s:gsub("\\"", "")/'
    variant "the connection kind is not checked" 's/^    if c ~= "" and c:find("\^\[%w%\.%+ \]+\$") and #c <= 24 then return c end$/    if c ~= "" then return c end/'
    variant "written-out characters in names are not decoded" 's/^    n = n:gsub("&#\[xX\](%x+);", function(h) return utf8(tonumber(h, 16) or 0) end)$//'
    variant "names are forgotten when a device is away" 's/^    if m then cached\[m\] = c \.\. "\\t" \.\. n; name\[m\] = clean(n); kind\[m\] = okkind(c) end$/    if m then cached[m] = c .. "\\t" .. n end/'
    variant "the name memory is rewritten every time" 's/^    if changed and #lines > 0 and #lines <= 2000 then$/    if #lines > 0 then/'
    variant "a host name beats the name the owner gave" 's/^        if m and n and not name\[m\] then seen\[m\] = n end$/        if m and n then seen[m] = n end/;s/^            if best then name\[m\] = best end$/            if best and not name[m] then name[m] = best end/;s/^                if n then name\[m\] = n end$/                if n and not name[m] then name[m] = n end/'
    variant "the page is replaced by a new file" 's/^wf = assert(io.open(PAGE, "w"))$/os.remove(PAGE); wf = assert(io.open(PAGE, "w"))/'
    variant "a page without the data line gets one" 's/^if not page or #page < 1000 or not page:find(MARK, 1, true) then os.exit(0) end$/if not page:find(MARK, 1, true) then page = page .. "\\n<script " .. MARK .. "><\/script>\\n" end/'
    variant "the rest of the page is cut off" 's/^local new = page:sub(1, s - 1) \.\. line \.\. page:sub(e)$/local new = page:sub(1, s - 1) .. line/'
    variant "only the first copy of the page is filled" 's/^        \[ -f "\$pg" \] || continue$/        [ -f "$pg" ] || break/'
    variant "the collector never writes the page data" 's/^        \[ "\$((k % PUB_EVERY))" != 1 \] && \[ "\$PUB_EVERY" != 1 \] || publish$/        :/'
    variant "hours of the page lose their device" 's/put(fmt(.%s\["%s","%s",%s,%s,%s,%s,%s,%s,%s,"%s","%s"\]., first and "" or ",", k, m,/put(fmt(\x27%s["%s","%s",%s,%s,%s,%s,%s,%s,%s,"%s","%s"]\x27, first and "" or ",", k, "router",/'
    [ -n "$HOSTLUA" ] || variant "start does not ask for lua" 's/for t in conntrack ip awk lua; do/for t in conntrack ip awk; do/'
    echo "$CAUGHT caught, $MISSED not caught, $INVALID invalid"
    [ "$MISSED" = 0 ] && [ "$INVALID" = 0 ] || TOTALFAIL=$((TOTALFAIL + 1))
fi
[ "$TOTALFAIL" = 0 ]
