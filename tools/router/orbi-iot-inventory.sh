#!/bin/sh
# orbi-iot-inventory v1 - what the router has for keeping IoT devices apart
# from the main network.
#
#   sh /tmp/orbi-iot-inventory.sh
#
# Read-only: it lists bridges, WiFi networks, loaded kernel modules and
# firewall rules, and prints. It changes no setting, starts and stops nothing
# and writes no file. It takes a few seconds.
#
# Output holds interface names, a fixed list of option values, counts and
# firewall rule text. Network names, WiFi keys and hardware addresses are not
# put into the output, and every line still passes one last filter that blanks
# anything shaped like a hardware address or a public IP address.
export LC_ALL=C
PATH=${ORBI_INV_PATH:-/usr/sbin:/usr/bin:/sbin:/bin:$PATH}
NET=${ORBI_INV_NET:-/sys/class/net}
BRNF=${ORBI_INV_BRNF:-/proc/sys/net/bridge}
MODS=${ORBI_INV_MODS:-/proc/modules}
LEASES=${ORBI_INV_LEASES:-/tmp/dhcp.leases}
TLIMIT=${ORBI_INV_TLIMIT:-8}
T0=$(date +%s)

# the only options of a WiFi network section that are ever printed
KEEP="device ifname mode network disabled isolate l2tif SteeringDisabled additional_fh_vap_index mapVlanID map MapBSSType encryption hidden backhaul backhaul_ap wds mld"

step() { echo; echo "==== [$(date +%H:%M:%S)] $* ===="; }
have() { command -v "$1" >/dev/null 2>&1; }
# a tool that hangs cannot hold the script; its complaints are not printed
q() { timeout "$TLIMIT" "$@" 2>/dev/null; }
val() { if [ -r "$1" ]; then tr -d '\n' < "$1"; else printf 'absent'; fi; }
flag() { if [ -r "$1" ]; then tr -d '\n' < "$1"; else printf '?'; fi; }
only_num() { case "$1" in ''|*[!0-9]*) printf '?';; *) printf '%s' "$1";; esac; }
only_ip() { case "$1" in ''|*[!0-9.]*) printf '?';; *) printf '%s' "$1";; esac; }

# last filter: hardware addresses, public addresses, words a rule searches for
clean() {
    sed -e 's/[0-9A-Fa-f]\{2\}\(:[0-9A-Fa-f]\{2\}\)\{5\}/<hw-addr>/g' \
        -e 's/\(--[a-z-]*string\) "[^"]*"/\1 <text>/g' \
        -e 's/\(--[a-z-]*string\) [^ <][^ ]*/\1 <text>/g' \
        -e 's/--comment "[^"]*"/--comment <text>/g' \
        -e 's/--comment [^ <][^ ]*/--comment <text>/g' |
    awk '{
        line = $0; out = ""
        while (match(line, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) {
            a = substr(line, RSTART, RLENGTH); split(a, o, ".")
            priv = (o[1] == 10) || (o[1] == 192 && o[2] == 168) || (o[1] == 172 && o[2] >= 16 && o[2] <= 31) ||
                   (o[1] == 127) || (o[1] == 169 && o[2] == 254) || (o[1] >= 224) || (o[1] == 0)
            out = out substr(line, 1, RSTART - 1) (priv ? a : "<public-ip>")
            line = substr(line, RSTART + RLENGTH)
        }
        out = out line
        gsub(/[23][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f:]+/, "<public-ip6>", out)
        print out
    }'
}

# tool, chain, how many lines to show from the top
rules() {
    have "$1" || { echo "   (no $1 on this firmware)"; return; }
    if q "$1" -w -S "$2" >/dev/null; then _t="$1 -w"; else _t=$1; fi
    _o=$(q $_t -S "$2")
    [ -n "$_o" ] || { echo "   (nothing came back)"; return; }
    _n=$(printf '%s\n' "$_o" | grep -c .)
    echo "   $_n line(s); the first $3, then any later line about bridge ports or the guest network:"
    printf '%s\n' "$_o" | awk -v max="$3" '{
        if (NR <= max) printf "   %3d  %s\n", NR, $0
        else if ($0 ~ /physdev|br-guest|br-iot| ath[0-9]| mld[0-9]/) printf "   %3d  %s\n", NR, $0
    }'
}

main() {
    echo "==== orbi-iot-inventory v1 ===="
    echo "up: $(cut -d' ' -f1 /proc/uptime 2>/dev/null) s"

    step "tools present"
    y=""; n=""
    for t in iptables ip6tables nft ebtables bridge brctl iw wlanconfig cfg80211tool uci conntrack ip timeout; do
        if have "$t"; then y="$y $t"; else n="$n $t"; fi
    done
    echo "   yes:${y:- (none)}"
    echo "   no: ${n:- (none)}"

    step "bridges and their ports"
    echo "isolated=1: the port may not send to other isolated ports; hairpin=1: may send back out of itself"
    found=0
    for b in $(ls "$NET" 2>/dev/null); do
        [ -d "$NET/$b/bridge" ] || continue
        found=1
        echo "-- $b"
        for p in $(ls "$NET/$b/brif" 2>/dev/null); do
            echo "   $p  isolated=$(flag "$NET/$b/brif/$p/isolated") hairpin=$(flag "$NET/$b/brif/$p/hairpin_mode")"
        done
    done
    [ "$found" = 1 ] || echo "   (no bridge found)"

    step "bridge packet filter switches (1 = bridged packets pass the firewall chains)"
    for s in bridge-nf-call-iptables bridge-nf-call-ip6tables bridge-nf-call-arptables bridge-nf-call-custom bridge-nf-filter-vlan-tagged bridge-nf-pass-vlan-input-dev; do
        echo "   $s = $(val "$BRNF/$s")"
    done

    step "kernel modules loaded, of the ones that matter here"
    m=$(awk '$1 ~ /^(br_netfilter|xt_physdev|ebtables|ebtable_[a-z]+|ebt_[a-z0-9_]+|hyfi_bridging|ecm|ecm_[a-z0-9_]+|nf_conntrack_bridge|qca_nss_ppe_bridge_mgr|qca_mcs|mc_snooping)$/ { printf " %s", $1 }' "$MODS" 2>/dev/null)
    echo "  ${m:- none of them}"

    step "WiFi networks as configured (fixed list of options; no names, no keys)"
    if have uci; then
        q uci show wireless | awk -v keep="$KEEP" -v sq="'" '
            BEGIN { n = split(keep, k, " "); for (i = 1; i <= n; i++) want[k[i]] = 1 }
            {
                p = index($0, "="); if (!p) next
                key = substr($0, 1, p - 1); v = substr($0, p + 1)
                gsub(sq, "", v)
                m = split(key, part, ".")
                if (m == 2) { if (v == "wifi-iface") { is[part[2]] = 1; order[++cnt] = part[2] } next }
                if (m != 3 || !(part[2] in is) || !(part[3] in want)) next
                if (v !~ /^[A-Za-z0-9_.+-]+$/ || length(v) > 24) v = "(not shown)"
                line[part[2]] = line[part[2]] " " part[3] "=" v
            }
            END {
                for (i = 1; i <= cnt; i++) {
                    name = order[i]
                    if (name !~ /^[]@A-Za-z0-9_[-]+$/ || length(name) > 32) name = "section" i
                    print "   " name ":" line[order[i]]
                }
                if (!cnt) print "   (no WiFi network sections came back)"
            }'
    else
        echo "   (no uci on this firmware)"
    fi

    step "WiFi interfaces as they run (kind and channel only)"
    if have iw; then
        q iw dev | awk '
            function flush() { if (name != "") printf "   %-8s %-10s %s\n", name, kind, chan; name = ""; kind = "?"; chan = "" }
            BEGIN { kind = "?" }
            $1 == "Interface" { flush(); name = $2; if (name !~ /^[A-Za-z0-9_.-]+$/) name = "(odd name)"; next }
            $1 == "type" { kind = $2; if (kind !~ /^[A-Za-z_-]+$/) kind = "?"; next }
            $1 == "channel" && $2 ~ /^[0-9]+$/ {
                chan = "channel " $2
                for (i = 3; i < NF; i++) if ($i == "width:" && $(i + 1) ~ /^[0-9]+$/) chan = chan ", " $(i + 1) " MHz"
                next
            }
            END { flush() }'
    else
        echo "   (no iw on this firmware)"
    fi

    step "clients per WiFi network (counts only)"
    total=0
    for v in $(ls "$NET" 2>/dev/null | grep -E '^ath[0-9]+$'); do
        c=$(q wlanconfig "$v" list sta | grep -c -E '^[0-9a-fA-F]{2}:')
        br=$(q cfg80211tool "$v" get_ap_bridge | sed -n 's/.*get_ap_bridge:[ ]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
        case "$br" in 1) fw=yes;; 0) fw=no;; *) fw='?';; esac
        echo "   $v: ${c:-0} client(s); the radio itself passes traffic between its own clients: $fw"
        total=$((total + ${c:-0}))
    done
    echo "   all together: $total"

    step "firewall: chain names (IPv4 filter table)"
    if have iptables; then
        q iptables -S | awk '
            $1 == "-N" && $2 ~ /^[A-Za-z0-9_.-]+$/ { printf "%s %s", (k % 6 ? "" : (k ? "\n  " : "  ")), $2; k++ }
            END { if (!k) printf "   (no chain of its own)"; print "" }'
    else
        echo "   (no iptables on this firmware)"
    fi

    step "firewall: the chain bridged and routed traffic goes through (IPv4 FORWARD)"
    rules iptables FORWARD 60

    step "firewall: traffic to the router itself (IPv4 INPUT)"
    rules iptables INPUT 40

    step "firewall: IPv6 FORWARD"
    rules ip6tables FORWARD 40

    step "LAN side, shape only"
    if have uci; then
        echo "   router address: $(only_ip "$(q uci -q get network.lan.ipaddr)")   mask: $(only_ip "$(q uci -q get network.lan.netmask)")"
        echo "   address hand-out: starts at host number $(only_num "$(q uci -q get dhcp.lan.start)"), $(only_num "$(q uci -q get dhcp.lan.limit)") addresses"
        echo "   fixed-address entries in the hand-out settings: $(q uci show dhcp | grep -c '=host$')"
    fi
    if [ -r "$LEASES" ]; then echo "   addresses handed out right now: $(grep -c . "$LEASES")"; fi
    if have ip; then echo "   public IPv6 addresses on br-lan: $(q ip -6 addr show dev br-lan scope global | grep -c 'inet6 ')"; fi

    step "mesh traffic separation switches (numbers only)"
    if have uci; then
        for o in ezmesh.MultiAP.Map2TrafficSepEnabled ezmesh.MultiAP.NumberOfVLANSupported ezmesh.MultiAP.VlanIDNwOne repacd.repacd.Enable; do
            echo "   $o = $(only_num "$(q uci -q get "$o")")"
        done
    fi

    echo
    echo "==== done in $(( $(date +%s) - T0 )) s; nothing was changed ===="
}

main 2>&1 | clean
