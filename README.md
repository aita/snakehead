# Snakehead (experimental)

**Python at native speed.**

**Snakehead** (`snakehead` for short: the command, the directory, the C++ namespace and the
packages) compiles a typed subset of Python to readable C++20, so that the same `.py` file runs
under CPython and builds into a native or WebAssembly program. **Experimental:** no
compatibility promise. The specification is `SPEC.md`; how the compiler implements it is `COMPILER.md`, an index of the files under `docs/`. Releases and
their numbers: `docs/releases.md`.

**What works today:**

- The compiler (OCaml, `compiler/`; `COMPILER.md`): `snakehead check`, `cpp`, `build` and `run` turn a program
  of one or several modules into a header and a source each (the default), or with `--modules`
  into C++20 modules, and build it with clang++, MSVC, g++ (the header form) or Emscripten.
- Type inference for code without hints, `snakehead annotate` to write the hints, and
  `snakehead fmt`.
- The runtime (`runtime/`) and its collector (`runtime/src/gc/`: non-moving, incremental), host functions
  and classes declared in stubs (`snakehead stubgen`), and part of the standard library
  (`stdlib/`, `COMPILER.md` "Standard modules").
- Tests that compare every compiled program with CPython (`COMPILER.md` "Tests").
- Benchmarks against hand-written C++ and CPython, one with the collector running
  (`bench/`, `python bench/bench.py`). On three programs, on one Windows machine, the
  compiled code ran within 0.99 to 1.27 times the hand-written C++'s time.
