# Benchmark drafts (not tools yet)

`bench/bench.py` (see `bench/README.md`) now builds and runs `langs/`'s C++ programs against
Snakehead and CPython, with the outputs checked; the drafts below stay as they were run.

The scripts behind two measurements, kept as they were run so that the numbers
can be reproduced. Only the language comparison is here.

- Build time against Rust: the drafts (`build/gen.py`, `genrs.py`, `bench.sh`, `benchrs.sh`)
  were in a directory named `build/`, which `.gitignore` leaves out, so they never reached the
  tree. Task B0 of [build-speed.md](../../docs/design/build-speed.md) wrote them again as
  `tools/buildbench.py` (the chain and wide programs, the Rust twin, the edits).
- `langs/`: aobench, binary-trees and n-body in C, C++, Rust and Snakehead, all
  printing CPython's output (CPython's MT19937 in `c/mt.h` and `rust/mt.rs`). aobench in
  Snakehead is `tests/corpus/aobench.py`. `run.py` runs them (best of 5) once built, from a directory
  laid out as `c/`, `cpp/`, `rust/`, `snakehead/out/`, `snakehead/dbg/` (see its `impls`).
  - C: `clang -O2 -ffp-contract=off X.c -lm`; C++: `clang++ -std=c++20 -O2 -ffp-contract=off`;
    Rust: `rustc --edition 2021 -C opt-level=3`; snakehead: `snakehead build X.py --cc clang --release
    --config 'profile.release.debug="none"' -o out`, and `--release -o dbg` with debug information (the numbers
    predate the profiles, B1: they are of the same builds without `--release`, at `-O2`).
