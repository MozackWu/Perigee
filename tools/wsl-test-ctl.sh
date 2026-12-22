#!/bin/bash
# Local test of skin/orbi-ctl.sh (v4) with stand-in router commands. No network, no sudo.
#   bash tools/wsl-test-ctl.sh
#
# Stand-ins: "inotifywait" repeats what is appended to $W/kernel (the test
# plays the kernel: a line there means "this file of the folder was opened"),
# "cat" adds such a line itself when it reads a file through the place the web
# server uses (that is the watcher's own check at start), "mount"/"umount" keep
# a mounts list and point the place at the folder, and the settings tools only
# record that they were called (they must never be).
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/skin/orbi-ctl.sh
W=$(mktemp -d /tmp/ctltest.XXXXXX) || exit 1
case "$W" in /tmp/ctltest.*) ;; *) echo "no scratch directory"; exit 1 ;; esac
trap 'pkill -f "$W/ctl/orbi-ctl.sh run" 2>/dev/null; pkill -f "$W/bin/inotifywait" 2>/dev/null; pkill -f "tail -n 0 -f $W/kernel" 2>/dev/null; rm -rf "${W:?}"' EXIT
PASS=0; FAIL=0
ok() { if eval "$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; fi; }

mkdir -p "$W/bin" "$W/ctl" "$W/proc/sys/net/ecm" "$W/www" "$W/spot" "$W/romspot/resources"
cp "$SRC" "$W/ctl/orbi-ctl.sh"
mk() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
mk inotifywait <<S
#!/bin/sh
echo "\$*" >> "$W/mon-args"
[ -f "$W/mon-broken" ] && exit 1
: >> "$W/kernel"
trap 'kill \$T 2>/dev/null; exit 0' TERM INT
tail -n 0 -f "$W/kernel" &
T=\$!
wait \$T
S
mk mount <<S
#!/bin/sh
echo "\$*" >> "$W/mount-calls"
[ -f "$W/mount-fails" ] && exit 1
[ "\$1" = -o ] && [ "\$2" = bind ] && [ -d "\$3" ] && [ -d "\$4" ] || exit 1
rmdir "\$4" && ln -s "\$3" "\$4" || exit 1
echo "tmpfs \$4 tmpfs rw 0 0" >> "$W/mounts"
S
mk cat <<S
#!/bin/sh
case "\$1" in "$W/spot/"*) [ -f "$W/blind" ] || [ ! -f "\$1" ] || printf '%s/\n' "\${1##*/}" >> "$W/kernel" ;; esac
exec /bin/cat "\$@"
S
mk umount <<S
#!/bin/sh
echo "\$*" >> "$W/umount-calls"
t=\$1; [ "\$t" = -l ] && t=\$2
grep -q " \$t " "$W/mounts" 2>/dev/null || exit 1
awk -v t="\$t" '{ l[NR] = \$0; if (\$2 == t) last = NR } END { for (i = 1; i <= NR; i++) if (i != last) print l[i] }' "$W/mounts" > "$W/mounts.new"
/bin/cat "$W/mounts.new" > "$W/mounts"
if ! grep -q " \$t " "$W/mounts" && [ -L "\$t" ]; then rm "\$t"; mkdir "\$t"; fi
S
for t in fnvram param nvram; do mk "$t" <<S
#!/bin/sh
echo "$t \$*" >> "$W/settings-calls"
S
done
mk lxc-info <<S
#!/bin/sh
echo "State:          \$(cat $W/container)"
S
mk monit_gen.lua <<S
#!/bin/sh
[ "\$(cat $W/boot)" = 1 ] && echo "armor-bd is enabled" || echo "armor-bd is not enabled"
S
mk d2 <<S
#!/bin/sh
cat "$W/prot"
S
# stand-in for orbi-armor.sh: records the verb, changes the container unless told to fail
cat > "$W/ctl/orbi-armor.sh" <<S
#!/bin/sh
echo "\$1" >> "$W/verbs"
if [ -f "$W/stuck" ]; then echo "PROBLEM: stand-in refuses"; echo "RESULT: NOT stopped."; exit 0; fi
case "\$1" in
  stop) echo STOPPED > "$W/container" ;;
  disable) echo STOPPED > "$W/container"; echo 0 > "$W/boot" ;;
  start) echo RUNNING > "$W/container" ;;
  enable) echo RUNNING > "$W/container"; echo 1 > "$W/boot" ;;
esac
echo "RESULT: stand-in did \$1"
S

reset() {
    pkill -f "$W/ctl/orbi-ctl.sh run" 2>/dev/null; pkill -f "$W/bin/inotifywait" 2>/dev/null; pkill -f "tail -n 0 -f $W/kernel" 2>/dev/null; sleep 0.3
    rm -rf "${W:?}/run" "${W:?}/romspot" "${W:?}/spot"
    rm -f "$W/verbs" "$W/stuck" "$W/pwned" "$W/mon-args" "$W/mon-broken" "$W/mount-calls" "$W/umount-calls" "$W/mount-fails" "$W/settings-calls" "$W/blind"
    mkdir -p "$W/spot" "$W/romspot/resources"
    : > "$W/mounts"; : > "$W/kernel"
    printf '<html><body>\n<p>stock page</p>\n</body></html>\n' > "$W/www/DashBoard.htm"
    cp "$W/www/DashBoard.htm" "$W/www/stock.htm"
    echo "${1:-RUNNING}" > "$W/container"; echo 1 > "$W/boot"; echo true > "$W/prot"
    echo 1 > "$W/proc/sys/net/ecm/armor_status"
}
ctl() {
    ORBI_TEST_BIN="$W/bin" ORBI_TEST_PROC="$W/proc" ORBI_CTL_RUN="$W/run" ORBI_CTL_PAGE="$W/www/DashBoard.htm" \
    ORBI_CTL_TICK="${TICK:-1}" ORBI_CTL_LOOPS="${LOOPS:-0}" ORBI_CTL_PERSIST="${PERSIST:-}" ORBI_CTL_MOUNTS="$W/mounts" \
    ORBI_CTL_SPOT="$W/spot" ORBI_CTL_ROMSPOT="$W/romspot" \
    dash "$W/ctl/orbi-ctl.sh" "$@"
}
bg() { ctl run & BG=$!; for i in $(seq 1 20); do grep -q 'orbi-ctl-data' "$W/www/DashBoard.htm" && break; sleep 0.3; done; sleep 0.3; }
name() { sed -n "s/.*[{,]$1:\"\([0-9a-f]*\)\".*/\1/p" "$W/www/DashBoard.htm"; }
# the kernel reporting that the web server opened this file of the folder
opened() { printf '%s/\n' "$1" >> "$W/kernel"; }
data() { grep 'orbi-ctl-data' "$W/www/DashBoard.htm"; }
nfiles() { ls "$W/run/www" 2>/dev/null | grep -c .; }
spots() { grep -c " $W/spot " "$W/mounts"; }
waitfor() { for i in $(seq 1 48); do eval "$1" && return 0; sleep 0.25; done; return 1; }
verbs() { [ -f "$W/verbs" ] && tr "\n" ";" < "$W/verbs"; }

# ---------------------------------------------------------------- publish
CASE="publish"; reset; INO=$(stat -c %i "$W/www/DashBoard.htm"); LOOPS=2 TICK=0 ctl run
A1=$(name on); B1=$(name off)
ok "one data line with two different 32-hex names" '[ "$(grep -c orbi-ctl-data "$W/www/DashBoard.htm")" = 1 ] && [ ${#A1} = 32 ] && [ ${#B1} = 32 ] && [ "$A1" != "$B1" ]'
ok "state fields" 'data | grep -q "window.orbiCtl={v:2,on:\"$A1\",off:\"$B1\",s:\"running\",b:1,p:0,c:\"\",r:\"\"};</script>$"'
ok "four files, two endings for each name" '[ "$(nfiles)" = 4 ] && [ -f "$W/run/www/$A1.htm" ] && [ -f "$W/run/www/$A1.gif" ] && [ -f "$W/run/www/$B1.htm" ] && [ -f "$W/run/www/$B1.gif" ]'
ok "each holds the fixed text and nothing else" '[ "$(cat "$W/run/www/$A1.htm")" = "orbi-ctl ok" ] && [ "$(cat "$W/run/www/$B1.gif")" = "orbi-ctl ok" ]'
ok "folder shown to the web server once, at the one place" '[ "$(cat "$W/mount-calls")" = "-o bind $W/run/www $W/spot" ] && [ "$(spots)" = 1 ]'
ok "monitor watches opens in that folder and nothing else" '[ "$(cat "$W/mon-args")" = "-m -q -e open --format %f/ $W/run/www" ]'
ok "stock part untouched" '[ "$(grep -v orbi-ctl-data "$W/www/DashBoard.htm" | cmp - "$W/www/stock.htm" && echo same)" = same ]'
ok "same file (bind mount stays valid)" '[ "$(stat -c %i "$W/www/DashBoard.htm")" = "$INO" ]'
ok "no template tag" '! grep -q "<%" "$W/www/DashBoard.htm"'
ok "names not in the log" '! grep -q -e "$A1" -e "$B1" "$W/run/log"'
ok "the check at start passed and left no file" 'grep -q "self-check passed" "$W/run/log" && [ "$(nfiles)" = 4 ]'
ok "run dir is private, the folder cannot be listed by others" '[ "$(stat -c %a "$W/run")" = 700 ] && [ "$(stat -c %a "$W/run/www")" = 711 ]'
ok "nothing run, no settings tool touched" '[ -z "$(verbs)" ] && [ ! -e "$W/settings-calls" ]'
LOOPS=2 TICK=0 ctl run; A2=$(name on); B2=$(name off)
ok "new names at every start, still one line" '[ "$A1" != "$A2" ] && [ "$B1" != "$B2" ] && [ ${#A2} = 32 ] && [ "$(grep -c orbi-ctl-data "$W/www/DashBoard.htm")" = 1 ]'
ok "old files gone, folder shown once" '[ "$(nfiles)" = 4 ] && [ ! -e "$W/run/www/$A1.htm" ] && [ "$(spots)" = 1 ]'
CASE="publish, stopped and disabled"; reset STOPPED; echo 0 > "$W/boot"; LOOPS=2 TICK=0 ctl run
ok "stopped, not at boot" 'data | grep -q "s:\"stopped\",b:0,p:0"'
CASE="no page"; reset; rm -f "$W/www/DashBoard.htm"; LOOPS=2 TICK=0 ctl run
ok "runs without the page and creates none" '[ ! -e "$W/www/DashBoard.htm" ] && grep -q "watcher started" "$W/run/log"'

# ---------------------------------------------------------------- when the folder cannot be used
CASE="folder holds something else"; reset; touch "$W/romspot/new-in-a-later-firmware"; OUT=$(ctl start)
ok "start refuses and says why" 'echo "$OUT" | grep -q "not started: .*not the unused leftover" && [ ! -s "$W/run/pid" ]'
LOOPS=2 TICK=0 ctl run
ok "run refuses too: nothing shown, no data, no files" 'grep -q "not starting: .*not the unused leftover" "$W/run/log" && [ "$(spots)" = 0 ] && ! grep -q orbi-ctl-data "$W/www/DashBoard.htm" && [ "$(nfiles)" = 0 ] && [ ! -e "$W/mount-calls" ]'
CASE="folder empty in this firmware"; reset; rmdir "$W/romspot/resources"; OUT=$(ctl start)
ok "refused" 'echo "$OUT" | grep -q "not started" && [ ! -e "$W/mount-calls" ]'
CASE="no such folder"; reset; rmdir "$W/spot"; OUT=$(ctl start)
ok "refused, says it is not on this firmware" 'echo "$OUT" | grep -q "is not on this firmware" && [ ! -e "$W/mount-calls" ]'
CASE="no file monitor"; reset; mv "$W/bin/inotifywait" "$W/inotifywait.off"; OUT=$(ctl start)
if command -v inotifywait >/dev/null 2>&1; then echo "note: a real inotifywait is installed here, case skipped"; else ok "refused, says so" 'echo "$OUT" | grep -q "no inotifywait" && [ ! -e "$W/mount-calls" ]'; fi
mv "$W/inotifywait.off" "$W/bin/inotifywait"
CASE="mount refused"; reset; touch "$W/mount-fails"; LOOPS=2 TICK=0 ctl run
ok "not started, nothing left behind" 'grep -q "could not be shown" "$W/run/log" && ! grep -q orbi-ctl-data "$W/www/DashBoard.htm" && [ "$(nfiles)" = 0 ] && ! grep -q "watcher started" "$W/run/log"'
CASE="monitor does not stay up"; reset; touch "$W/mon-broken"; LOOPS=2 TICK=0 ctl run
ok "not started, folder taken away again" 'grep -q "monitor did not stay up" "$W/run/log" && [ "$(spots)" = 0 ] && [ "$(nfiles)" = 0 ] && ! grep -q orbi-ctl-data "$W/www/DashBoard.htm"'
CASE="a file read there is not reported"; reset; touch "$W/blind"; LOOPS=2 TICK=0 ctl run
ok "not started, said why, nothing left behind" 'grep -q "not starting: a file read at .* was not reported" "$W/run/log" && [ "$(spots)" = 0 ] && [ "$(nfiles)" = 0 ] && ! grep -q orbi-ctl-data "$W/www/DashBoard.htm" && ! pgrep -f "tail -n 0 -f $W/kernel" >/dev/null'
reset; touch "$W/blind"; OUT=$(ctl start)
ok "start waits for that and reports it with the reason" 'echo "$OUT" | grep -q "the switch was NOT started: not starting: a file read at" && ! pgrep -f "$W/ctl/orbi-ctl.sh run" >/dev/null'
CASE="place already taken by a dead watcher"; reset; mkdir -p "$W/run/www"; echo "tmpfs $W/spot tmpfs rw 0 0" > "$W/mounts"; echo x > "$W/run/www/00000000000000000000000000000000.htm"; LOOPS=2 TICK=0 ctl run
ok "freed first, old file gone, shown once" '[ "$(spots)" = 1 ] && [ ! -e "$W/run/www/00000000000000000000000000000000.htm" ] && [ "$(nfiles)" = 4 ]'

# ---------------------------------------------------------------- commands
CASE="off, until reboot"; reset; LOOPS=16 bg; A=$(name on); B=$(name off)
opened "$B.htm"
ok "stop ran" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
ok "page shows stopped, the name used and ok" 'waitfor "data | grep -q \"s:\\\"stopped\\\",b:1,p:0,c:\\\"$B\\\",r:\\\"ok\\\"\""'
A2=$(name on); B2=$(name off)
ok "both names were replaced" '[ ${#A2} = 32 ] && [ ${#B2} = 32 ] && [ "$A2" != "$A" ] && [ "$B2" != "$B" ] && [ "$A2" != "$B2" ]'
ok "the old files are gone, four new ones" '[ "$(nfiles)" = 4 ] && [ ! -e "$W/run/www/$A.htm" ] && [ ! -e "$W/run/www/$B.gif" ] && [ -f "$W/run/www/$A2.htm" ] && [ -f "$W/run/www/$B2.gif" ]'
ok "log has the result, no name" 'grep -q "command accepted: off -> orbi-armor.sh stop" "$W/run/log" && grep -q "RESULT: stand-in did stop" "$W/run/log" && ! grep -q -e "$A" -e "$B" -e "$A2" -e "$B2" "$W/run/log"'
opened "$A2.gif"
ok "start ran, through the other ending" 'waitfor "[ \"\$(verbs)\" = \"stop;start;\" ]"'
ok "page shows running" 'waitfor "data | grep -q \"s:\\\"running\\\",b:1,p:0,c:\\\"$A2\\\",r:\\\"ok\\\"\""'
opened "$B.htm"; opened "$B2.htm"; opened "$A2.gif"; sleep 2.5
ok "names already used do nothing" '[ "$(verbs)" = "stop;start;" ]'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="persist mode"; reset; PERSIST=1 LOOPS=14 bg; B=$(name off)
ok "page says persist" 'data | grep -q "p:1"'
opened "$B.htm"
ok "disable ran" 'waitfor "[ \"\$(verbs)\" = \"disable;\" ]"'
ok "page: stopped, not at boot" 'waitfor "data | grep -q \"s:\\\"stopped\\\",b:0,p:1,c:\\\"$B\\\",r:\\\"ok\\\"\""'
A=$(name on); opened "$A.htm"
ok "enable ran" 'waitfor "[ \"\$(verbs)\" = \"disable;enable;\" ]"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="action fails"; reset; touch "$W/stuck"; LOOPS=10 bg; B=$(name off)
opened "$B.htm"
ok "page says fail and still running" 'waitfor "data | grep -q \"s:\\\"running\\\",b:1,p:0,c:\\\"$B\\\",r:\\\"fail\\\"\""'
ok "problem line in the log" 'grep -q "PROBLEM: stand-in refuses" "$W/run/log"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="both endings of one name"; reset; LOOPS=10 bg; B=$(name off)
opened "$B.htm"; opened "$B.gif"
waitfor "[ -n \"\$(verbs)\" ]"; sleep 2.5
ok "one command, run once" '[ "$(verbs)" = "stop;" ] && ! grep -q "ignored" "$W/run/log"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="both command files opened together"; reset; LOOPS=14 bg; A=$(name on); B=$(name off)
printf '%s/\n%s/\n' "$B.htm" "$A.htm" >> "$W/kernel"
ok "taken as a read of the whole folder: said so, nothing run" 'waitfor "grep -q \"both command files were opened together\" \"$W/run/log\"" && [ -z "$(verbs)" ]'
ok "new names on the page, old files gone" 'waitfor "[ -n \"\$(name on)\" ] && [ \"\$(name on)\" != \"$A\" ]" && [ "$(name off)" != "$B" ] && [ ! -e "$W/run/www/$A.htm" ] && [ ! -e "$W/run/www/$B.gif" ] && [ "$(nfiles)" = 4 ]'
ok "no name in the log" '! grep -q -e "$A" -e "$B" "$W/run/log"'
B2=$(name off); opened "$B2.htm"
ok "a click afterwards still works" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="the other file a moment later"; reset; LOOPS=14 bg; A=$(name on); B=$(name off)
opened "$A.gif"; sleep 0.3; opened "$B.gif"
ok "also taken as a read of the whole folder" 'waitfor "grep -q \"both command files were opened together\" \"$W/run/log\"" && [ -z "$(verbs)" ]'
sleep 2.5
ok "and stays without effect" '[ -z "$(verbs)" ]'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

CASE="monitor without line ends"; reset; LOOPS=10 bg; B=$(name off)
printf '%s/' "resources" "$B.htm" >> "$W/kernel"
ok "names are still told apart" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null

# ---------------------------------------------------------------- things that must be ignored
CASE="ignored"; reset; LOOPS=60 bg; A=$(name on); B=$(name off)
BAD=$(echo "$A" | tr 'a-f0-9' 'b-fa1-90'); AU=$(echo "$A" | tr 'a-f' 'A-F')
for v in "$BAD.htm" "$A.php" "$A" "$A.htmx" "${A}0.htm" "0$A.htm" "$AU.htm" "$A.HTM" "$A.htm;touch $W/pwned" "\$(touch $W/pwned).htm" "\`touch $W/pwned\`" \
         "$A.htm && touch $W/pwned" "$A.htm $B.htm" " $A.htm" "$A.htm " "-n" "*" "*.htm" "" "resources" "on" "off" "$(head -c 5000 /dev/zero | tr '\0' 'a')" "${A}${B}.htm"; do
    printf '%s/\n' "$v" >> "$W/kernel"
done
sleep 4
ok "nothing was run by 24 odd names" '[ -z "$(verbs)" ] && [ ! -e "$W/pwned" ]'
ok "a well-formed name that is not current is counted, the rest is dropped" 'grep -q "ignored: 1 opened file(s) that are not a current command" "$W/run/log"'
ok "nothing of it is in the log" '! grep -q -e "touch" -e "pwned" -e "aaaaaaaa" -e "$A" -e "$B" -e "$BAD" "$W/run/log"'
ok "page still says running, the same names" 'data | grep -q "on:\"$A\",off:\"$B\",s:\"running\",b:1,p:0,c:\"\",r:\"\""'
opened "$B.htm"
ok "a good command still works afterwards" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null
ok "no settings tool was ever called" '[ ! -e "$W/settings-calls" ]'

CASE="opened before the start"; reset; LOOPS=3 TICK=0 ctl run; B=$(name off)
opened "$B.htm"; LOOPS=3 TICK=0 ctl run
ok "a name from an earlier run is not acted on" '[ -z "$(verbs)" ]'

# ---------------------------------------------------------------- the monitor ends
CASE="monitor ends once"; reset; LOOPS=30 bg; A=$(name on); B=$(name off)
pkill -f "tail -n 0 -f $W/kernel"
ok "started again, said so" 'waitfor "grep -q \"file monitor had ended: started again\" \"$W/run/log\""'
ok "with new names on the page" 'waitfor "[ -n \"\$(name off)\" ] && [ \"\$(name off)\" != \"$B\" ]"'
B2=$(name off); sleep 1.2; opened "$B.htm"; opened "$B2.htm"
ok "the new name works, the old one does not" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
kill $BG 2>/dev/null; wait $BG 2>/dev/null
CASE="monitor keeps ending"; reset; LOOPS=40 bg; touch "$W/mon-broken"; pkill -f "tail -n 0 -f $W/kernel"
ok "gives up after a few tries" 'waitfor "grep -q \"keeps ending: giving up\" \"$W/run/log\""'
wait $BG 2>/dev/null
ok "and is gone, after five tries" '! pgrep -f "$W/ctl/orbi-ctl.sh run" >/dev/null && [ "$(grep -c "started again" "$W/run/log")" = 5 ]'

# ---------------------------------------------------------------- fast-path flag
CASE="flag, stopped"; reset STOPPED; LOOPS=14 TICK=0 ctl run
ok "still 1 after 2 checks (10 loops would be 2)" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 1 ]'
LOOPS=20 TICK=0 ctl run
ok "0 after 4 checks in a row" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 0 ] && grep -q "fast-path flag 1 -> 0" "$W/run/log"'
CASE="flag, running"; reset; echo 0 > "$W/proc/sys/net/ecm/armor_status"; LOOPS=5 TICK=0 ctl run
ok "back to 1 when running with protection" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 1 ] && grep -q "fast-path flag 0 -> 1" "$W/run/log"'
reset; echo 0 > "$W/proc/sys/net/ecm/armor_status"; echo none > "$W/prot"; LOOPS=5 TICK=0 ctl run
ok "left at 0 when protection is not on" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 0 ]'
reset; LOOPS=25 TICK=0 ctl run
ok "running and 1: untouched" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 1 ] && ! grep -q "fast-path" "$W/run/log"'
reset STARTING; LOOPS=25 TICK=0 ctl run
ok "in between states: untouched, page says other" '[ "$(cat "$W/proc/sys/net/ecm/armor_status")" = 1 ] && data | grep -q "s:\"other\""'

# ---------------------------------------------------------------- start / stop / status
CASE="start stop status"; reset; echo "x /www/DashBoard.htm y" >> "$W/mounts"
OUT=$(ctl start)
ok "start reports running" 'echo "$OUT" | grep -q "watcher running" && [ -s "$W/run/pid" ]'
ok "page has the line" 'waitfor "grep -q orbi-ctl-data \"$W/www/DashBoard.htm\""'
A=$(name on); B=$(name off)
S=$(ctl status)
ok "status: watcher, folder, monitor, page" 'echo "$S" | grep -q "watcher:            running" && echo "$S" | grep -q "command folder:     $W/spot, shown to the web server: yes, files in it: 4" && echo "$S" | grep -q "file monitor:       running" && echo "$S" | grep -q "page is mounted:    1"'
ok "status shows no name" '! echo "$S" | grep -q -e "$A" -e "$B"'
ok "status says where the running watcher runs from, and its mode" 'echo "$S" | grep -q "runs from:          $W/ctl (until reboot only)"'
[ "${SHOW:-0}" = 1 ] && echo "$S"
P1=$(cat "$W/run/pid"); OUT=$(ctl start); P2=$(cat "$W/run/pid")
ok "second start replaces the first" '[ "$P1" != "$P2" ] && ! kill -0 "$P1" 2>/dev/null && kill -0 "$P2" 2>/dev/null'
ok "hand-over: the first had ended before the second began" 'waitfor "[ \"\$(grep -c \"watcher started\" \"$W/run/log\")\" = 2 ]" && [ "$(grep -n "watcher ended" "$W/run/log" | head -n 1 | cut -d: -f1)" -lt "$(grep -n "watcher started" "$W/run/log" | tail -n 1 | cut -d: -f1)" ]'
ok "hand-over: one data line with new names, folder shown once, one monitor" '[ "$(grep -c orbi-ctl-data "$W/www/DashBoard.htm")" = 1 ] && [ "$(name on)" != "$A" ] && [ "$(spots)" = 1 ] && [ "$(pgrep -f "tail -n 0 -f $W/kernel" | grep -c .)" = 1 ]'
T0=$(date +%s%N); OUT=$(ctl stop); T1=$(date +%s%N)
ok "stop takes effect at once, not after the pause" '! kill -0 "$P2" 2>/dev/null && [ $(( (T1 - T0) / 1000000 )) -lt 2500 ]'
sleep 0.3
ok "stop ends it and clears the page" 'echo "$OUT" | grep -q "watcher stopped" && ! grep -q orbi-ctl-data "$W/www/DashBoard.htm" && cmp -s "$W/www/DashBoard.htm" "$W/www/stock.htm"'
ok "stop takes the folder away, files and monitor too" '[ "$(spots)" = 0 ] && [ "$(nfiles)" = 0 ] && ! pgrep -f "tail -n 0 -f $W/kernel" >/dev/null'
S=$(ctl status)
ok "status afterwards" 'echo "$S" | grep -q "watcher:            not running" && echo "$S" | grep -q "runs from:          -$" && echo "$S" | grep -q "shown to the web server: no, files in it: 0" && echo "$S" | grep -q "file monitor:       not running"'
OUT=$(ctl stop)
ok "stop twice is harmless" 'echo "$OUT" | grep -q "was not running"'

CASE="replaced watcher"; reset; TICK=30 ctl start >/dev/null; waitfor "grep -q orbi-ctl-data \"$W/www/DashBoard.htm\""; P1=$(cat "$W/run/pid")
echo 999999 > "$W/run/pid"; kill "$P1"; waitfor "! kill -0 $P1 2>/dev/null"
ok "one that the pid file no longer names leaves page and folder as they are" '! kill -0 "$P1" 2>/dev/null && grep -q orbi-ctl-data "$W/www/DashBoard.htm" && [ "$(spots)" = 1 ] && [ "$(nfiles)" = 4 ] && grep -q "watcher ended" "$W/run/log"'
ok "and ended at once although its pause was 30 s" '! pgrep -f "$W/ctl/orbi-ctl.sh run" >/dev/null'

CASE="watcher killed hard"; reset; ctl start >/dev/null; waitfor "grep -q orbi-ctl-data \"$W/www/DashBoard.htm\""; P1=$(cat "$W/run/pid"); B=$(name off)
kill -9 "$P1"; sleep 0.5
opened "$B.htm"; sleep 1.5
ok "its files are still there but nobody acts on them" '[ "$(nfiles)" = 4 ] && [ -z "$(verbs)" ]'
M1=$(cat "$W/run/mon.pid"); ctl start >/dev/null
ok "the next start ends the monitor it left and runs with one of its own" '! kill -0 "$M1" 2>/dev/null && [ "$(cat "$W/run/mon.pid")" != "$M1" ] && [ "$(pgrep -f "tail -n 0 -f $W/kernel" | grep -c .)" = 1 ] && [ "$(spots)" = 1 ] && [ "$(nfiles)" = 4 ]'
B=$(name off); opened "$B.htm"
ok "and that one works" 'waitfor "[ \"\$(verbs)\" = \"stop;\" ]"'
P1=$(cat "$W/run/pid"); kill -9 "$P1"; sleep 0.5
OUT=$(ctl stop)
ok "stop cleans up after it: page, folder, files, monitor" '! grep -q orbi-ctl-data "$W/www/DashBoard.htm" && [ "$(spots)" = 0 ] && [ "$(nfiles)" = 0 ] && waitfor "! pgrep -f \"tail -n 0 -f $W/kernel\" >/dev/null"'
ok "no settings tool was ever called in any of this" '[ ! -e "$W/settings-calls" ]'
ok "the script runs no settings tool and does not use armor.php" '! grep -v "^ *#" "$SRC" | grep -q -E "fnvram|param |nvram|armor\.php"'

echo "$PASS passed, $FAIL failed"
