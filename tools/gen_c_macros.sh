#!/bin/bash
# SPDX-License-Identifier: MIT
# Writes compiler/ocaml/src/semantic/c_macros.ml and its port compiler/python/semantic/c_macros.py: the names of the preprocessor macros a
# program's C++ would meet.
# Every identifier of the generated code that is one of them is escaped (Names.cpp), so a
# Python `M_PI`, `EINVAL` or `DBL_MAX` builds. The list is the union of the macros defined once the
# runtime's own headers and the C and C++ system headers it includes are preprocessed
#
#   - on Linux (glibc, libstdc++): clang -dM -E -x c++ -std=c++20;
#   - against the MSVC CRT and the Windows SDK, as the runtime includes them (WIN32_LEAN_AND_MEAN,
#     NOMINMAX): clang --target=x86_64-pc-windows-msvc, when the MSVC and Windows SDK headers are
#     found (MSVC_INCLUDE, UCRT_INCLUDE, UM_INCLUDE, SHARED_INCLUDE name them; the defaults are a
#     Visual Studio 2022 Community and the Windows Kits on C:, seen from WSL). Without them the
#     Windows names would be missing: the script says so and stops, unless WITHOUT_WINDOWS=1.
#
#   - against Emscripten's libc (musl's headers, WebAssembly), when EMXX names its em++ (or em++
#     is on the PATH): its <math.h> defines HUGE, which glibc's does not; without it the script
#     says so and stops, unless WITHOUT_EMSCRIPTEN=1;
#   - KEEP=1 adds the names the file already has, for a run where one of these is not available
#     (WITHOUT_WINDOWS=1 KEEP=1 keeps the Windows names of the last full run).
#
#   - MACOS, by hand: the names of functions that only the macOS SDK has as macros in what every C++ source reads (sys/_endian.h).
#
# Not covered: the rest of the macOS SDK's headers (not available where this is run): a name only they define
# (TARGET_OS_*, ...) is not escaped there.
#
#     tools/gen_c_macros.sh [CLANG]        (from snakehead/, rewrites both files)
#     tools/gen_c_macros.sh --port         (only compiler/python/semantic/c_macros.py, of the names c_macros.ml has)
MACOS="htonl htonll htons ntohl ntohll ntohs"
set -e
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf $tmp' EXIT

known() { sed -n 's/^  "\(.*\)";$/\1/p' compiler/ocaml/src/semantic/c_macros.ml; }
port() {   # as many names on a line as fit
  {
    echo "# SPDX-License-Identifier: MIT"
    echo '"""The preprocessor macros the generated C++ meets (compiler/ocaml/src/semantic/c_macros.ml), many names in each string: written by'
    echo 'tools/gen_c_macros.sh; do not edit. names.cpp escapes a Python name found here."""'
    echo
    echo "NAMES = ["
    { known | tr '\n' ' '; echo; } | fold -s -w 120 | sed 's/ *$//; s/.*/    "&",/'
    echo "]"
  } > compiler/python/semantic/c_macros.py
}
if [ "$1" = --port ]; then port; exit; fi
CC=${1:-clang}

STD="cstdint cstdlib cstdio cstring cmath cfloat climits cerrno cctype cwchar cwctype clocale
     csignal csetjmp cstdarg cstddef ctime cassert cinttypes cfenv string vector algorithm utility
     tuple variant string_view limits atomic thread mutex condition_variable chrono memory map
     unordered_map unordered_set optional array iterator charconv bit new type_traits
     initializer_list compare functional random math.h float.h limits.h errno.h stdint.h inttypes.h
     signal.h setjmp.h stdio.h stdlib.h string.h wchar.h ctype.h assert.h stdarg.h stddef.h
     stdbool.h fenv.h time.h locale.h malloc.h"
POSIX="dlfcn.h unistd.h execinfo.h unwind.h fcntl.h sys/types.h sys/stat.h sys/time.h sys/mman.h
       sys/resource.h sys/select.h sys/socket.h sys/wait.h netinet/in.h arpa/inet.h pthread.h
       sched.h poll.h dirent.h termios.h langinfo.h"
WIN="windows.h dbghelp.h intrin.h io.h process.h direct.h"

# the source to preprocess: each header if present, then the runtime's own
unit() {   # $1 = headers, $2 = file
  {
    for h in $1; do echo "#if __has_include(<$h>)"; echo "#include <$h>"; echo "#endif"; done
    for h in runtime/include/snakehead/*.hpp; do echo "#include \"$PWD/$h\""; done
  } > "$2"
}
# the names of the macros of a preprocessed unit, object-like and function-like
# (not the reserved forms, "__" and an underscore and a capital, which Names.cpp escapes anyway)
names() { sed -n 's/^#define \([A-Za-z_][A-Za-z0-9_]*\).*/\1/p' | grep -v -e '^__' -e '^_[A-Z]' || true; }

unit "$STD $POSIX" $tmp/linux.cpp
$CC -x c++ -std=c++20 -dM -E -w -I runtime/include $tmp/linux.cpp | names > $tmp/linux

: > $tmp/windows
MSVC=${MSVC_INCLUDE:-$(ls -d "/mnt/c/Program Files/Microsoft Visual Studio/2022/"*/VC/Tools/MSVC/*/include 2>/dev/null | tail -1)}
KIT=$(ls -d "/mnt/c/Program Files (x86)/Windows Kits/10/Include/"*/ucrt 2>/dev/null | tail -1)
KIT=${KIT%/ucrt}
UCRT=${UCRT_INCLUDE:-$KIT/ucrt}; UM=${UM_INCLUDE:-$KIT/um}; SHARED=${SHARED_INCLUDE:-$KIT/shared}
if [ -n "$MSVC" ] && [ -d "$MSVC" ] && [ -d "$UCRT" ] && [ -d "$UM" ]; then
  # the runtime defines these two before <windows.h> (runtime/src/core.cpp)
  { echo "#define WIN32_LEAN_AND_MEAN"; echo "#define NOMINMAX"; } > $tmp/win.cpp
  unit "$STD $WIN" $tmp/win_body.cpp
  cat $tmp/win_body.cpp >> $tmp/win.cpp
  $CC --target=x86_64-pc-windows-msvc -x c++ -std=c++20 -fms-compatibility -fms-extensions -dM -E -w \
      -I runtime/include -isystem "$MSVC" -isystem "$UCRT" -isystem "$UM" -isystem "$SHARED" \
      $tmp/win.cpp | names > $tmp/windows
elif [ -z "$WITHOUT_WINDOWS" ]; then
  echo "gen_c_macros.sh: the MSVC and Windows SDK headers are not found (MSVC_INCLUDE, UCRT_INCLUDE, UM_INCLUDE, SHARED_INCLUDE): the Windows names would be missing; WITHOUT_WINDOWS=1 goes on without them" >&2
  exit 1
fi

: > $tmp/emscripten
EMXX=${EMXX:-$(command -v em++ || true)}
if [ -n "$EMXX" ]; then
  unit "$STD $POSIX" $tmp/em.cpp
  "$EMXX" -x c++ -std=c++20 -dM -E -w -I runtime/include $tmp/em.cpp | names > $tmp/emscripten
elif [ -z "$WITHOUT_EMSCRIPTEN" ]; then
  echo "gen_c_macros.sh: em++ is not found (EMXX): the Emscripten names would be missing; WITHOUT_EMSCRIPTEN=1 goes on without them" >&2
  exit 1
fi

: > $tmp/kept
if [ -n "$KEEP" ]; then known > $tmp/kept; fi

echo $MACOS | tr ' ' '\n' > $tmp/macos
LC_ALL=C sort -u $tmp/macos $tmp/linux $tmp/windows $tmp/emscripten $tmp/kept > $tmp/names
{
  echo "(* SPDX-License-Identifier: MIT *)"
  echo "(* The preprocessor macros the generated C++ meets, one name each: written by"
  echo "   tools/gen_c_macros.sh (Linux, the MSVC CRT with the Windows SDK and Emscripten; of macOS a few by hand); do not edit."
  echo "   Names.cpp escapes a Python name found here. *)"
  echo
  echo "let names = ["
  sed 's/.*/  "&";/' $tmp/names
  echo "]"
} > compiler/ocaml/src/semantic/c_macros.ml
wc -l compiler/ocaml/src/semantic/c_macros.ml
port
