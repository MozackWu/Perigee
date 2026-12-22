#!/bin/sh
# Local check of tools/router/orbi-wifi-survey.sh with stand-in radio tools.
# Run inside WSL:  sh tools/wsl-test-wifi-survey.sh
# Three passes: tools that answer, tools that answer nothing / fail, a tool that hangs.
HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/router/orbi-wifi-survey.sh"
T=$(mktemp -d /tmp/survey-test.XXXXXX)
mkdir -p "$T/bin" "$T/dead" "$T/net"
for i in ath0 ath03 ath01 ath1 ath12 ath2 ath3 wifi0 wifi1 wifi2 wifi3; do : > "$T/net/$i"; done
ok=0; bad=0
pass() { echo "PASS $*"; ok=$((ok + 1)); }
fail() { echo "FAIL $*"; bad=$((bad + 1)); }
has() { if grep -q -- "$2" "$1"; then pass "$3"; else fail "$3"; fi; }
hasnot() { if grep -E -q -- "$2" "$1"; then fail "$3"; else pass "$3"; fi; }

cat > "$T/bin/iw" <<'EOS'
#!/bin/sh
case "$2:$3$4" in
ath0:info|ath03:info|ath01:info) printf '\tssid Home\n\taddr aa:bb:cc:aa:bb:01\n\tchannel 1 (2412 MHz), width: 20 MHz, center1: 2412 MHz\n\ttxpower 29.00 dBm\n';;
ath1:info|ath12:info) printf '\tssid Home\n\tchannel 40 (5200 MHz), width: 160 MHz, center1: 5250 MHz\n\ttxpower 29.00 dBm\n';;
ath2:info) printf '\tchannel 69 (6295 MHz), width: 320 MHz, center1: 6265 MHz\n\ttxpower 22.00 dBm\n';;
ath3:info) printf '\tchannel 104 (5520 MHz), width: 160 MHz, center1: 5570 MHz\n\ttxpower 23.00 dBm\n';;
ath0:scandump) printf 'BSS aa:bb:cc:00:00:01(on ath0)\n\tfreq: 2412\n\tsignal: -48.00 dBm\n\tSSID: n1\nBSS aa:bb:cc:00:00:02(on ath0)\n\tfreq: 2412\n\tsignal: -81.00 dBm\n\tSSID: n2\nBSS aa:bb:cc:00:00:03(on ath0)\n\tfreq: 2437.0\n\tsignal: -66.00 dBm\n\tSSID: n3\n';;
ath12:scandump) [ -e "$SCANNED" ] && printf 'BSS aa:bb:cc:00:00:05(on ath12)\n\tfreq: 5180\n\tsignal: -72.00 dBm\n\tSSID: n5\n';;
ath1:scanap-force) echo "command failed: Operation not supported (-95)"; exit 161;;
ath12:scanap-force) : > "$SCANNED"; printf 'BSS aa:bb:cc:00:00:05(on ath12)\n\tfreq: 5180\n\tSSID: n5\n';;
*:scandump) ;;
esac
EOS
cat > "$T/bin/wlanconfig" <<'EOS'
#!/bin/sh
case "$1" in
ath1) printf 'ADDR               AID CHAN TXRATE RXRATE RSSI MINRSSI MAXRSSI IDLE  TXSEQ  RXSEQ  CAPS XCAPS ACAPS     ERP    STATE MAXRATE(DOT11) HTCAPS   VHTCAPS ASSOCTIME    IEs   MODE RXNSS TXNSS   PSMODE\n00:11:22:00:00:02    2   40 1201M   866M   55     40      58    0      0   65535   EPs         0       b              0           AWPSM             0gT 00:11:22 RSN WME IEEE80211_MODE_11AXA_HE80   2 2   0\n02:11:22:00:00:03    3   40 2882M  2401M   60     40      62    0      0   65535   EPs         0       b              0           AWPSM             0gT 00:11:22 RSN WME IEEE80211_MODE_11BEA_EHT160   2 2   0\n';;
esac
EOS
cat > "$T/bin/wifitool" <<'EOS'
#!/bin/sh
printf 'Legend:\nSC: Secondary Channel\n The number of channels scanned for acs report is:  2\n      Channel      | BSS  | minsnr | maxsnr | NF | Ch load\n 2412(      1     )   21        9        45      -98      48\n 5180(     36     )    1       25        25      -97       1\nAdditonal Channel Statistics\n Index | Channel | NBSS |         SSID       |             BSSID\n1          1         25        NeighbourNet              aa:bb:cc:3c:3c:20   24      23       -1\n'
EOS
cat > "$T/bin/cfg80211tool" <<'EOS'
#!/bin/sh
case "$2" in
acsreport) echo "TRIGGER $*" >> "$TRIGLOG";;
get_acsreport) echo "$1     get_acsreport:0";;
get_mode) echo "$1     get_mode:11BEA_EHT160";;
g_chanutil) echo "$1     g_chanutil:37";;
g_ch_util_obss) echo "$1     g_ch_util_obss:21";;
g_ch_util_*|get_bcn_rate|g_mgmt_rate|get_bw_reduceEn|g_dfs_puncture_en) echo "$1     $2:4";;
esac
EOS
printf '#!/bin/sh\necho "chan 52 (5260)"; echo "dfs state: DFS_CAC_COMPLETED"\n' > "$T/bin/exttool"
printf '#!/bin/sh\necho "Radar: detected 0 radars ($*)"\n' > "$T/bin/radartool"
printf '#!/bin/sh\necho "sensor temperature 61, level 0 ($*)"\n' > "$T/bin/thermaltool"
printf '#!/bin/sh\necho "[  123.4] wlan: radar detected on 5260 by AA:BB:CC:3C:3C:21"\n' > "$T/bin/dmesg"
chmod +x "$T/bin/"*
export SURVEY_NET="$T/net" TRIGLOG="$T/trig.log" SCANNED="$T/scanned" SURVEY_WAIT=0
OLDPATH=$PATH

dash -n "$S" && pass "syntax (dash)"
bash -n "$S" && pass "syntax (bash)"

echo "################ pass 1: report mode, tools answer"
PATH="$T/bin:$OLDPATH" dash "$S" > "$T/r1.txt" 2>&1
cat "$T/r1.txt"
[ ! -e "$T/trig.log" ] && pass "report mode starts no measurement" || fail "report mode started a measurement"
[ ! -e "$T/scanned" ] && pass "report mode starts no scan" || fail "report mode started a scan"
hasnot "$T/r1.txt" '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' "no MAC address in output"
hasnot "$T/r1.txt" 'Home|SSID|NeighbourNet|n[1-5]$' "no network name in output (own or neighbours)"
has "$T/r1.txt" ' 5180(     36     )    1       25        25      -97       1' "ACS channel rows kept"
has "$T/r1.txt" 'channels scanned for acs report is:  2' "ACS count kept"
has "$T/r1.txt" 'ath03: beacon 4 management 4' "beacon rate lines"
has "$T/r1.txt" ' 2412 MHz:  2 network(s), strongest -48.00 dBm, 1 at -70 dBm or better' "neighbour summary"
has "$T/r1.txt" ' 2437 MHz:  1 network(s)' "frequency with decimals"
has "$T/r1.txt" 'rssi 60   tx 2882M     rx 2401M     11BEA_EHT160' "client line"
has "$T/r1.txt" 'wifi2 (ath2): ch 69 (6295 MHz), 320 MHz wide, tx power 22.00 dBm, mode 11BEA_EHT160' "radio line"
has "$T/r1.txt" 'sample 3 wifi1: total 37 ap_rx 4 ap_tx 4 obss 21 nonwifi 4' "channel busy samples"
has "$T/r1.txt" 'wifi1: no neighbour list stored' "empty neighbour list is said out loud"
has "$T/r1.txt" '^==== DONE at ' "end marker"

echo "################ pass 2: scan mode"
PATH="$T/bin:$OLDPATH" dash "$S" scan > "$T/r2.txt" 2>&1
sed -n '1,30p' "$T/r2.txt"
[ "$(tr '\n' ';' < "$T/trig.log")" = "TRIGGER ath0 acsreport 1;TRIGGER ath1 acsreport 1;" ] && pass "measurement started on ath0 and ath1 only" || fail "trigger list: $(cat "$T/trig.log")"
has "$T/r2.txt" 'scan on ath1: exit code 161, 0 network(s) seen, message: command failed: Operation not supported' "failed scan shows its message"
has "$T/r2.txt" 'scan on ath12: exit code 0, 1 network(s) seen' "falls back to the next VAP"
has "$T/r2.txt" 'wifi1 (list from ath12)' "report uses the VAP that has a list"
hasnot "$T/r2.txt" '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' "no MAC address in scan output"
hasnot "$T/r2.txt" 'NeighbourNet|SSID' "no neighbour name in scan output"
has "$T/r2.txt" '^==== DONE at ' "end marker (scan)"

echo "################ pass 3: tools answer nothing, fail, or hang"
for t in wlanconfig wifitool exttool thermaltool dmesg; do printf '#!/bin/sh\nexit 0\n' > "$T/dead/$t"; done
printf '#!/bin/sh\nexit 3\n' > "$T/dead/cfg80211tool"
printf '#!/bin/sh\nsleep 30\n' > "$T/dead/radartool"
cp "$T/bin/iw" "$T/dead/iw"
chmod +x "$T/dead/"*
start=$(date +%s)
PATH="$T/dead:$OLDPATH" SURVEY_TLIMIT=1 dash "$S" > "$T/r3.txt" 2>&1
took=$(( $(date +%s) - start ))
grep -E "no output|exit code|stopped|no client list|DONE" "$T/r3.txt" | sort | uniq -c | sort -rn | head -n 12
has "$T/r3.txt" '(ok, but no output: wifitool ath0 acsreport)' "a silent tool is reported"
has "$T/r3.txt" '(exit code 3: cfg80211tool wifi0 g_chanutil)' "a failing tool is reported"
has "$T/r3.txt" 'stopped: no answer within 1s: radartool -i wifi1 numdetects' "a hanging tool is cut off"
has "$T/r3.txt" 'no client list came back' "missing client list is reported"
has "$T/r3.txt" '^==== DONE at ' "end marker even when tools misbehave"
[ "$took" -lt 40 ] && pass "finished in ${took}s despite a hanging tool" || fail "took ${took}s"

rm -rf "$T"
echo "################ $ok passed, $bad failed"
[ "$bad" = 0 ]
