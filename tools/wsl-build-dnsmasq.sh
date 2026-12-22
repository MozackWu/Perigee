#!/bin/sh
# Cross-compile a current dnsmasq for the Orbi RBE971, statically linked.
# Reuses the musl toolchain fetched by wsl-build-dropbear.sh.
#
# Feature set: DHCP + DHCPv6 + IPv6 + TFTP (dnsmasq defaults) - NO DNSSEC/dbus/
# idn/conntrack/lua/ubus, so there are no external library deps and the static
# link is clean. OpenWrt's dnsmasq init script probes `--version` and only passes
# options the binary actually supports, so a reduced feature set is safe.
#
# RUN INSIDE WSL / Ubuntu:
#     bash tools/wsl-build-dnsmasq.sh
# (prereqs already installed for the dropbear build: build-essential, qemu-user)
#
# Output: build-out/dnsmasq
set -eu

PROJ=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK="$HOME/orbi-build"
TC=arm-linux-musleabihf
CFLAGS_ABI="-mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -Os"
VER=2.91
OUT="$PROJ/build-out"
mkdir -p "$OUT"
cd "$WORK"

echo "== [1/5] toolchain (reused) =="
if [ ! -x "$WORK/${TC}-cross/bin/${TC}-gcc" ]; then
    echo "toolchain missing - run wsl-build-dropbear.sh first"; exit 1
fi
export PATH="$WORK/${TC}-cross/bin:$PATH"
"${TC}-gcc" --version | head -1

echo "== [2/5] dnsmasq source (v$VER) =="
if [ ! -d "dnsmasq-$VER" ]; then
    wget -q "https://thekelleys.org.uk/dnsmasq/dnsmasq-$VER.tar.gz" -O dnsmasq.tgz
    tar xf dnsmasq.tgz && rm -f dnsmasq.tgz
fi
cd "dnsmasq-$VER"

echo "== [3/5] build (static, musl armhf) =="
make clean >/dev/null 2>&1 || true
if ! make CC="${TC}-gcc" CFLAGS="$CFLAGS_ABI" LDFLAGS="-static" \
        -j"$(nproc)" > "$WORK/dnsmasq-make.log" 2>&1; then
    echo "BUILD FAILED - last 30 lines:"; tail -30 "$WORK/dnsmasq-make.log"; exit 1
fi
"${TC}-strip" src/dnsmasq 2>/dev/null || true

echo "== [4/5] stage + verify =="
cp -f src/dnsmasq "$OUT/dnsmasq"
file "$OUT/dnsmasq"
"${TC}-readelf" -d "$OUT/dnsmasq" 2>/dev/null | grep -i NEEDED || echo "no dynamic deps (good, fully static)"

echo "== [5/5] feature check (must show DHCP + DHCPv6 for the router) =="
QEMU=$(command -v qemu-arm-static || command -v qemu-arm || true)
if [ -n "$QEMU" ]; then
    "$QEMU" "$OUT/dnsmasq" --version 2>&1 | head -4
else
    echo "(qemu not installed - can't print compile-time options; ABI check above is enough)"
fi

echo
echo "BUILD_DONE -> $OUT/dnsmasq"
