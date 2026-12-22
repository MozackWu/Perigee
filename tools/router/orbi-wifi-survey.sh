#!/bin/sh
# orbi-wifi-survey v3 - WiFi environment report for the RBE971 (run on the router).
#
#   sh orbi-wifi-survey.sh         report only. Reads what the radios already
#                                  know. Changes nothing, no effect on traffic.
#                                  Takes about 20 s.
#   sh orbi-wifi-survey.sh scan    first asks the 2.4 GHz and the 5 GHz client
#                                  radio to measure every channel, then prints
#                                  the same report. While measuring, a radio
#                                  leaves its channel for moments at a time:
#                                  expect short stutters. No channel or setting
#                                  is changed, nothing is saved. About 1.5 min.
#
# Every step says what it is doing and what came back (also when nothing came
# back), and the last line is "==== DONE". The output holds channels, signal
# levels and counts only: no network names (yours or the neighbours'), no
# passwords; MAC addresses are masked.

MODE=${1:-report}
# radio:candidate VAPs (first is the main one; the others are tried for scans)
RADIOS=${SURVEY_RADIOS:-wifi0:ath0,ath03,ath01 wifi1:ath1,ath12,ath11 wifi2:ath2,ath22,ath21 wifi3:ath3}
SCAN_RADIOS=${SURVEY_SCAN_RADIOS:-wifi0 wifi1}
DFS_RADIOS=${SURVEY_DFS_RADIOS:-wifi1 wifi3}
NET=${SURVEY_NET:-/sys/class/net}
WAIT=${SURVEY_WAIT:-25}
TLIMIT=${SURVEY_TLIMIT:-20}
T0=$(date +%s 2>/dev/null)

now() { date +%H:%M:%S 2>/dev/null; }
step() { echo; echo "==== [$(now)] $* ===="; }
up() { [ -e "$NET/$1" ]; }
mask() { sed -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'; }
vaps_of() { for p in $RADIOS; do [ "${p%%:*}" = "$1" ] && echo "${p#*:}" | tr ',' ' '; done; }
main_vap() { set -- $(vaps_of "$1"); echo "$1"; }

# run a tool with a time limit; show what it printed, or say that it printed nothing
run() {
    # through "sh -c": some of the router's tools (cfg80211tool) are scripts with
    # no #! line, which only a shell can start
    _o=$(timeout "$TLIMIT" sh -c '"$@"' run "$@" 2>&1); _rc=$?
    [ -n "$_o" ] && echo "$_o" | mask
    case "$_rc" in
        0) [ -n "$_o" ] || echo "   (ok, but no output: $*)" ;;
        124|137|143) echo "   (stopped: no answer within ${TLIMIT}s: $*)" ;;
        *) echo "   (exit code $_rc: $*)" ;;
    esac
    return "$_rc"
}
chan_of() {
    iw dev "$1" info 2>/dev/null |
        sed -n 's/.*channel \([0-9]*\) (\([0-9.]*\) MHz), width: \([0-9]*\) MHz.*/ch \1 (\2 MHz), \3 MHz wide/p'
}
power_of() { iw dev "$1" info 2>/dev/null | sed -n 's/.*txpower \([0-9.]*\) dBm.*/\1 dBm/p'; }
# one number out of "wifi1     g_chanutil:23"
num() { cfg80211tool "$1" "$2" 2>/dev/null | sed -n 's/.*:[ ]*\(-\{0,1\}[0-9][0-9]*\).*/\1/p' | head -n 1; }
# neighbours a VAP has cached, one line per channel
neighbours() {
    iw dev "$1" scan dump 2>/dev/null | awk '
        function add() { f = int(f); c[f]++; if (!(f in mx) || s + 0 > mx[f] + 0) mx[f] = s; if (s + 0 >= -70) st[f]++ }
        /^BSS /            { if (f != "") add(); f = ""; s = "" }
        /^[ \t]*freq:/     { f = $2 }
        /^[ \t]*signal:/   { s = $2 }
        END { if (f != "") add(); for (k in c) printf "%d %d %s %d\n", k, c[k], mx[k], st[k] }
    ' | sort -n | awk '{ printf "   %5d MHz: %2d network(s), strongest %s dBm, %d at -70 dBm or better\n", $1, $2, $3, $4 }'
}

measure() {
    for radio in $SCAN_RADIOS; do
        vap=$(main_vap "$radio")
        up "$vap" || { echo "$radio: $vap not present, skipped"; continue; }
        step "measuring $radio ($(chan_of "$vap")) - short stutters possible"
        echo "report state before: $(cfg80211tool "$vap" get_acsreport 2>&1 | mask)"
        echo "starting the driver's channel measurement on $vap:"
        run cfg80211tool "$vap" acsreport 1
        n=0
        while [ "$n" -lt "$WAIT" ]; do
            sleep 5; n=$((n + 5))
            echo "   ... waiting, $n of $WAIT s"
        done
        echo "report state after: $(cfg80211tool "$vap" get_acsreport 2>&1 | mask)"
        # neighbour list: if the measurement left none, ask for a plain scan
        for v in $(vaps_of "$radio"); do
            up "$v" || continue
            [ -n "$(neighbours "$v")" ] && { echo "neighbour list available on $v"; break; }
            echo "no neighbour list on $v yet, asking it to scan:"
            _s=$(timeout 40 iw dev "$v" scan ap-force 2>&1); _rc=$?
            echo "   scan on $v: exit code $_rc, $(echo "$_s" | grep -c '^BSS ') network(s) seen$( [ "$_rc" = 0 ] || echo ", message: $(echo "$_s" | head -n 1 | mask)")"
            [ "$_rc" = 0 ] && break
        done
    done
}

report() {
    step "radios"
    uptime 2>/dev/null
    for p in $RADIOS; do
        radio=${p%%:*}; vap=$(main_vap "$radio")
        up "$vap" || { echo "$radio: $vap not present"; continue; }
        echo "$radio ($vap): $(chan_of "$vap"), tx power $(power_of "$vap"), mode $(cfg80211tool "$vap" get_mode 2>/dev/null | sed 's/.*://' | tr -d ' ')"
    done

    step "how busy each radio's own channel is, in percent (3 samples, 3 s apart)"
    echo "total = all airtime in use; obss = other people's networks; nonwifi = interference"
    echo "one raw answer, to check the format:"
    run cfg80211tool wifi0 g_chanutil
    i=1
    while [ "$i" -le 3 ]; do
        for p in $RADIOS; do
            radio=${p%%:*}
            up "$radio" || continue
            echo "   sample $i $radio: total $(num "$radio" g_chanutil) ap_rx $(num "$radio" g_ch_util_ap_rx) ap_tx $(num "$radio" g_ch_util_ap_tx) obss $(num "$radio" g_ch_util_obss) nonwifi $(num "$radio" g_ch_util_nwifi)"
        done
        [ "$i" -lt 3 ] && sleep 3
        i=$((i + 1))
    done

    step "beacon rate per 2.4 GHz network (kbps; low rates cost airtime)"
    for v in $(ls "$NET" 2>/dev/null | grep -E '^ath0[0-9]*$'); do
        echo "   $v: beacon $(num "$v" get_bcn_rate) management $(num "$v" g_mgmt_rate)"
    done

    step "clients (signal the router hears, link rates, WiFi mode)"
    first=1
    for vap in $(ls "$NET" 2>/dev/null | grep -E '^ath[0-9]+$'); do
        out=$(timeout "$TLIMIT" wlanconfig "$vap" list sta 2>/dev/null)
        n=$(echo "$out" | grep -c -E '^[0-9a-fA-F]{2}:')
        [ "$n" -gt 0 ] || continue
        if [ "$first" = 1 ]; then
            echo "columns: $(echo "$out" | head -n 1 | tr -s ' ' | cut -c1-110)"
            first=0
        fi
        echo "-- $vap, $(chan_of "$vap"): $n client(s)"
        echo "$out" | awk '$1 ~ /^[0-9a-fA-F][0-9a-fA-F]:/ {
            m = "?"
            for (i = 1; i <= NF; i++) if ($i ~ /^IEEE80211_MODE_/) { m = $i; sub(/^IEEE80211_MODE_/, "", m) }
            printf "   rssi %-4s tx %-9s rx %-9s %s\n", $6, $4, $5, m
        }'
    done
    if [ "$first" = 1 ]; then
        echo "(no client list came back; the tool said:)"
        run wlanconfig "$(main_vap wifi0)" list sta | head -n 4
    fi

    step "neighbouring networks each radio has heard, per channel"
    for p in $RADIOS; do
        radio=${p%%:*}
        found=0
        for v in $(vaps_of "$radio"); do
            up "$v" || continue
            nb=$(neighbours "$v")
            [ -n "$nb" ] || continue
            echo "-- $radio (list from $v), own channel: $(chan_of "$v")"
            echo "$nb"
            found=1
            break
        done
        [ "$found" = 1 ] || echo "-- $radio: no neighbour list stored (own channel: $(chan_of "$(main_vap "$radio")"))"
    done

    step "channel report from the driver (ACS report)"
    for p in $RADIOS; do
        radio=${p%%:*}; vap=$(main_vap "$radio")
        [ "$radio" = wifi3 ] && continue
        up "$vap" || continue
        echo "-- $radio ($vap)"
        # only the count and the per-channel rows: the tool also prints a list of
        # every neighbour's network name, which has no business in this report
        run wifitool "$vap" acsreport |
            grep -E 'channels scanned|Channel +\| BSS|^ *[0-9]+\( *[0-9]+ *\)|^   \(' | head -n 70
    done

    step "DFS / radar"
    for radio in $DFS_RADIOS; do
        up "$radio" || continue
        echo "-- $radio: radar detections since boot"
        run radartool -i "$radio" numdetects | head -n 6
        echo "-- $radio: channels currently blocked after radar"
        run radartool -i "$radio" shownol | head -n 20
        echo "-- $radio: channel states"
        run exttool --list_chan_state --interface "$radio" | head -n 70
    done
    echo "-- what the 5 GHz client radio does when radar appears (1 = on)"
    echo "   narrow the channel instead of leaving it: $(num wifi1 get_bw_reduceEn)   cut out only the hit 20 MHz: $(num wifi1 g_dfs_puncture_en)"
    echo "-- kernel log lines mentioning radar"
    dmesg 2>/dev/null | grep -i -E 'radar|NOL' | tail -n 10 | mask

    step "radio temperature / throttling"
    for p in $RADIOS; do
        radio=${p%%:*}
        up "$radio" || continue
        echo "-- $radio"
        run thermaltool -i "$radio" -get | head -n 8
    done
}

echo "==== orbi-wifi-survey v3, mode: $MODE, started $(now) ===="
[ -f /etc/orbi-build ] && cat /etc/orbi-build
case "$MODE" in
    scan) echo "This run takes about 1.5 minutes. It is over when you see ==== DONE."; measure ;;
    *)    echo "This run takes about 20 seconds. It is over when you see ==== DONE." ;;
esac
report
T1=$(date +%s 2>/dev/null)
echo
echo "==== DONE at $(now), took $((T1 - T0)) s. Copy everything from the first ==== line to here. ===="
