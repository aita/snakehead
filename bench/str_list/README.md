# str indexing and small lists

The programs behind [docs/design/str-list-speed.md](../../docs/design/str-list-speed.md), which has the figures.

| file | what it prints |
|---|---|
| `str_bench.py` | `op kind length ns check`: `s[i]` (`ord`, compared, kept), random, reversed, `for c in s`, a slice of 8, `len` |
| `list_bench.py` | `op int items ns check`: a list literal, `[]` and appends, a walk, a tuple and its walk, 0 to 8 ints |
| `alloc_probe.py` | live objects and bytes left per container or per character, with the collector held off |
| `gc_probe.py WHAT` | one allocating loop, for `valgrind --tool=callgrind` (the collector's share of instructions) |

The same file runs under CPython and PyPy, compiled (`snakehead build FILE --release --config 'profile.release.debug="none"'`) and on
the VM (`snakehead run FILE`). `alloc_probe.py` needs `cpython-compat` elsewhere than in Snakehead, and its
object counts are good for the VM only: compiled, it prints 0 for `append` (the bytes are right). Pin to one core
(`taskset -c 2`) and take the least of three runs: without that a few cells were near twice the others.
