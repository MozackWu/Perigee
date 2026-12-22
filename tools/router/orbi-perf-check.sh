#!/bin/sh
# orbi-perf-check v2 - where the router's network and WiFi performance stands.
# Run on the router:
#
#   sh /tmp/orbi-perf-check.sh          report, about 1.5 minutes
#   sh /tmp/orbi-perf-check.sh noping   the same without pings and name lookups
#   sh /tmp/orbi-perf-check.sh load     latency while the line is busy: 10 s as it
#                                       is, then about 60 s during which YOU run a
#                                       speed test or a big download on a computer
#
# Read-only: it changes no setting, stops nothing and writes no file. What it
# sends: pings to the device in front of the router and to one public server
# (1.1.1.1), and six name lookups for example.com/.net/.org through the
# router's own resolver. "noping" sends nothing at all.
#
# The output holds interface names, speeds, counters and option values. Every
# address is replaced by a class word, hardware addresses are masked, network
# names (SSIDs) and command lines are never printed.
export LC_ALL=C
PATH=${ORBI_PERF_PATH:-/usr/sbin:/usr/bin:/sbin:/bin:$PATH}
ROOT=${ORBI_PERF_ROOT:-}
NET=$ROOT/sys/class/net
PROC=$ROOT/proc
ECM=$ROOT/sys/kernel/debug/ecm
TL=${ORBI_PERF_TLIMIT:-8}
MODE=${1:-report}
TARGET=${PERF_PING_TARGET:-1.1.1.1}
case "$TARGET" in ''|*[!0-9.]*) TARGET=1.1.1.1 ;; esac
case "$MODE" in
    report|noping|load) ;;
    *) echo "usage: sh orbi-perf-check.sh [noping|load]"; exit 2 ;;
esac
T0=$(date +%s)

now() { date +%H:%M:%S; }
step() { echo; echo "==== [$(now)] $* ===="; }
rd() { _r=$(cat "$1" 2>/dev/null); echo "${_r:-${2:-?}}"; }
mask() { sed -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'; }
# a tool with a time limit. Through "sh -c": cfg80211tool is a script without a
# #! line, and BusyBox's timeout would start its own ping, not the one in PATH
lim() { _t=$1; shift; timeout "$_t" sh -c '"$@"' lim "$@" 2>/dev/null; }
# one number out of "ath0      get_bcn_rate:1000"; "?" when none came back
num() {
    _v=$(lim 5 cfg80211tool "$1" "$2" | sed -n 's/.*:[ ]*\(-\{0,1\}[0-9][0-9]*\).*/\1/p' | head -n 1)
    echo "${_v:-?}"
}

# awk helpers: the class of an address
SAN='
function cls4(a,   o) {
    split(a, o, ".")
    if (a == "0.0.0.0") return "ANY"
    if (o[1] == 127) return "LOOP"
    if (o[1] == 10 || (o[1] == 192 && o[2] == 168) || (o[1] == 172 && o[2] >= 16 && o[2] <= 31) || (o[1] == 169 && o[2] == 254)) return "LAN"
    if (o[1] == 100 && o[2] >= 64 && o[2] <= 127) return "CGNAT"
    return "PUBLIC"
}
function cls6(a) {
    a = tolower(a)
    if (a == "::1") return "LOOP"
    if (a ~ /^fe[89ab]/) return "LINK6"
    if (a ~ /^f[cd]/) return "ULA6"
    return "PUBLIC6"
}'

# ping N times; only the figures come back, never the address
pingsum() {
    lim $(( $1 + 6 )) ping -c "$1" -W 1 -q "$2" | awk '
        /packets transmitted/ {
            tx = $1
            for (i = 2; i <= NF; i++) if ($i ~ /^received/) rx = ($(i - 1) == "packets" ? $(i - 2) : $(i - 1))
        }
        /min\/avg\/max/ { s = $0; sub(/.*= */, "", s); split(s, v, "/"); mn = v[1] + 0; av = v[2] + 0; mx = v[3] + 0; got = 1 }
        END {
            if (tx == "") { print "no answer from the ping tool"; exit }
            if (!got || rx + 0 == 0) { printf "all %d lost\n", tx; exit }
            printf "min/avg/max %.1f/%.1f/%.1f ms, lost %d of %d\n", mn, av, mx, tx - rx, tx
        }'
}

# counters at one moment: time, bytes in and out on the internet port, CPU times per core
snap() {
    echo "T $(cut -d' ' -f1 "$PROC/uptime" 2>/dev/null) $(rd "$NET/$WAN1/statistics/rx_bytes" 0) $(rd "$NET/$WAN1/statistics/tx_bytes" 0)"
    grep '^cpu[0-9]' "$PROC/stat" 2>/dev/null
}
# two snapshots -> traffic and CPU load in between. $3 = all: every core; top: the busiest
delta() {
    printf '%s\n=\n%s\n' "$1" "$2" | awk -v how="$3" '
        $0 == "=" { second = 1; next }
        $1 == "T" { if (second) { t2 = $2; r2 = $3; x2 = $4 } else { t1 = $2; r1 = $3; x1 = $4 } next }
        /^cpu[0-9]/ {
            tot = 0
            for (i = 2; i <= NF && i <= 9; i++) tot += $i
            if (second) { T2[$1] = tot; I2[$1] = $5 + $6; S2[$1] = $8; order[++n] = $1 }
            else { T1[$1] = tot; I1[$1] = $5 + $6; S1[$1] = $8 }
        }
        END {
            dt = t2 - t1
            if (dt > 0) printf "down %.1f Mbit/s, up %.1f Mbit/s", (r2 - r1) * 8 / dt / 1000000, (x2 - x1) * 8 / dt / 1000000
            else printf "no traffic figure (the clock did not move)"
            best = -1; line = ""
            for (k = 1; k <= n; k++) {
                c = order[k]; d = T2[c] - T1[c]
                if (d <= 0) continue
                b = 100 * (d - (I2[c] - I1[c])) / d; s = 100 * (S2[c] - S1[c]) / d
                line = line sprintf("\n      %s busy %3.0f %% (network work %3.0f %%)", c, b, s)
                if (b > best) { best = b; bs = s; bc = c }
            }
            if (how == "all") printf "%s\n", (line == "" ? "\n      (no CPU figures)" : line)
            else if (best >= 0) printf " | busiest core %s %.0f %% (network work %.0f %%)\n", bc, best, bs
            else printf " | no CPU figures\n"
        }'
}

# ---- the internet port, needed by every mode
ROUTE=$(ip -4 route show default 2>/dev/null)
WDEV=$(printf '%s\n' "$ROUTE" | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }' | sort -u | tr '\n' ' ')
GW=$(printf '%s\n' "$ROUTE" | awk '{ for (i = 1; i < NF; i++) if ($i == "via") { print $(i + 1); exit } }')
case "$GW" in *[!0-9.]*) GW="" ;; esac
WPORTS=""; WAN1=""
for d in $WDEV; do
    case "$d" in *[!A-Za-z0-9_.-]*) continue ;; esac
    [ -n "$WAN1" ] || WAN1=$d
    WPORTS="$WPORTS $d $(ls "$NET/$d/brif" 2>/dev/null | tr '\n' ' ')"
done

ports() {
    step "wired ports (speeds in Mbit/s)"
    n=0
    for d in $(ls "$NET" 2>/dev/null | grep -E '^eth[0-9]+$' | sort); do
        n=$((n + 1))
        role="home side"
        case " $WPORTS " in *" $d "*) role="INTERNET " ;; esac
        if [ "$(rd "$NET/$d/carrier" 0)" != 1 ]; then echo "   $d  $role  nothing connected"; continue; fi
        sp=$(rd "$NET/$d/speed"); du=$(rd "$NET/$d/duplex")
        caps=$(lim 5 ethtool "$d" | awk -v sp="$sp" '
            { hdr = 0 }
            /^[ \t]*Supported link modes:/ { sec = "sup"; hdr = 1 }
            /^[ \t]*Advertised link modes:/ { sec = "adv"; hdr = 1 }
            /^[ \t]*Link partner advertised link modes:/ { sec = "peer"; hdr = 1 }
            hdr { sub(/^[^:]*:/, "") }
            !hdr && /:/ { sec = ""; next }
            sec != "" { m = split($0, w, " "); for (i = 1; i <= m; i++) if (w[i] ~ /^[0-9]+base/ && w[i] + 0 > mx[sec]) mx[sec] = w[i] + 0 }
            END {
                if (NR == 0) exit
                printf "this port can do %s, the other end offers %s", (mx["sup"] ? mx["sup"] : "?"), (mx["peer"] ? mx["peer"] : "? (not told)")
                if (mx["sup"] && mx["peer"] && sp + 0 > 0) {
                    lo = (mx["sup"] < mx["peer"]) ? mx["sup"] : mx["peer"]
                    if (sp + 0 < lo) printf "  <-- SLOWER than both ends allow: check the cable"
                    else if (mx["peer"] < mx["sup"]) printf "  (the device on the other end sets the limit)"
                }
            }')
        echo "   $d  $role  linked at $sp, $du duplex; ${caps:-ethtool gave nothing}"
        S=$NET/$d/statistics
        echo "         packets in/out $(rd "$S/rx_packets")/$(rd "$S/tx_packets"), errors in/out $(rd "$S/rx_errors")/$(rd "$S/tx_errors"), dropped in/out $(rd "$S/rx_dropped")/$(rd "$S/tx_dropped"), damaged (crc) $(rd "$S/rx_crc_errors")"
        pa=$(lim 5 ethtool -a "$d" | awk '$1 == "RX:" { r = $2 } $1 == "TX:" { t = $2 } END { if (r != "" || t != "") printf "in %s, out %s", r, t }')
        ee=$(lim 5 ethtool --show-eee "$d" | sed -n 's/^[[:space:]]*EEE status:[[:space:]]*//p' | head -n 1)
        echo "         pause frames: ${pa:-?}; energy saving on the link (EEE): ${ee:-?}"
        hw=$(lim 5 ethtool -S "$d" | awk -F: '
            NF == 2 && $2 + 0 > 0 && tolower($1) ~ /err|drop|crc|fcs|discard|collision|undersize|oversize|jabber|fragment/ {
                k = $1; gsub(/^[ \t]+|[ \t]+$/, "", k); if (++c <= 10) printf "%s=%d ", k, $2 }')
        echo "         fault counters of the port itself above zero: ${hw:-none}"
    done
    [ "$n" -gt 0 ] || echo "   no eth ports found"
}

internet() {
    step "internet side"
    echo "   the way out is via: [ ${WDEV:-none }]"
    echo "   address kind: PUBLIC = this router is the only NAT; LAN or CGNAT = another NAT sits in front of it"
    for d in $WDEV; do
        case "$d" in *[!A-Za-z0-9_.-]*) continue ;; esac
        case "$d" in ppp*) kind="dial-in (PPPoE) done by this router" ;; *) kind="no dial-in on this router" ;; esac
        k=$(ip -4 addr show dev "$d" 2>/dev/null | awk "$SAN"'$1 == "inet" { a = $2; sub(/\/.*/, "", a); printf "%s ", cls4(a) }')
        echo "   $d: address kind ${k:-none }, largest packet (MTU) $(rd "$NET/$d/mtu"), $kind"
    done
    if [ "$MODE" = noping ]; then echo "   pings skipped (noping)"; return; fi
    if [ -n "$GW" ]; then echo "   ping to the device in front of the router, 5 times: $(pingsum 5 "$GW")"
    else echo "   ping to the device in front of the router: the route names none"; fi
    echo "   ping to a public server ($TARGET), 10 times: $(pingsum 10 "$TARGET")"
}

queues() {
    step "queue management: what orders the packets when a line is full"
    echo "   fq_codel, cake, ppefq_codel, nssfq_codel = keep latency low; pfifo, pfifo_fast, mq, noqueue = plain first in, first out"
    Q=$(lim "$TL" tc qdisc show)
    if [ -z "$Q" ]; then echo "   (tc gave nothing)"
    else
        printf '%s\n' "$Q" | awk '
            $1 == "qdisc" {
                d = ""
                for (i = 3; i < NF; i++) if ($i == "dev") d = $(i + 1)
                if (d == "") next
                if (!(d in seen)) { seen[d] = 1; nm[++n] = d }
                if (!((d, $2) in c)) kinds[d] = kinds[d] (kinds[d] == "" ? "" : " ") $2
                c[d, $2]++
            }
            END {
                for (i = 1; i <= n && i <= 40; i++) {
                    d = nm[i]; m = split(kinds[d], w, " "); s = ""
                    for (j = 1; j <= m; j++) s = s (s == "" ? "" : ", ") w[j] (c[d, w[j]] > 1 ? " x" c[d, w[j]] : "")
                    printf "   %-10s %s\n", d, s
                }
                if (n > 40) printf "   (%d more interfaces)\n", n - 40
            }'
    fi
    for d in $WDEV; do
        case "$d" in *[!A-Za-z0-9_.-]*) continue ;; esac
        echo "-- on the internet port $d, with its counters"
        lim "$TL" tc -s qdisc show dev "$d" | head -n 12 | sed 's/^/   /'
    done
    m=$(awk '{ print $1 }' "$PROC/modules" 2>/dev/null | grep -E '^(sch_|cls_|act_|ifb$)|qdisc' | sort | tr '\n' ' ')
    echo "   queue modules loaded in the kernel: ${m:-none}"
}

fastpath() {
    step "hardware fast path"
    if [ -d "$ECM" ]; then
        a=""; sum=0
        for d in ppe_ipv4 sfe_ipv4 nss_ipv4 ppe_ipv6 sfe_ipv6 nss_ipv6; do
            v=$(cat "$ECM/ecm_$d/accelerated_count" 2>/dev/null)
            case "$v" in ''|*[!0-9]*) continue ;; esac
            a="$a $d=$v"; sum=$((sum + v))
        done
        echo "   connections the engine tracks: $(rd "$ECM/ecm_db/connection_count"), handed to the hardware: $sum [$a ]"
    else
        echo "   engine counters not available"
    fi
    echo "   wait-for-Armor flag (0 = off): $(rd "$PROC/sys/net/ecm/armor_status" none)   wait-for-Circle flag: $(rd "$PROC/sys/net/ecm/circle_status" none)"
    echo "   connection table: $(rd "$PROC/sys/net/netfilter/nf_conntrack_count") in use of $(rd "$PROC/sys/net/netfilter/nf_conntrack_max")"
}

cpu() {
    step "CPU over 3 s, per core"
    A=$(snap); sleep 3; B=$(snap)
    echo "   internet port meanwhile: $(delta "$A" "$B" all)"
}

ms() { _m=$(awk '{ printf "%d", $1 * 1000 + 0.5 }' "$PROC/uptime" 2>/dev/null); echo "${_m:-0}"; }
dns() {
    step "name lookups (DNS)"
    PIDS=$(grep -l '^dnsmasq$' "$PROC"/[0-9]*/comm 2>/dev/null | sed 's#/comm$##; s#.*/##' | sort -n | tr '\n' ' ')
    [ -n "$PIDS" ] || echo "   no dnsmasq program found"
    for p in $PIDS; do
        case "$p" in *[!0-9]*) continue ;; esac
        A=$(cat "$PROC/$p/cmdline" 2>/dev/null | tr '\000' '\n' | awk '
            NR == 1 { next }
            want != "" { print want "=" $0; want = ""; next }
            $0 == "-c" { want = "cache-size"; next }
            $0 == "-r" { want = "resolv-file"; next }
            $0 == "-C" { want = "conf-file"; next }
            $0 == "-S" { want = "server"; next }
            $0 == "-o" { print "strict-order"; next }
            $0 == "-R" { print "no-resolv"; next }
            /^--/ { print substr($0, 3) }')
        CF=$(printf '%s\n' "$A" | sed -n 's/^conf-file=//p' | head -n 1)
        [ -n "$CF" ] || CF=/etc/dnsmasq.conf
        case "$CF" in *[!A-Za-z0-9_./-]*) CF="" ;; esac
        ALL=$(printf '%s\n' "$A"; [ -z "$CF" ] || sed 's/[[:space:]]*#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//' "$ROOT$CF" 2>/dev/null)
        printf '%s\n' "$ALL" | awk '
            /^cache-size=[0-9]+$/ { v = substr($0, 12); if (!(v in cs)) { cs[v] = 1; csl = csl (csl == "" ? "" : " and ") v } }
            /^min-cache-ttl=[0-9]+$/ { ttl = substr($0, 15) }
            $0 == "strict-order" { so = 1 }
            $0 == "all-servers" { al = 1 }
            $0 == "no-resolv" { nr = 1 }
            /^server=/ { sv++ }
            END {
                printf "   dnsmasq: answers it keeps (cache size) %s; asks its servers strictly in order: %s; asks all at once: %s\n", (csl == "" ? "not set (built-in 150)" : csl), (so ? "yes" : "no"), (al ? "yes" : "no")
                printf "            servers set directly: %d; ignores the resolver file: %s%s\n", sv + 0, (nr ? "yes" : "no"), (ttl == "" ? "" : "; shortest keep time " ttl " s")
            }'
        RF=$(printf '%s\n' "$ALL" | sed -n 's/^resolv-file=//p' | head -n 1)
        [ -n "$RF" ] || RF=/etc/resolv.conf
        case "$RF" in *[!A-Za-z0-9_./-]*) RF="" ;; esac
        [ -n "$RF" ] && [ -r "$ROOT$RF" ] || { echo "            resolver file not readable"; continue; }
        awk "$SAN"'
            $1 == "nameserver" { c[($2 ~ /:/) ? cls6($2) : cls4($2)]++; n++ }
            END {
                if (!n) { print "            resolver file: no server listed"; exit }
                printf "            resolver file lists %d server(s):", n
                for (k in c) printf " %s x%d", k, c[k]
                printf "\n"
            }' "$ROOT$RF" 2>/dev/null
    done
    if [ "$MODE" = noping ]; then echo "   lookups skipped (noping)"; return; fi
    for nme in example.com example.net example.org; do
        a=$(ms); lim 6 nslookup "$nme" 127.0.0.1 >/dev/null; r1=$?
        b=$(ms); lim 6 nslookup "$nme" 127.0.0.1 >/dev/null; r2=$?
        c=$(ms)
        [ "$r1" = 0 ] && f1="$((b - a)) ms" || f1="failed (after $((b - a)) ms)"
        [ "$r2" = 0 ] && f2="$((c - b)) ms" || f2="failed (after $((c - b)) ms)"
        echo "   lookup of $nme: first time $f1, again $f2"
    done
    echo "   (the clock used for this ticks every 10 ms)"
}

# which radio an interface belongs to
radio_of() {
    _p=$(cat "$NET/$1/parent" 2>/dev/null)
    case "$_p" in wifi[0-9]) echo "$_p" ;; *) echo "$1" | sed -n 's/^ath\([0-9]\).*/wifi\1/p' ;; esac
}
# kind, channel and width of one interface; its name line is never read out
winfo() {
    lim 5 iw dev "$1" info | awk '
        $1 == "type" { t = $2 }
        $1 == "channel" {
            c = "ch " $2 " " $3 " " $4; gsub(/,/, "", c)
            for (i = 5; i < NF; i++) if ($i == "width:") w = $(i + 1) " MHz wide"
        }
        END { printf "%s, %s%s", (t == "" ? "kind ?" : t), (c == "" ? "no channel" : c), (w == "" ? "" : ", " w) }'
}
SWITCHES="he_dl_ofdma:get_he_dl_ofdma he_ul_ofdma:get_he_ul_ofdma eht_dl_ofdma:get_eht_dlofdma eht_ul_ofdma:get_eht_ulofdma mu_mimo_11ac:get_vhtmubfer mu_mimo_11ax:g_he_mubfer beamforming_11ax:g_he_subfer ul_mu_mimo_11be:get_eht_ulmumimo twt:get_twt_responder airtime_fairness:get_commitatf multicast_to_unicast:g_mcastenhance beacon_interval:get_bintval dtim:get_dtim_period ampdu:get_ampdu amsdu:get_amsdu short_gi:get_shortgi uapsd:get_uapsd"

wifi() {
    step "WiFi: networks per radio, clients, option switches"
    echo "   rssi = how well the router hears the client; tx = rate to the client, rx = from it"
    raw=0
    for r in wifi0 wifi1 wifi2 wifi3; do
        [ -e "$NET/$r" ] || continue
        L=""; nap=0; ncl=0; main=""
        for v in $(ls "$NET" 2>/dev/null | grep -E '^ath[0-9]+$' | sort); do
            [ "$(radio_of "$v")" = "$r" ] || continue
            if [ "$(rd "$NET/$v/operstate" up)" = down ]; then
                L="$L
   $v: switched off"
                continue
            fi
            inf=$(winfo "$v")
            st=$(lim "$TL" wlanconfig "$v" list sta)
            c=$(printf '%s\n' "$st" | grep -c -E '^[0-9a-fA-F]{2}:')
            ncl=$((ncl + c)); x=""
            case "$inf" in
                AP,*)
                    nap=$((nap + 1)); [ -n "$main" ] || main=$v
                    x=" | beacon $(num "$v" get_bcn_rate) kbps, management $(num "$v" g_mgmt_rate) kbps, old 11b rates off: $(num "$v" g_dis_legacy), multicast rate $(num "$v" get_mcast_rate)" ;;
            esac
            L="$L
   $v: $inf, $c client(s)$x"
            rows=$(printf '%s\n' "$st" | awk '$1 ~ /^[0-9a-fA-F][0-9a-fA-F]:/ {
                m = "?"
                for (i = 1; i <= NF; i++) if ($i ~ /^IEEE80211_MODE_/) { m = $i; sub(/^IEEE80211_MODE_/, "", m) }
                if (m !~ /^[A-Z0-9_]+$/) m = "?"
                printf "         rssi %-4s tx %-9s rx %-9s %s\n", $6 + 0, $4 + 0 "M", $5 + 0 "M", m
            }')
            [ -z "$rows" ] || L="$L
$rows"
        done
        echo "-- $r: $nap network(s) sending beacons, $ncl client(s); channel in use $(num "$r" g_chanutil) % of the time (other people's networks: $(num "$r" g_ch_util_obss) %)"
        printf '%s\n' "$L" | sed 1d
        [ -n "$main" ] || continue
        if [ "$raw" = 0 ]; then
            raw=1
            echo "   one raw answer of the driver tool, to check the format: $(lim 5 cfg80211tool "$main" get_bcn_rate | mask | head -n 1 | cut -c1-60)"
        fi
        line="   switches on $main:"; k=0
        for s in $SWITCHES; do
            line="$line ${s%%:*}=$(num "$main" "${s#*:}")"
            k=$((k + 1))
            if [ $((k % 6)) = 0 ]; then echo "$line"; line="     "; fi
        done
        [ "$line" = "     " ] || echo "$line"
        # only lines of the form "words = number" pass, so no name can come through
        ap=$(lim "$TL" apstats -r -i "$r" | grep -E '^[[:space:]A-Za-z0-9()/%_.-]+[=:][[:space:]]*[0-9.]+[[:space:]]*$' |
            grep -i -E 'retr|fail|drop|discard|util|data packets' | head -n 12 | sed 's/^[[:space:]]*/      /')
        [ -z "$ap" ] || { echo "   counters of $r since it started:"; printf '%s\n' "$ap"; }
    done
}

loadmode() {
    step "latency while the line is busy (internet port: ${WAN1:-not found})"
    echo "Part 1: 10 s with the line as it is now."
    A=$(snap); P=$(pingsum 10 "$TARGET"); B=$(snap)
    echo "   as it is: ping $P | $(delta "$A" "$B" top)"
    echo
    echo ">>> NOW start a speed test or a big download on a computer. Measuring for about 60 s."
    i=1
    while [ "$i" -le 12 ]; do
        A=$(snap); P=$(pingsum 5 "$TARGET"); B=$(snap)
        echo "   $i of 12: ping $P | $(delta "$A" "$B" top)"
        i=$((i + 1))
    done
    echo
    echo "How to read it: ping figures in part 2 close to part 1 = the line keeps its"
    echo "latency under load. avg or max higher by tens of ms, or pings lost, while the"
    echo "traffic figures are high = a queue fills up somewhere on the way."
    echo "The traffic figures come from the port's own counters; if they stay near 0"
    echo "during a speed test, the hardware path is not counted there."
}

echo "==== orbi-perf-check v2, mode: $MODE, started $(now) ===="
[ -f "$ROOT/etc/orbi-build" ] && cat "$ROOT/etc/orbi-build"
echo "running for $(awk '{ printf "%.1f h", $1 / 3600 }' "$PROC/uptime" 2>/dev/null), load $(cut -d' ' -f1-3 "$PROC/loadavg" 2>/dev/null)"
case "$MODE" in
    load)
        echo "This run takes about 75 seconds. It is over when you see ==== DONE."
        loadmode ;;
    *)
        echo "This run takes about 1.5 minutes. It is over when you see ==== DONE."
        ports; internet; queues; fastpath; cpu; dns; wifi ;;
esac
echo
echo "==== DONE at $(now), took $(( $(date +%s) - T0 )) s. Nothing was changed. Copy everything from the first ==== line to here. ===="
