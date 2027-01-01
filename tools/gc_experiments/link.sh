#!/bin/bash
# link.sh OBJDIR TREE FLAGS OUT [GC_OBJECT]: the checker linked
cd /tmp/claude-0/s/441704407550/scratchpad
H=$2/runtime/native/hacl
[ -f n/$1/x_hashlib.o ] || clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -w $3 -DSNAKEHEAD_NO_MODULES -I$H -I$H/include -I$H/internal -I$2/runtime/include -I$2/runtime/src -c $2/runtime/native/hashlib.cpp -o n/$1/x_hashlib.o || exit 1
G=${5:-n/$1/rt_gc.o}
clang++ -O2 -fuse-ld=lld -pthread $(ls n/$1/*.o | grep -v "rt_gc") $G n/x/*.o -o $4 -ldl
