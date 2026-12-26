#!/bin/bash
# compile_all.sh NAME CXX...: does every source of the runtime compile so? One line, and the first errors of each kind.
name=$1; shift; out=$(mktemp -d); R=$PWD/runtime
ls $R/src/*.cpp $R/src/gc/gc.cpp | xargs -P4 -I{} sh -c 'o='$out'/$(basename {} .cpp).o; "$@" -std=c++20 -ffp-contract=off -fno-exceptions -fno-rtti -Werror=unguarded-availability -DSNAKEHEAD_NO_MODULES -O1 -I'$R/include' -I'$R/src' -c {} -o $o 2>$o.err || echo $(basename {}) >>'$out/failed sh "$@"
if [ -f $out/failed ]; then echo "$name: FAILED $(sort $out/failed | tr '\n' ' ')"; cat $out/*.err | grep -E 'error:' | sort | uniq -c | sort -rn | head -8
else echo "$name: all compile"; fi
rm -rf $out
