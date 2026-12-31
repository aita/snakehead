#!/bin/bash
# SPDX-License-Identifier: MIT
# move.py, then the first type errors of each file, without the rest of the build
cd "$(dirname "$0")/../.." || exit 1
python tools/hir_move/move.py "$@" && dune build @compiler/ocaml/src/h1/check @compiler/ocaml/src/semantic/check 2>&1 | awk '/^File/{b=""} {b=b $0 "\n"} /^Error/{e=1} /^File/{e=0} e{printf "%s", b; b=""}' | head -"${LINES_:-60}"
