#!/bin/sh
# orbi-sys-inventory v1 - what is running on the router and what it costs.
#
#   sh /tmp/orbi-sys-inventory.sh
#
# Read-only: it reads /proc, lists boot scripts and listening ports, and prints.
# It changes no setting, stops nothing and writes no file. It takes about 8 s
# (two CPU samples 5 s apart).
#
# Output holds program names, memory, CPU share and port numbers only: no
# command lines (they can hold keys), no addresses, no device or network names.
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
T0=$(date +%s)
INTERVAL=${ORBI_INV_INTERVAL:-5}

step() { echo; echo "==== [$(date +%H:%M:%S)] $* ===="; }

echo "==== orbi-sys-inventory v1 ===="
[ -r /etc/orbi-build ] && tr '\n' ' ' < /etc/orbi-build && echo
echo "up: $(cut -d' ' -f1 /proc/uptime 2>/dev/null) s    load: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)    cpus: $(grep -c '^processor' /proc/cpuinfo 2>/dev/null)"

step "memory (MB)"
awk '/^(MemTotal|MemFree|MemAvailable|Buffers|Cached|Shmem|Slab|SUnreclaim):/ { printf "   %-14s %7.1f\n", $1, $2 / 1024 }' /proc/meminfo 2>/dev/null
echo "-- RAM disk (/tmp) use"
df -k /tmp 2>/dev/null | awk 'NR > 1 { printf "   used %.1f MB of %.1f MB\n", $3 / 1024, $2 / 1024 }'

step "sampling CPU for ${INTERVAL} s"
C1=$(head -n 1 /proc/stat 2>/dev/null)
A=$(cat /proc/[0-9]*/stat 2>/dev/null)
sleep "$INTERVAL"
C2=$(head -n 1 /proc/stat 2>/dev/null)
B=$(cat /proc/[0-9]*/stat 2>/dev/null)

echo "-- whole system"
printf '%s\n%s\n' "$C1" "$C2" | awk '
    { tot = 0; for (i = 2; i <= NF; i++) tot += $i; idle = $5 + $6; if (NR == 1) { t1 = tot; i1 = idle } else { t2 = tot; i2 = idle } }
    END { d = t2 - t1; if (d > 0) printf "   busy %.1f %%   (ticks in window: %d)\n", 100 * (d - (i2 - i1)) / d, d; else print "   no reading" }'

# one line per process from /proc/<pid>/stat: the program name sits in
# parentheses and may hold spaces, so cut at the last ")"
PARSE='
function parse(s,   p, q, i, n, rest, f) {
    p = index(s, "("); q = 0
    for (i = length(s); i > 0; i--) if (substr(s, i, 1) == ")") { q = i; break }
    if (!p || !q) return 0
    pid = substr(s, 1, p - 2); name = substr(s, p + 1, q - p - 1)
    n = split(substr(s, q + 2), f, " ")
    ticks = f[12] + f[13]; rss = f[22] * 4; ppid = f[2]
    return 1
}'

step "programs by CPU over the window (share of one core)"
{ printf '%s\n' "$A"; echo "@@"; printf '%s\n' "$B"; } | awk -v hz="$(getconf CLK_TCK 2>/dev/null || echo 100)" -v secs="$INTERVAL" "$PARSE"'
    $0 == "@@" { second = 1; next }
    parse($0) { if (!second) before[pid] = ticks; else if (pid in before) { d = ticks - before[pid]; if (d > 0) { use[name] += d; cnt[name]++ } } }
    END { for (n in use) printf "%8.1f %%  %s%s\n", 100 * use[n] / (hz * secs), n, (cnt[n] > 1 ? " x" cnt[n] : "") }' |
    sort -rn | head -n 20 | sed 's/^/   /'
echo "   (anything not listed used no measurable CPU in the window)"

step "programs by memory (resident MB; instances grouped by name)"
printf '%s\n' "$B" | awk "$PARSE"'
    parse($0) { if (rss > 0) { mem[name] += rss; cnt[name]++; tk[name] += ticks; all += rss } }
    END { for (n in mem) printf "%9.1f  %-18s x%-3d cpu-since-start %d s\n", mem[n] / 1024, n, cnt[n], tk[n] / 100
          printf "%9.1f  TOTAL (shared pages are counted once per program, so this overstates)\n", all / 1024 }' |
    sort -rn | sed 's/^/   /'

step "boot scripts that are enabled (/etc/rc.d)"
ls /etc/rc.d 2>/dev/null | grep '^S' | sed 's/^S\([0-9]*\)\(.*\)/\1 \2/' | sort -n | awk '{ printf "%s%s", (NR % 6 == 1 ? "   " : "  "), $2; if (NR % 6 == 0) printf "\n" } END { if (NR % 6) printf "\n"; print "   (" NR " scripts)" }'

step "listening ports (all = every interface, local = this router only, one-if = one interface)"
LIST=$(netstat -lntup 2>/dev/null) || LIST=$(netstat -lntu 2>/dev/null)
if [ -n "$LIST" ]; then
    printf '%s\n' "$LIST" | awk '
        $1 ~ /^(tcp|udp)/ {
            a = $4; n = split(a, p, ":"); port = p[n]; host = substr(a, 1, length(a) - length(port) - 1)
            scope = (host == "0.0.0.0" || host == "::" || host == "*" || host == "") ? "all" : ((host ~ /^127\./ || host == "::1") ? "local" : "one-if")
            prog = $NF; if (prog !~ /\//) prog = "-"; sub(/^[0-9]*\//, "", prog)
            key = $1 " " port " " scope " " prog
            if (!(key in seen)) { seen[key] = 1; printf "   %-5s %6s  %-7s %s\n", $1, port, scope, prog }
        }' | sort -k1,1 -k2,2n
else
    echo "   (netstat gave nothing)"
fi

step "TCP connections open right now, per program (counts only)"
netstat -ntp 2>/dev/null | awk '
    $1 ~ /^tcp/ && $6 == "ESTABLISHED" { prog = $NF; if (prog !~ /\//) prog = "(not shown)"; sub(/^[0-9]*\//, "", prog); c[prog]++; n++ }
    END { for (p in c) printf "   %4d  %s\n", c[p], p; if (!n) print "   none, or this netstat does not show programs" }' | sort -rn

echo
echo "==== DONE at $(date +%H:%M:%S), took $(( $(date +%s) - T0 )) s. Copy everything from the first ==== line to here. ===="
