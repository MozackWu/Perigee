#!/bin/bash
# Local test of tools/router/orbi-armor.sh with stand-in commands and /proc.
# Runs on WSL, no network, no sudo. Usage: bash tools/wsl-test-armor.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/router/orbi-armor.sh
W=/tmp/orbi-armor-test
mk() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }

setup() {   # $1 = mode
    MODE=$1
    rm -rf "$W"; mkdir -p "$W/bin" "$W/proc/sys/net/ecm" "$W/procoff"
    echo 1 > "$W/proc/sys/net/ecm/armor_status"; echo 0 > "$W/proc/sys/net/ecm/circle_status"
    mkdir -p "$W/ecm/ecm_db" "$W/ecm/ecm_ppe_ipv4" "$W/ecm/ecm_sfe_ipv4" "$W/ecm/ecm_ppe_ipv6"
    echo 412 > "$W/ecm/ecm_db/connection_count"; echo 3 > "$W/ecm/ecm_ppe_ipv4/accelerated_count"
    echo 2 > "$W/ecm/ecm_sfe_ipv4/accelerated_count"; echo 0 > "$W/ecm/ecm_ppe_ipv6/accelerated_count"
    Z="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0"
    for p in "101 guster 5000" "102 bddevinfo 1200" "103 dal_ash 300" "200 httpd 2500" "201 bdi-default 0"; do
        set -- $p; mkdir -p "$W/proc/$1"; echo "$1 ($2) S 1 $Z $3 0 0" > "$W/proc/$1/stat"
    done
    echo RUNNING > "$W/container"; echo 1 > "$W/hooks"; echo 1 > "$W/enabled"; echo "$MODE" > "$W/mode"; echo ok > "$W/gw"; echo true > "$W/prot"; : > "$W/calls"
    export W
    mk lxc-info <<'S'
#!/bin/sh
echo "State:          $(cat $W/container)"
S
    mk ssvc <<'S'
#!/bin/sh
echo "$*" >> $W/calls
echo "ssvc: $1 $2" >&2
off() { for p in 101 102 103; do [ -d $W/proc/$p ] && mv $W/proc/$p $W/procoff/; done; }
on()  { for p in 101 102 103; do [ -d $W/procoff/$p ] && mv $W/procoff/$p $W/proc/; done; }
case "$1" in
  stop) case "$(cat $W/mode)" in
          clean)  echo STOPPED > $W/container; echo 0 > $W/hooks; off ;;
          dirty)  echo STOPPED > $W/container; off ;;
          gwlost) echo STOPPED > $W/container; echo 0 > $W/hooks; off; echo failed > $W/gw ;;
          stuck)  exit 1 ;;
        esac ;;
  start) echo RUNNING > $W/container; echo 1 > $W/hooks; echo 1 > $W/enabled; echo ok > $W/gw; on ;;
  disable) echo 0 > $W/enabled ;;
esac
exit 0
S
    mk monit <<'S'
#!/bin/sh
[ "$(cat $W/container)" = RUNNING ] && st="OK" || st="Not monitored"
printf 'Monit uptime: 3h\n| httpd | Running | Process |\n| seal-service-armor-bd | \033[0;32m%s\033[0m | Program |\n' "$st"
S
    mk monit_gen.lua <<'S'
#!/bin/sh
[ "$(cat $W/enabled)" = 1 ] && echo "Service 'armor-bd' is enabled" || echo "Service 'armor-bd' is not enabled"
S
    mk d2 <<'S'
#!/bin/sh
case "$2" in "armorcfg[0].BDService") [ "$(cat $W/container)" = RUNNING ] && echo UP || echo DOWN ;; "armorstatus.protectionStatus") cat $W/prot ;; esac
S
    mk iptables <<'S'
#!/bin/sh
[ "$2" = filter ] || exit 0
cat <<'X'
-P INPUT DROP
-N BD_FILTER
-N BD_INPUT
-N BD_OUTPUT
-N GUSTER
-A INPUT -j BD_INPUT
-A FORWARD -j BD_FILTER
-A OUTPUT -j BD_OUTPUT
-A INPUT -s 10.0.0.0/24 -j ACCEPT
X
[ "$(cat $W/hooks)" = 1 ] && cat <<'X'
-A BD_FILTER -j IGNORED_DEVICES
-A BD_FILTER -p tcp -m tcp ! --dport 53 -j GUSTER
-A BD_INPUT -j GUSTER
-A BD_OUTPUT -m state --state INVALID -j RETURN
-A BD_OUTPUT -j GUSTER
-A GUSTER -s 10.0.0.77/32 -j NFQUEUE --queue-num 5
X
exit 0
S
    mk ip6tables <<'S'
#!/bin/sh
[ "$2" = filter ] || exit 0
echo "-A FORWARD -j BD_FILTER"
[ "$(cat $W/hooks)" = 1 ] && echo "-A BD_FILTER -p tcp -j GUSTER"
exit 0
S
    mk ip <<'S'
#!/bin/sh
echo "default via 100.70.1.1 dev brwan proto static"
S
    mk ping <<'S'
#!/bin/sh
[ "$(cat $W/gw)" = ok ]
S
    mk sleep <<'S'
#!/bin/sh
exit 0
S
}

pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [$CASE]: $1"; fi; }
has() { printf '%s\n' "$OUT" | grep -q -- "$1"; }
run() { OUT=$(ORBI_TEST_BIN="$W/bin" ORBI_TEST_PROC="$W/proc" ORBI_TEST_ECM="$W/ecm" dash "$SCRIPT" "$@" 2>&1); [ -z "${SHOW:-}" ] || { echo "#### $CASE"; printf '%s\n' "$OUT"; }; }
calls() { tr '\n' ';' < "$W/calls"; }

ok "syntax" 'dash -n "$SCRIPT"'
for flavour in gawk traditional; do
    awkwrap() { [ "$flavour" = traditional ] && mk awk <<'S'
#!/bin/sh
exec /usr/bin/gawk --traditional "$@"
S
    }
    CASE="$flavour status"; setup clean; awkwrap; run
    [ "$flavour" = gawk ] && printf '%s\n' "$OUT"
    ok "running" 'has "container:              RUNNING"'
    ok "three programs, kernel thread and httpd left out" 'has "its programs:           3 running, about 25 MB"'
    ok "monit word, colour codes removed" 'has "supervisor (monit):     listed (OK Program)"'
    ok "boot yes" 'has "will start at boot:     yes"'
    ok "flags" 'has "service flag:           UP" && has "protection active:      true" && has "fast-path flag (ecm):   armor=1 circle=0"'
    ok "engine counters" 'has "fast path now:          tracked 412, accelerated 5 \[ ppe_ipv4=3 sfe_ipv4=2 ppe_ipv6=0 \]"'
    ok "status does not touch the flag" '[ "$(cat $W/proc/sys/net/ecm/armor_status)" = 1 ]'
    ok "v4 hooks" 'has "firewall IPv4:          6 rules inside its chains \[ BD_FILTER=2 BD_INPUT=1 BD_OUTPUT=2 GUSTER=1 \], 3 jumps into them"'
    ok "targets listed" 'has "NFQUEUE=1" && has "GUSTER=3"'
    ok "v6 hooks" 'has "firewall IPv6:          1 rules inside its chains \[ BD_FILTER=1 \], 1 jumps into them"'
    ok "no ssvc call" '[ -z "$(calls)" ]'
    ok "no address" '! has "10\.0\.0" && ! has "100\.70"'

    CASE="$flavour stop clean"; setup clean; awkwrap; run stop
    ok "result" 'has "RESULT: Armor is stopped, its firewall chains are empty and the fast-path flag reads 0"'
    ok "flag cleared with before and after" 'has "writing 0 (RAM only)" && has "before:  tracked 412" && has "flag is now: 0" && has "15 s later: tracked 412" && [ "$(cat $W/proc/sys/net/ecm/armor_status)" = 0 ]'
    ok "after state" 'has "container:              STOPPED" && has "its programs:           0 running" && has "0 rules inside its chains \[ \], 3 jumps into them"'
    ok "only stop called" '[ "$(calls)" = "stop armor-bd sync 90;" ]'
    ok "gateway lines" '[ "$(printf "%s\n" "$OUT" | grep -c "router to its gateway:  ok")" = 2 ]'

    CASE="$flavour stop again"; : > "$W/calls"; run stop
    ok "nothing to stop" 'has "nothing to stop" && [ -z "$(calls)" ]'
    ok "flag already 0, left alone" '! has "writing 0"'
    CASE="$flavour stop again, flag stuck at 1"; echo 1 > "$W/proc/sys/net/ecm/armor_status"; run stop
    ok "stopped service with flag 1 gets it cleared" 'has "nothing to stop" && has "flag is now: 0" && [ -z "$(calls)" ] && [ "$(cat $W/proc/sys/net/ecm/armor_status)" = 0 ]'
    CASE="$flavour start"; run start
    ok "started" 'has "container:              RUNNING" && [ "$(calls)" = "start armor-bd sync 120;" ]'
    ok "flag back to stock value on start" 'has "fast-path flag put back to 1" && [ "$(cat $W/proc/sys/net/ecm/armor_status)" = 1 ]'

    CASE="$flavour stop dirty"; setup dirty; awkwrap; run stop
    ok "problem named" 'has "PROBLEM: 7 rules were left in its firewall chains"'
    ok "put back" 'has "RESULT: NOT stopped" && [ "$(calls)" = "stop armor-bd sync 90;start armor-bd sync 120;" ] && [ "$(cat $W/container)" = RUNNING ]'
    ok "flag untouched when the stop failed" '! has "writing 0" && [ "$(cat $W/proc/sys/net/ecm/armor_status)" = 1 ]'

    CASE="$flavour stop stuck"; setup stuck; awkwrap; run stop
    ok "problem named" 'has "PROBLEM: the container is still running; 3 of its programs are still running; 7 rules were left"'
    ok "exit code shown" 'has "exit code: 1"'
    ok "put back" 'has "RESULT: NOT stopped" && [ "$(calls)" = "stop armor-bd sync 90;start armor-bd sync 120;" ]'

    CASE="$flavour stop gwlost"; setup gwlost; awkwrap; run stop
    ok "problem named" 'has "PROBLEM: the router lost its path to the gateway"'
    ok "put back" '[ "$(calls)" = "stop armor-bd sync 90;start armor-bd sync 120;" ] && [ "$(cat $W/container)" = RUNNING ]'

    CASE="$flavour disable"; setup clean; awkwrap; run disable
    ok "disabled" 'has "RESULT: Armor is stopped and marked as disabled" && has "will start at boot:     no"'
    ok "calls" '[ "$(calls)" = "stop armor-bd sync 90;disable armor-bd;" ]'
    CASE="$flavour enable"; : > "$W/calls"; run enable
    ok "enabled" 'has "will start at boot:     yes" && has "container:              RUNNING" && [ "$(calls)" = "start armor-bd sync 120;" ]'

    CASE="$flavour disable dirty"; setup dirty; awkwrap; run disable
    ok "not disabled" 'has "RESULT: NOT disabled" && [ "$(cat $W/enabled)" = 1 ] && [ "$(calls)" = "stop armor-bd sync 90;start armor-bd sync 120;" ]'

    CASE="$flavour bad verb"; setup clean; awkwrap; run frobnicate
    ok "usage" 'has "usage:" && [ -z "$(calls)" ]'
done
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
