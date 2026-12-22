#!/bin/bash
# Local test of tools/router/orbi-wan6.sh with a stand-in ip6tables. No network, no sudo.
#   bash tools/wsl-test-wan6.sh
SRC=${SRC:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/tools/router/orbi-wan6.sh}
W=$(mktemp -d /tmp/wan6test.XXXXXX) || exit 1
case "$W" in /tmp/wan6test.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'pkill -f "$W/.*orbi-wan6.sh keep" 2>/dev/null; rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; fi; }

mkdir -p "$W/bin" "$W/s" "$W/fw"
cp "$SRC" "$W/s/orbi-wan6.sh"
mk() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
# stand-in ip6tables: one file of "-A CHAIN ..." lines per chain
mk ip6tables <<S
#!/bin/sh
D=$W/fw
echo "\$*" >> $W/calls
[ "\$1" = -w ] && shift
if [ -s $W/failon ]; then case "\$*" in *"\$(cat $W/failon)"*) exit 1 ;; esac; fi
op=\$1; c=\$2
case "\$op" in
  -N) [ -e "\$D/\$c" ] && exit 1; : > "\$D/\$c" ;;
  -F) [ -e "\$D/\$c" ] || exit 1; : > "\$D/\$c" ;;
  -X) [ -e "\$D/\$c" ] || exit 1; [ -s "\$D/\$c" ] && exit 1; grep -q -- "-j \$c\\\$" "\$D"/* && exit 1; rm "\$D/\$c" ;;
  -A) [ -e "\$D/\$c" ] || exit 1; shift 2; echo "-A \$c \$*" >> "\$D/\$c" ;;
  -I) [ -e "\$D/\$c" ] || exit 1; n=\$3; shift 3
      awk -v n="\$n" -v l="-A \$c \$*" 'NR == n { print l; d = 1 } { print } END { if (!d) print l }' "\$D/\$c" > "\$D/.t"; cat "\$D/.t" > "\$D/\$c"; rm "\$D/.t" ;;
  -D) [ -e "\$D/\$c" ] || exit 1; shift 2; l="-A \$c \$*"; grep -qxF -- "\$l" "\$D/\$c" || exit 1
      awk -v l="\$l" '!d && \$0 == l { d = 1; next } { print }' "\$D/\$c" > "\$D/.t"; cat "\$D/.t" > "\$D/\$c"; rm "\$D/.t" ;;
  -S) [ -e "\$D/\$c" ] || exit 1; if [ "\$c" = INPUT ]; then echo "-P INPUT DROP"; else echo "-N \$c"; fi; cat "\$D/\$c" ;;
  -L) [ -e "\$D/\$c" ] || exit 1; echo "Chain \$c (1 references)"; echo "    pkts      bytes target     prot opt in     out     source               destination"
      awk '{ t = ""; p = "all"; for (i = 1; i < NF; i++) { if (\$i == "-j") t = \$(i + 1); if (\$i == "-p") p = \$(i + 1) }
             n = 0; if (t == "DROP" && p == "tcp") n = 7; if (t == "DROP" && p == "udp") n = 3
             printf "%8d %10d %-10s %-4s     *      *       ::/0                 ::/0\n", n, n * 60, t, p }' "\$D/\$c" ;;
  *) exit 2 ;;
esac
S
mk ip <<S
#!/bin/sh
case "\$*" in
  "-4 route show default") cat $W/route4 2>/dev/null ;;
  "-6 route show default") cat $W/route6 2>/dev/null ;;
  "-6 addr show dev "*) cat $W/addr6 2>/dev/null ;;
esac
S
mk netstat <<S
#!/bin/sh
cat <<N
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 0.0.0.0:80              0.0.0.0:*               LISTEN      2001/lighttpd
tcp        0      0 :::80                   :::*                    LISTEN      2001/lighttpd
tcp        0      0 :::443                  :::*                    LISTEN      2001/lighttpd
udp        0      0 :::5353                 :::*                                1500/mdns
udp        0      0 0.0.0.0:67              0.0.0.0:*                           900/dnsmasq
N
S
STOCK='-A INPUT -j CIRCLE_INPUT
-A INPUT -i lo -j ACCEPT
-A INPUT -j delegate_input
-A INPUT -i eth5 -j VALID_CHK
-A INPUT -i br-lan -j ACCEPT
-A INPUT -j ACCEPT'
reset() {
    pkill -f "$W/.*orbi-wan6.sh keep" 2>/dev/null; sleep 0.3
    rm -rf "${W:?}/run" "${W:?}/fw" "${W:?}/etc"; rm -f "${W:?}/calls" "${W:?}/failon" "${W:?}/pwned"; mkdir -p "$W/fw" "$W/etc/init.d" "$W/etc/rc.d"
    echo "$STOCK" > "$W/fw/INPUT"; : > "$W/fw/CIRCLE_INPUT"; : > "$W/fw/delegate_input"; : > "$W/fw/VALID_CHK"
    echo "default via 192.168.1.1 dev eth5 proto static" > "$W/route4"; : > "$W/route6"
    printf '    inet6 fe80::1234/64 scope link\n' > "$W/addr6"
}
E="$W/etc/orbi-wan6"
w6at() { f=$1; shift; ORBI_TEST_BIN="$W/bin" ORBI_WAN6_RUN="$W/run" ORBI_WAN6_TICK="${TICK:-1}" ORBI_WAN6_FAST="${FAST:-1}" ORBI_WAN6_LOOPS="${LOOPS:-0}" \
    ORBI_WAN6_ETC="$E" ORBI_WAN6_INIT="$W/etc/init.d/orbi-wan6" ORBI_WAN6_RCLINK="$W/etc/rc.d/S99zzy-orbi-wan6" dash "$f" "$@"; }
w6() { w6at "$W/s/orbi-wan6.sh" "$@"; }
w6i() { w6at "$E/orbi-wan6.sh" "$@"; }     # the installed copy, as the boot script runs it
stock_rest() { grep -v -- '-j ORBI_WAN6$' "$W/fw/INPUT"; }
waitfor() { for i in $(seq 1 40); do eval "$1" && return 0; sleep 0.25; done; return 1; }
first() { sed -n "${1}p" "$W/fw/INPUT"; }
WANT='-A ORBI_WAN6 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
-A ORBI_WAN6 -p ipv6-icmp -j RETURN
-A ORBI_WAN6 -p udp --dport 546 -j RETURN
-A ORBI_WAN6 -p tcp -j DROP
-A ORBI_WAN6 -p udp -j DROP'
CHANGES='^(-w )?-[NAIDFX] '

# ---------------------------------------------------------------- status changes nothing
CASE="status before"; reset; S=$(w6 status)
ok "says not in place" 'echo "$S" | grep -q "closing rules:            NOT in place" && echo "$S" | grep -q "background check:         not running"'
ok "names the port, its addresses and the stock tail" 'echo "$S" | grep -q "internet port:            eth5" && echo "$S" | grep -q "link-local 1, home-only 0, public 0" && echo "$S" | grep -q "ends in: -j ACCEPT"'
ok "lists the IPv6 listeners only" 'echo "$S" | grep -q "tcp 443  lighttpd" && echo "$S" | grep -q "udp 5353  mdns" && ! echo "$S" | grep -q dnsmasq'
ok "wrote nothing and changed no rule" '[ ! -e "$W/run" ] && [ ! -e "$E" ] && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && ! grep -q -E "$CHANGES" "$W/calls"'
ok "says it is not added at boot" 'echo "$S" | grep -q "added at every boot:      no"'

# ---------------------------------------------------------------- on
CASE="on"; reset; O=$(w6 on)
ok "chain has the five rules in order" '[ "$(cat "$W/fw/ORBI_WAN6")" = "$WANT" ]'
ok "jump is the first INPUT rule, once" '[ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && [ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ]'
ok "stock rules untouched, same order" '[ "$(stock_rest)" = "$STOCK" ]'
ok "reports the result and how to undo" 'echo "$O" | grep -q "^RESULT: IPv6 that comes in on eth5 can no longer" && echo "$O" | grep -q "RAM only: a reboot removes it" && echo "$O" | grep -q "Undo now: sh .*orbi-wan6.sh off"'
ok "shows before and after" 'echo "$O" | grep -q "NOT in place" && echo "$O" | grep -q "IN PLACE, first in the IPv6 input list"'
ok "background check runs, run dir private" 'kill -0 "$(cat "$W/run/pid")" 2>/dev/null && [ "$(stat -c %a "$W/run")" = 700 ]'
ok "only INPUT and our own chain were touched" '! grep -v -E "^(-w )?-(S INPUT|S ORBI_WAN6|L ORBI_WAN6 .*|N ORBI_WAN6|F ORBI_WAN6|X ORBI_WAN6|A ORBI_WAN6 .*|I INPUT [0-9]+ -i eth5 -j ORBI_WAN6|D INPUT -i eth5 -j ORBI_WAN6)$" "$W/calls" | grep -q .'
S=$(w6 status)
ok "status: in place, counters, check running" 'echo "$S" | grep -q "IN PLACE" && echo "$S" | grep -q "dropped so far:           tcp 7, udp 3" && echo "$S" | grep -q "running, has put the rules back 0 time"'
[ "${SHOW:-0}" = 1 ] && { echo "$O"; echo "$S"; }
O=$(w6 on)
ok "on twice: still one jump and five rules" '[ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ] && [ "$(cat "$W/fw/ORBI_WAN6")" = "$WANT" ] && [ "$(stock_rest)" = "$STOCK" ]'
ok "one background check only" '[ "$(pgrep -f "$W/.*orbi-wan6.sh keep" | wc -l)" = 1 ]'

# ---------------------------------------------------------------- the stock firewall rebuilds its lists
CASE="rebuild"; echo "$STOCK" > "$W/fw/INPUT"; rm -f "${W:?}/fw/ORBI_WAN6"
ok "rules come back by themselves" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ] && [ \"\$(cat \"\$W/fw/ORBI_WAN6\" 2>/dev/null)\" = \"\$WANT\" ]"'
ok "counted and logged" 'waitfor "[ \"\$(cat \"\$W/run/readded\")\" = 1 ]" && grep -q "put back for eth5 (time 1)" "$W/run/log"'
CASE="stock rule inserted above"; { echo "-A INPUT -j BD_INPUT"; cat "$W/fw/INPUT"; } > "$W/fw/.n"; cat "$W/fw/.n" > "$W/fw/INPUT"; rm -f "${W:?}/fw/.n"
ok "jump moves back to first, still once" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ]" && [ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ] && [ "$(first 2)" = "-A INPUT -j BD_INPUT" ]'
CASE="one rule of ours deleted"; sed -i '4d' "$W/fw/ORBI_WAN6"
ok "chain is made whole again" 'waitfor "[ \"\$(cat \"\$W/fw/ORBI_WAN6\")\" = \"\$WANT\" ]"'
CASE="route gone for a while"; : > "$W/route4"; grep -v ORBI_WAN6 "$W/fw/INPUT" > "$W/fw/.n"; cat "$W/fw/.n" > "$W/fw/INPUT"; rm -f "${W:?}/fw/.n" "${W:?}/fw/ORBI_WAN6"
ok "uses the last known port" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ]"'
CASE="port changes"; echo "default via 192.168.1.1 dev eth4" > "$W/route4"
ok "follows the new port, drops the old jump" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth4 -j ORBI_WAN6\" ]" && [ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ]'

# ---------------------------------------------------------------- off
CASE="off"; P=$(cat "$W/run/pid"); O=$(w6 off)
ok "rules and chain gone, stock list exactly as before" '[ ! -e "$W/fw/ORBI_WAN6" ] && [ "$(grep -v BD_INPUT "$W/fw/INPUT")" = "$STOCK" ]'
ok "background check ended" '! kill -0 "$P" 2>/dev/null && echo "$O" | grep -q "^RESULT: the rules are gone"'
sleep 2.5
ok "nothing comes back afterwards" '! grep -q ORBI_WAN6 "$W/fw/INPUT" && [ ! -e "$W/fw/ORBI_WAN6" ]'
O=$(w6 off)
ok "off twice is harmless" 'echo "$O" | grep -q "was not running" && echo "$O" | grep -q "^RESULT: the rules are gone"'

# ---------------------------------------------------------------- things that must be refused
CASE="a rule the firewall rejects"; reset; echo "conntrack" > "$W/failon"; O=$(w6 on)
ok "nothing left behind, says so" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && echo "$O" | grep -q "^RESULT: NOT in place" && echo "$O" | grep -q "^PROBLEM:"'
ok "no background check started" '[ ! -s "$W/run/pid" ] && ! pgrep -f "$W/.*orbi-wan6.sh keep" >/dev/null'
CASE="the drop rule is rejected"; reset; echo "-p udp -j DROP" > "$W/failon"; O=$(w6 on)
ok "no half-built chain stays" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ]'
CASE="the jump is rejected"; reset; echo "-I INPUT" > "$W/failon"; O=$(w6 on)
ok "chain removed again" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && echo "$O" | grep -q "^RESULT: NOT in place"'
CASE="no default route"; reset; : > "$W/route4"; O=$(w6 on)
ok "refuses and changes nothing" 'echo "$O" | grep -q "PROBLEM: no internet port found" && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && ! grep -q -E "$CHANGES" "$W/calls"'
CASE="access-point mode (route via the LAN bridge)"; reset; echo "default via 10.0.0.254 dev br-lan" > "$W/route4"; O=$(w6 on)
ok "refuses the LAN bridge" 'echo "$O" | grep -q "PROBLEM: no internet port found" && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ]'
for bad in br-lan br-guest lo ath0 mld1 'eth5;touch' '$(touch)' 'eth5 -j ACCEPT' '*'; do
    CASE="named by hand: $bad"; reset; O=$(cd "$W" && w6 on "$bad")
    ok "refused, nothing changed" 'echo "$O" | grep -q "is not accepted as an internet port" && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && [ ! -e "$W/pwned" ]'
done
CASE="hostile name in the route output"; reset; echo 'default via 1.1.1.1 dev eth5;touch${IFS}'"$W/pwned" > "$W/route4"; O=$(w6 on)
ok "not used and not run" '[ ! -e "$W/pwned" ] && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && echo "$O" | grep -q "no internet port found"'

# ---------------------------------------------------------------- other shapes
CASE="named by hand, no route"; reset; : > "$W/route4"; O=$(w6 on eth5)
ok "works and says so in status" '[ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && w6 status | grep -q "eth5 (named by hand)"'
echo "default via 1.1.1.1 dev eth4" > "$W/route4"; sleep 2.5
ok "the hand-given port is kept even when a route says otherwise" '[ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && [ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ]'
w6 off >/dev/null
CASE="IPv6 leaves by another interface"; reset; echo "default via fe80::1 dev ppp0 metric 1" > "$W/route6"; O=$(w6 on)
ok "both ports covered, first two rules" '[ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && [ "$(first 2)" = "-A INPUT -i ppp0 -j ORBI_WAN6" ] && [ "$(stock_rest)" = "$STOCK" ]'
ok "status agrees" 'w6 status | grep -q "IN PLACE"'
w6 off >/dev/null
ok "off removes both" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ]'
CASE="public address shown"; reset; printf '    inet6 2001:db8::5/64 scope global\n    inet6 fd00::5/64 scope global\n    inet6 fe80::5/64 scope link\n' > "$W/addr6"
ok "address kinds counted" 'w6 status | grep -q "link-local 1, home-only 1, public 1"'

CASE="on again, port no longer findable"; reset; w6 on >/dev/null; P=$(cat "$W/run/pid"); : > "$W/route4"; rm -f "${W:?}/run/last"; O=$(w6 on)
ok "refuses, and what was running keeps running" 'echo "$O" | grep -q "PROBLEM: no internet port found" && echo "$O" | grep -q "Nothing was changed" && kill -0 "$P" 2>/dev/null && [ "$(cat "$W/run/pid")" = "$P" ] && [ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ]'
O=$(w6 on br-lan)
ok "a refused name leaves it running too" 'echo "$O" | grep -q "is not accepted" && kill -0 "$P" 2>/dev/null && [ "$(cat "$W/fw/ORBI_WAN6")" = "$WANT" ]'
CASE="on again, before and after"; reset; w6 on >/dev/null; O=$(w6 on)
ok "before shows the check that was running" 'echo "$O" | sed -n "/^-- before/,/^-- after/p" | grep -q "background check:         running" && echo "$O" | sed -n "/^-- before/,/^-- after/p" | grep -q "IN PLACE"'
CASE="on again, the firewall now refuses"; echo "conntrack" > "$W/failon"; O=$(w6 on)
ok "says the rules are out, not that nothing changed" 'echo "$O" | grep -q "^RESULT: NOT in place" && ! echo "$O" | grep -q "Nothing was changed" && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && ! pgrep -f "$W/.*orbi-wan6.sh keep" >/dev/null'

# ---------------------------------------------------------------- install / boot / uninstall
CASE="install"; reset; O=$(w6 install)
ok "copy of the script, runnable" 'cmp -s "$E/orbi-wan6.sh" "$W/s/orbi-wan6.sh" && [ "$(stat -c %a "$E/orbi-wan6.sh")" = 755 ] && [ ! -e "$E/fixed" ]'
ok "boot script runs the boot verb in the background" 'grep -q "^START=99$" "$W/etc/init.d/orbi-wan6" && grep -q "sh /etc/orbi-wan6/orbi-wan6.sh boot >/dev/null 2>&1 </dev/null &$" "$W/etc/init.d/orbi-wan6" && [ -x "$W/etc/init.d/orbi-wan6" ]'
ok "link in rc.d" '[ "$(readlink "$W/etc/rc.d/S99zzy-orbi-wan6")" = "../init.d/orbi-wan6" ]'
ok "no rule changed, nothing started" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && ! grep -q -E "$CHANGES" "$W/calls" 2>/dev/null && [ ! -e "$W/run" ] && ! pgrep -f "$W/.*orbi-wan6.sh keep" >/dev/null'
ok "says so" 'echo "$O" | grep -q "^RESULT: installed" && echo "$O" | grep -q "were not touched"'
ok "status: added at every boot" 'w6 status | grep -q "added at every boot:      yes (installed in $E)$"'
[ "${SHOW:-0}" = 1 ] && echo "$O"

CASE="boot, internet port not known yet"; : > "$W/route4"; w6i boot; sleep 1.5
ok "background check up, no rule yet" 'kill -0 "$(cat "$W/run/pid")" 2>/dev/null && [ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && [ ! -e "$W/run/readded" ]'
ok "it runs the installed copy" 'tr "\0" " " < "/proc/$(cat "$W/run/pid")/cmdline" | grep -q "$E/orbi-wan6.sh keep"'
echo "default via 192.168.1.1 dev eth5 proto static" > "$W/route4"
ok "rules go in once the port is there" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ] && [ \"\$(cat \"\$W/fw/ORBI_WAN6\" 2>/dev/null)\" = \"\$WANT\" ]" && [ "$(stock_rest)" = "$STOCK" ]'
ok "logged as added, not as put back" 'waitfor "grep -q \"rules added for eth5\" \"\$W/run/log\"" && ! grep -q "put back" "$W/run/log" && [ "$(cat "$W/run/readded")" = 0 ]'
echo "$STOCK" > "$W/fw/INPUT"; rm -f "${W:?}/fw/ORBI_WAN6"
ok "a later rebuild is put back and counted" 'waitfor "[ \"\$(cat \"\$W/run/readded\")\" = 1 ]" && [ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ]'
ok "status agrees" 'w6 status | grep -q "IN PLACE" && w6 status | grep -q "has put the rules back 1 time"'
w6i boot; sleep 1.2
ok "boot twice: one background check, one jump" '[ "$(pgrep -f "$W/.*orbi-wan6.sh keep" | wc -l)" = 1 ] && [ "$(grep -c ORBI_WAN6 "$W/fw/INPUT")" = 1 ]'
O=$(w6i on)
ok "on from the installed copy says it comes back at boot" 'echo "$O" | grep -q "Installed: it is added again at every boot" && ! echo "$O" | grep -q "RAM only"'
O=$(w6 off)
ok "off works on what boot started" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && ! pgrep -f "$W/.*orbi-wan6.sh keep" >/dev/null'

CASE="boot, port already known"; reset; w6 install >/dev/null; w6i boot
ok "rules within a moment" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ]" && [ "$(cat "$W/fw/ORBI_WAN6")" = "$WANT" ]'

CASE="off is immediate"; reset; TICK=30 w6 on >/dev/null; P=$(cat "$W/run/pid"); T0=$(date +%s%N); w6 off >/dev/null; T1=$(date +%s%N)
ok "ended although its pause was 30 s" '! kill -0 "$P" 2>/dev/null && [ $(( (T1 - T0) / 1000000 )) -lt 3000 ] && grep -q "background check ended" "$W/run/log"'

CASE="install with the port named"; reset; : > "$W/route4"; O=$(w6 install eth5)
ok "name kept with the installed copy" '[ "$(cat "$E/fixed")" = eth5 ] && w6 status | grep -q "port named by hand$"'
w6i boot
ok "boot uses it without any route" 'waitfor "[ \"\$(first 1)\" = \"-A INPUT -i eth5 -j ORBI_WAN6\" ]" && w6 status | grep -q "eth5 (named by hand)"'
w6 off >/dev/null
printf 'br-lan\neth5;touch %s\n$(touch %s)\n' "$W/pwned" "$W/pwned" > "$E/fixed"; w6i boot; sleep 2.5
ok "a changed name file with refused names adds nothing and runs nothing" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && [ ! -e "$W/pwned" ] && [ ! -e "$W/run/fixed" ]'
w6 off >/dev/null
for bad in br-lan ath0 'eth5;touch' '$(touch)'; do
    CASE="install named: $bad"; reset; O=$(cd "$W" && w6 install "$bad")
    ok "refused, nothing installed" 'echo "$O" | grep -q "is not accepted as an internet port" && [ ! -e "$E" ] && [ ! -e "$W/etc/init.d/orbi-wan6" ] && [ ! -e "$W/etc/rc.d/S99zzy-orbi-wan6" ] && [ ! -e "$W/pwned" ]'
done

CASE="uninstall"; reset; w6 install eth5 >/dev/null; w6 on >/dev/null; O=$(w6i uninstall)
ok "boot files and the copy are gone" '[ ! -e "$E" ] && [ ! -e "$W/etc/init.d/orbi-wan6" ] && [ ! -L "$W/etc/rc.d/S99zzy-orbi-wan6" ] && echo "$O" | grep -q "^RESULT: no longer added at boot"'
ok "rules in place stay, the check keeps running" '[ "$(first 1)" = "-A INPUT -i eth5 -j ORBI_WAN6" ] && kill -0 "$(cat "$W/run/pid")" 2>/dev/null && w6 status | grep -q "added at every boot:      no"'
O=$(w6 uninstall)
ok "uninstall twice is harmless" 'echo "$O" | grep -q "^RESULT: no longer added at boot"'
w6 off >/dev/null

CASE="a firewall that keeps refusing"; reset; echo "conntrack" > "$W/failon"; mkdir -p "$W/run"; LOOPS=20 FAST=0 TICK=0 w6 keep
ok "nothing half-built, and the log is not flooded" '[ "$(cat "$W/fw/INPUT")" = "$STOCK" ] && [ ! -e "$W/fw/ORBI_WAN6" ] && [ "$(grep -c "could not be put back" "$W/run/log")" = 2 ] && grep -q "(try 16)" "$W/run/log"'

echo "$PASS passed, $FAIL failed"
