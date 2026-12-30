#!/bin/bash
# SPDX-License-Identifier: MIT
# the inferred interfaces that gen.py makes the shims from: interfaces.sh, after dune build, into build/hir_move
cd "$(dirname "$0")/../.." && B=_build/default/compiler/ocaml/src && O=build/hir_move && mkdir -p $O || exit 1
I="-w -a -I $B/semantic/.semantic.objs/byte -I $B/syntax/.syntax.objs/byte -I $B/hir/.hir.objs/byte"
for m in check narrow anys dunders cdata_check dynamic typed_loops types decl; do ocamlc $I -open Semantic -i $B/semantic/$m.ml > $O/$m.mli & done; wait
ocamlc $I -open Syntax -i $B/syntax/ast_walk.ml > $O/ast_walk.mli
