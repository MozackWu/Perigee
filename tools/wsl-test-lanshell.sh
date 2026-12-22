#!/usr/bin/env bash
# wsl-test-lanshell.sh - host-side tests for overlay-ssh/usr/sbin/orbi-lanshell.
#
# Part 1 runs the supervisor under dash (strict POSIX, like busybox ash) with
#        stub ip/dropbear/dropbearkey commands and checks its decisions.
# Part 2 (only if qemu-arm is installed) runs the STOCK dropbear binary with the
#        exact options the supervisor uses and checks it listens and answers.
#
# No sudo, no network beyond 127.0.0.1, nothing outside /tmp is written.
#     cd <this repository> && bash tools/wsl-test-lanshell.sh
set -uo pipefail

PROJ="${1:-$(pwd)}"
SRC="$PROJ/overlay-ssh/usr/sbin/orbi-lanshell"
STOCK="$PROJ/extract-v12/fit/rootfs-d0cc9af1ee8bbbad8c504da6fe9d49440e25a63b"
T=/tmp/orbi-lanshell-test
fail=0
ok()  { echo "   PASS  $1"; }
bad() { echo "   FAIL  $1"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

rm -rf "$T"; mkdir -p "$T/bin" "$T/run" "$T/keys"
SH=$(command -v dash || command -v sh)

echo "== part 1: supervisor logic under $SH (stubs) =="
sed -e "s#/usr/sbin/dropbear#$T/bin/dropbear#g" \
    -e "s#/usr/bin/dropbearkey#$T/bin/dropbearkey#g" \
    -e "s#/var/run/#$T/run/#g" \
    -e "s#/etc/dropbear/#$T/keys/#g" \
    -e "s#/tmp/orbi-lanshell_host_key#$T/ramkey#g" \
    -e "s#^INTERVAL=15#INTERVAL=1#" "$SRC" > "$T/sup.sh"

cat > "$T/bin/ip" <<EOF
#!/bin/sh
[ -s "$T/ipstate" ] && echo "    inet \$(cat "$T/ipstate")/24 brd 10.0.0.255 scope global br-lan"
exit 0
EOF
cat > "$T/bin/dropbear" <<EOF
#!/bin/sh
echo "\$*" >> "$T/calls"
pidfile=""
while [ \$# -gt 0 ]; do
    [ "\$1" = "-P" ] && pidfile="\$2"
    shift
done
sleep 1000 &
echo \$! > "\$pidfile"
exit 0
EOF
cat > "$T/bin/dropbearkey" <<EOF
#!/bin/sh
# like the real one: refuses to overwrite, fails when the directory is read-only
f=""
while [ \$# -gt 0 ]; do [ "\$1" = "-f" ] && f="\$2"; shift; done
[ -e "\$f" ] && exit 1
( echo HOSTKEY > "\$f" ) 2>/dev/null || exit 1
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod +x "$T/bin/"*

: > "$T/keys/dropbear_ed25519_host_key"      # stock ships this file empty
: > "$T/calls"; : > "$T/ipstate"
PATH="$T/bin:$PATH" "$SH" "$T/sup.sh" & SUP=$!
sleep 3
check "no LAN address yet -> server not started" '[ ! -s "$T/calls" ]'

echo 192.168.1.1 > "$T/ipstate"; sleep 3
check "address appears -> one start, bound to it on both ports" \
      '[ "$(wc -l < "$T/calls")" = 1 ] && grep -q -- "-p 192.168.1.1:2222 -p 192.168.1.1:22022" "$T/calls"'
check "key-only flag and host key passed" 'grep -q -- "^-s -r $T/keys/dropbear_ed25519_host_key -P $T/run/orbi-lanshell.pid" "$T/calls"'
check "empty stock host key replaced by a generated one" '[ -s "$T/keys/dropbear_ed25519_host_key" ]'
sleep 3
check "steady state -> no extra starts" '[ "$(wc -l < "$T/calls")" = 1 ]'

P1=$(cat "$T/run/orbi-lanshell.pid")
echo 10.0.0.1 > "$T/ipstate"; sleep 3
check "address changes -> old server stopped" '[ ! -d "/proc/$P1" ]'
check "address changes -> restarted on the new address" \
      '[ "$(wc -l < "$T/calls")" = 2 ] && tail -n 1 "$T/calls" | grep -q -- "-p 10.0.0.1:2222 -p 10.0.0.1:22022"'

kill "$(cat "$T/run/orbi-lanshell.pid")"; sleep 3
check "server dies -> restarted" '[ "$(wc -l < "$T/calls")" = 3 ]'

PATH="$T/bin:$PATH" "$SH" "$T/sup.sh" & SUP2=$!
sleep 2
check "second supervisor exits at once (single instance)" '[ ! -d "/proc/$SUP2" ]'
check "first supervisor still running" '[ -d "/proc/$SUP" ]'

kill "$SUP" 2>/dev/null; kill "$(cat "$T/run/orbi-lanshell.pid")" 2>/dev/null
rm -f "$T/run/"*; : > "$T/calls"
rm -f "$T/keys/dropbear_ed25519_host_key"; chmod 555 "$T/keys"
PATH="$T/bin:$PATH" "$SH" "$T/sup.sh" & SUP=$!
sleep 3
check "read-only key directory -> falls back to a key in RAM" '[ -s "$T/ramkey" ] && grep -q -- "-r $T/ramkey" "$T/calls"'
kill "$SUP" 2>/dev/null; kill "$(cat "$T/run/orbi-lanshell.pid" 2>/dev/null)" 2>/dev/null
chmod 755 "$T/keys"
pkill -f "sleep 1000" 2>/dev/null

echo "== part 2: stock dropbear binary under qemu-arm =="
Q=$(command -v qemu-arm || command -v qemu-arm-static || true)
if [ -z "$Q" ]; then
    echo "   SKIP  qemu-arm not installed"
else
    R="$T/rootfs"
    ( umask 000; unsquashfs -n -d "$R" "$STOCK" >/dev/null 2>&1 ) || true
    DB="$R/usr/sbin/dropbear"
    echo "   version: $("$Q" -L "$R" "$DB" -V 2>&1 | head -n 1)"
    "$Q" -0 dropbearkey -L "$R" "$DB" -t ed25519 -f "$T/hk" >/dev/null 2>&1
    check "stock dropbearkey generates an ed25519 host key" '[ -s "$T/hk" ]'
    "$Q" -L "$R" "$DB" -F -E -s -r "$T/hk" -P "$T/db.pid" -p 127.0.0.1:2222 -p 127.0.0.1:22022 > "$T/db.log" 2>&1 &
    QP=$!
    sleep 3
    check "stock dropbear accepts the supervisor's options and keeps running" '[ -d "/proc/$QP" ]'
    for port in 2222 22022; do
        banner=$( (exec 3<>/dev/tcp/127.0.0.1/$port && head -c 20 <&3) 2>/dev/null | tr -d '\r\n')
        check "port $port answers with an SSH banner ($banner)" 'case "$banner" in SSH-2.0-dropbear*) true;; *) false;; esac'
    done
    if command -v ssh >/dev/null; then
        out=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                  -o PreferredAuthentications=password -o PubkeyAuthentication=no \
                  -p 2222 root@127.0.0.1 true 2>&1 | tail -n 1)
        check "password login is refused ($out)" 'echo "$out" | grep -q -i "permission denied (publickey)"'
    fi
    kill "$QP" 2>/dev/null
    sed -n '1,6p' "$T/db.log" | sed 's/^/   log: /'
fi

rm -rf "$T"
[ "$fail" = 0 ] && echo "== ALL TESTS PASSED ==" || echo "== SOME TESTS FAILED =="
exit "$fail"
