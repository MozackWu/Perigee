#!/bin/sh
# orbi-ctl v4 - the router side of the Armor switch on the admin home page.
#
#   sh orbi-ctl.sh start     run the watcher in the background
#   sh orbi-ctl.sh stop      end it and take the switch off the page
#   sh orbi-ctl.sh status    read-only: is it running, what it did last
#
# It opens no port, adds no program to the web server and changes no setting.
# A click travels through parts the firmware already has:
#
#   1. This program keeps two small files in RAM, one for "on" and one for
#      "off". Their names are random (32 hex characters each, from
#      /dev/urandom) and each name is used once: after a command both are
#      replaced. The folder that holds them is shown to the stock web server
#      at /www/luci-static, a folder of two leftover files that nothing on
#      this firmware uses (it is only taken when it still looks like that).
#   2. The two names are written into the RAM copy of the admin home page,
#      which the web server only hands out after the stock login.
#   3. The switch on that page asks the web server for the file of the wanted
#      command, as for any picture or page. "inotifywait" (part of the
#      firmware) tells this program which file was opened. A name that is not
#      one of the two current ones cannot be opened: there is no such file.
#
# So a command needs a name that only a logged-in page can read, a guess has
# to hit 128 random bits, and a name seen once is of no use afterwards.
# Nothing sent by a browser is ever run, printed or passed on: the name of an
# opened file is compared with two values and nothing more. The only commands
# this program can start are the two fixed lines in handle() below. Run from
# /tmp it stops and starts Armor until the next reboot; run from /etc/orbi-skin
# (installed) "off" also keeps Armor off across reboots.
#
# v1-v3 tried to pass the command through the firmware's "armor.php". That
# entry keeps only "1" or "0" whatever it is sent, so no command ever arrived;
# it is no longer used, and no settings tool is called at all.
#
# While Armor is stopped this program also keeps the acceleration engine's
# Armor flag at 0, and puts it back to 1 when Armor runs with protection on
# (see orbi-armor.sh).
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands first
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
SELF=$HERE/$(basename "$0")
RUN=${ORBI_CTL_RUN:-/tmp/orbi-ctl}
PAGE=${ORBI_CTL_PAGE:-/tmp/orbi-skin-run/DashBoard.htm}
ARMOR=${ORBI_CTL_ARMOR:-$HERE/orbi-armor.sh}
FLAG=${ORBI_TEST_PROC:-/proc}/sys/net/ecm/armor_status
TICK=${ORBI_CTL_TICK:-3}
LOOPS=${ORBI_CTL_LOOPS:-0}
MOUNTS=${ORBI_CTL_MOUNTS:-/proc/mounts}
# where the web server sees the two files, and the same folder as the firmware ships it
SPOT=${ORBI_CTL_SPOT:-/www/luci-static}
ROMSPOT=${ORBI_CTL_ROMSPOT:-/rom/www/luci-static}
TRIG=$RUN/www
SVC=armor-bd
MARK='id="orbi-ctl-data"'
if [ -n "${ORBI_CTL_PERSIST:-}" ]; then PERSIST=$ORBI_CTL_PERSIST
elif [ "$HERE" = /etc/orbi-skin ]; then PERSIST=1
else PERSIST=0; fi

log() {
    echo "$(date '+%m-%d %H:%M:%S') $*" >> "$RUN/log"
    if [ "$(wc -c < "$RUN/log" 2>/dev/null || echo 0)" -gt 65536 ]; then
        tail -n 200 "$RUN/log" > "$RUN/log.new" && cat "$RUN/log.new" > "$RUN/log"
        rm -f "$RUN/log.new"
    fi
}

running_pid() {
    p=$(cat "$RUN/pid" 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    { tr '\0' ' ' < "/proc/$p/cmdline"; } 2>/dev/null | grep -q 'orbi-ctl.sh run' || return 1
    echo "$p"
}

# end the watcher named in the pid file and wait until it is really gone, so a
# new one never runs beside it
end_watcher() {
    p=$(running_pid) || return 1
    kill "$p" 2>/dev/null
    n=0
    while [ -d "/proc/$p" ] && [ "$n" -lt 10 ]; do sleep 1; n=$((n + 1)); done
    return 0
}

# true for the watcher that the pid file names
registered() { [ "$(cat "$RUN/pid" 2>/dev/null)" = "$$" ]; }

# ---- the folder with the two files -------------------------------------------

# Why the folder cannot be used, or nothing when it can: it has to be there,
# has to be the leftover this firmware ships (one entry, "resources"), and the
# file monitor has to exist.
spot_problem() {
    [ -d "$SPOT" ] || { echo "$SPOT is not on this firmware"; return 0; }
    [ "$(ls -A "$ROMSPOT" 2>/dev/null)" = resources ] || { echo "$SPOT is not the unused leftover folder any more"; return 0; }
    command -v inotifywait >/dev/null 2>&1 || { echo "this firmware has no inotifywait"; return 0; }
    return 1
}

spot_on() { grep -q " $SPOT " "$MOUNTS" 2>/dev/null; }

spot_off() {
    n=0
    while spot_on && [ "$n" -lt 5 ]; do
        umount "$SPOT" 2>/dev/null || umount -l "$SPOT" 2>/dev/null || break
        n=$((n + 1))
    done
    ! spot_on
}

clear_files() {
    rm -f "${TRIG:?}"/*.htm "${TRIG:?}"/*.gif "${RUN:?}/new" 2>/dev/null
    return 0
}

rand32() { head -c 4096 /dev/urandom 2>/dev/null | tr -dc 'a-f0-9' | head -c 32; }

# Two new names, the old files gone. Each file is written next to the folder
# and moved in, so the monitor never sees this program open one. Two endings
# per name, because it is not known which kind this web server hands out from
# a folder of its own choosing; either one opened counts.
new_names() {
    a=$(rand32); b=$(rand32)
    N_ON=""; N_OFF=""
    clear_files
    case "$a$b" in *[!a-f0-9]*) return 1 ;; esac
    [ "${#a}" = 32 ] && [ "${#b}" = 32 ] && [ "$a" != "$b" ] || return 1
    for n in "$a" "$b"; do
        for e in htm gif; do
            echo "orbi-ctl ok" > "$RUN/new" && mv "$RUN/new" "$TRIG/$n.$e" || { clear_files; return 1; }
        done
    done
    N_ON=$a; N_OFF=$b
}

# The monitor writes the name of every file opened in the folder to "events",
# each followed by "/" - a character no file name can hold, so the names can be
# told apart whether or not the monitor also ends its lines.
MON=""
mon_alive() { [ -n "$MON" ] && kill -0 "$MON" 2>/dev/null; }
mon_stop() {
    if [ -n "$MON" ]; then
        kill "$MON" 2>/dev/null
        [ "$(cat "$RUN/mon.pid" 2>/dev/null)" = "$MON" ] && rm -f "$RUN/mon.pid"
    fi
    MON=""
}
# a monitor left behind by a watcher that was killed hard
mon_end_old() {
    p=$(cat "$RUN/mon.pid" 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 0 ;; esac
    { tr '\0' ' ' < "/proc/$p/cmdline"; } 2>/dev/null | grep -q inotifywait && kill "$p" 2>/dev/null
    rm -f "$RUN/mon.pid"
    return 0
}
mon_start() {
    mon_stop
    : > "$RUN/events"
    SEEN=0
    inotifywait -m -q -e open --format '%f/' "$TRIG" >> "$RUN/events" 2>/dev/null &
    MON=$!
    echo "$MON" > "$RUN/mon.pid"
}

# One try of the whole way before the switch is offered: a file of the folder
# is read through the place the web server uses, and the monitor has to report
# it. The file has a name of its own and is gone afterwards.
self_check() {
    p=$(rand32)
    [ "${#p}" = 32 ] || return 1
    echo "orbi-ctl ok" > "$RUN/new" && mv "$RUN/new" "$TRIG/$p.htm" || return 1
    # read again each round: at boot the monitor may need a moment before it watches
    n=0; seen=1
    while [ "$n" -lt 8 ]; do
        cat "$SPOT/$p.htm" > /dev/null 2>&1
        sleep 1
        if grep -q "$p.htm/" "$RUN/events" 2>/dev/null; then seen=0; break; fi
        n=$((n + 1))
    done
    rm -f "${TRIG:?}/$p.htm"
    SEEN=$(wc -c < "$RUN/events" 2>/dev/null | tr -dc '0-9')
    [ -n "$SEEN" ] || SEEN=0
    return "$seen"
}

# The well-formed names among what the monitor has written since the last look.
fresh() {
    NEW=""
    sz=$(wc -c < "$RUN/events" 2>/dev/null | tr -dc '0-9')
    [ -n "$sz" ] && [ "$sz" -gt "$SEEN" ] || return 1
    NEW=$(tail -c "+$((SEEN + 1))" "$RUN/events" 2>/dev/null | head -c "$((sz - SEEN))" | tr '/' '\n' | grep -xE '[0-9a-f]{32}\.(htm|gif)' | cut -c1-32)
    SEEN=$sz
}

# HIT is "on" or "off" when one of the two current files was opened, USED its
# name. Anything else in the list - an old name, the folder itself - matches
# nothing. A click opens one name. When both were opened within a moment,
# something on the router is reading the whole folder (a search, a copy); that
# must not act as a command, so both names are replaced unused.
check_events() {
    HIT=""; USED=""
    fresh || return 1
    [ -n "$N_ON" ] && [ -n "$N_OFF" ] || return 1
    all=$NEW
    case " $(echo $all) " in
        *" $N_ON "*|*" $N_OFF "*) sleep 1; fresh && all="$all $NEW" ;;
    esac
    on=0; off=0; other=0
    for n in $all; do
        if [ "$n" = "$N_ON" ]; then on=1
        elif [ "$n" = "$N_OFF" ]; then off=1
        else other=$((other + 1)); fi
    done
    [ "$other" = 0 ] || log "ignored: $other opened file(s) that are not a current command"
    # the list is short; start a fresh one before it gets long
    if [ "${sz:-0}" -gt 16384 ]; then mon_start; fi
    if [ "$on$off" = 11 ]; then
        log "ignored: both command files were opened together (something read the whole folder, not a click); new names made"
        new_names
        return 1
    fi
    if [ "$on" = 1 ]; then HIT=on; USED=$N_ON; fi
    if [ "$off" = 1 ]; then HIT=off; USED=$N_OFF; fi
    [ -n "$HIT" ]
}

# ---- the page and the state ----------------------------------------------------

refresh() {
    CS=$(lxc-info -n "$SVC" -s 2>/dev/null | awk '{ print $2; exit }')
    case "$CS" in RUNNING) STATE=running ;; STOPPED) STATE=stopped ;; *) STATE=other ;; esac
}

refresh_boot() {
    case "$(monit_gen.lua is_enabled "$SVC" 2>/dev/null | grep -oE 'not enabled|enabled' | head -n 1)" in
        enabled) BOOT=1 ;;
        'not enabled') BOOT=0 ;;
        *) BOOT=1 ;;
    esac
}

# the one line the page reads; rewritten in place so the bind mount stays valid
publish() {
    [ -f "$PAGE" ] || return 0
    line="<script $MARK>window.orbiCtl={v:2,on:\"$N_ON\",off:\"$N_OFF\",s:\"$1\",b:$BOOT,p:$PERSIST,c:\"$LASTC\",r:\"$LASTR\"};</script>"
    grep -v "$MARK" "$PAGE" > "$RUN/page.new" 2>/dev/null
    [ -s "$RUN/page.new" ] || { rm -f "$RUN/page.new"; return 0; }
    echo "$line" >> "$RUN/page.new"
    cat "$RUN/page.new" > "$PAGE"
    rm -f "$RUN/page.new"
    SHOWN="$1 $BOOT $LASTC $LASTR $N_ON"
}

unpublish() {
    [ -f "$PAGE" ] && grep -q "$MARK" "$PAGE" || return 0
    grep -v "$MARK" "$PAGE" > "$RUN/page.new" 2>/dev/null
    [ -s "$RUN/page.new" ] && cat "$RUN/page.new" > "$PAGE"
    rm -f "$RUN/page.new"
}

# Armor stopped for a minute and the flag still 1: write 0. Armor running with
# protection on and the flag 0: back to 1, the value stock sets.
fix_flag() {
    f=$(cat "$FLAG" 2>/dev/null) || return 0
    if [ "$CS" = STOPPED ] && [ "$f" = 1 ]; then
        STABLE=$((STABLE + 1))
        [ "$STABLE" -ge 4 ] || return 0
        echo 0 > "$FLAG" 2>/dev/null
        log "fast-path flag 1 -> 0 (Armor has been stopped for a minute)"
    elif [ "$CS" = RUNNING ]; then
        STABLE=0
        if [ "$f" = 0 ] && [ "$(d2 -s armorstatus.protectionStatus 2>/dev/null | head -n 1)" = true ]; then
            echo 1 > "$FLAG" 2>/dev/null
            log "fast-path flag 0 -> 1 (Armor is running with protection on)"
        fi
    else
        STABLE=0
    fi
}

# $1 is "on" or "off" and nothing else (set in check_events), $2 the name used
handle() {
    cmd=$1
    case "$cmd" in on|off) ;; *) return 0 ;; esac
    if [ "$cmd" = off ]; then
        busy=stopping; verb=stop; [ "$PERSIST" = 1 ] && verb=disable
    else
        busy=starting; verb=start; [ "$PERSIST" = 1 ] && verb=enable
    fi
    LASTC=$2; LASTR=""
    # both names are spent now, whatever happens next
    new_names || log "   could not make new names: the switch stays off the page until the next start"
    publish "$busy"
    log "command accepted: $cmd -> orbi-armor.sh $verb"
    if [ -f "$ARMOR" ]; then
        sh "$ARMOR" "$verb" > "$RUN/armor.out" 2>&1
        grep -E '^(RESULT|PROBLEM):' "$RUN/armor.out" | cut -c1-200 | while read -r l; do log "   $l"; done
    else
        log "   orbi-armor.sh is missing next to this script: nothing was run"
    fi
    refresh; refresh_boot; STABLE=0
    LASTR=fail
    [ "$cmd" = off ] && [ "$STATE" = stopped ] && LASTR=ok
    [ "$cmd" = on ] && [ "$STATE" = running ] && LASTR=ok
    log "   now: container ${CS:-unknown}, starts at boot: $BOOT, result: $LASTR"
    publish "$STATE"
}

# the end of a watcher: one that has been replaced leaves page and folder to its successor
leave() {
    [ -z "$SLP" ] || kill "$SLP" 2>/dev/null
    mon_stop
    if registered; then
        unpublish
        spot_off
        clear_files
        rm -f "$RUN/ready"
    fi
    log "watcher ended"
}

run() {
    trap '' HUP
    # the pause runs in the background so that a stop takes effect at once
    SLP=""; N_ON=""; N_OFF=""; SEEN=0
    rm -f "$RUN/ready"
    trap 'leave; exit 0' TERM INT
    why=$(spot_problem) && { log "not starting: $why"; exit 1; }
    mkdir -p "$TRIG" && chmod 711 "$TRIG" || { log "not starting: cannot make $TRIG"; exit 1; }
    mon_end_old
    spot_off || { log "not starting: $SPOT is in use and could not be freed"; exit 1; }
    new_names || { log "not starting: could not make the random names"; exit 1; }
    mount -o bind "$TRIG" "$SPOT" 2>/dev/null
    spot_on || { log "not starting: the folder could not be shown at $SPOT"; clear_files; exit 1; }
    mon_start
    sleep 1
    mon_alive || { log "not starting: the file monitor did not stay up"; mon_stop; spot_off; clear_files; exit 1; }
    self_check || { log "not starting: a file read at $SPOT was not reported by the file monitor"; mon_stop; spot_off; clear_files; exit 1; }
    log "self-check passed: a file read at $SPOT is reported"
    LASTC=""; LASTR=""; STABLE=0; SHOWN=""; BOOT=1; DIED=0
    refresh; refresh_boot
    log "watcher started (mode: $([ "$PERSIST" = 1 ] && echo 'off also disables at boot' || echo 'until reboot only'); container: ${CS:-unknown})"
    publish "$STATE"
    echo "$HERE ($([ "$PERSIST" = 1 ] && echo 'off also disables at boot' || echo 'until reboot only'))" > "$RUN/ready"
    i=0
    while :; do
        if ! mon_alive; then
            DIED=$((DIED + 1))
            if [ "$DIED" -gt 5 ]; then log "the file monitor keeps ending: giving up"; leave; exit 1; fi
            log "the file monitor had ended: started again, with new names"
            new_names; mon_start
        fi
        if check_events; then handle "$HIT" "$USED"; fi
        i=$((i + 1))
        if [ $((i % 5)) = 0 ]; then
            refresh
            [ $((i % 100)) = 0 ] && refresh_boot
            fix_flag
        fi
        if [ "$SHOWN" != "$STATE $BOOT $LASTC $LASTR $N_ON" ] || ! grep -q "$MARK" "$PAGE" 2>/dev/null; then
            publish "$STATE"
        fi
        [ "$LOOPS" != 0 ] && [ "$i" -ge "$LOOPS" ] && break
        sleep "$TICK" &
        SLP=$!
        wait "$SLP"
        SLP=""
    done
    # only reached in the local test (a set number of rounds)
    mon_stop
}

case "${1:-status}" in
    run)
        mkdir -p "$RUN" && chmod 700 "$RUN" || exit 1
        run
        ;;
    start)
        mkdir -p "$RUN" && chmod 700 "$RUN" || { echo "cannot create $RUN"; exit 1; }
        end_watcher
        if why=$(spot_problem); then
            echo "orbi-ctl: the switch is not started: $why"
            exit 1
        fi
        rm -f "$RUN/ready"
        sh "$SELF" run </dev/null >/dev/null 2>&1 &
        echo $! > "$RUN/pid"
        # it tries the whole way once before it offers the switch: wait for the outcome
        sleep 1
        n=0
        while [ "$n" -lt 20 ] && [ ! -e "$RUN/ready" ] && running_pid >/dev/null; do sleep 1; n=$((n + 1)); done
        if [ -e "$RUN/ready" ] && running_pid >/dev/null; then
            echo "orbi-ctl: watcher running"
        else
            echo "orbi-ctl: the switch was NOT started: $(tail -n 1 "$RUN/log" 2>/dev/null | cut -c16-)"
            echo "          details: sh $SELF status"
        fi
        ;;
    stop)
        if end_watcher; then
            echo "orbi-ctl: watcher stopped"
        else
            echo "orbi-ctl: watcher was not running"
        fi
        mkdir -p "$RUN" 2>/dev/null
        # whatever a watcher that was killed hard may have left behind
        mon_end_old
        unpublish
        spot_off
        clear_files
        rm -f "$RUN/pid" "$RUN/mon.pid" "$RUN/ready"
        ;;
    status)
        echo "==== orbi-ctl v4 status ===="
        if p=$(running_pid); then echo "   watcher:            running"; else p=""; echo "   watcher:            not running"; fi
        if [ -n "$p" ] && [ -s "$RUN/ready" ]; then echo "   runs from:          $(head -n 1 "$RUN/ready" | cut -c1-120)"
        elif [ -n "$p" ]; then echo "   runs from:          (still starting)"
        else echo "   runs from:          -"; fi
        if why=$(spot_problem); then echo "   command folder:     NOT usable: $why"
        else echo "   command folder:     $SPOT, shown to the web server: $(spot_on && echo yes || echo no), files in it: $(ls "$TRIG" 2>/dev/null | grep -c .)"; fi
        m=$(cat "$RUN/mon.pid" 2>/dev/null)
        case "$m" in ''|*[!0-9]*) m="" ;; esac
        if [ -n "$m" ] && { tr '\0' ' ' < "/proc/$m/cmdline"; } 2>/dev/null | grep -q inotifywait; then echo "   file monitor:       running"; else echo "   file monitor:       not running"; fi
        echo "   page copy in RAM:   $([ -f "$PAGE" ] && echo present || echo missing), switch data on it: $(grep -c "$MARK" "$PAGE" 2>/dev/null || echo 0)"
        echo "   page is mounted:    $(grep -c ' /www/DashBoard.htm ' "$MOUNTS" 2>/dev/null || echo 0)"
        refresh
        echo "   Armor container:    ${CS:-unknown}"
        echo "   fast-path flag:     $(cat "$FLAG" 2>/dev/null || echo none)"
        echo "-- last lines of the log"
        tail -n 25 "$RUN/log" 2>/dev/null | sed 's/^/   /'
        echo "==== DONE ===="
        ;;
    *)
        echo "usage: sh $0 start|stop|status"
        ;;
esac
