#!/bin/bash
# compile_all.sh NAME CXX...: does every source of the runtime compile so? One line, and the first errors of each kind.
name=$1; shift; out=$(mktemp -d); R=$PWD/runtime
for f in $R/src/*.cpp $R/src/gc/gc.cpp; do
    o=$out/$(basename $f .cpp).o
    ("$@" -std=c++20 -ffp-contract=off -fno-exceptions -fno-rtti -Werror=unguarded-availability -DSNAKEHEAD_NO_MODULES -O1 -I$R/include -I$R/src -c $f -o $o 2>$o.err || echo $(basename $f) >>$out/failed) &
    while [ $(jobs -r | wc -l) -ge 4 ]; do sleep 0.05; done
done
wait
made=$(ls $out/*.o | wc -l)
if [ -f $out/failed ]; then echo "$name: $((made)) compile, FAILED $(sort $out/failed | tr '\n' ' ')"; cat $out/*.err | grep -E 'error:' | sort | uniq -c | sort -rn | head -8
else echo "$name: all $((made)) compile"; fi
printf '#include <sys/random.h>\nint f(void *p) { return getentropy(p, 8); }\n' > $out/r.c
"$@" -x c -Werror=implicit-function-declaration -Werror=unguarded-availability -c $out/r.c -o $out/r.o 2>$out/r.err && echo "  getentropy: ok" || echo "  getentropy: $(grep -m1 error: $out/r.err | sed 's/.*error: //')"
rm -rf $out
