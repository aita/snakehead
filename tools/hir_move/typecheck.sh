#!/bin/bash
# SPDX-License-Identifier: MIT
# type errors of the two files, without the rest of the build
cd "$(dirname "$0")/../.." || exit 1; B=_build/default/compiler/ocaml/src; O=build/hir_move/o; mkdir -p $O
I="-I $O -I $B/semantic/.semantic.objs/byte -I $B/syntax/.syntax.objs/byte -I $B/hir/.hir.objs/byte -open Semantic -w -a"
[ compiler/ocaml/src/semantic/uhir.ml -nt $O/semantic__Uhir.cmo ] && { ocamlc $I -c -o $O/semantic__Uhir.cmo compiler/ocaml/src/semantic/uhir.ml || exit 1; }
ocamlc $I -c -o $O/semantic__Hir_check.cmo compiler/ocaml/src/semantic/hir_check.ml 2>&1 | head -${1:-14}
