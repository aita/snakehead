<!-- SPDX-License-Identifier: MIT -->
# An experiment, not for merging

`runtime/` is that of d66e6328e3 with runs of free cells, a stop-the-world generational collector (`SNAKEHEAD_GC_RUNS`, `SNAKEHEAD_GC_GEN`) and, with
`SNAKEHEAD_GC_MOVE`, the copy of young objects that only fields refer to (docs/design/short-lived.md, 10, of claude/05-short-lived). `SNAKEHEAD_GC_FILL=1` fills
what was left behind, which finds references that no slot shows. Here are the scripts (their paths are of the machine they ran on): `run_native.py` the checker's
entry, `tn.ninja`/`move.ninja` its C++ built with a runtime, `link.sh` the link, `big50.json` the 50 slow programs, `inter.py` the versions timed by turns.
