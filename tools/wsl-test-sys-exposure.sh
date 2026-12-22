#!/bin/bash
# Local test of tools/router/orbi-sys-exposure.sh with stand-in commands.
# Runs on WSL, no network, no sudo. Usage: bash tools/wsl-test-sys-exposure.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/router/orbi-sys-exposure.sh
W=/tmp/orbi-exposure-test
rm -rf "$W"; mkdir -p "$W/bin" /tmp/etc/monit.d
printf 'check process d2d with pidfile /var/run/d2d.pid\n  start program = "x"\ncheck process seal-service-armor-bd matching lxc\nCHECK PROGRAM nightly WITH PATH "/x"\n' > /tmp/etc/monit.d/orbi-exposure-test

mk() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
mk iptables <<'S'
#!/bin/sh
if [ "$1" = "-t" ]; then cat <<'X'
-P PREROUTING ACCEPT
-N PORTFORWARD_NAT_CHAIN
-A PREROUTING -j PORTFORWARD_NAT_CHAIN
-A PORTFORWARD_NAT_CHAIN -i brwan -p tcp -m tcp --dport 8080 -j DNAT --to-destination 10.0.0.50:80
-A PREROUTING -i br0 -p tcp -m set --match-set armor-bd_lan_tcp dst -j DNAT --to-destination 10.0.3.2
-A POSTROUTING -o brwan -j MASQUERADE
X
exit 0; fi
cat <<'X'
-P INPUT DROP
-P FORWARD DROP
-P OUTPUT ACCEPT
-N BASE_INPUT_CHAIN
-N EXT_INPUT_CHAIN
-N INT_INPUT_CHAIN
-N POST_INPUT_DROP_CHAIN
-N VALID_CHK
-N UNUSED_CHAIN
-A INPUT -j BASE_INPUT_CHAIN
-A INPUT -i brwan -j EXT_INPUT_CHAIN
-A INPUT -i br0 -j INT_INPUT_CHAIN
-A INPUT -m limit --limit 1/sec -j LOG --log-prefix "AIF:Dropped INPUT packet: "
-A INPUT -j DROP
-A BASE_INPUT_CHAIN -m state --state ESTABLISHED -j ACCEPT
-A BASE_INPUT_CHAIN -i lo -j ACCEPT
-A EXT_INPUT_CHAIN -s 203.0.113.7/32 -p tcp -m tcp --dport 8443 -m comment --comment "remote mgmt for Bob" -j ACCEPT
-A EXT_INPUT_CHAIN -p udp -m udp --sport 67 --dport 68 -j ACCEPT
-A EXT_INPUT_CHAIN -d 10.0.0.1/255.255.255.0 -m mac --mac-source AA:BB:CC:DD:EE:FF -j ACCEPT
-A EXT_INPUT_CHAIN -p tcp -m multiport --dports 1024:65535 -j VALID_CHK
-A EXT_INPUT_CHAIN -j POST_INPUT_DROP_CHAIN
-A INT_INPUT_CHAIN -j ACCEPT
-A VALID_CHK -p tcp -m tcp --tcp-flags FIN,SYN,RST,PSH,ACK,URG NONE -j DROP
-A POST_INPUT_DROP_CHAIN -j DROP
-A UNUSED_CHAIN -s 198.51.100.9/32 -j ACCEPT
X
S
mk ip6tables <<'S'
#!/bin/sh
cat <<'X'
-P INPUT DROP
-P FORWARD DROP
-P OUTPUT ACCEPT
-A INPUT -i lo -j ACCEPT
-A INPUT -s fe80::/10 -p ipv6-icmp -j ACCEPT
-A INPUT -d 2001:db8:1:2::1/128 -p tcp -m tcp --dport 443 -j ACCEPT
-A INPUT -j DROP
X
S
mk ip <<'S'
#!/bin/sh
case "$*" in
  "-4 route show default") echo "default via 100.70.1.1 dev brwan proto static" ;;
  "-6 route show default") echo "default via fe80::1 dev brwan metric 1024" ;;
  "-4 addr show dev brwan") printf '5: brwan: <UP> mtu 1500\n    inet 100.70.1.2/24 brd 100.70.1.255 scope global brwan\n' ;;
  "-6 addr show") printf '1: lo: <LOOPBACK>\n    inet6 ::1/128 scope host\n5: brwan@eth5: <UP> mtu 1500\n    inet6 fe80::1234:56ff:fe78:9abc/64 scope link\n7: br0: <UP> mtu 1500\n    inet6 fd12:3456:789a::1/60 scope global\n    inet6 2001:db8:1::2/64 scope global\n    inet6 fe80::1/64 scope link\n' ;;
esac
S
mk netstat <<'S'
#!/bin/sh
if [ "$1" = "-lntup" ]; then cat <<'X'
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 :::443                  :::*                    LISTEN      2101/lighttpd
tcp        0      0 0.0.0.0:8443            0.0.0.0:*               LISTEN      2101/lighttpd
tcp        0      0 10.0.0.1:2222           0.0.0.0:*               LISTEN      3050/dropbear
udp        0      0 0.0.0.0:23              0.0.0.0:*                           99/remoteshellen
udp        0      0 :::5353                 :::*                                77/mdns
X
exit 0; fi
cat <<'X'
Active Internet connections (w/o servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 127.0.0.1:40000         127.0.0.1:7777          ESTABLISHED 900/telnet
tcp        0      0 127.0.0.1:7777          127.0.0.1:40000         ESTABLISHED 800/ezmesh
tcp        0      0 100.70.1.2:41000        52.1.2.3:443            ESTABLISHED 2500/bdpush
tcp        0      0 10.0.0.1:2222           10.0.0.2:51000          ESTABLISHED 3051/dropbear
tcp        0      0 ::ffff:10.0.0.1:443     ::ffff:10.0.0.5:5000    ESTABLISHED 2101/lighttpd
tcp        0      0 2001:db8::2:41001       2001:db8::5:443         ESTABLISHED 2600/xagent
tcp        0      0 100.70.1.2:41002        52.1.2.9:443            TIME_WAIT   -
X
S
mk ipset <<'S'
#!/bin/sh
if [ "$2" = "-n" ]; then printf 'armor-bd_wan_tcp\narmor-bd_lan_tcp\nother_set\n'; exit 0; fi
case "$2" in
  armor-bd_wan_tcp) printf 'Name: armor-bd_wan_tcp\nType: bitmap:port\nMembers:\n' ;;
  armor-bd_lan_tcp) printf 'Name: armor-bd_lan_tcp\nType: bitmap:port\nMembers:\n8080\n8443\n' ;;
  other_set) printf 'Name: other_set\nMembers:\n10.0.0.9\n' ;;
esac
S
mk nft <<'S'
#!/bin/sh
[ "$1 $2" = "list tables" ] && cat /tmp/orbi-exposure-test/nft-tables 2>/dev/null
exit 0
S
mkdir -p "$W/v6conf/brwan"; echo 0 > "$W/v6conf/brwan/disable_ipv6"
mk lxc-ls <<'S'
#!/bin/sh
echo "armor-bd  spc-circle"
S
mk lxc-info <<'S'
#!/bin/sh
[ "$2" = "armor-bd" ] && echo "State:          RUNNING" || echo "State:          STOPPED"
S
mk d2 <<'S'
#!/bin/sh
case "$2" in
  "armorcfg[0].BDService") echo UP ;;
  "general[0].RouterMode") echo "router mode; with spaces" ;;
esac
S

pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

for flavour in gawk traditional; do
    if [ "$flavour" = traditional ]; then
        mk awk <<'S'
#!/bin/sh
exec /usr/bin/gawk --traditional "$@"
S
        printf 'table ip filter\ntable ip nat\ntable ip mangle\ntable ip6 filter\ntable ip6 mangle\ntable ip6 nat\ntable bridge filter\ntable inet fw4\n' > "$W/nft-tables"
        NFTWANT='nftables: 8 tables; not part of the lists above: 1 \[ inet fw4 \]'
    else
        rm -f "$W/bin/awk" "$W/nft-tables"
        NFTWANT='nftables: 0 tables; not part of the lists above: 0'
    fi
    OUT=$(ORBI_TEST_BIN="$W/bin" ORBI_TEST_V6CONF="$W/v6conf" dash "$SCRIPT" 2>&1)
    [ "$flavour" = gawk ] && printf '%s\n' "$OUT" | sed -n '1,12p'
    echo "---- checks ($flavour)"
    has() { printf '%s\n' "$OUT" | grep -q -- "$1"; }
    ok "syntax" 'dash -n "$SCRIPT"'
    ok "no awk errors" '! has "awk:"'
    ok "default route line" 'has "IPv4 \[ brwan \]   IPv6 \[ brwan \]"'
    ok "wan class CGNAT" 'has "brwan: CGNAT"'
    ok "v6 kinds" 'has "br0 ULA6: 1" && has "br0 PUBLIC6: 1" && has "br0 LINK6: 1" && has "brwan LINK6: 1" && ! has "lo LOOP"'
    ok "v6 switch state" 'has "IPv6 switched off on brwan (1 = yes): 0"'
    ok "listeners by family" 'has "tcp     443  IPv6 (usually IPv4 too)  lighttpd" && has "tcp    8443  IPv4 only                lighttpd" && has "udp      23  IPv4 only                remoteshellen" && ! has "2222  IP"'
    ok "terminal rule shown" 'has "(all the rest: POST_INPUT_DROP_CHAIN)" && has "(all the rest: DROP)"'
    ok "nft line: iptables' own tables are not counted as extra" 'has "$NFTWANT"'
    ok "policies" 'has "policies: INPUT DROP, FORWARD DROP, OUTPUT ACCEPT"'
    ok "jump with interface shown" 'has "-i brwan -j EXT_INPUT_CHAIN"'
    ok "accept rule sanitized" 'has "-s PUBLIC/32 -p tcp -m tcp --dport 8443 -m comment -j ACCEPT"'
    ok "mask and mac" 'has "-d LAN/MASK -m mac --mac-source MAC -j ACCEPT"'
    ok "port range kept" 'has "dports 1024:65535 -j VALID_CHK"'
    ok "followed VALID_CHK" 'has "VALID_CHK (1 rules)"'
    ok "drop chain not followed" '! has "POST_INPUT_DROP_CHAIN ("'
    ok "unreachable chain not shown" '! has "UNUSED_CHAIN"'
    ok "hidden count" 'has "(1 conditional drop, reject, log or return rules not shown)"'
    ok "v6 sanitized" 'has "-s IP6/10 -p ipv6-icmp -j ACCEPT" && has "-d IP6/128 -p tcp -m tcp --dport 443 -j ACCEPT"'
    ok "redirect rules, addresses replaced" 'has "PORTFORWARD_NAT_CHAIN -i brwan -p tcp -m tcp --dport 8080 -j DNAT --to-destination LAN:80" && has "PREROUTING -i br0 -p tcp -m set --match-set armor-bd_lan_tcp dst -j DNAT --to-destination LAN"'
    ok "port sets" 'has "set armor-bd_wan_tcp: empty" && has "set armor-bd_lan_tcp: 8080 8443" && ! has "other_set"'
    ok "conn local" 'has "1  telnet -> LOOP" && has "1  ezmesh -> LOOP"'
    ok "conn public" 'has "1  bdpush -> PUBLIC"'
    ok "conn lan" 'has "1  dropbear -> LAN" && has "1  lighttpd -> LAN"'
    ok "conn v6" 'has "1  xagent -> PUBLIC6"'
    ok "tree has a parent chain" 'has " > "'
    ok "monit entries" 'has "process:d2d" && has "process:seal-service-armor-bd" && has "PROGRAM:nightly" && has "(3 entries)"'
    ok "containers" 'has "container armor-bd: RUNNING" && has "container spc-circle: STOPPED"'
    ok "d2 value" 'has "security service: UP"'
    ok "d2 odd value refused" 'has "router mode: (no simple value)"'
    ok "load section" 'has "load now:"'
    ok "done line" 'has "==== DONE"'
    ok "no dotted quad leaks" '! printf "%s\n" "$OUT" | grep -v "load now" | grep -Eq "[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+"'
    ok "no mac, comment text or v6 leaks" '! has "AA:BB" && ! has "Bob" && ! has "db8" && ! has "fe80"'
done
rm -f /tmp/etc/monit.d/orbi-exposure-test; rmdir /tmp/etc/monit.d /tmp/etc 2>/dev/null
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
