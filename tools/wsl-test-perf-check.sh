#!/bin/bash
# Local test of tools/router/orbi-perf-check.sh with stand-in tools and a made-up
# /sys and /proc. No network, no sudo.
#   bash tools/wsl-test-perf-check.sh
# SHOW=1 in front prints what the script wrote; VARIANTS=1 also runs the
# deliberately broken copies; ONLY=dash limits the passes.
# The stand-ins answer with made-up names and addresses ("CANARY", documentation
# ranges); the point is that none of them reaches the output.
P=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=${PERF_SCRIPT:-$P/tools/router/orbi-perf-check.sh}
W=$(mktemp -d /tmp/perfchk.XXXXXX) || exit 1
case "$W" in /tmp/perfchk.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0; CASE=setup
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; fi; }
export PERF_W=$W

mkdir -p "$W/bin" "$W/empty"
mkroot() {
    rm -rf "${W:?}/root" "${W:?}/state"; mkdir -p "$W/root" "$W/state"
    R=$W/root; N=$R/sys/class/net; E=$R/sys/kernel/debug/ecm
    port() {
        mkdir -p "$N/$1/statistics"; echo "$2" > "$N/$1/carrier"; echo "$3" > "$N/$1/speed"; echo "$4" > "$N/$1/duplex"; echo 1500 > "$N/$1/mtu"
        for f in rx_packets tx_packets rx_errors tx_errors rx_dropped tx_dropped rx_crc_errors rx_bytes tx_bytes; do echo 0 > "$N/$1/statistics/$f"; done
    }
    port eth0 0 -1 unknown; port eth1 1 100 full; port eth2 1 1000 full
    port eth3 0 -1 unknown; port eth4 0 -1 unknown; port eth5 1 10000 full
    echo 1000 > "$N/eth1/statistics/rx_packets"; echo 2000 > "$N/eth1/statistics/tx_packets"
    echo 7 > "$N/eth1/statistics/rx_errors"; echo 5 > "$N/eth1/statistics/rx_crc_errors"
    echo 1000000000 > "$N/eth5/statistics/rx_bytes"; echo 500000000 > "$N/eth5/statistics/tx_bytes"
    mkdir -p "$N/ppp0" "$N/brwan/brif/eth5" "$N/br-lan"; echo 1492 > "$N/ppp0/mtu"; echo 1500 > "$N/brwan/mtu"
    for i in wifi0 wifi1 wifi2 wifi3 mld0 lo; do mkdir -p "$N/$i"; done
    vap() { mkdir -p "$N/$1"; [ -z "$2" ] || echo "$2" > "$N/$1/parent"; }
    # ath2 has no "parent" entry: its radio must come from the name
    vap ath0 wifi0; vap ath01 wifi0; vap ath03 wifi0; vap ath1 wifi1; vap ath12 wifi1; vap ath2 ""; vap ath3 wifi3
    # a network that is switched off: listed as such, not counted, not asked anything
    vap ath04 wifi0; echo down > "$N/ath04/operstate"; echo up > "$N/ath0/operstate"
    mkdir -p "$R/proc/sys/net/ecm" "$R/proc/sys/net/netfilter" "$R/proc/1234" "$R/proc/77" "$E/ecm_db" "$E/ecm_ppe_ipv4" "$E/ecm_sfe_ipv4" "$R/etc" "$R/tmp"
    echo "36000.00 1.00" > "$R/proc/uptime"; echo "1.40 1.20 1.10 2/300 999" > "$R/proc/loadavg"
    printf 'cpu  0 0 0 0 0 0 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0 0 0\ncpu1 0 0 0 0 0 0 0 0 0 0\n' > "$R/proc/stat"
    printf 'sch_fq_codel 20480 1 - Live 0x0\nifb 16384 0 - Live 0x0\necm 1 0 - Live 0x0\nqca_nss_ppe_qdisc 1 0 - Live 0x0\nath_x 1 0 - Live 0x0\n' > "$R/proc/modules"
    echo 0 > "$R/proc/sys/net/ecm/armor_status"
    echo 321 > "$R/proc/sys/net/netfilter/nf_conntrack_count"; echo 65536 > "$R/proc/sys/net/netfilter/nf_conntrack_max"
    echo dnsmasq > "$R/proc/1234/comm"; echo httpd > "$R/proc/77/comm"
    printf '%s\0' /usr/sbin/dnsmasq -c 0 -r /tmp/resolv.conf -o --server=203.0.113.5 -C /etc/dnsmasq.conf > "$R/proc/1234/cmdline"
    printf '# main file\ncache-size=1000   # CANARY comment 198.51.100.7\n  no-negcache\n' > "$R/etc/dnsmasq.conf"
    printf 'nameserver 192.168.77.1\nnameserver 203.0.113.53\nnameserver 2001:db8::53\nsearch CANARY.example\n' > "$R/tmp/resolv.conf"
    echo 155 > "$E/ecm_db/connection_count"; echo 85 > "$E/ecm_ppe_ipv4/accelerated_count"; echo 12 > "$E/ecm_sfe_ipv4/accelerated_count"
    echo 0 > "$W/state/tick"
}

tool() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
# moves the made-up clock on by N seconds: 200 Mbit/s down, 20 up on eth5,
# cpu0 60 % busy (50 % network work), cpu1 10 % busy
tool tick <<'S'
#!/bin/sh
R=$PERF_W/root; n=${1:-1}
u=$(cut -d. -f1 "$R/proc/uptime"); echo "$((u + n)).00 1.00" > "$R/proc/uptime"
f=$R/sys/class/net/eth5/statistics
echo $(( $(cat "$f/rx_bytes") + n * 25000000 )) > "$f/rx_bytes"
echo $(( $(cat "$f/tx_bytes") + n * 2500000 )) > "$f/tx_bytes"
t=$(( $(cat "$PERF_W/state/tick") + n )); echo "$t" > "$PERF_W/state/tick"
printf 'cpu  0 0 0 0 0 0 0 0 0 0\ncpu0 %d 0 0 %d 0 0 %d 0 0 0\ncpu1 %d 0 0 %d 0 0 0 0 0 0\n' $((t * 10)) $((t * 40)) $((t * 50)) $((t * 10)) $((t * 90)) > "$R/proc/stat"
S
tool sleep <<'S'
#!/bin/sh
echo "sleep $*" >> "$PERF_W/calls"
exec "$PERF_W/bin/tick" "${1:-1}"
S
tool ip <<'S'
#!/bin/sh
echo "ip $*" >> "$PERF_W/calls"
case "${IPMODE:-plain}:$*" in
  plain:"-4 route show default") echo "default via 192.168.77.1 dev eth5 proto static metric 10" ;;
  loop:"-4 route show default") echo "default via 127.0.0.1 dev eth5 proto static metric 10" ;;
  plain:"-4 addr show dev eth5"|loop:"-4 addr show dev eth5") printf '7: eth5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n    inet 192.168.77.23/24 brd 192.168.77.255 scope global eth5\n' ;;
  ppp:"-4 route show default") echo "default dev ppp0 scope link" ;;
  ppp:"-4 addr show dev ppp0") printf '9: ppp0: <POINTOPOINT> mtu 1492\n    inet 203.0.113.9 peer 203.0.113.1/32 scope global ppp0\n' ;;
  bridge:"-4 route show default") echo "default via 100.64.3.1 dev brwan" ;;
  bridge:"-4 addr show dev brwan") printf '    inet 100.64.3.77/22 scope global brwan\n' ;;
esac
S
tool ping <<'S'
#!/bin/sh
echo "ping $*" >> "$PERF_W/calls"
c=5; t=""
while [ $# -gt 0 ]; do case "$1" in -c) c=$2; shift ;; -W) shift ;; -q) ;; *) t=$1 ;; esac; shift; done
"$PERF_W/bin/tick" "$c"
echo "PING $t ($t): 56 data bytes"; echo; echo "--- $t ping statistics ---"
case "${PINGMODE:-ok}:$t" in
  lost:*) echo "$c packets transmitted, 0 packets received, 100% packet loss" ;;
  iputils:*) echo "$c packets transmitted, $c received, 0% packet loss, time 4005ms"; echo "rtt min/avg/max/mdev = 8.100/9.449/15.000/1.200 ms" ;;
  ok:192.168.77.1) echo "$c packets transmitted, $((c - 1)) packets received, 20% packet loss"; echo "round-trip min/avg/max = 0.512/0.734/1.201 ms" ;;
  *) echo "$c packets transmitted, $c packets received, 0% packet loss"; echo "round-trip min/avg/max = 8.100/9.449/15.000 ms" ;;
esac
S
tool nslookup <<'S'
#!/bin/sh
echo "nslookup $*" >> "$PERF_W/calls"
[ -z "$NSFAIL" ] || exit 1
f=$PERF_W/state/ns.$1
if [ ! -e "$f" ]; then
    : > "$f"
    awk '{ printf "%.2f 1.00\n", $1 + 0.03 }' "$PERF_W/root/proc/uptime" > "$PERF_W/state/up.new" && cat "$PERF_W/state/up.new" > "$PERF_W/root/proc/uptime"
fi
echo "Server: 127.0.0.1"; echo "Name: $1"; echo "Address: 93.184.216.34"
S
tool ethtool <<'S'
#!/bin/sh
echo "ethtool $*" >> "$PERF_W/calls"
settings() {
    printf 'Settings for %s:\n\tSupported ports: [ TP ]\n\tSupported link modes:   10baseT/Half 10baseT/Full\n\t                        100baseT/Half 100baseT/Full\n\t                        1000baseT/Full\n' "$1"
    for m in $2; do printf '\t                        %s\n' "$m"; done
    printf '\tSupported pause frame use: Symmetric Receive-only\n\tSupports auto-negotiation: Yes\n\tSupported FEC modes: Not reported\n\tAdvertised link modes:  10baseT/Half 10baseT/Full\n\t                        1000baseT/Full\n'
    for m in $2; do printf '\t                        %s\n' "$m"; done
    printf '\tAdvertised pause frame use: Symmetric\n\tAdvertised auto-negotiation: Yes\n\tLink partner advertised link modes:  10baseT/Half 10baseT/Full\n\t                                     100baseT/Half 100baseT/Full\n'
    for m in $3; do printf '\t                                     %s\n' "$m"; done
    printf '\tLink partner advertised pause frame use: No\n\tSpeed: 1000Mb/s\n\tDuplex: Full\n\tAuto-negotiation: on\n\tLink detected: yes\n'
}
case "$1" in
  -a) printf 'Pause parameters for %s:\nAutonegotiate:\ton\nRX:\t\ton\nTX:\t\toff\n' "$2" ;;
  --show-eee) if [ "$2" = eth1 ]; then printf 'EEE Settings for eth1:\n\tEEE status: enabled - active\n\tTx LPI: 0 (us)\n'; else printf 'EEE Settings for %s:\n\tEEE status: disabled\n' "$2"; fi ;;
  -S) if [ "$2" = eth1 ]; then a=5; b=2; else a=0; b=0; fi
      printf 'NIC statistics:\n     rx_packets: 900000\n     rx_crc_err: %s\n     tx_collisions: 0\n     rx_fcs_errors: %s\n     tx_ok_bytes: 12345\n' "$a" "$b" ;;
  eth5) settings eth5 "2500baseT/Full 5000baseT/Full 10000baseT/Full" "1000baseT/Full 10000baseT/Full" ;;
  eth1) settings eth1 "2500baseT/Full" "1000baseT/Full 2500baseT/Full" ;;
  eth2) settings eth2 "2500baseT/Full" "1000baseT/Full" ;;
esac
S
tool tc <<'S'
#!/bin/sh
echo "tc $*" >> "$PERF_W/calls"
case "$*" in
  "qdisc show") printf 'qdisc noqueue 0: dev lo root refcnt 2\nqdisc pfifo_fast 0: dev eth5 root refcnt 2 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1\nqdisc noqueue 0: dev br-lan root refcnt 2\nqdisc mq 0: dev ath0 root\nqdisc pfifo_fast 0: dev ath0 parent :1 bands 3\nqdisc pfifo_fast 0: dev ath0 parent :2 bands 3\nqdisc fq_codel 8001: dev eth1 root refcnt 2 limit 10240p flows 1024\n' ;;
  "-s qdisc show dev "*) printf 'qdisc pfifo_fast 0: root refcnt 2 bands 3 priomap 1 2 2 2\n Sent 500000000 bytes 500000 pkt (dropped 3, overlimits 0 requeues 9)\n backlog 0b 0p requeues 9\n' ;;
esac
S
tool iw <<'S'
#!/bin/sh
echo "iw $*" >> "$PERF_W/calls"
[ "$1 $3" = "dev info" ] || exit 1
ch=""
case "$2" in
  ath0|ath01|ath03) t=AP; ch='channel 1 (2412 MHz), width: 20 MHz, center1: 2412 MHz' ;;
  ath1|ath12) t=AP; ch='channel 40 (5200 MHz), width: 160 MHz, center1: 5250 MHz' ;;
  ath2) t=AP; ch='channel 69 (6295 MHz), width: 320 MHz, center1: 6265 MHz' ;;
  *) t=managed ;;
esac
# the name line carries the words the script looks for elsewhere
printf 'Interface %s\n\tifindex 30\n\twdev 0x1\n\taddr aa:bb:cc:11:22:33\n\tssid CANARY-NET type channel 99 (9999 MHz), width: 77 MHz\n\ttype %s\n' "$2" "$t"
[ -z "$ch" ] || printf '\t%s\n\ttxpower 27.00 dBm\n' "$ch"
S
tool wlanconfig <<'S'
#!/bin/sh
echo "wlanconfig $*" >> "$PERF_W/calls"
[ "$2 $3" = "list sta" ] || exit 1
[ -n "$HANG" ] && [ "$1" = "$HANG" ] && exec /bin/sleep 30
H='ADDR               AID CHAN TXRATE RXRATE RSSI MINRSSI MAXRSSI IDLE  TXSEQ  RXSEQ  CAPS XCAPS ACAPS     ERP    STATE MAXRATE(DOT11) HTCAPS   VHTCAPS ASSOCTIME    IEs   MODE RXNSS TXNSS   PSMODE'
row() { echo "$1    2   40 $2  $3  $4     40      58    0      0   65535   EPs         0       b              0           AWPSM             0gT 00:11:22 RSN WME IEEE80211_MODE_$5   2 2   0"; }
case "$1" in
  ath0) echo "$H"; row 00:11:22:00:00:01 72M 65M -71 11NG_HT20 ;;
  ath03) echo "$H"; row 00:11:22:00:00:02 65M 52M -80 11NG_HT20; row 00:11:22:00:00:03 72M 72M -26 11NG_HT20; row 00:11:22:00:00:04 58M 39M -77 11NG_HT20 ;;
  ath1) echo "$H"; row 00:11:22:00:00:05 1201M 866M -33 11AXA_HE80; row 02:11:22:00:00:06 432M 2401M -62 11BEA_EHT160 ;;
  ath2) echo "$H"; row 02:11:22:00:00:07 3843M 2305M -50 11BEA_EHT320 ;;
  ath12) echo "$H"; row 00:11:22:00:00:08 100M 100M -60 CANARY-x ;;
esac
S
tool cfg80211tool <<'S'
#!/bin/sh
echo "cfg80211tool $*" >> "$PERF_W/calls"
[ $# = 2 ] || { echo "CANARY usage"; exit 1; }
v=1
case "$2" in
  get_bcn_rate) v=1000; [ "$1" != ath1 ] || v=6000 ;;
  g_mgmt_rate|get_mcast_rate) v=1000 ;;
  g_dis_legacy|get_he_ul_ofdma) v=0 ;;
  g_chanutil) case "$1" in wifi0) v=48 ;; wifi1) v=3 ;; *) v=1 ;; esac ;;
  g_ch_util_obss) case "$1" in wifi0) v=31 ;; *) v=0 ;; esac ;;
  get_bintval) v=100 ;;
  get_dtim_period) v=2 ;;
  get_eht_ulmumimo) echo "Invalid command : get_eht_ulmumimo"; exit 1 ;;
esac
echo "$1      $2:$v"
S
tool apstats <<'S'
#!/bin/sh
echo "apstats $*" >> "$PERF_W/calls"
printf 'Radio Level Stats: %s (network CANARY-NET)\nTx Data Packets                 = 100000\nTx Retries                      = 12000\nRx Data Packets = 90000\nRetry network name = CANARY-NET\nTx failures: 37\nChannel Utilization (0-255) = 122\nUnrelated = 5\n' "$3"
S

run() {
    env ORBI_PERF_PATH="${BIN:-$W/bin}:$UTIL" ORBI_PERF_ROOT="$W/root" ORBI_PERF_TLIMIT="${TLM:-5}" \
        IPMODE="${IPMODE:-plain}" PINGMODE="${PINGMODE:-ok}" HANG="${HANG:-}" NSFAIL="${NSFAIL:-}" $RUN "$S" $1 2>&1
}
has() { printf '%s\n' "$O" | grep -q -e "$1"; }
calls() { grep -c -e "$1" "$W/calls" 2>/dev/null; }
READS='^cfg80211tool (ath|wifi)[0-9]+ (g_|get_)[a-z0-9_]+$|^ethtool (-a |--show-eee |-S )?eth[0-9]$|^tc (qdisc show|-s qdisc show dev [a-z0-9]+)$|^ip -4 (route show default|addr show dev [a-z0-9]+)$|^iw dev ath[0-9]+ info$|^wlanconfig ath[0-9]+ list sta$|^apstats -r -i wifi[0-9]$|^ping -c [0-9]+ -W 1 -q [0-9.]+$|^nslookup example\.(com|net|org) 127\.0\.0\.1$|^sleep 3$'
quiet() {
    ok "no made-up name in the output" '! printf "%s\n" "$O" | grep -qi canary'
    ok "no hardware address in the output" '! printf "%s\n" "$O" | grep -qiE "([0-9a-f]{2}:){5}[0-9a-f]{2}"'
    ok "no address in the output" '! printf "%s\n" "$O" | sed "s/(1\.1\.1\.1)//; s/(127\.0\.0\.1)//" | grep -qE "[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|2001:db8|93\.184"'
    ok "no file made, none removed" '[ "$BEFORE" = "$(find "$W/root" | sort)" ]'
    ok "only reading commands were run" '! grep -v -E "$READS" "$W/calls" | grep -q .'
}
fresh() { mkroot; : > "$W/calls"; BEFORE=$(find "$W/root" | sort); }

report_checks() {
    ok "starts and ends" 'has "==== orbi-perf-check v2, mode: report" && has "==== DONE at .*Nothing was changed"'
    ok "no complaint from awk, sed or the shell" '! has "awk:" && ! has "sed:" && ! has "syntax error" && ! has "not found" && ! has "No such file"'
    ok "running time and load" 'has "running for 10.0 h, load 1.40 1.20 1.10"'
    ok "internet port marked, full speed, no remark" 'has "eth5  INTERNET   linked at 10000, full duplex; this port can do 10000, the other end offers 10000$"'
    ok "a link slower than both ends allow is flagged" 'has "eth1  home side  linked at 100, full duplex; this port can do 2500, the other end offers 2500  <-- SLOWER"'
    ok "a slow far end is told apart from a bad cable" 'has "eth2  home side  linked at 1000, full duplex; this port can do 2500, the other end offers 1000  (the device on the other end sets the limit)"'
    ok "unplugged ports" 'has "eth0  home side  nothing connected" && has "eth3  home side  nothing connected" && has "eth4  home side  nothing connected"'
    ok "port counters" 'has "packets in/out 1000/2000, errors in/out 7/0, dropped in/out 0/0, damaged (crc) 5"'
    ok "pause frames and energy saving" 'has "pause frames: in on, out off; energy saving on the link (EEE): enabled - active" && has "(EEE): disabled"'
    ok "the port's own fault counters, only those above zero" 'has "above zero: rx_crc_err=5 rx_fcs_errors=2" && has "above zero: none" && ! has "tx_collisions" && ! has "tx_ok_bytes"'
    ok "way out" 'has "the way out is via: \[ eth5 \]"'
    ok "address kind, packet size, no dial-in" 'has "eth5: address kind LAN , largest packet (MTU) 1500, no dial-in on this router"'
    ok "queue kinds per interface" 'has "^   eth5       pfifo_fast$" && has "^   ath0       mq, pfifo_fast x2$" && has "^   eth1       fq_codel$" && has "^   lo         noqueue$"'
    ok "queue counters of the internet port" 'has "on the internet port eth5" && has "(dropped 3, overlimits 0 requeues 9)"'
    ok "queue modules" 'has "queue modules loaded in the kernel: ifb qca_nss_ppe_qdisc sch_fq_codel $"'
    ok "fast path counters" 'has "tracks: 155, handed to the hardware: 97 \[ ppe_ipv4=85 sfe_ipv4=12 \]"'
    ok "fast path flags" 'has "wait-for-Armor flag (0 = off): 0   wait-for-Circle flag: none"'
    ok "connection table" 'has "connection table: 321 in use of 65536"'
    ok "dnsmasq options from the command line and the file" 'has "cache size) 0 and 1000; asks its servers strictly in order: yes; asks all at once: no"'
    ok "dnsmasq servers" 'has "servers set directly: 1; ignores the resolver file: no"'
    ok "resolver file by address kind" 'has "resolver file lists 3 server(s):" && has " LAN x1" && has " PUBLIC x1" && has " PUBLIC6 x1"'
    ok "radio line" 'has "^-- wifi0: 3 network(s) sending beacons, 4 client(s); channel in use 48 % of the time (other people.s networks: 31 %)"'
    ok "network line without its name" 'has "^   ath0: AP, ch 1 (2412 MHz), 20 MHz wide, 1 client(s) | beacon 1000 kbps, management 1000 kbps, old 11b rates off: 0, multicast rate 1000$"'
    ok "another beacon rate is read per network" 'has "^   ath1: AP, ch 40 (5200 MHz), 160 MHz wide, 2 client(s) | beacon 6000 kbps"'
    ok "client rows" 'has "^         rssi -71  tx 72M       rx 65M       11NG_HT20$" && has "^         rssi -50  tx 3843M     rx 2305M     11BEA_EHT320$"'
    ok "an odd mode word is not passed on" 'has "^   ath12: AP, ch 40 (5200 MHz), 160 MHz wide, 1 client(s)" && has "^         rssi -60  tx 100M      rx 100M      ?$"'
    ok "a switched-off network is listed, not counted and not queried" 'has "^   ath04: switched off$" && [ "$(calls "ath04")" = 0 ]'
    ok "radio from the name when the driver gives none" 'has "^-- wifi2: 1 network(s) sending beacons, 1 client(s)"'
    ok "a client-mode interface is not counted as a network" 'has "^-- wifi3: 0 network(s) sending beacons, 0 client(s)" && has "^   ath3: managed, no channel, 0 client(s)$"'
    ok "switches, first row" 'has "switches on ath0: he_dl_ofdma=1 he_ul_ofdma=0 eht_dl_ofdma=1 eht_ul_ofdma=1 mu_mimo_11ac=1 mu_mimo_11ax=1$"'
    ok "switches, an option the driver does not know" 'has "ul_mu_mimo_11be=? twt=1" && has "beacon_interval=100$" && has "^      dtim=2 ampdu=1 amsdu=1 short_gi=1 uapsd=1$"'
    ok "raw answer shown once" '[ "$(printf "%s\n" "$O" | grep -c "to check the format: ath0      get_bcn_rate:1000")" = 1 ]'
    ok "radio counters: only number lines with the wanted words" 'has "^   counters of wifi0 since it started:$" && has "Tx Retries                      = 12000" && has "Tx failures: 37" && has "Channel Utilization (0-255) = 122" && ! has "Unrelated" && ! has "counters of wifi3"'
}

UTILS="awk sed grep ls cut tr head sort cat date timeout sleep sh"
FWROOT=$P/extract-v12/rootfs
QEMU=$(command -v qemu-arm)
mkdir -p "$W/gnu" "$W/bb" "$W/fw" "$W/sys/bin" "$W/sys/lib"
for a in $UTILS; do ln -s "$(command -v "$a")" "$W/gnu/$a"; done
RAN=""
for SH in dash host-busybox router-busybox; do
    [ -z "${ONLY:-}" ] || [ "$ONLY" = "$SH" ] || continue
    case "$SH" in
    dash) RUN=dash; UTIL="$W/gnu" ;;
    host-busybox)
        command -v busybox >/dev/null 2>&1 || { echo "note: no busybox installed here, that pass is skipped"; continue; }
        for a in $UTILS; do ln -s "$(command -v busybox)" "$W/bb/$a"; done
        RUN="busybox sh"; UTIL="$W/bb" ;;
    router-busybox)
        # the router's own BusyBox (ARM, from the unpacked firmware) through qemu-arm
        cp "$FWROOT/bin/busybox" "$W/sys/bin/" 2>/dev/null && cp "$FWROOT/lib/libc.so" "$W/sys/lib/" 2>/dev/null && ln -s libc.so "$W/sys/lib/ld-musl-armhf.so.1"
        if [ -f "$FWROOT/lib/libgcc_s.so.1" ]; then cp "$FWROOT/lib/libgcc_s.so.1" "$W/sys/lib/"; fi
        if [ -z "$QEMU" ] || [ "$("$QEMU" -L "$W/sys" "$W/sys/bin/busybox" echo works 2>/dev/null)" != works ]; then
            echo "note: the router's BusyBox cannot be run here, that pass is skipped"; continue
        fi
        for a in $UTILS; do printf '#!/bin/sh\nexec %s -L %s %s/bin/busybox %s "$@"\n' "$QEMU" "$W/sys" "$W/sys" "$a" > "$W/fw/$a"; chmod +x "$W/fw/$a"; done
        # this BusyBox's timeout starts "sh" by running itself again; under the
        # emulator that second start needs to be told where its libraries are
        export QEMU_LD_PREFIX="$W/sys"
        RUN="$QEMU -L $W/sys $W/sys/bin/busybox sh"; UTIL="$W/fw" ;;
    esac
    RAN="$RAN $SH"

    # In the BusyBox passes its own ping, nslookup and sleep may run instead of the
    # stand-ins. They are pointed at this machine only, and their figures are not
    # checked there.
    if [ "$SH" = dash ]; then IPM=plain; unset PERF_PING_TARGET; else IPM=loop; export PERF_PING_TARGET=127.0.0.1; fi

    CASE="report ($SH)"; fresh; O=$(IPMODE=$IPM run report)
    [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    report_checks; quiet
    if [ "$SH" = dash ]; then
        ok "ping to the device in front" 'has "in front of the router, 5 times: min/avg/max 0.5/0.7/1.2 ms, lost 1 of 5$"'
        ok "ping to the public server" 'has "public server (1.1.1.1), 10 times: min/avg/max 8.1/9.4/15.0 ms, lost 0 of 10$"'
        ok "traffic and CPU per core" 'has "internet port meanwhile: down 200.0 Mbit/s, up 20.0 Mbit/s$" && has "^      cpu0 busy  60 % (network work  50 %)$" && has "^      cpu1 busy  10 % (network work   0 %)$"'
        ok "lookup times" 'has "lookup of example.com: first time 30 ms, again 0 ms" && has "lookup of example.org: first time 30 ms, again 0 ms"'
        ok "every stand-in was really used" '[ "$(calls "^ping ")" = 2 ] && [ "$(calls "^nslookup ")" = 6 ] && [ "$(calls "^ethtool ")" = 12 ] && [ "$(calls "^apstats ")" = 3 ]'
    else
        ok "ping lines present" '[ "$(printf "%s\n" "$O" | grep -c -E "times: (min/avg/max [0-9.]+/[0-9.]+/[0-9.]+ ms, lost [0-9]+ of [0-9]+|all [0-9]+ lost|no answer from the ping tool)$")" = 2 ]'
        ok "CPU section present" 'has "internet port meanwhile: "'
        ok "lookup lines present" '[ "$(printf "%s\n" "$O" | grep -c "lookup of example")" = 3 ]'
    fi

    CASE="noping ($SH)"; fresh; O=$(IPMODE=$IPM run noping)
    ok "says what it skipped" 'has "pings skipped (noping)" && has "lookups skipped (noping)" && has "==== DONE"'
    ok "no ping line, no lookup line" '! has "times: " && ! has "lookup of"'
    ok "the rest is there" 'has "eth5  INTERNET " && has "switches on ath0" && has "cache size) 0 and 1000"'
    [ "$SH" != dash ] || ok "ping and nslookup were not started" '[ "$(calls "^ping ")" = 0 ] && [ "$(calls "^nslookup ")" = 0 ]'
    quiet

    [ "$SH" = dash ] || continue

    CASE="load ($SH)"; fresh; O=$(run load)
    [ -z "${SHOW:-}" ] || printf '%s\n' "$O"
    ok "part 1" 'has "as it is: ping min/avg/max 8.1/9.4/15.0 ms, lost 0 of 10 | down 200.0 Mbit/s, up 20.0 Mbit/s | busiest core cpu0 60 % (network work 50 %)$"'
    ok "twelve windows" '[ "$(printf "%s\n" "$O" | grep -c " of 12: ping min/avg/max 8.1/9.4/15.0 ms, lost 0 of 5 | down 200.0 Mbit/s, up 20.0 Mbit/s | busiest core cpu0 60 %")" = 12 ]'
    ok "tells when to start, and ends" 'has ">>> NOW start a speed test" && has "mode: load" && has "==== DONE"'
    ok "no report sections in this mode" '! has "wired ports" && ! has "switches on"'
    ok "13 pings, nothing else measured" '[ "$(calls "^ping ")" = 13 ] && [ "$(calls "^cfg80211tool ")" = 0 ]'
    quiet

    CASE="load, every ping lost"; fresh; O=$(PINGMODE=lost run load)
    ok "loss is said, not an empty figure" 'has "as it is: ping all 10 lost | down" && has "1 of 12: ping all 5 lost"'
    CASE="other ping format"; fresh; O=$(PINGMODE=iputils run report)
    ok "figures read from the other format" 'has "5 times: min/avg/max 8.1/9.4/15.0 ms, lost 0 of 5$" && has "10 times: min/avg/max 8.1/9.4/15.0 ms, lost 0 of 10$"'
    quiet

    CASE="dial-in line"; fresh; O=$(IPMODE=ppp run report)
    ok "dial-in recognised, public address" 'has "ppp0: address kind PUBLIC , largest packet (MTU) 1492, dial-in (PPPoE) done by this router"'
    ok "no gateway to ping" 'has "in front of the router: the route names none"'
    ok "no port wrongly marked" '! has "INTERNET "'
    quiet
    CASE="internet port inside a bridge"; fresh; O=$(IPMODE=bridge run report)
    ok "carrier NAT recognised" 'has "brwan: address kind CGNAT , largest packet (MTU) 1500"'
    ok "the bridge member is marked" 'has "eth5  INTERNET   linked at 10000"'
    quiet

    CASE="lookups fail"; fresh; O=$(NSFAIL=1 run report)
    ok "failure is said" 'has "lookup of example.com: first time failed (after 0 ms), again failed (after 0 ms)"'

    CASE="a tool hangs"; fresh; T1=$(date +%s); O=$(HANG=ath0 TLM=2 run report); T2=$(date +%s)
    ok "the run goes on and ends" 'has "==== DONE" && has "^   ath0: AP, ch 1 (2412 MHz), 20 MHz wide, 0 client(s)" && has "^   ath03: AP, ch 1 (2412 MHz), 20 MHz wide, 3 client(s)"'
    ok "within the time limit" '[ $((T2 - T1)) -lt 20 ]'

    CASE="no tools at all"; fresh; O=$(BIN="$W/empty" run report)
    ok "ends anyway" 'has "==== DONE"'
    ok "says what gave nothing" 'has "the way out is via: \[ none \]" && has "(tc gave nothing)" && has "ethtool gave nothing" && has "no answer from the ping tool"'
    ok "question marks, not empty fields" 'has "^-- wifi0: 0 network(s) sending beacons, 0 client(s); channel in use ? % of the time (other people.s networks: ? %)" && has "ath0: kind ?, no channel, 0 client(s)$"'
    ok "files are still read" 'has "connection table: 321 in use of 65536" && has "cache size) 0 and 1000"'
    quiet

    CASE="wrong word"; fresh; O=$(run bogus); RC=$?
    ok "usage, exit 2, nothing done" '[ "$RC" = 2 ] && has "usage:" && ! has "====" && [ ! -s "$W/calls" ]'
done
echo "passes run:$RAN"
echo "$PASS passed, $FAIL failed"

if [ -n "${VARIANTS:-}" ] && [ "$FAIL" = 0 ]; then
    echo "---- deliberately broken copies (each must fail the test)"
    V=$W/variants; mkdir -p "$V"; caught=0; missed=0; invalid=0
    variant() {
        sed "$2" "$S" > "$V/v.sh"
        if cmp -s "$S" "$V/v.sh"; then echo "INVALID (text not found): $1"; invalid=$((invalid + 1)); return; fi
        if ONLY=dash VARIANTS= SHOW= PERF_SCRIPT="$V/v.sh" bash "$0" > "$V/out" 2>&1; then echo "NOT CAUGHT: $1"; missed=$((missed + 1))
        else echo "caught ($(grep -c '^FAIL' "$V/out") checks): $1"; caught=$((caught + 1)); fi
    }
    variant "name line read as a channel line" 's/\$1 == "channel" {/\/channel\/ {/'
    variant "raw ping lines printed" 's#^        /packets transmitted/ {#        { print } /packets transmitted/ {#'
    variant "resolver addresses printed as they are" 's/c\[(\$2 ~ \/:\/) ? cls6(\$2) : cls4(\$2)\]++/c[$2]++/'
    variant "radio counters not limited to number lines" "s/apstats -r -i \"\$r\" | grep -E '[^']*' |/apstats -r -i \"\$r\" | cat |/"
    variant "radio counters not limited to the wanted words" "s/grep -i -E 'retr|fail|drop|discard|util|data packets' |/cat |/"
    variant "far end read from the wrong block" 's/sec = "peer"; hdr = 1/sec = "adv"; hdr = 1/'
    variant "down and up swapped" 's/t2 = \$2; r2 = \$3; x2 = \$4/t2 = $2; r2 = $4; x2 = $3/'
    variant "network work read from the wrong column" 's/S2\[\$1\] = \$8/S2[$1] = $7/'
    variant "internet port not marked" 's/role="INTERNET "/role="home side"/'
    variant "lost pings miscounted" 's/tx - rx, tx$/rx, tx/'
    variant "cache size cut wrongly" 's/v = substr(\$0, 12)/v = substr($0, 11)/'
    variant "queues of one kind not counted" 's/^                c\[d, \$2\]++$/                c[d, $2] = 1/'
    variant "short option for strict order ignored" 's/\$0 == "-o" { print "strict-order"; next }/$0 == "-o" { next }/'
    variant "every network put on the first radio" 's/wifi\[0-9\]) echo "\$_p" ;;/wifi[0-9]) echo wifi0 ;;/'
    variant "noping still pings" 's/if \[ "\$MODE" = noping \]; then echo "   pings skipped (noping)"; return; fi/:/'
    variant "writes a file" 's#^T0=\$(date +%s)$#T0=$(date +%s); : > "$ROOT/tmp/perf.tmp"#'
    variant "calls the driver tool with a value" 's/lim 5 cfg80211tool "\$1" "\$2" | sed -n/lim 5 cfg80211tool "$1" "$2" 1 | sed -n/'
    variant "slow-link remark turned round" 's/if (sp + 0 < lo) printf/if (sp + 0 > lo) printf/'
    variant "client-mode interfaces counted as networks" 's/^                AP,\*)$/                *)/'
    variant "a switched-off network treated like a running one" 's/" = down \]; then$/" = never ]; then/'
    variant "client mode word not checked" 's/if (m !~ \/\^\[A-Z0-9_\]+\$\/) m = "?"/m = m/'
    echo "$caught caught, $missed not caught, $invalid invalid"
    [ "$missed" = 0 ] && [ "$invalid" = 0 ] || FAIL=1
fi
[ "$FAIL" = 0 ]
