#!/bin/sh
# orbi-sys-exposure v3 - what the internet side can reach, and who starts what.
#
#   sh /tmp/orbi-sys-exposure.sh
#
# Read-only: it lists firewall rules, routes, /proc and a few status queries,
# and prints. It changes no setting, stops nothing and writes no file. It takes
# about 6 s (five process samples 1 s apart).
#
# Output holds interface names, firewall chain names, ports, program names and
# counts. Every address is replaced by a class word (LAN, PUBLIC, CGNAT, LOOP,
# MCAST, MASK, ANY, IP6, MAC), rule comments are dropped and command lines are
# never printed.
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands first
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
V6CONF=${ORBI_TEST_V6CONF:-/proc/sys/net/ipv6/conf}
T0=$(date +%s)

step() { echo; echo "==== [$(date +%H:%M:%S)] $* ===="; }

# awk helpers: address class, and a rule line with every address replaced
SAN='
function cls4(a,   o) {
    split(a, o, ".")
    if (a == "0.0.0.0") return "ANY"
    if (o[1] == 127) return "LOOP"
    if (o[1] == 10 || (o[1] == 192 && o[2] == 168) || (o[1] == 172 && o[2] >= 16 && o[2] <= 31) || (o[1] == 169 && o[2] == 254)) return "LAN"
    if (o[1] == 100 && o[2] >= 64 && o[2] <= 127) return "CGNAT"
    if (o[1] >= 224 && o[1] <= 239) return "MCAST"
    if (o[1] == 255) return "MASK"
    return "PUBLIC"
}
function cls6(a) {
    a = tolower(a)
    if (a == "::" || a == "") return "ANY"
    if (a == "::1") return "LOOP"
    if (a ~ /^fe[89ab]/) return "LINK6"
    if (a ~ /^f[cd]/) return "ULA6"
    if (a ~ /^ff/) return "MCAST6"
    return "PUBLIC6"
}
function san(s,   out, a) {
    gsub(/--comment +"[^"]*"/, "", s); gsub(/--comment +[^ ]+/, "", s)
    gsub(/[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]/, "MAC", s)
    out = ""
    while (match(s, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) {
        a = substr(s, RSTART, RLENGTH)
        out = out substr(s, 1, RSTART - 1) cls4(a); s = substr(s, RSTART + RLENGTH)
    }
    s = out s
    gsub(/[0-9A-Fa-f]*:[0-9A-Fa-f:]*:[0-9A-Fa-f]*/, "IP6", s)
    gsub(/  +/, " ", s)
    return s
}'

# one line of /proc/<pid>/stat: the name sits in parentheses and may hold spaces
PARSE='
function parse(s,   p, q, i, n, f) {
    p = index(s, "("); q = 0
    for (i = length(s); i > 0; i--) if (substr(s, i, 1) == ")") { q = i; break }
    if (!p || !q) return 0
    pid = substr(s, 1, p - 2); name = substr(s, p + 1, q - p - 1)
    n = split(substr(s, q + 2), f, " ")
    state = f[1]; ppid = f[2]; rss = f[22]
    return 1
}'

echo "==== orbi-sys-exposure v3 ===="

step "internet side"
W4=$(ip -4 route show default 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }' | sort -u | tr '\n' ' ')
W6=$(ip -6 route show default 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }' | sort -u | tr '\n' ' ')
echo "   default route leaves via: IPv4 [ ${W4:-none }]   IPv6 [ ${W6:-none }]"
echo "-- kind of IPv4 address on that interface (PUBLIC = reachable from the internet; LAN or CGNAT = behind another NAT)"
for i in $W4; do
    ip -4 addr show dev "$i" 2>/dev/null | awk -v i="$i" "$SAN"'
        $1 == "inet" { a = $2; sub(/\/.*/, "", a); printf "   %s: %s\n", i, cls4(a); n++ }
        END { if (!n) printf "   %s: no IPv4 address\n", i }'
done
[ -n "$W4" ] || echo "   no default route"
echo "-- IPv6 addresses per interface, by kind (PUBLIC6 = reachable from the internet, ULA6 = home only, LINK6 = same cable only)"
ip -6 addr show 2>/dev/null | awk "$SAN"'
    /^[0-9]+:/ { i = $2; sub(/:$/, "", i); sub(/@.*/, "", i) }
    $1 == "inet6" && i != "lo" { a = $2; sub(/\/.*/, "", a); c[i " " cls6(a)]++ }
    END { n = 0; for (k in c) { printf "   %s: %d\n", k, c[k]; n++ } if (!n) print "   none" }' | sort
for i in $(printf '%s\n' $W4 $W6 | sort -u); do
    echo "   IPv6 switched off on $i (1 = yes): $(cat "$V6CONF/$i/disable_ipv6" 2>/dev/null || echo unknown)"
done

step "listening on every interface, by address family"
netstat -lntup 2>/dev/null | awk '
    $1 ~ /^(tcp|udp)/ {
        a = $4; n = split(a, p, ":"); port = p[n]; host = substr(a, 1, length(a) - length(port) - 1)
        if (host == "0.0.0.0") fam = "IPv4 only"; else if (host == "::" || host == "") fam = "IPv6 (usually IPv4 too)"; else next
        prog = $NF; if (prog !~ /\//) prog = "-"; sub(/^[0-9]*\//, "", prog)
        k = $1 " " port " " fam " " prog
        if (!(k in seen)) { seen[k] = 1; printf "   %-4s %6s  %-24s %s\n", $1, port, fam, prog; c++ }
    }
    END { if (!c) print "   none, or netstat gave nothing" }' | sort -k1,1 -k2,2n

fw_walk() {
    R=$($1 -S 2>/dev/null)
    if [ -z "$R" ]; then echo "   ($1 gave nothing)"; return; fi
    printf '%s\n' "$R" | awk "$SAN"'
        $1 == "-P" { pol[$2] = $3; next }
        $1 == "-N" { n[$2] += 0; next }
        $1 == "-A" { n[$2]++; rule[$2, n[$2]] = $0 }
        END {
            printf "   policies: INPUT %s, FORWARD %s, OUTPUT %s\n", pol["INPUT"], pol["FORWARD"], pol["OUTPUT"]
            q[1] = "INPUT"; seen["INPUT"] = 1; head = 1; tail = 1; shown = 0
            while (head <= tail) {
                c = q[head++]; hid = 0
                printf "   %s (%d rules)\n", c, n[c]
                for (i = 1; i <= n[c]; i++) {
                    r = rule[c, i]; t = ""; m = split(r, w, " ")
                    for (k = 1; k < m; k++) if (w[k] == "-j" || w[k] == "-g") t = w[k + 1]
                    if (t == "" || t == "LOG" || t == "NFLOG" || t == "RETURN" || t ~ /DROP|REJECT/) {
                        body = r; sub(/^-A [^ ]+ ?/, "", body)
                        if (t ~ /DROP|REJECT/ && body ~ /^-j [A-Za-z0-9_]+( --reject-with [a-z0-9-]+)?$/) { shown++; if (shown <= 170) print "      (all the rest: " t ")" }
                        else hid++
                        continue
                    }
                    if (t != "ACCEPT" && (t in n) && !(t in seen)) { seen[t] = 1; q[++tail] = t }
                    sub(/^-A [^ ]+ ?/, "", r)
                    shown++
                    if (shown <= 170) print "      " san(r)
                }
                if (hid) printf "      (%d conditional drop, reject, log or return rules not shown)\n", hid
            }
            if (shown > 170) printf "   (%d more lines cut)\n", shown - 170
        }'
}

step "IPv4 firewall: every rule on the way in that can accept or pass on a packet"
fw_walk iptables
step "IPv6 firewall: the same"
fw_walk ip6tables

if command -v nft >/dev/null 2>&1; then
    # this firmware's iptables is the nftables-backed one, so the lists above
    # show up here again as tables; only anything else would be an extra rule set
    NFT=$(nft list tables 2>/dev/null | grep .)
    NFTX=$(echo "$NFT" | grep . | grep -v -E '^table (ip|ip6) (filter|nat|mangle|raw|security)$|^table bridge (filter|nat|broute)$|^table arp filter$')
    echo "   nftables: $(echo "$NFT" | grep -c .) tables; not part of the lists above: $(echo "$NFTX" | grep -c .) $(echo "$NFTX" | grep -E '^table [a-z0-9]+ [A-Za-z0-9_.-]+$' | sed 's/^table //' | tr '\n' ',' | sed 's/,$//; s/^/[ /; s/$/ ]/; s/^\[  \]$//')"
else
    echo "   nftables: tool not present"
fi

step "address redirects (nat table), and the ports in the sets they use"
iptables -t nat -S 2>/dev/null | awk "$SAN"'
    $1 == "-A" && / -j (DNAT|REDIRECT)/ { r = $0; sub(/^-A /, "", r); n++; if (n <= 24) print "   " san(r) }
    END { if (!n) print "   none"; else if (n > 24) print "   (" n - 24 " more)" }'
for s in $(ipset list -n 2>/dev/null); do
    case "$s" in
        *[!A-Za-z0-9_.-]*) continue ;;
        *_wan_tcp|*_wan_udp|*_lan_tcp|*_lan_udp)
            m=$(ipset list "$s" 2>/dev/null | awk 'f && /^[0-9-]+$/ { printf "%s ", $1 } /^Members:/ { f = 1 }')
            echo "   set $s: ${m:-empty}" ;;
    esac
done

step "TCP connections open right now: program and where the other end is"
netstat -ntp 2>/dev/null | awk "$SAN"'
    $1 ~ /^tcp/ && $6 == "ESTABLISHED" {
        a = $5; n = split(a, p, ":"); h = substr(a, 1, length(a) - length(p[n]) - 1)
        if (match(h, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/)) k = cls4(substr(h, RSTART)); else k = cls6(h)
        prog = $NF; if (prog !~ /\//) prog = "(not shown)"; sub(/^[0-9]*\//, "", prog)
        c[prog " -> " k]++; t++
    }
    END { for (k in c) printf "   %3d  %s\n", c[k], k; if (!t) print "   none, or this netstat does not show programs" }' | sort -k2

step "who started what (program names; x2 = two copies)"
cat /proc/[0-9]*/stat 2>/dev/null | awk "$PARSE"'
    parse($0) { nm[pid] = name; pp[pid] = ppid; mem[pid] = rss }
    END {
        for (p in nm) {
            if (mem[p] == 0) continue
            chain = ""; q = pp[p]; d = 0
            while (q > 1 && (q in nm) && d < 6) { chain = nm[q] (chain == "" ? "" : " > " chain); q = pp[q]; d++ }
            if (chain == "") chain = "(top level)"
            c[chain "\t" nm[p]]++
        }
        for (k in c) print k "\t" c[k]
    }' | sort | awk -F'\t' '
    function flush() { if (cur != "") print "   " cur ": " line }
    $1 != cur { flush(); cur = $1; line = "" }
    { line = line (line == "" ? "" : ", ") $2 ($3 > 1 ? " x" $3 : "") }
    END { flush() }'

step "restarted automatically by the supervisor (monit)"
grep -h -i '^ *check ' /etc/monit.d/* /tmp/etc/monit.d/* 2>/dev/null | awk '{ printf "%s%s:%s", (NR % 5 == 1 ? "   " : "  "), $2, $3; if (NR % 5 == 0) printf "\n" } END { if (NR % 5) printf "\n"; print "   (" NR " entries)" }'

step "service containers and the security service"
NAMES=$(lxc-ls 2>/dev/null | tr -s ' \t\n' ' ')
[ -n "$NAMES" ] || NAMES="armor-bd spc-circle"
for s in $NAMES; do
    case "$s" in *[!A-Za-z0-9_.-]*) continue ;; esac
    st=$(lxc-info -n "$s" -s 2>/dev/null | awk '{ print $2 }')
    echo "   container $s: ${st:-no answer}"
done
show() {
    v=$(d2 -s "$2" 2>/dev/null | head -n 1)
    case "$v" in ''|*[!A-Za-z0-9_.-]*) v="(no simple value)" ;; esac
    echo "   $1: $v"
}
show "security service" 'armorcfg[0].BDService'
show "router mode" 'general[0].RouterMode'

step "what keeps the load figure up: tasks seen running (R) or waiting on the kernel (D), summed over 5 samples"
i=0; S=""
while [ $i -lt 5 ]; do
    S="$S
$(cat /proc/[0-9]*/task/[0-9]*/stat 2>/dev/null)"
    i=$((i + 1)); sleep 1
done
echo "   load now: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
printf '%s\n' "$S" | awk "$PARSE"'
    parse($0) { if ((state == "R" || state == "D") && name != "cat") c[state " " name]++ }
    END { n = 0; for (k in c) { printf "%4d  %s\n", c[k], k; n++ } if (!n) print "   0  none seen" }' | sort -rn | head -n 15 | sed 's/^/   /'

echo
echo "==== DONE at $(date +%H:%M:%S), took $(( $(date +%s) - T0 )) s. Copy everything from the first ==== line to here. ===="
