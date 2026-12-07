#!/usr/bin/env bash
#
# mayhem/build.sh — build sc-im twice from its own src/Makefile, out of tree under mayhem/build/:
#   mayhem/build/afl/sc-im     the fuzz target: the whole program compiled with afl-clang-fast
#                              (AFL edge instrumentation) + $SANITIZER_FLAGS + $DEBUG_FLAGS, LSan off.
#                              Every Mayhemfile runs it headless on one input file (`afl: true`).
#   mayhem/build/afl-zip/sc-im the same fuzz build behind mayhem/zip_input_main.c, for the .xlsx/.ods targets.
#   mayhem/build/oracle/sc-im  the functional-test build with upstream's normal flags (test.sh runs it).
# sc-im is an interactive program, not a library: the file it opens is dispatched by extension in
# readfile() (src/file.c), so the targets are file-input runs of the real binary.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export YACC="bison -y" AFL_QUIET=1
# libxls (static, from the Dockerfile) => the Makefile's pkg-config probe turns on -DXLS.
export PKG_CONFIG_PATH="/opt/toolchains/deps/libxls-1.6.3/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

cd "$SRC"
B="$SRC/mayhem/build"

# Fresh copy of upstream's src/ into a build dir (no stale objects from the in-tree build).
stage() {
  rm -rf "$1" && mkdir -p "$1"
  (cd "$SRC/src" && tar --exclude='*.o' --exclude=sc-im --exclude=gram.c --exclude=y.tab.h \
       --exclude=experres.h --exclude=statres.h -cf - .) | tar -C "$1" -xf -
}

# 1) Oracle build: upstream's normal flags (the Makefile adds -Wall -g), plain clang.
stage "$B/oracle"
env CC="$CC" CFLAGS="$COVERAGE_FLAGS" LDFLAGS="$COVERAGE_FLAGS" make -C "$B/oracle" -j"$MAYHEM_JOBS" sc-im

# 2) Fuzz build: whole program instrumented (AFL edges + ASan/UBSan halting + DWARF 3), LSan off.
stage "$B/afl"
afl-clang-fast $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.c" -o "$B/afl/lsan_off.o.keep"
# Map the build copy back to src/ in the debug info, so backtraces name the files a patch edits.
env CC=afl-clang-fast CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fdebug-prefix-map=$B/afl=$SRC/src" \
    LDFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS $B/afl/lsan_off.o.keep" \
    make -C "$B/afl" -j"$MAYHEM_JOBS" sc-im

# 3) Same fuzz build for the zip-container targets (sc-im-xlsx, sc-im-ods), with upstream's main
#    renamed and mayhem/zip_input_main.c in front of it: that main reads the input file with stdio,
#    then calls sc-im's main with the unchanged argv (see the comment in zip_input_main.c for why).
stage "$B/afl-zip"
cp "$B/afl/lsan_off.o.keep" "$B/afl-zip/lsan_off.o.keep"
afl-clang-fast $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/zip_input_main.c" -o "$B/afl-zip/zip_input_main.o.keep"
env CC=afl-clang-fast CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -Dmain=sc_im_main -fdebug-prefix-map=$B/afl-zip=$SRC/src" \
    LDFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS $B/afl-zip/lsan_off.o.keep $B/afl-zip/zip_input_main.o.keep" \
    make -C "$B/afl-zip" -j"$MAYHEM_JOBS" sc-im

ls -l "$B/afl/sc-im" "$B/afl-zip/sc-im" "$B/oracle/sc-im"
