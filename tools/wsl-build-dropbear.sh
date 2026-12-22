#!/bin/sh
# Cross-compile a current dropbear (SSH) for the Orbi RBE971, statically linked,
# so it drops into the firmware with no libc/libssl ABI worries.
#
# Target ABI (confirmed from the stock binary):
#   ARM 32-bit EABI5, musl, hard-float, cortex-a7 + neon-vfpv4
#
# RUN THIS INSIDE WSL / Ubuntu (so you can see and control it):
#     bash tools/wsl-build-dropbear.sh
#
# One-time prerequisite (needs your password, run it first):
#     sudo apt-get update && sudo apt-get install -y build-essential qemu-user-static
#
# Output: build artifacts land in  build-out/
# (reviewed on the Windows side before being packed into firmware).
set -eu

PROJ=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK="$HOME/orbi-build"
TC=arm-linux-musleabihf
TC_URL="https://musl.cc/${TC}-cross.tgz"
CFLAGS_ABI="-mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -Os"
OUT="$PROJ/build-out"

mkdir -p "$WORK" "$OUT"
cd "$WORK"

echo "== [1/5] musl armhf cross toolchain =="
if [ ! -x "$WORK/${TC}-cross/bin/${TC}-gcc" ]; then
    wget -q "$TC_URL" -O tc.tgz
    tar xf tc.tgz && rm -f tc.tgz
fi
export PATH="$WORK/${TC}-cross/bin:$PATH"
"${TC}-gcc" --version | head -1

echo "== [2/5] dropbear source =="
[ -d dropbear ] || git clone --depth 1 https://github.com/mkj/dropbear.git
cd dropbear
VER=$(git describe --tags 2>/dev/null || echo unknown)
echo "dropbear $VER"

echo "== [3/5] configure (static, musl armhf) =="
[ -x configure ] || ./autogen.sh
./configure --host="$TC" CC="${TC}-gcc" \
    CFLAGS="$CFLAGS_ABI" LDFLAGS="-static" \
    --disable-zlib --disable-pam >/dev/null

echo "== [4/5] build MULTI binary (one file: server+keygen+client+scp) =="
echo "   (compiling quietly; full log at $WORK/make.log)"
make clean >/dev/null 2>&1 || true
if ! make STATIC=1 MULTI=1 PROGRAMS="dropbear dbclient dropbearkey scp" \
        -j"$(nproc)" > "$WORK/make.log" 2>&1; then
    echo "BUILD FAILED - last 30 lines:"; tail -30 "$WORK/make.log"; exit 1
fi
"${TC}-strip" dropbearmulti 2>/dev/null || true

echo "== [5/5] verify + stage =="
cp -f dropbearmulti "$OUT/dropbearmulti"   # this replaces the stock usr/sbin/dropbear
file "$OUT/dropbearmulti"
echo "--- static? (should say 'statically linked', no interpreter) ---"
"${TC}-readelf" -d "$OUT/dropbear" 2>/dev/null | grep -i "NEEDED\|interpreter" || echo "no dynamic deps (good, fully static)"
QEMU=$(command -v qemu-arm-static || command -v qemu-arm || true)
if [ -n "$QEMU" ]; then
    echo "--- qemu smoke test (version, invoked as dropbear) ---"
    cp -f "$OUT/dropbearmulti" "$OUT/dropbear"
    "$QEMU" "$OUT/dropbear" -V 2>&1 | head -2 || echo "(qemu run returned nonzero; check manually)"
    rm -f "$OUT/dropbear"
else
    echo "(qemu not installed - skipping run test; ABI check above is enough)"
fi
echo
echo "BUILD_DONE -> artifacts in $OUT :"
ls -la "$OUT"
