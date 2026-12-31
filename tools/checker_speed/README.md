<!-- SPDX-License-Identifier: MIT -->
# checker_speed: the measurements of docs/design/checker-speed-study.md

Scripts of a study, kept so that its numbers can be made again. Nothing here is built or tested by the CI.

```bash
W=/tmp/checker-speed; export CHECKER_SPEED_WORK=$W; mkdir -p $W/tools $W/extra
dune build ./compiler/ocaml/tools ./compiler/ocaml/src/cli/main.exe
# 1. the checker as Python (20 s), then as C++ (7 minutes, 97 MB)
B=_build/default/compiler/ocaml; T=compiler/ocaml/tools/python_of_ocaml; Q=$B/tools/python_of_ocaml/tests/questions
$B/tools/python_of_ocaml/src/main.exe --given Pygram=$T/runtime/pygram.py \
  --copy "syntax/polypact_pygram.py=compiler/python/syntax/pygram.py+$T/runtime/pygram_loop.py" \
  -I syntax=$(ls -d $B/src/syntax/.*.objs)/byte -I hir=$(ls -d $B/src/hir/.*.objs)/byte \
  -I semantic=$(ls -d $B/src/semantic/.*.objs)/byte -I "=$Q/.check_q.objs/byte" --runtime $T/runtime/ocaml_rt.py -o $W/chk all
cp tools/checker_speed/run_check1.py $W/chk/
(cd $W/chk && snakehead cpp run_check1.py -o $W/cpp --no-debug)
# (in $W/cpp/run_check1.cpp, before the line of L11:  py::sys::setrecursionlimit(py::Int(1000000));  SNK_CHECK(11);
#  two of the 45 programs pass the default limit)
# 2. what `snakehead build` adds: the runtime's sources in $W/tools/rt_srcs.txt (one path a line), and in $W/extra the
#    objects of the system's C functions (the h_ffi_snakehead_system.c of any built program that imports os) and of
#    runtime/native/hacl/*.c
# 3. a build of its own flags: 8 minutes on 4 cores
python3 tools/checker_speed/gen.py o2 $W/cpp --cflags=-O2 && ninja -C $W/b/o2
# 4. times: CPU seconds, the least of n runs, the answers compared with the first executable's
python3 tools/checker_speed/bench.py -n 3 --list tools/checker_speed/slow45.txt ml=$Q/check_q_main.exe o2=$W/b/o2/chk.exe \
  o2p8=$W/b/o2/chk.exe,SNAKEHEAD_GC_PACE=8
# 5. instructions: by kind of function, by kind of instruction, and of one function
valgrind --tool=callgrind --dump-instr=yes --callgrind-out-file=$W/cg --main-stacksize=1000000000 $W/b/o2/chk.exe tests/cases/std_re_names.py
objdump -d --no-show-raw-insn -C $W/b/o2/chk.exe > $W/o2.dis
python3 tools/checker_speed/byfn.py $W/cg 5          # (byfn_ml.py: the same of the OCaml's profile)
python3 tools/checker_speed/classify.py $W/cg $W/o2.dis
python3 tools/checker_speed/annot.py $W/cg $W/o2.dis "<snk::ocaml_rt::_hash_words("
```

| File | What |
|---|---|
| `gen.py` | a `build.ninja` of the generated C++ and the runtime with the flags given (`--rt DIR`: another copy of the runtime) |
| `bench.py` | the times |
| `byfn.py`, `byfn_ml.py`, `classify.py`, `annot.py` | the instructions of a callgrind profile |
| `trial-runtime.patch` | the trial switches of the runtime: `SNK_TRIAL_NO_DEPTH` (the stack test alone at a function's entry), `SNK_TRIAL_NO_FRAMES` (no shadow stack: **only with the collector off**, `SNAKEHEAD_GC_PACE=1000000000`, which the patch allows), for measuring; not for merging |
| `trial-exists-expr.patch` | `Ast_walk.exists_expr` without the lists of children, in the OCaml |
| `micro/` | list functions given a local function, and the same loops written where they are called; `m.ml` the OCaml |
| `slow45.txt`, `ten.txt`, `three.txt`, `train.txt` | the programs timed (the 45 the OCaml takes longest for; its 3rd to 12th; three), and those the profiles of PGO and BOLT were made with (none of the 45) |
