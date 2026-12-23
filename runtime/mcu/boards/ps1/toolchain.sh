#!/bin/bash
# SPDX-License-Identifier: MIT
# A bare-metal toolchain for the PlayStation's CPU (MIPS I, little endian, software floats) from
# Ubuntu 24.04's source packages: GCC 13 with newlib, and the binutils of its mipsel cross
# compiler. About ten minutes on four cores.
#
#     apt-get install gcc-13-source newlib-source binutils-mipsel-linux-gnu \
#         libgmp-dev libmpfr-dev libmpc-dev flex bison texinfo
#     runtime/mcu/boards/ps1/toolchain.sh PREFIX BUILD_DIR
set -e
prefix=$1 work=$2 target=mipsel-none-elf
if [ -z "$prefix" ] || [ -z "$work" ]; then
    echo "usage: toolchain.sh PREFIX BUILD_DIR" >&2
    exit 2
fi
mkdir -p "$prefix/bin" "$prefix/$target/bin" "$work/newlib" "$work/build"
for tool in as ld ar ranlib nm objcopy objdump strip size readelf; do
    ln -sf "$(command -v mipsel-linux-gnu-$tool)" "$prefix/bin/$target-$tool"
    ln -sf "$(command -v mipsel-linux-gnu-$tool)" "$prefix/$target/bin/$tool"
done
export PATH="$prefix/bin:$PATH"
cd "$work"
tar xf /usr/src/gcc-13/gcc-13.*.tar.xz
tar xf /usr/src/newlib/newlib-*.tar.* -C newlib --strip-components=1
gcc=$(echo gcc-13.*)
ln -sfn "$work/newlib/newlib" "$gcc/newlib"
ln -sfn "$work/newlib/libgloss" "$gcc/libgloss"
cd build
flags="-Os -G0 -ffunction-sections -fdata-sections"
"../$gcc/configure" --target=$target --prefix="$prefix" --enable-languages=c,c++ --with-newlib \
    --with-arch=mips1 --with-tune=r3000 --with-float=soft --disable-multilib --disable-shared \
    --disable-threads --disable-tls --disable-nls --disable-libssp --disable-libquadmath \
    --disable-libgomp --disable-libatomic --disable-libstdcxx-pch --disable-libstdcxx-verbose \
    --disable-bootstrap --enable-newlib-nano-malloc --enable-newlib-nano-formatted-io \
    --enable-newlib-global-atexit --disable-newlib-supplied-syscalls \
    CFLAGS_FOR_TARGET="$flags" CXXFLAGS_FOR_TARGET="$flags"
make -j"$(nproc)" all-gcc all-target-libgcc all-target-newlib all-target-libstdc++-v3
make install-gcc install-target-libgcc install-target-newlib install-target-libstdc++-v3
