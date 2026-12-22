#!/bin/bash
# Local test of tools/router/orbi-iot-inventory.sh with stand-in tools.
# No network, no sudo.   bash tools/wsl-test-iot-inventory.sh
# SHOW=1 in front prints what the script wrote in each pass.
# The stand-ins answer with made-up names, keys and addresses (all "CANARY"
# or documentation ranges); the point is that none of them reaches the output.
P=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=${IOT_INV_SCRIPT:-$P/tools/router/orbi-iot-inventory.sh}
W=$(mktemp -d /tmp/iotinv.XXXXXX) || exit 1
case "$W" in /tmp/iotinv.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; fi; }

mkdir -p "$W/bin" "$W/empty" "$W/net" "$W/brnf" "$W/none"
# bridges: br-lan (eth1, ath0, ath02, ath1) and br-guest (ath03)
for i in eth0 eth1 ath0 ath01 ath02 ath03 ath1 ath2 wifi0 wifi1 mld0; do mkdir -p "$W/net/$i"; done
mkdir -p "$W/net/br-lan/bridge" "$W/net/br-lan/brif" "$W/net/br-guest/bridge" "$W/net/br-guest/brif"
for p in eth1 ath0 ath02 ath1; do mkdir -p "$W/net/br-lan/brif/$p"; echo 0 > "$W/net/br-lan/brif/$p/isolated"; echo 0 > "$W/net/br-lan/brif/$p/hairpin_mode"; done
mkdir -p "$W/net/br-guest/brif/ath03"; echo 1 > "$W/net/br-guest/brif/ath03/isolated"; echo 0 > "$W/net/br-guest/brif/ath03/hairpin_mode"
echo 1 > "$W/brnf/bridge-nf-call-iptables"; echo 1 > "$W/brnf/bridge-nf-call-ip6tables"; echo 0 > "$W/brnf/bridge-nf-call-arptables"
printf 'br_netfilter 24576 0 - Live 0x0\nxt_physdev 16384 2 - Live 0x0\necm 1 0 - Live 0x0\nhyfi_bridging 1 0 - Live 0x0\nsomething_else 1 0 - Live 0x0\nebtable_filter 1 0 - Live 0x0\n' > "$W/mods"
printf '1 AA:BB:CC:11:22:01 10.0.0.21 CANARY-HOST1 *\n2 AA:BB:CC:11:22:02 10.0.0.22 CANARY-HOST2 *\n3 AA:BB:CC:11:22:03 10.0.0.23 * *\n' > "$W/leases"

tool() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
tool uci <<S
#!/bin/sh
echo "uci \$*" >> "$W/calls"
echo "uci: CANARY-STDERR 12345" >&2
case "\$*" in
"show wireless") cat <<'E'
wireless.wifi0=wifi-device
wireless.wifi0.type='qcawificfg80211'
wireless.wifi0.macaddr='AA:BB:CC:11:22:33'
wireless.wifi0.country='CANARY-COUNTRY'
wireless.FhA0_2G=wifi-iface
wireless.FhA0_2G.device='wifi0'
wireless.FhA0_2G.ifname='ath0'
wireless.FhA0_2G.mode='ap'
wireless.FhA0_2G.network='lan'
wireless.FhA0_2G.ssid='CANARY-SSID Home'
wireless.FhA0_2G.key='CANARYKEY123'
wireless.FhA0_2G.sae_password='CANARYSAE456'
wireless.FhA0_2G.encryption='psk2+ccmp'
wireless.FhA0_2G.bssid='AA:BB:CC:11:22:34'
wireless.FhA1_2G=wifi-iface
wireless.FhA1_2G.device='wifi0'
wireless.FhA1_2G.ifname='ath02'
wireless.FhA1_2G.mode='ap'
wireless.FhA1_2G.network='lan'
wireless.FhA1_2G.ssid='CANARY-IOT name'
wireless.FhA1_2G.key='CANARYKEY789'
wireless.FhA1_2G.SteeringDisabled='1'
wireless.FhA1_2G.additional_fh_vap_index='1'
wireless.FhA1_2G.hidden='CANARY long odd value; with spaces'
wireless.FhG_2G=wifi-iface
wireless.FhG_2G.device='wifi0'
wireless.FhG_2G.ifname='ath03'
wireless.FhG_2G.network='guest'
wireless.FhG_2G.isolate='1'
wireless.FhG_2G.mapVlanID='20'
wireless.FhG_2G.ssid='CANARY-GUEST'
wireless.@wifi-iface[7]=wifi-iface
wireless.@wifi-iface[7].ifname='ath1'
wireless.@wifi-iface[7].mode='CANARYVALUEAAAAAAAAAAAAAAAAAAAAAAAAA'
wireless.CANARY section!=wifi-iface
wireless.CANARY section!.ifname='ath2'
E
;;
"show dhcp") cat <<'E'
dhcp.lan=dhcp
dhcp.lan.start='100'
dhcp.@host[0]=host
dhcp.@host[0].name='CANARY-HOSTNAME'
dhcp.@host[0].mac='AA:BB:CC:11:22:44'
dhcp.@host[1]=host
dhcp.@host[1].name='CANARY-HOSTNAME2'
E
;;
"-q get network.lan.ipaddr") echo 10.0.0.1;;
"-q get network.lan.netmask") echo 255.255.255.0;;
"-q get dhcp.lan.start") echo 100;;
"-q get dhcp.lan.limit") echo 150;;
"-q get ezmesh.MultiAP.Map2TrafficSepEnabled") echo 0;;
"-q get ezmesh.MultiAP.NumberOfVLANSupported") echo 0;;
"-q get ezmesh.MultiAP.VlanIDNwOne") echo "CANARY-NOT-A-NUMBER";;
*) exit 1;;
esac
S
tool iw <<S
#!/bin/sh
echo "iw \$*" >> "$W/calls"
printf 'phy#0\n\tInterface ath02\n\t\tifindex 20\n\t\taddr AA:BB:CC:11:22:55\n\t\tssid CANARY-IOT name\n\t\ttype AP\n\t\tchannel 1 (2412 MHz), width: 20 MHz, center1: 2412 MHz\n\t\ttxpower 29.00 dBm\n'
printf '\tInterface ath0\n\t\taddr AA:BB:CC:11:22:56\n\t\tssid type channel Interface CANARY-SSID\n\t\ttype AP\n\t\tchannel 1 (2412 MHz), width: 20 MHz, center1: 2412 MHz\n'
printf 'phy#1\n\tInterface ath1\n\t\tssid CANARY-SSID Home\n\t\ttype AP\n\t\tchannel 40 (5200 MHz), width: 160 MHz, center1: 5250 MHz\n\tInterface ath01\n\t\ttype monitor\n'
S
tool wlanconfig <<S
#!/bin/sh
echo "wlanconfig \$*" >> "$W/calls"
echo "aa:bb:cc:00:09:09 a line on the error channel" >&2
[ -n "\$HANG" ] && exec sleep 30
[ "\$2 \$3" = "list sta" ] || exit 1
echo "ADDR               AID CHAN TXRATE RXRATE RSSI"
case "\$1" in
ath02) i=10; while [ \$i -lt 24 ]; do echo "aa:bb:cc:00:00:\$i   1    1  65M  6M  -70"; i=\$((i + 1)); done;;
ath0) echo "aa:bb:cc:00:01:01   1    1  65M  6M  -50"; echo "aa:bb:cc:00:01:02   2    1  65M  6M  -51";;
esac
S
tool cfg80211tool <<S
#!/bin/sh
echo "cfg80211tool \$*" >> "$W/calls"
case "\$1" in ath03) echo "\$1     get_ap_bridge:0";; ath01) ;; *) echo "\$1     get_ap_bridge:1";; esac
S
tool iptables <<S
#!/bin/sh
echo "iptables \$*" >> "$W/calls"
echo "iptables: CANARY-STDERR note" >&2
case "\$*" in
"-w -S FORWARD") echo "-P FORWARD DROP"; i=0; while [ \$i -lt 62 ]; do echo "-A FORWARD -s 10.0.0.\$i/32 -j ACCEPT"; i=\$((i + 1)); done
    echo "-A FORWARD -i br-guest -o eth5 -j ACCEPT"
    echo "-A FORWARD -m physdev --physdev-is-bridged -j ACCEPT";;
"-w -S INPUT") echo "-P INPUT DROP"; echo "-A INPUT -d 198.51.100.9/32 -i br-guest -p tcp -m tcp --dport 80 -j DROP"; echo "-A INPUT -s 192.168.1.0/24 -j ACCEPT"; echo "-A INPUT -s 172.20.1.1/32 -j ACCEPT"; echo "-A INPUT -s 172.32.1.1/32 -j ACCEPT"
    echo "-A INPUT -m mac --mac-source AA:BB:CC:11:22:66 -j DROP"
    echo "-A INPUT -d 203.0.113.77/32 -p tcp -m string --string \"CANARY-WORD\" --algo bm -j DROP"
    echo "-A INPUT -m comment --comment \"CANARY COMMENT\" -j RETURN";;
"-S") echo "-P INPUT DROP"; echo "-N fw_one"; echo "-N fw_two"; echo "-N loc_3"; echo "-N loc_4"; echo "-N loc_5"; echo "-N loc_6"; echo "-N loc_7"; echo "-N CANARY:x"; echo "-A INPUT -j fw_one";;
*) exit 2;;
esac
S
tool ip6tables <<S
#!/bin/sh
echo "ip6tables \$*" >> "$W/calls"
case "\$*" in
"-w -S FORWARD") exit 1;;
"-S FORWARD") echo "-P FORWARD DROP"; echo "-A FORWARD -s 2001:db8:1::5/128 -j DROP"; echo "-A FORWARD -s fe80::/10 -j ACCEPT";;
*) exit 2;;
esac
S
tool ip <<S
#!/bin/sh
echo "ip \$*" >> "$W/calls"
echo "    inet6 2001:db8:77::1/64 scope global dynamic"
echo "    inet6 2001:db8:78::1/64 scope global dynamic"
S

inv() { env ORBI_INV_PATH="${BIN:-$W/bin}:$UTIL" ORBI_INV_NET="${NETDIR:-$W/net}" ORBI_INV_BRNF="${BRNF:-$W/brnf}" ORBI_INV_MODS="${MODS:-$W/mods}" ORBI_INV_LEASES="${LEASES:-$W/leases}" ORBI_INV_TLIMIT="${TL:-5}" HANG="${HANG:-}" $RUN "$S"; }
has() { echo "$O" | grep -q -e "$1"; }
checks() {
    ok "starts and ends" 'has "==== orbi-iot-inventory v1 ====" && has "nothing was changed ===="'
    ok "tools told apart" 'echo "$O" | grep "yes:" | grep -q "iptables ip6tables" && echo "$O" | grep "no:" | grep -q "nft ebtables"'
    ok "both bridges and their ports" 'has "^-- br-lan" && has "^-- br-guest" && has "   ath02  isolated=0 hairpin=0" && has "   ath03  isolated=1 hairpin=0"'
    ok "an interface that is no bridge is not listed as one" '! has "^-- eth0" && ! has "^-- ath0"'
    ok "filter switches, one absent" 'has "bridge-nf-call-iptables = 1" && has "bridge-nf-call-arptables = 0" && has "bridge-nf-call-custom = absent"'
    ok "modules: the ones asked for, not others" 'has " br_netfilter xt_physdev ecm hyfi_bridging ebtable_filter" && ! has "something_else"'
    ok "WiFi section with its allowed options" 'has "   FhA1_2G: device=wifi0 ifname=ath02 mode=ap network=lan SteeringDisabled=1 additional_fh_vap_index=1 hidden=(not shown)"'
    ok "guest section" 'has "   FhG_2G: device=wifi0 ifname=ath03 network=guest isolate=1 mapVlanID=20"'
    ok "unnamed section kept, odd value not shown" 'has "   @wifi-iface\[7\]: ifname=ath1 mode=(not shown)"'
    ok "odd section name replaced" 'has "   section5: ifname=ath2"'
    ok "radio sections are not listed" '! has "wifi0:" && ! has "qcawificfg80211"'
    ok "live interfaces: kind and channel" 'has "   ath02    AP         channel 1, 20 MHz" && has "   ath1     AP         channel 40, 160 MHz" && has "   ath01    monitor"'
    ok "client counts" 'has "   ath02: 14 client(s); the radio itself passes traffic between its own clients: yes" && has "   ath0: 2 client(s)" && has "   ath03: 0 client(s); the radio itself passes traffic between its own clients: no" && has "   ath01: 0 client(s); the radio itself passes traffic between its own clients: ?" && has "all together: 16"'
    ok "chain names, wrapped, odd one left out" 'has "^   fw_one fw_two loc_3 loc_4 loc_5 loc_6$" && has "^   loc_7$"'
    ok "FORWARD: count, top lines, later bridge lines by number" 'has "   65 line(s); the first 60" && has "     1  -P FORWARD DROP" && has "    60  -A FORWARD -s 10.0.0.58/32 -j ACCEPT" && ! has "10.0.0.59/32" && has "    64  -A FORWARD -i br-guest -o eth5 -j ACCEPT" && has "    65  -A FORWARD -m physdev --physdev-is-bridged -j ACCEPT"'
    ok "INPUT: private ranges kept, public blanked" 'has "   2  -A INPUT -d <public-ip>/32 -i br-guest" && has "192.168.1.0/24" && has "172.20.1.1/32" && has "   5  -A INPUT -s <public-ip>/32"'
    ok "IPv6 FORWARD without the wait flag" 'has "   2  -A FORWARD -s <public-ip6>/128 -j DROP" && has "fe80::/10"'
    ok "LAN shape" 'has "router address: 10.0.0.1   mask: 255.255.255.0" && has "starts at host number 100, 150 addresses" && has "fixed-address entries in the hand-out settings: 2" && has "addresses handed out right now: 3" && has "public IPv6 addresses on br-lan: $IP6N\$"'
    ok "mesh switches: numbers or a question mark" 'has "Map2TrafficSepEnabled = 0" && has "VlanIDNwOne = ?" && has "repacd.repacd.Enable = ?"'
    ok "no made-up name, key or word in the output" '! echo "$O" | grep -qi "canary"'
    ok "no hardware address in the output" '! echo "$O" | grep -qiE "([0-9a-f]{2}:){5}[0-9a-f]{2}"'
    ok "no public address in the output" '! echo "$O" | grep -qE "203\.0\.113|198\.51\.100|172\.32\.|2001:db8"'
    ok "the word a rule looks for is blanked" 'has "mac-source <hw-addr> -j DROP" && has "string <text> --algo bm" && has "comment <text> -j RETURN"'
}

UTILS="awk sed grep ls cut tr head date cat timeout sleep"
FWROOT=$P/extract-v12/rootfs
QEMU=$(command -v qemu-arm)
mkdir -p "$W/gnu" "$W/bb" "$W/fw" "$W/sys/bin" "$W/sys/lib"
for a in $UTILS; do ln -s "$(command -v "$a")" "$W/gnu/$a"; done
RAN=""
for SH in dash host-busybox router-busybox; do
    case "$SH" in
    dash) RUN=dash; UTIL="$W/gnu";;
    host-busybox)
        command -v busybox >/dev/null 2>&1 || { echo "note: no busybox installed here, that pass is skipped"; continue; }
        for a in $UTILS; do ln -s "$(command -v busybox)" "$W/bb/$a"; done
        RUN="busybox sh"; UTIL="$W/bb";;
    router-busybox)
        # the router's own BusyBox (ARM, from the unpacked firmware) through
        # qemu-arm: its shell, awk, sed, grep and timeout
        cp "$FWROOT/bin/busybox" "$W/sys/bin/" 2>/dev/null && cp "$FWROOT/lib/libc.so" "$W/sys/lib/" 2>/dev/null && ln -s libc.so "$W/sys/lib/ld-musl-armhf.so.1"
        if [ -f "$FWROOT/lib/libgcc_s.so.1" ]; then cp "$FWROOT/lib/libgcc_s.so.1" "$W/sys/lib/"; fi
        if [ -z "$QEMU" ] || [ "$("$QEMU" -L "$W/sys" "$W/sys/bin/busybox" echo works 2>/dev/null)" != works ]; then
            echo "note: the router's BusyBox cannot be run here, that pass is skipped"; continue
        fi
        for a in $UTILS; do printf '#!/bin/sh\nexec %s -L %s %s/bin/busybox %s "$@"\n' "$QEMU" "$W/sys" "$W/sys" "$a" > "$W/fw/$a"; chmod +x "$W/fw/$a"; done
        RUN="$QEMU -L $W/sys $W/sys/bin/busybox sh"; UTIL="$W/fw";;
    esac
    RAN="$RAN $SH"
    # BusyBox has an ip of its own and its timeout runs that one, not the
    # stand-in: in that pass the figure is the test machine's (no br-lan: 0)
    if [ "$SH" = dash ]; then IP6N=2; else IP6N="[0-9][0-9]*"; fi
    CASE="tools answer ($SH)"; : > "$W/calls"; BEFORE=$(find "$W" | sort); O=$(inv)
    if [ -n "$SHOW" ]; then echo "$O"; fi
    checks
    ok "every tool call is a read" '! grep -vE "^(uci (show (wireless|dhcp)|-q get [A-Za-z0-9_.]+)|iw dev|wlanconfig ath[0-9]+ list sta|cfg80211tool ath[0-9]+ get_ap_bridge|iptables (-w )?-S( (FORWARD|INPUT))?|ip6tables (-w )?-S FORWARD|ip -6 addr show dev br-lan scope global)$" "$W/calls" | grep -q .'
    ok "tools were asked at all" '[ "$(grep -c . "$W/calls")" -gt 20 ]'
    ok "no file written" '[ "$(find "$W" | sort)" = "$BEFORE" ]'

    CASE="nothing there ($SH)"
    O=$(BIN="$W/empty" NETDIR="$W/none" BRNF="$W/none" MODS="$W/none/x" LEASES="$W/none/x" inv)
    ok "still runs to the end" 'has "==== orbi-iot-inventory v1 ====" && has "nothing was changed ===="'
    ok "says what is missing" 'has "(no bridge found)" && has "(no uci on this firmware)" && has "(no iw on this firmware)" && has "(no iptables on this firmware)" && has "(no ip6tables on this firmware)" && has "none of them" && has "all together: 0"'

    CASE="a tool hangs ($SH)"; T1=$(date +%s); O=$(HANG=1 TL=1 inv); T2=$(date +%s)
    ok "a hanging tool does not hold the run" '[ $((T2 - T1)) -lt 60 ] && has "nothing was changed ===="'
    ok "counts read as zero then" 'has "ath02: 0 client(s)"'
done

CASE="file"
ok "ASCII only, LF only" '! LC_ALL=C grep -q "[^[:print:][:space:]]" "$S" && ! grep -q $'"'"'\r'"'"' "$S"'
ok "no command that sets anything" '! grep -nE "uci (set|add|delete|commit|del_list|add_list|rename|revert|import)|iptables[^|]* -[AIDFXNPRZ] |sysctl -w|ifconfig|brctl (add|del|set)|ip (link|addr|route) (add|del|set|change|flush)|insmod|modprobe|rmmod|fnvram|nvram|param set| > /|>> /|tee " "$S" | grep -v "^[0-9]*:#"'

echo "passes run:$RAN"
echo "passed $PASS, failed $FAIL"
[ "$FAIL" = 0 ]
