#!/bin/bash
# Local test of tools/router/orbi-iotwall.sh with stand-in iptables, ip6tables,
# ipset, uci, wlanconfig and logread plus a made-up /sys. No network, no sudo.
#   bash tools/wsl-test-iotwall.sh
#   VARIANTS=1 ... also runs deliberately broken copies (each must fail the test)
#   ONLY=dash | router-busybox     SHOW=1 prints the script's output
P=${P:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
SRC=${IOT_SCRIPT:-$P/tools/router/orbi-iotwall.sh}
W=$(mktemp -d /tmp/iotwalltest.XXXXXX) || exit 1
case "$W" in /tmp/iotwalltest.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'pkill -f "$W/.*orbi-iotwall.sh" 2>/dev/null; rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); [ -n "${QUIET:-}" ] || echo "FAIL [$CASE] $1"; fi; }

mkdir -p "$W/bin" "$W/s"
mk() { sed "s|@W@|$W|g" > "$W/bin/$1"; chmod +x "$W/bin/$1"; }

# stand-in iptables / ip6tables: one file of "-A CHAIN ..." lines per chain.
# Rules are stored the way the real tool on the router lists them back (seen
# there): state names reordered, "-m udp" / "-m tcp" / "-m icmp6"
# added, a prefix with a blank quoted. A jump to an ORBI_ chain that does not
# exist, or a rule naming a set that does not exist, is refused like the real one.
mk iptables <<'S'
#!/bin/sh
case "$0" in *ip6tables) D=@W@/fw6; F=6 ;; *) D=@W@/fw4; F=4 ;; esac
[ "$1" = -w ] && shift
echo "$F $*" >> @W@/calls
if [ -s @W@/failon ]; then case "$F $*" in *"$(cat @W@/failon)"*) exit 1 ;; esac; fi
op=$1; c=$2
norm() {
    out=""
    for a in "$@"; do
        case "$a" in
            ESTABLISHED,RELATED) a=RELATED,ESTABLISHED ;;
            *" "*) a="\"$a\"" ;;
        esac
        out="$out $a"
    done
    echo "$out" | sed -e 's/^ //' -e 's/-p udp --dport/-p udp -m udp --dport/' -e 's/-p tcp --dport/-p tcp -m tcp --dport/' -e 's/-p ipv6-icmp --icmpv6-type/-p ipv6-icmp -m icmp6 --icmpv6-type/'
}
refs_ok() {
    t=$(echo "$1" | sed -n 's/.* -j \(ORBI_[A-Z0-9_]*\)$/\1/p'); [ -z "$t" ] || [ -e "$D/$t" ] || return 1
    s=$(echo "$1" | sed -n 's/.*--\(match\|add\)-set \([a-z0-9_]*\) .*/\2/p'); [ -z "$s" ] || [ -e "@W@/sets/$s" ] || return 1
    return 0
}
case "$op" in
  -N) [ -e "$D/$c" ] && exit 1; : > "$D/$c" ;;
  -F) [ -e "$D/$c" ] || exit 1; : > "$D/$c" ;;
  -X) [ -e "$D/$c" ] || exit 1; [ -s "$D/$c" ] && exit 1; grep -q -- "-j $c\$" "$D"/* && exit 1; rm "$D/$c" ;;
  -A) [ -e "$D/$c" ] || exit 1; shift 2; l="-A $c $(norm "$@")"; refs_ok "$l" || exit 1; echo "$l" >> "$D/$c" ;;
  -I) [ -e "$D/$c" ] || exit 1; n=$3; shift 3; l="-A $c $(norm "$@")"; refs_ok "$l" || exit 1
      awk -v n="$n" -v l="$l" 'NR == n { print l; d = 1 } { print } END { if (!d) print l }' "$D/$c" > "$D/.t"; cat "$D/.t" > "$D/$c"; rm "$D/.t" ;;
  -D) [ -e "$D/$c" ] || exit 1; shift 2; l="-A $c $(norm "$@")"; grep -qxF -- "$l" "$D/$c" || exit 1
      awk -v l="$l" '!d && $0 == l { d = 1; next } { print }' "$D/$c" > "$D/.t"; cat "$D/.t" > "$D/$c"; rm "$D/.t" ;;
  -S) [ -e "$D/$c" ] || exit 1; case "$c" in FORWARD|INPUT) echo "-P $c DROP" ;; *) echo "-N $c" ;; esac; cat "$D/$c" ;;
  -L) [ -e "$D/$c" ] || exit 1; echo "Chain $c (1 references)"; echo "    pkts      bytes target     prot opt in     out     source               destination"
      awk -v f="$F" '{ printf "%8d %10d RETURN     all  --  *      *       0.0.0.0/0            0.0.0.0/0\n", NR * 100 + f, NR * 6000 }' "$D/$c" ;;
  *) exit 2 ;;
esac
S
cp "$W/bin/iptables" "$W/bin/ip6tables"
mk ipset <<'S'
#!/bin/sh
D=@W@/sets
echo "ipset $*" >> @W@/calls
if [ -s @W@/failon ]; then case "ipset $*" in *"$(cat @W@/failon)"*) exit 1 ;; esac; fi
case "$1" in
  create) n=$2; if [ -e "$D/$n" ]; then case " $* " in *" -exist "*) exit 0 ;; esac; exit 1; fi; shift 2; echo "$*" > "$D/$n" ;;
  destroy) n=$2; [ -e "$D/$n" ] || exit 1; cat @W@/fw4/* @W@/fw6/* 2>/dev/null | grep -q -e "-set $n " && exit 1; rm "$D/$n" ;;
  list) [ "$2" = -n ] && ls "$D" ;;
  *) exit 2 ;;
esac
S
mk uci <<'S'
#!/bin/sh
echo "uci $*" >> @W@/calls
case "$*" in
  "show wireless") cat @W@/uci.conf ;;
  "-q get "*) v=$(sed -n "s/^$3='\(.*\)'\$/\1/p" @W@/uci.conf); [ -n "$v" ] || exit 1; echo "$v" ;;
  "-q -P /var/state get "*) v=$(sed -n "s/^$5='\(.*\)'\$/\1/p" @W@/uci.state); [ -n "$v" ] || exit 1; echo "$v" ;;
  *) exit 1 ;;
esac
S
mk wlanconfig <<'S'
#!/bin/sh
echo "wlanconfig $*" >> @W@/calls
echo "ADDR               AID CHAN TXRATE RXRATE RSSI"
n=$(cat "@W@/sta.$1" 2>/dev/null || echo 0); i=0
while [ "$i" -lt "$n" ]; do i=$((i + 1)); echo "de:ad:be:ef:00:0$((i % 10))    $i    1  72M  65M  -60"; done
S
mk logread <<'S'
#!/bin/sh
echo "logread $*" >> @W@/calls
cat @W@/syslog 2>/dev/null
S

FWD4='-A FORWARD -j CIRCLE_FILTERS
-A FORWARD -j BD_FILTER
-A FORWARD -p tcp -m tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
-A FORWARD -i br-lan -j BLOCKSITE
-A FORWARD -j delegate_forward
-A FORWARD -m physdev --physdev-is-bridged -j ACCEPT
-A FORWARD -i br-lan -o br-guest -j REJECT --reject-with icmp-port-unreachable
-A FORWARD -j DROP'
INP4='-A INPUT -j CIRCLE_INPUT
-A INPUT -j BD_INPUT
-A INPUT -i lo -j ACCEPT
-A INPUT -j delegate_input
-A INPUT -i br-lan -j ACCEPT
-A INPUT -j DROP'
FWD6='-A FORWARD -j CIRCLE_FILTERS
-A FORWARD -j delegate_forward
-A FORWARD -m physdev --physdev-is-bridged -j ACCEPT
-A FORWARD -i br-lan -o br-guest -j REJECT --reject-with icmp6-port-unreachable
-A FORWARD -i br-lan -j ACCEPT'
INP6='-A INPUT -j CIRCLE_INPUT
-A INPUT -i lo -j ACCEPT
-A INPUT -j delegate_input
-A INPUT -j ACCEPT'

port() { mkdir -p "$W/root/sys/class/net/$1/brport"; ln -sfn "../../$2" "$W/root/sys/class/net/$1/brport/bridge"; }
sec() { # name ifname mld network
    {
        echo "wireless.$1=wifi-iface"; echo "wireless.$1.network='$4'"; echo "wireless.$1.mode='ap'"
        echo "wireless.$1.ssid='CANARY-NET'"; echo "wireless.$1.key='CANARY-KEY'"
        [ -z "$3" ] || echo "wireless.$1.mld='$3'"
    } >> "$W/uci.conf"
    echo "wireless.$1.ifname='$2'" >> "$W/uci.state"
}
reset() {
    pkill -f "$W/.*orbi-iotwall.sh" 2>/dev/null; sleep 0.3
    rm -rf "${W:?}/run" "${W:?}/fw4" "${W:?}/fw6" "${W:?}/sets" "${W:?}/root" "${W:?}/etc"
    rm -f "${W:?}/calls" "${W:?}/failon" "${W:?}/pwned" "${W:?}/uci.conf" "${W:?}/uci.state"
    mkdir -p "$W/fw4" "$W/fw6" "$W/sets" "$W/root/sys/class/net/eth5" "$W/etc/init.d" "$W/etc/rc.d"
    echo "$FWD4" > "$W/fw4/FORWARD"; echo "$INP4" > "$W/fw4/INPUT"; echo "$FWD6" > "$W/fw6/FORWARD"; echo "$INP6" > "$W/fw6/INPUT"
    for p in ath0 ath04 mld1 mld3 mld4 eth0 eth1; do port "$p" br-lan; done
    port ath03 br-guest; port mld2 br-guest
    echo "wireless.wifi0=wifi-device" > "$W/uci.conf"; : > "$W/uci.state"
    sec Fh0_2G ath0 "" lan; sec Bh_2G ath02 "" backhaul; sec Fh0_5GL ath1 mld1 lan; sec Fh0_6G ath2 mld1 lan
    sec Fh1_2G ath03 "" guest; sec Fh1_5GL ath12 mld2 guest
    sec FhA1_2G ath04 "" lan; sec FhA1_5GL ath13 mld3 lan; sec FhA1_6G ath23 mld4 lan; sec Bh_6G ath21 mld0 backhaul
    echo 14 > "$W/sta.ath04"
    cat > "$W/syslog" <<'L'
Tue Dec 22 01:30:00 2026 kern.info kernel: [ 100.1] ORBI_IOT drop: IN=br-lan OUT=br-lan PHYSIN=ath04 PHYSOUT=eth0 MAC=de:ad:be:ef:00:01:de:ad:be:ef:00:02:08:00 SRC=10.9.9.9 DST=10.9.9.8 LEN=60 PROTO=TCP SPT=40000 DPT=445 WINDOW=1
Tue Dec 22 01:30:01 2026 kern.info kernel: [ 101.1] ORBI_IOT drop: IN=br-lan OUT=br-lan PHYSIN=ath04 PHYSOUT=eth0 MAC=de:ad:be:ef:00:01 SRC=10.9.9.9 DST=10.9.9.8 LEN=60 PROTO=TCP SPT=40001 DPT=445 WINDOW=1
Tue Dec 22 01:30:02 2026 kern.info kernel: [ 102.1] ORBI_IOT drop: IN=br-lan OUT=br-lan PHYSIN=ath04 PHYSOUT=eth0 MAC=de:ad:be:ef:00:01 SRC=10.9.9.9 DST=10.9.9.8 LEN=60 PROTO=UDP SPT=40001 DPT=137 LEN=40
Tue Dec 22 01:30:03 2026 kern.info kernel: [ 103.1] ORBI_IOT rdrop: IN=br-lan OUT= PHYSIN=ath04 MAC=de:ad:be:ef:00:01 SRC=10.9.9.9 DST=10.9.9.1 LEN=60 PROTO=TCP SPT=40001 DPT=443 WINDOW=1
Tue Dec 22 01:30:04 2026 kern.info kernel: [ 104.1] ORBI_IOT drop6: IN=br-lan OUT=br-lan PHYSIN=ath04 PHYSOUT=eth0 MAC=de:ad:be:ef:00:01 SRC=2001:0db8:0000:0000:0000:0000:0000:0009 DST=2001:0db8:0000:0000:0000:0000:0000:0008 PROTO=ICMPv6 TYPE=128 CODE=0
Tue Dec 22 01:30:05 2026 daemon.info something: ORBI_IOT is mentioned here PROTO=TCP DPT=22 but this is no drop line
L
}

W4F='-A ORBI_IOT -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A ORBI_IOT -m addrtype --dst-type BROADCAST -j RETURN
-A ORBI_IOT -m addrtype --dst-type MULTICAST -j RETURN
-A ORBI_IOT -p udp -m set --match-set orbi_iot_w4 dst,dst -j RETURN
-A ORBI_IOT -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT drop: " --log-level 6
-A ORBI_IOT -j DROP'
W4L='-A ORBI_IOT_LRN -m physdev --physdev-in ath04 -j RETURN
-A ORBI_IOT_LRN -m physdev --physdev-in mld3 -j RETURN
-A ORBI_IOT_LRN -m physdev --physdev-in mld4 -j RETURN
-A ORBI_IOT_LRN -m addrtype --dst-type BROADCAST -j SET --add-set orbi_iot_w4 src,src --exist
-A ORBI_IOT_LRN -m addrtype --dst-type MULTICAST -j SET --add-set orbi_iot_w4 src,src --exist'
W4I='-A ORBI_IOT_IN -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A ORBI_IOT_IN -m addrtype --dst-type BROADCAST -j RETURN
-A ORBI_IOT_IN -m addrtype --dst-type MULTICAST -j RETURN
-A ORBI_IOT_IN -p udp -m multiport --dports 53,67,123 -j RETURN
-A ORBI_IOT_IN -p tcp -m tcp --dport 53 -j RETURN
-A ORBI_IOT_IN -p icmp -j RETURN
-A ORBI_IOT_IN -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT rdrop: " --log-level 6
-A ORBI_IOT_IN -j DROP'
W6F='-A ORBI_IOT -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A ORBI_IOT -p ipv6-icmp -m icmp6 --icmpv6-type 133 -j RETURN
-A ORBI_IOT -p ipv6-icmp -m icmp6 --icmpv6-type 134 -j RETURN
-A ORBI_IOT -p ipv6-icmp -m icmp6 --icmpv6-type 135 -j RETURN
-A ORBI_IOT -p ipv6-icmp -m icmp6 --icmpv6-type 136 -j RETURN
-A ORBI_IOT -d ff00::/8 -j RETURN
-A ORBI_IOT -p udp -m set --match-set orbi_iot_w6 dst,dst -j RETURN
-A ORBI_IOT -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT drop6: " --log-level 6
-A ORBI_IOT -j DROP'
W6L='-A ORBI_IOT_LRN -m physdev --physdev-in ath04 -j RETURN
-A ORBI_IOT_LRN -m physdev --physdev-in mld3 -j RETURN
-A ORBI_IOT_LRN -m physdev --physdev-in mld4 -j RETURN
-A ORBI_IOT_LRN -d ff00::/8 -j SET --add-set orbi_iot_w6 src,src --exist'
W6I='-A ORBI_IOT_IN -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A ORBI_IOT_IN -p ipv6-icmp -j RETURN
-A ORBI_IOT_IN -d ff00::/8 -j RETURN
-A ORBI_IOT_IN -p udp -m multiport --dports 53,123,547 -j RETURN
-A ORBI_IOT_IN -p tcp -m tcp --dport 53 -j RETURN
-A ORBI_IOT_IN -m limit --limit 10/min --limit-burst 10 -j LOG --log-prefix "ORBI_IOT rdrop6: " --log-level 6
-A ORBI_IOT_IN -j DROP'
JF='-A FORWARD -m physdev --physdev-in ath04 --physdev-is-bridged -j ORBI_IOT
-A FORWARD -m physdev --physdev-in mld3 --physdev-is-bridged -j ORBI_IOT
-A FORWARD -m physdev --physdev-in mld4 --physdev-is-bridged -j ORBI_IOT
-A FORWARD -p udp -m physdev --physdev-is-bridged -j ORBI_IOT_LRN'
JI='-A INPUT -m physdev --physdev-in ath04 -j ORBI_IOT_IN
-A INPUT -m physdev --physdev-in mld3 -j ORBI_IOT_IN
-A INPUT -m physdev --physdev-in mld4 -j ORBI_IOT_IN'
# calls that change something, and the only ones of them that are allowed
CHANGES='^([46] -[NAIDFX] |ipset (create|destroy) )'
OWN='^([46] -[NFX] ORBI_IOT(_LRN|_IN)?$|[46] -A ORBI_IOT(_LRN|_IN)? .*|[46] -I (FORWARD|INPUT) [0-9]+ .* -j ORBI_IOT(_LRN|_IN)?$|[46] -D (FORWARD|INPUT) .* -j ORBI_IOT(_LRN|_IN)?$|ipset create orbi_iot_w[46] hash:ip,port family inet6? timeout 20 -exist$|ipset destroy orbi_iot_w[46]$)'
READS='^([46] -[SL] .*|ipset list -n|uci show wireless|uci -q get wireless\.[A-Za-z0-9_]+\.mld|uci -q -P /var/state get wireless\.[A-Za-z0-9_]+\.ifname|wlanconfig [a-z0-9]+ list sta|logread *)$'

# the boot files go to a made-up /etc, never to the real one
E="$W/etc/orbi-iotwall"
iwx() { ORBI_TEST_BIN="$W/bin:$UTIL" ORBI_IOT_RUN="$W/run" ORBI_IOT_TICK="${TICK:-1}" ORBI_IOT_LOOPS="${LOOPS:-0}" ORBI_IOT_ROOT="$W/root" \
        ORBI_IOT_ETC="${ETCDIR:-$E}" ORBI_IOT_INIT="$W/etc/init.d/orbi-iotwall" ORBI_IOT_RCLINK="$W/etc/rc.d/S99zzy-orbi-iotwall" $RUN "$@" 2>&1; }
iw() { iwx "$W/s/orbi-iotwall.sh" "$@"; }        # the copy under test
iwe() { iwx "$E/orbi-iotwall.sh" "$@"; }         # the copy that "install" made
top() { head -n "$3" "$W/fw$1/$2" | LC_ALL=C sort; }                 # the first N lines of a list, sorted
rest() { grep -v -- ' -j ORBI_IOT' "$W/fw$1/$2"; }          # a list without our jumps
stock_ok() { [ "$(rest 4 FORWARD)" = "$FWD4" ] && [ "$(rest 4 INPUT)" = "$INP4" ] && [ "$(rest 6 FORWARD)" = "$FWD6" ] && [ "$(rest 6 INPUT)" = "$INP6" ]; }
pristine() { [ "$(cat "$W/fw4/FORWARD")" = "$FWD4" ] && [ "$(cat "$W/fw4/INPUT")" = "$INP4" ] && [ "$(cat "$W/fw6/FORWARD")" = "$FWD6" ] && [ "$(cat "$W/fw6/INPUT")" = "$INP6" ] &&
             [ -z "$(ls "$W/sets")" ] && ! ls "$W/fw4" "$W/fw6" | grep -q ORBI_IOT; }
chains_ok() { [ "$(cat "$W/fw4/ORBI_IOT" 2>/dev/null)" = "$W4F" ] && [ "$(cat "$W/fw4/ORBI_IOT_LRN" 2>/dev/null)" = "$W4L" ] && [ "$(cat "$W/fw4/ORBI_IOT_IN" 2>/dev/null)" = "$W4I" ] &&
              [ "$(cat "$W/fw6/ORBI_IOT" 2>/dev/null)" = "$W6F" ] && [ "$(cat "$W/fw6/ORBI_IOT_LRN" 2>/dev/null)" = "$W6L" ] && [ "$(cat "$W/fw6/ORBI_IOT_IN" 2>/dev/null)" = "$W6I" ]; }
jumps_ok() { [ "$(top 4 FORWARD 4)" = "$JF" ] && [ "$(top 6 FORWARD 4)" = "$JF" ] && [ "$(top 4 INPUT 3)" = "$JI" ] && [ "$(top 6 INPUT 3)" = "$JI" ] && stock_ok; }
nochange() { ! grep -q -E "$CHANGES" "$W/calls" 2>/dev/null; }
# background checks running: a check forks helpers that carry its command line,
# so only processes whose parent is not itself one of them are counted
keeps() {
    _ps=$(pgrep -f "$W/.*orbi-iotwall.sh keep"); _n=0
    for _p in $_ps; do
        _pp=$(ps -o ppid= -p "$_p" 2>/dev/null | tr -d ' '); [ -n "$_pp" ] || continue
        echo "$_ps" | grep -qx "$_pp" || _n=$((_n + 1))
    done
    echo "$_n"
}
waitfor() { for _i in $(seq 1 60); do eval "$1" && return 0; sleep 0.25; done; return 1; }
readded_is() { [ "$(cat "$W/run/readded" 2>/dev/null)" = "$1" ]; }
front_ok() { [ "$(top 4 FORWARD 4)" = "$JF" ]; }
set4_back() { [ -e "$W/sets/orbi_iot_w4" ] && chains_ok; }
two_ports() { [ "$(grep -c -- '-j ORBI_IOT$' "$W/fw4/FORWARD")" = 2 ] && [ "$(grep -c -- '-j ORBI_IOT$' "$W/fw6/FORWARD")" = 2 ] && [ "$(grep -c physdev-in "$W/fw6/ORBI_IOT_LRN" 2>/dev/null)" = 2 ] &&
              [ "$(grep -c physdev-in "$W/fw4/ORBI_IOT_LRN" 2>/dev/null)" = 2 ] && [ "$(grep -c ORBI_IOT_IN "$W/fw4/INPUT")" = 2 ] && [ "$(grep -c ORBI_IOT_IN "$W/fw6/INPUT")" = 2 ] &&
              [ "$(grep -c . "$W/fw6/ORBI_IOT_IN" 2>/dev/null)" = 7 ] && [ "$(grep -c -- '-j ORBI_IOT_LRN$' "$W/fw6/FORWARD")" = 1 ]; }
one_port() { [ "$(grep -c -- '-j ORBI_IOT$' "$W/fw4/FORWARD")" = 1 ] && [ "$(grep -c -- '-j ORBI_IOT$' "$W/fw6/FORWARD")" = 1 ] && [ "$(grep -c ORBI_IOT_IN "$W/fw6/INPUT")" = 1 ] &&
             grep -q -- '--physdev-in ath04 -j ORBI_IOT_IN$' "$W/fw4/INPUT" && [ "$(grep -c . "$W/fw4/ORBI_IOT_LRN" 2>/dev/null)" = 3 ]; }
# the log line follows the rules by a moment, so it is waited for
port_change_logged() { grep -q "the IoT ports are now ath04 mld3 : IPv4 rules rebuilt" "$W/run/log" && grep -q "the IoT ports are now ath04 mld3 : IPv6 rules rebuilt" "$W/run/log"; }
st_in() { grep -q -- '--physdev-in eth0 ' "$W/fw4/FORWARD"; }
st_gone() { ! st_in; }
# a broken copy is done as soon as one check has failed
bail() { [ -n "${QUIET:-}" ] && [ "$FAIL" -gt 0 ]; }
has() { printf '%s\n' "$O" | grep -q -- "$1"; }
clean_out() { ! printf '%s\n' "$O" | grep -q -e CANARY -e '10\.9\.9\.' -e 'de:ad:be' -e '2001:0db8'; }

suite() {
    # ------------------------------------------------------------ status changes nothing
    CASE="status before ($SH)"; reset; O=$(iw status)
    ok "says not in place, twice, and not running" '[ "$(printf "%s\n" "$O" | grep -c "rules: *NOT in place")" = 2 ] && has "background check: *not running"'
    ok "finds the three IoT ports and counts clients" 'has "IoT ports: *ath04 (14 clients) mld3 (- clients) mld4 (- clients)"'
    ok "changed nothing, wrote nothing" 'nochange && pristine && [ ! -e "$W/run" ]'
    ok "no error text of the shell" '! printf "%s\n" "$O" | grep -q -i -e "create" -e "nonexistent" -e "not found" -e "syntax"'
    ok "only reading calls" '! grep -v -E "$READS" "$W/calls" | grep -q .'
    ok "no name, key or address in the output" 'clean_out'

    bail && return
    # ------------------------------------------------------------ on
    CASE="on ($SH)"; reset; O=$(iw on); [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    ok "six chains exactly as designed" 'chains_ok'
    ok "jumps lead FORWARD and INPUT, both families, stock rules untouched" 'jumps_ok'
    ok "every FORWARD jump of ours is for bridged traffic only" '! grep -h -- " -j ORBI_IOT" "$W/fw4/FORWARD" "$W/fw6/FORWARD" | grep -v -q -- "--physdev-is-bridged"'
    ok "two sets with the 20 s window" '[ "$(cat "$W/sets/orbi_iot_w4")" = "hash:ip,port family inet timeout 20 -exist" ] && [ "$(cat "$W/sets/orbi_iot_w6")" = "hash:ip,port family inet6 timeout 20 -exist" ]'
    ok "only our own chains, jumps and sets were changed" '! grep -E "$CHANGES" "$W/calls" | grep -v -E "$OWN" | grep -q .'
    ok "no jump before its chains were complete" '[ "$(grep -n -E "^4 -I " "$W/calls" | head -n 1 | cut -d: -f1)" -gt "$(grep -n -E "^4 -A ORBI_IOT" "$W/calls" | tail -n 1 | cut -d: -f1)" ] && [ "$(grep -n -E "^6 -I " "$W/calls" | head -n 1 | cut -d: -f1)" -gt "$(grep -n -E "^6 -A ORBI_IOT" "$W/calls" | tail -n 1 | cut -d: -f1)" ]'
    ok "the refusing jumps go in after the learning one" '[ "$(grep -n -E "^4 -I FORWARD .* -j ORBI_IOT$" "$W/calls" | head -n 1 | cut -d: -f1)" -gt "$(grep -n -E "^4 -I FORWARD .* -j ORBI_IOT_LRN$" "$W/calls" | head -n 1 | cut -d: -f1)" ]'
    ok "reports the result and how to undo" 'has "^RESULT: devices on the IoT WiFi network (ath04 mld3 mld4) can no longer open connections" && has "RAM only: a reboot removes it" && has "Undo now: sh .*orbi-iotwall.sh off"'
    ok "shows before and after" 'has "NOT in place" && has "IN PLACE" && has "^-- before" && has "^-- after"'
    ok "background check runs, run dir private" 'kill -0 "$(cat "$W/run/pid")" 2>/dev/null && [ "$(stat -c %a "$W/run")" = 700 ] && [ "$(keeps)" = 1 ]'
    ok "no name, key or address in the output" 'clean_out'

    CASE="status after ($SH)"; : > "$W/calls"; LS1=$(ls "$W/run"); O=$(iw status); [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    ok "in place, check running" '[ "$(printf "%s\n" "$O" | grep -c "rules: *IN PLACE")" = 2 ] && has "running, has put the rules back 0 time"'
    ok "counters come from the right rules" 'has "home devices, refused: *604 / 906$" && has "replies let through: *104 / 106$" && has "discovery answers let through: *404 / 706$" && has "the router itself, refused: *804 / 706$"'
    ok "log summary by protocol and port" 'has "to main: *4 logged (tcp 445 x2, " && has "udp 137 x1" && has "icmpv6 - x1" && has "to the router: *1 logged (tcp 443 x1)$"'
    ok "no name, key or address in the output" 'clean_out'
    ok "status changed nothing and wrote nothing" 'nochange && [ "$(ls "$W/run")" = "$LS1" ] && ! grep -v -E "$READS" "$W/calls" | grep -q .'

    CASE="on twice ($SH)"; O=$(iw on)
    ok "still the same rules, once" 'chains_ok && jumps_ok && [ "$(grep -c ORBI_IOT "$W/fw4/FORWARD")" = 4 ] && [ "$(grep -c ORBI_IOT "$W/fw6/INPUT")" = 3 ]'
    ok "one background check only" '[ "$(keeps)" = 1 ]'
    ok "before shows what was there" 'printf "%s\n" "$O" | sed -n "/^-- before/,/^-- after/p" | grep -q "IN PLACE"'

    bail && return
    # ------------------------------------------------------------ the stock firewall rebuilds its lists
    CASE="rebuild ($SH)"; echo "$FWD4" > "$W/fw4/FORWARD"; echo "$INP4" > "$W/fw4/INPUT"; echo "$FWD6" > "$W/fw6/FORWARD"; echo "$INP6" > "$W/fw6/INPUT"; rm -f "${W:?}"/fw4/ORBI_IOT* "${W:?}"/fw6/ORBI_IOT*
    ok "rules come back by themselves" 'waitfor "chains_ok && jumps_ok"'
    ok "counted and logged per family" 'waitfor "readded_is 2" && grep -q "IPv4 rules were missing or moved: put back for ath04 mld3 mld4 (time 1)" "$W/run/log" && grep -q "IPv6 rules were missing or moved" "$W/run/log"'
    CASE="stock rule inserted above ($SH)"; { echo "-A FORWARD -j NEW_STOCK"; cat "$W/fw4/FORWARD"; } > "$W/fw4/.n"; cat "$W/fw4/.n" > "$W/fw4/FORWARD"; rm -f "${W:?}/fw4/.n"
    ok "jumps move back to the front, still once each" 'waitfor front_ok && [ "$(sed -n 5p "$W/fw4/FORWARD")" = "-A FORWARD -j NEW_STOCK" ] && [ "$(grep -c ORBI_IOT "$W/fw4/FORWARD")" = 4 ]'
    grep -v NEW_STOCK "$W/fw4/FORWARD" > "$W/fw4/.n"; cat "$W/fw4/.n" > "$W/fw4/FORWARD"; rm -f "${W:?}/fw4/.n"
    CASE="one rule of ours deleted ($SH)"; sed -i '6d' "$W/fw4/ORBI_IOT"
    ok "chain is made whole again" 'waitfor "chains_ok && jumps_ok"'
    CASE="a jump of ours deleted ($SH)"; grep -v -- '--physdev-in ath04 -j ORBI_IOT_IN' "$W/fw6/INPUT" > "$W/fw6/.n"; cat "$W/fw6/.n" > "$W/fw6/INPUT"; rm -f "${W:?}/fw6/.n"
    ok "put back" 'waitfor "jumps_ok"'
    CASE="the set is gone ($SH)"; rm -f "${W:?}/sets/orbi_iot_w4"
    ok "noticed and rebuilt" 'waitfor set4_back'
    CASE="a port leaves the bridge ($SH)"; rm -rf "${W:?}/root/sys/class/net/mld4/brport"
    ok "rules follow: two ports left" 'waitfor two_ports && ! grep -q mld4 "$W/fw4/FORWARD" "$W/fw6/INPUT" && stock_ok'
    ok "logged as a change of ports, not counted as put back" 'waitfor port_change_logged && ! grep -q "put back for ath04 mld3 (time" "$W/run/log"'
    O=$(iw status); ok "status agrees" 'has "IoT ports: *ath04 (14 clients) mld3 (- clients) *$" && [ "$(printf "%s\n" "$O" | grep -c "IN PLACE")" = 2 ]'
    port mld4 br-lan
    ok "and back to three" 'waitfor "chains_ok && jumps_ok"'

    bail && return
    # ------------------------------------------------------------ self-test
    CASE="selftest, names that must be refused ($SH)"
    for bad in ath0 ath04 br-lan eth5 eth10 mld3 'eth0;touch' '$(touch)' ''; do
        : > "$W/calls"; O=$(cd "$W" && iw selftest "$bad" 5)
        ok "refused: [$bad]" 'has "PROBLEM: .* is not accepted" && has "Nothing was changed" && nochange && [ ! -e "$W/pwned" ] && [ ! -e "$W/run/selftest" ] && jumps_ok'
    done
    CASE="selftest ($SH)"; R0=$(cat "$W/run/readded"); : > "$W/calls"; iw selftest eth0 1 > "$W/st.out" &
    ok "test jump for the wired port: bridged only, in front, IPv4 FORWARD only" 'waitfor st_in && [ "$(sed -n 1p "$W/fw4/FORWARD")" = "-A FORWARD -m physdev --physdev-in eth0 --physdev-is-bridged -j ORBI_IOT" ] && ! grep -q eth0 "$W/fw4/INPUT" "$W/fw6/FORWARD" "$W/fw6/INPUT"'
    sleep 3
    ok "the background check leaves the test alone" '[ "$(cat "$W/run/readded")" = "$R0" ] && grep -q -- "--physdev-in eth0 " "$W/fw4/FORWARD"'
    wait; O=$(cat "$W/st.out"); [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    ok "ran for at least 5 s, then removed its rule and its mark" 'has "for 5 s the wired port eth0" && has "^RESULT: test rule removed again. Refused during the test: 0 packet" && ! grep -q eth0 "$W/fw4/FORWARD" && [ ! -e "$W/run/selftest" ]'
    ok "the rules are as before, nothing else was touched" 'chains_ok && jumps_ok && [ "$(grep -E "$CHANGES" "$W/calls" | grep -c .)" = 2 ] && [ "$(cat "$W/run/readded")" = "$R0" ]'
    CASE="selftest interrupted ($SH)"; iw selftest eth0 30 > "$W/st.out" & SP=$!
    waitfor st_in; pkill -TERM -f "$W/.*orbi-iotwall.sh selftest"; wait "$SP" 2>/dev/null
    ok "its rule and mark are gone at once" 'waitfor st_gone && [ ! -e "$W/run/selftest" ] && jumps_ok'

    bail && return
    # ------------------------------------------------------------ off
    CASE="off ($SH)"; PD=$(cat "$W/run/pid"); O=$(iw off)
    ok "everything of ours is gone, stock lists exactly as before" 'pristine'
    ok "background check ended, says so" '! kill -0 "$PD" 2>/dev/null && has "^RESULT: the rules are gone" && has "background check ended"'
    sleep 2.5
    ok "nothing comes back afterwards" 'pristine && [ "$(keeps)" = 0 ]'
    O=$(iw off)
    ok "off twice is harmless" 'has "was not running" && has "^RESULT: the rules are gone" && pristine'
    CASE="selftest without on ($SH)"; : > "$W/calls"; O=$(iw selftest eth0 5)
    ok "refused, nothing changed" 'has "PROBLEM: the rules are not in place" && nochange && pristine'

    bail && return
    # ------------------------------------------------------------ together with orbi-wan6
    CASE="orbi-wan6 is first in the IPv6 input list ($SH)"; reset; : > "$W/fw6/ORBI_WAN6"; { echo "-A INPUT -i eth5 -j ORBI_WAN6"; echo "$INP6"; } > "$W/fw6/INPUT"; O=$(iw on)
    ok "its jump stays first, ours follow" '[ "$(sed -n 1p "$W/fw6/INPUT")" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && [ "$(sed -n 2,4p "$W/fw6/INPUT" | LC_ALL=C sort)" = "$JI" ] && [ "$(sed -n 5,99p "$W/fw6/INPUT")" = "$INP6" ]'
    sleep 2.5
    ok "in place, and nobody keeps rebuilding" '[ "$(cat "$W/run/readded")" = 0 ] && iw status | grep -c "IN PLACE" | grep -qx 2'
    O=$(iw off)
    ok "off leaves the other tool's rule alone" '[ "$(cat "$W/fw6/INPUT")" = "$(echo "-A INPUT -i eth5 -j ORBI_WAN6"; echo "$INP6")" ] && [ -e "$W/fw6/ORBI_WAN6" ] && [ "$(cat "$W/fw4/FORWARD")" = "$FWD4" ]'

    bail && return
    # ------------------------------------------------------------ at every boot
    CASE="install ($SH)"; reset; O=$(iw install); [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    ok "the copy, the boot script and its link" 'cmp -s "$W/s/orbi-iotwall.sh" "$E/orbi-iotwall.sh" && [ -x "$E/orbi-iotwall.sh" ] && [ -x "$W/etc/init.d/orbi-iotwall" ] && [ "$(readlink "$W/etc/rc.d/S99zzy-orbi-iotwall")" = "../init.d/orbi-iotwall" ]'
    ok "the boot script starts the installed copy in the background, late in the boot" 'dash -n "$W/etc/init.d/orbi-iotwall" && [ "$(head -n 1 "$W/etc/init.d/orbi-iotwall")" = "#!/bin/sh /etc/rc.common" ] && grep -q "^START=99$" "$W/etc/init.d/orbi-iotwall" && grep -q "^    sh /etc/orbi-iotwall/orbi-iotwall.sh boot >/dev/null 2>&1 </dev/null &$" "$W/etc/init.d/orbi-iotwall"'
    ok "nothing else was written, no rule touched, nothing started" '[ "$(cd "$W/etc" && find . | LC_ALL=C sort | tr "\n" " ")" = ". ./init.d ./init.d/orbi-iotwall ./orbi-iotwall ./orbi-iotwall/orbi-iotwall.sh ./rc.d ./rc.d/S99zzy-orbi-iotwall " ] && nochange && pristine && [ "$(keeps)" = 0 ] && [ ! -e "$W/run" ]'
    ok "says so" 'has "^RESULT: installed" && has "were not touched" && has "Remove: sh .*orbi-iotwall.sh uninstall"'
    O=$(iw status); ok "status: added at every boot, rules not in place" 'has "added at every boot: *yes (installed in " && [ "$(printf "%s\n" "$O" | grep -c "NOT in place")" = 2 ]'
    O=$(iwe install); ok "install again, from the installed copy, is harmless" 'has "^RESULT: installed" && cmp -s "$W/s/orbi-iotwall.sh" "$E/orbi-iotwall.sh" && nochange'
    CASE="boot, the WiFi is not up yet ($SH)"; for p in ath04 mld3 mld4; do rm -rf "${W:?}/root/sys/class/net/$p/brport"; done; mkdir -p "$W/run"; echo ath04 > "$W/run/last"; : > "$W/calls"; O=$(iwe boot)
    sleep 2.5
    ok "the check waits and adds nothing, not even for a port list left from before" 'nochange && pristine && [ "$(keeps)" = 1 ] && [ -z "$O" ] && kill -0 "$(cat "$W/run/pid")" 2>/dev/null'
    CASE="boot, the ports come up one after the other ($SH)"; port ath04 br-lan
    ok "rules for the first port" 'waitfor one_port'
    port mld3 br-lan; port mld4 br-lan
    ok "complete for all three" 'waitfor "chains_ok && jumps_ok"'
    ok "logged as added and as a change of ports, none counted as put back" 'readded_is 0 && grep -q "boot: the rules follow" "$W/run/log" && grep -q "IPv4 rules added for ath04 $" "$W/run/log" && waitfor "grep -q \"the IoT ports are now ath04 mld3 mld4 : IPv6 rules rebuilt\" \"$W/run/log\""'
    CASE="after the boot ($SH)"; echo "$FWD4" > "$W/fw4/FORWARD"; echo "$INP4" > "$W/fw4/INPUT"; echo "$FWD6" > "$W/fw6/FORWARD"; echo "$INP6" > "$W/fw6/INPUT"; rm -f "${W:?}"/fw4/ORBI_IOT* "${W:?}"/fw6/ORBI_IOT*
    ok "a stock rebuild is put right and counted" 'waitfor "chains_ok && jumps_ok" && waitfor "readded_is 2"'
    O=$(iwe status); ok "status of the installed copy" '[ "$(printf "%s\n" "$O" | grep -c "rules: *IN PLACE")" = 2 ] && has "added at every boot: *yes" && has "has put the rules back 2 time"'
    O=$(iwe boot); sleep 1.5
    ok "boot run again: still one check, rules whole" '[ "$(keeps)" = 1 ] && chains_ok && jumps_ok'
    O=$(iwe on)
    ok "on from the installed copy says it comes back at boot" 'has "Installed: it is added again at every boot" && ! has "RAM only" && [ "$(keeps)" = 1 ]'
    CASE="uninstall ($SH)"; : > "$W/calls"; O=$(iwe uninstall)
    ok "the copy, the boot script and the link are gone" '[ ! -e "$E" ] && [ ! -e "$W/etc/init.d/orbi-iotwall" ] && [ ! -L "$W/etc/rc.d/S99zzy-orbi-iotwall" ] && has "^RESULT: no longer added at boot"'
    ok "the rules in place stay and the check goes on" 'nochange && chains_ok && jumps_ok && [ "$(keeps)" = 1 ]'
    O=$(iw status); ok "status: not added at boot any more" 'has "added at every boot: *no$"'
    O=$(iw off); ok "off still clears everything" 'pristine && [ "$(keeps)" = 0 ]'
    O=$(iw uninstall); ok "uninstall twice is harmless" 'has "^RESULT: no longer added at boot"'
    CASE="install where the copy cannot be written ($SH)"; reset; : > "$W/etc/blocker"; O=$(ETCDIR="$W/etc/blocker/x" iw install)
    ok "says so and installs nothing" 'has "^PROBLEM: cannot create" && ! has "^RESULT: installed" && [ ! -e "$W/etc/init.d/orbi-iotwall" ] && [ ! -L "$W/etc/rc.d/S99zzy-orbi-iotwall" ]'

    bail && return
    # ------------------------------------------------------------ things that must be refused
    for f in "6 -A ORBI_IOT -j DROP" "4 -A ORBI_IOT_IN -p icmp" "ipset create orbi_iot_w6" "4 -I INPUT" "6 -I FORWARD 1 -m physdev --physdev-in" "4 -N ORBI_IOT_LRN" "6 -A ORBI_IOT_LRN -m physdev"; do
        CASE="the firewall refuses: $f ($SH)"; reset; echo "$f" > "$W/failon"; O=$(iw on)
        ok "nothing left behind in either family, says so" 'rm -f "$W/failon"; pristine && has "^RESULT: NOT in place" && has "^PROBLEM:" && ! has "^RESULT: devices"'
        ok "no background check started" '[ ! -s "$W/run/pid" ] && [ "$(keeps)" = 0 ]'
    done
    CASE="no IoT network in the configuration ($SH)"; reset; grep -v FhA1_ "$W/uci.conf" > "$W/.n"; cat "$W/.n" > "$W/uci.conf"; rm -f "${W:?}/.n"; O=$(iw on)
    ok "refuses and changes nothing" 'has "PROBLEM: no IoT port found" && has "Nothing was changed" && nochange && pristine'
    O=$(iw status); ok "status says none found" 'has "IoT ports:                none found"'
    CASE="IoT ports not in the home bridge ($SH)"; reset; port ath04 br-guest; rm -rf "${W:?}/root/sys/class/net/mld3/brport" "${W:?}/root/sys/class/net/mld4/brport"; O=$(iw on)
    ok "refuses and changes nothing" 'has "PROBLEM: no IoT port found" && nochange && pristine'
    CASE="an IoT section that points at a main-network port ($SH)"; reset; sed -i "s/^wireless.FhA1_2G.ifname=.*/wireless.FhA1_2G.ifname='ath0'/; s/^wireless.FhA1_5GL.ifname=.*/wireless.FhA1_5GL.ifname='ath1'/" "$W/uci.state"; sed -i "s/^wireless.FhA1_5GL.mld=.*/wireless.FhA1_5GL.mld='mld1'/" "$W/uci.conf"; O=$(iw on)
    ok "the main ports are never taken" '! grep -q -e "physdev-in ath0 " -e "physdev-in mld1 " "$W/fw4/FORWARD" "$W/fw4/INPUT" "$W/fw6/FORWARD" "$W/fw6/INPUT" && has "IoT WiFi network (mld4) can no longer" && [ "$(grep -c -- "-j ORBI_IOT\$" "$W/fw4/FORWARD")" = 1 ]'
    iw off >/dev/null
    CASE="hostile port name in the state ($SH)"; reset; sed -i "s|^wireless.FhA1_2G.ifname=.*|wireless.FhA1_2G.ifname='ath04;touch $W/pwned'|" "$W/uci.state"; O=$(cd "$W" && iw on)
    ok "not used and not run" '[ ! -e "$W/pwned" ] && ! grep -q touch "$W/fw4/FORWARD" && has "IoT WiFi network (mld3 mld4)"'
    iw off >/dev/null
    CASE="odd port name that exists as an interface ($SH)"; reset; port 'ath04;x' br-lan; sed -i "s|^wireless.FhA1_2G.ifname=.*|wireless.FhA1_2G.ifname='ath04;x'|" "$W/uci.state"; O=$(cd "$W" && iw on)
    ok "not used" '! cat "$W"/fw4/* "$W"/fw6/* | grep -q "ath04;x" && has "IoT WiFi network (mld3 mld4)"'
    iw off >/dev/null
    CASE="an IoT section that points at a wired port ($SH)"; reset; sed -i "s|^wireless.FhA1_2G.ifname=.*|wireless.FhA1_2G.ifname='eth0'|" "$W/uci.state"; O=$(iw on)
    ok "a wired port is never taken as an IoT port" '! cat "$W"/fw4/* "$W"/fw6/* | grep -q "physdev-in eth0" && has "IoT WiFi network (mld3 mld4)"'
    iw off >/dev/null
    if ! command -v ipset >/dev/null 2>&1; then
        CASE="a tool is missing ($SH)"; reset; mv "$W/bin/ipset" "$W/bin/ipset.off"; O=$(iw on); O2=$(iw install); mv "$W/bin/ipset.off" "$W/bin/ipset"
        ok "refuses and changes nothing" 'has "PROBLEM: no ipset on this firmware" && nochange && pristine'
        O=$O2; ok "install refuses too" 'has "PROBLEM: no ipset on this firmware" && [ ! -e "$E" ] && [ ! -e "$W/etc/init.d/orbi-iotwall" ] && [ ! -L "$W/etc/rc.d/S99zzy-orbi-iotwall" ]'
    fi
    CASE="wrong word ($SH)"; reset; O=$(iw frobnicate)
    ok "usage, nothing changed" 'has "^usage: sh .* status|on|off|selftest eth0|install|uninstall$" && pristine && [ ! -e "$W/run" ]'

    CASE="off is immediate ($SH)"; reset; TICK=30 iw on >/dev/null; PD=$(cat "$W/run/pid"); T0=$(date +%s%N); iw off >/dev/null; T1=$(date +%s%N)
    ok "ended although its pause was 30 s" '! kill -0 "$PD" 2>/dev/null && [ $(( (T1 - T0) / 1000000 )) -lt 6000 ] && grep -q "background check ended" "$W/run/log" && pristine'
    CASE="a firewall that keeps refusing ($SH)"; reset; echo "conntrack" > "$W/failon"; mkdir -p "$W/run"; LOOPS=20 TICK=0 iw keep; rm -f "$W/failon"
    ok "nothing half-built, and the log is not flooded" 'pristine_but_sets && [ "$(grep -c "could not be put back" "$W/run/log")" -le 4 ] && grep -q "(try 16)" "$W/run/log"'
}
# after a refused build the (empty, unreferenced) sets may stay: they do nothing
pristine_but_sets() { [ "$(cat "$W/fw4/FORWARD")" = "$FWD4" ] && [ "$(cat "$W/fw4/INPUT")" = "$INP4" ] && [ "$(cat "$W/fw6/FORWARD")" = "$FWD6" ] && [ "$(cat "$W/fw6/INPUT")" = "$INP6" ] && ! ls "$W/fw4" "$W/fw6" | grep -q ORBI_IOT; }

UTILS="sh awk sed grep cat tail head tr wc sort basename dirname readlink date sleep mkdir chmod rm cp ln ls rmdir"
FWROOT=$P/extract-v12/rootfs
QEMU=$(command -v qemu-arm)
mkdir -p "$W/gnu" "$W/fw" "$W/sys/bin" "$W/sys/lib"
for a in $UTILS; do ln -s "$(command -v "$a")" "$W/gnu/$a"; done
RAN=""
for SH in dash router-busybox; do
    [ -z "${ONLY:-}" ] || [ "$ONLY" = "$SH" ] || continue
    case "$SH" in
    dash) RUN=dash; UTIL="$W/gnu" ;;
    router-busybox)
        # the router's own BusyBox (ARM, from the unpacked firmware) through qemu-arm
        cp "$FWROOT/bin/busybox" "$W/sys/bin/" 2>/dev/null && cp "$FWROOT/lib/libc.so" "$W/sys/lib/" 2>/dev/null && ln -s libc.so "$W/sys/lib/ld-musl-armhf.so.1"
        if [ -f "$FWROOT/lib/libgcc_s.so.1" ]; then cp "$FWROOT/lib/libgcc_s.so.1" "$W/sys/lib/"; fi
        if [ -z "$QEMU" ] || [ "$("$QEMU" -L "$W/sys" "$W/sys/bin/busybox" echo works 2>/dev/null)" != works ]; then
            echo "note: the router's BusyBox cannot be run here, that pass is skipped"; continue
        fi
        for a in $UTILS; do printf '#!/bin/sh\nexec %s -L %s %s/bin/busybox %s "$@"\n' "$QEMU" "$W/sys" "$W/sys" "$a" > "$W/fw/$a"; chmod +x "$W/fw/$a"; done
        export QEMU_LD_PREFIX="$W/sys"
        RUN="$QEMU -L $W/sys $W/sys/bin/busybox sh"; UTIL="$W/fw" ;;
    esac
    RAN="$RAN $SH"
    cp "$SRC" "$W/s/orbi-iotwall.sh"
    suite
done
echo "passes run:$RAN"
echo "$PASS passed, $FAIL failed"
TOTALFAIL=$FAIL

if [ "${VARIANTS:-0}" = 1 ]; then
    echo "---- deliberately broken copies (each must fail the test)"
    CAUGHT=0; MISSED=0; INVALID=0
    variant() { # name, sed program
        sed "$2" "$SRC" > "$W/s/orbi-iotwall.sh"
        if cmp -s "$SRC" "$W/s/orbi-iotwall.sh"; then INVALID=$((INVALID + 1)); echo "INVALID (the change did not apply): $1"; return; fi
        if ! dash -n "$W/s/orbi-iotwall.sh" 2>/dev/null; then INVALID=$((INVALID + 1)); echo "INVALID (no longer a valid script): $1"; return; fi
        PASS=0; FAIL=0; SH=dash; RUN=dash; UTIL="$W/gnu"; QUIET=1
        suite
        unset QUIET
        if [ "$FAIL" -gt 0 ]; then CAUGHT=$((CAUGHT + 1)); echo "caught ($FAIL checks): $1"; else MISSED=$((MISSED + 1)); echo "NOT CAUGHT: $1"; fi
    }
    variant "a FORWARD jump that is not limited to bridged traffic (would cut the IoT devices off the internet)" 's/--physdev-in "\$p" --physdev-is-bridged -j "\$CF"/--physdev-in "$p" -j "$CF"/'
    variant "the IPv4 chain ends in RETURN instead of DROP" 's/fw 4 -A "\$CF" -j DROP/fw 4 -A "$CF" -j RETURN/'
    variant "the IPv6 chain ends in RETURN instead of DROP" 's/fw 6 -A "\$CF" -j DROP/fw 6 -A "$CF" -j RETURN/'
    variant "the learning chain also learns from IoT ports" 's/fw "\$f" -A "\$CL" -m physdev --physdev-in "\$p" -j RETURN 2>\/dev\/null || ok=0/:/'
    variant "a refused rule leaves a half-built chain" 's/\[ "\$ok" = 1 \] || { remove_fam "\$f"; return 1; }/[ "$ok" = 1 ] || return 1/'
    variant "off leaves a set behind" 's/^    ipset destroy "\$S4" 2>\/dev\/null$/    :/'
    variant "off leaves the learning jump" 's/unjump "\$1" FORWARD "\$CL"; //'
    variant "in-place check ignores where the jumps sit" 's/{ print; next } { exit }/{ print; next }/'
    variant "in-place check ignores the set" 's/ipset list -n 2>\/dev\/null | grep -q -x "\$(setname "\$f")" || return 1/:/'
    variant "jumps go above another tool that insists on being first" 's/END { print n + 1 }/END { print 1 }/'
    variant "self-test accepts any interface name" 's/^        eth\[0-9\]) return 0 ;;$/        *) return 0 ;;/'
    variant "self-test leaves its rule in" 's/^            fw 4 -D FORWARD -m physdev --physdev-in "\$tp" --physdev-is-bridged -j "\$CF" 2>\/dev\/null$/            :/'
    variant "self-test also covers the router itself" 's/^        if fw 4 -I FORWARD "\$(pos 4 FORWARD)" -m physdev --physdev-in "\$tp" --physdev-is-bridged -j "\$CF" 2>\/dev\/null; then$/        if fw 4 -I FORWARD "$(pos 4 FORWARD)" -m physdev --physdev-in "$tp" --physdev-is-bridged -j "$CF" 2>\/dev\/null \&\& fw 4 -I INPUT 1 -m physdev --physdev-in "$tp" -j "$CI"; then/'
    variant "the background check rebuilds during a self-test" 's/^        if ! testing; then$/        if :; then/'
    variant "main-network ports are not excluded" 's/^        echo "\$_others" | grep -qx "\$p" \&\& continue$/        :/'
    variant "odd characters in a port name are accepted" "s/^        ''|\*\[!A-Za-z0-9_-\]\*) return 1 ;;\$/        '') return 1 ;;/"
    variant "any plain name is taken as a WiFi port" 's/^        ath\[0-9\]\*|mld\[0-9\]\*) return 0 ;;$/        *) return 0 ;;/'
    variant "the log summary prints whole log lines" 's/c\[kind "|" pr " " dp\]++/c[kind "|" pr " " dp " " $0]++/'
    variant "address hand-out to IoT devices is not let through" 's/--dports 53,67,123/--dports 53,123/'
    variant "IPv6 neighbour discovery is not let through" 's/fw 6 -A "\$CF" -p ipv6-icmp --icmpv6-type 135 -j RETURN 2>\/dev\/null \&\&//'
    variant "status remembers the ports (writes a file)" 's/^    w=\$(ports)$/    w=$(pick)/'
    variant "a jump goes in before the chains are filled" '/fw "\$f" -N "\$CF" 2>\/dev\/null \&\& fw/a\    fw "$f" -I FORWARD 1 -m physdev --physdev-in "$1" --physdev-is-bridged -j "$CF"; fw "$f" -D FORWARD -m physdev --physdev-in "$1" --physdev-is-bridged -j "$CF"'
    variant "the boot script waits for the script (could hold up a boot)" 's/^    sh \/etc\/orbi-iotwall\/orbi-iotwall.sh boot >\/dev\/null 2>&1 <\/dev\/null &$/    sh \/etc\/orbi-iotwall\/orbi-iotwall.sh boot >\/dev\/null 2>\&1 <\/dev\/null/'
    variant "boot builds from a port list left from before" '/^    boot)$/,/^        ;;$/s/ "\$RUN\/last"//'
    variant "boot leaves a running check and starts a second one" '/^    boot)$/,/^        ;;$/s/kill "\$p" 2>\/dev\/null; sleep 1/:/'
    variant "a change of the IoT ports is counted as put back" 's/^                            elif \[ "\$was" != "\$now" \]; then$/                            elif false; then/'
    variant "the first rules after a boot are not logged as added" 's/^                            if \[ -z "\$was" \]; then$/                            if false; then/'
    variant "uninstall leaves the boot link" 's/^        rm -f "\$RCLINK" "\$INIT" /        rm -f "$INIT" /'
    variant "status never says installed" 's/^at_boot() { .*$/at_boot() { return 1; }/'
    variant "on from the installed copy still says RAM only" 's/\$(at_boot \&\& echo .Installed: it is added again at every boot.. || echo .RAM only: a reboot removes it..)/RAM only: a reboot removes it./'
    variant "install also starts the background check" 's/^        ls -l "\$ETC" "\$INIT" "\$RCLINK" 2>&1 | sed .s\/^\/   \/.$/        sh "$SELF" boot/'
    echo "$CAUGHT caught, $MISSED not caught, $INVALID invalid"
    [ "$MISSED" = 0 ] && [ "$INVALID" = 0 ] || TOTALFAIL=$((TOTALFAIL + 1))
fi
[ "$TOTALFAIL" = 0 ]
