# MIR's JIT: where it stands, for whoever goes on

2027-01-01, branch `claude/05-mir-objects` (from `claude/05-mir-vm`). The pages to read first: `docs/design/mir-vm.md` (what is built; section 6 is the newest),
`mir-calls.md` (calls), `mir-bench.md` (what it gives and what loops want; section 4), `mir-fast.md` (the numbers' form), `mir-thread.md` (the thread, built).

**Done since the first trial**: fields, `None`, `is`; stores and lists of `Any`s; short functions put into the loop; what the VM does for the code (objects, strs,
dicts, natives). **Next**, by what stops loops now:

- **The goal** (the owner): twice as fast as PyPy, on `pyperformance` too, and no benchmark given up that is behind. The benchmarks are not changed, **and what a library's function works out is not exchanged for something quicker** (the owner, of `pow`); the collector stays exact.
- **Only the originals of `pyperformance` count; the figures in the next lines are of edited programs. Their mean is 2.01 of PyPy, and none is behind** (`mir-bench.md`, 18): `richards` 1.92, `nqueens` 2.26, `fannkuch` 2.31, `nbody` 1.41 (two thirds of it is `pow`, which stays), `chaos` 2.86, `deltablue` 1.65. To be measured again when `claude/05-infer-reach` comes. What was done is in `mir-functions.md`, 24 and 25.
- **Waiting to be merged, each one commit**: `claude/05-mir-sharing` (after `claude/05-module-sharing`: image version 37) and, on it, `claude/05-mir-moving` (with `claude/05-moving-front`: the collector's runs of cells). Both were run whole on trial merges
  (`mir-functions.md`, 30 and 31, which come with them). `claude/05-next` has the rest (`407b66d66`), and CI's `vm-mir` and `vm-mir-gcc` pass. **Left open**: three operations on a loaded module's lists are 1.3 to 1.5 ns slower than the baseline's (30).
- **After a compiler is built anew**, the first `build --vm` of a program that loads modules compiles the standard library for minutes: `loading_test.py` ends by its 120 s then. Build one such program first.
- **Off by default in 0.5** (the owner, 2027-01-01: 「0.5は無効のまま」); whether it is on is asked again for 0.6. Still to wait for the owner's word: measuring every unit against the baseline, and a thread for the baseline.
  **Before it is on, to mend**: 1. reads of a `property`: 51 ns with MIR's JIT, 29 without (measured by the session of the descriptors, after its `1aa9c18a4`; not measured here): the code goes to the VM and back for each;
  2. `len`, a store and a step of a loop on a list that a loaded module shares: 1.3 to 1.5 ns more than the baseline's.
- **For 0.5** (the owner: 「0.5に入れたい」): `mir-functions.md`, 25, has what is missing. The session that merges is `claude/05-next`'s.
- **No more tuning for speed** (the owner: done when nothing is slower than what it is compared with; so it is, `mir-bench.md`, 18). What is slower than the baseline is another matter: `mir-functions.md`, 27; look with the small loops of `bench/vm_jit`, by sizes that run for 10 ms and more.
- **After a merge**: run `chaos` and see with `,why` that nothing is refused that was not: one new builtin made it twice as slow.
- **Next**: 1. `deltablue`: lists that grow, `mir_records`; 2. `nbody`: the code around `pow`; 3. numbers of two kinds among `Any`s (`1 + 2.0`) in the code; 4. one question to the VM where there are two; 5. why `Towers` is 9% slower.
- **Where it stands** (`docs/design/mir-functions.md`, 9 to 18; `mir-bench.md`, 12 and 13): `are-we-fast-yet` without hints 3.63 of PyPy and 3.20 of LuaJIT, none behind; `Havlak`, `Mandelbrot`,
  `Bounce` are level with PyPy (1.07 to 1.16). `pyperformance`: 1.93 (richards 1.65, nqueens 2.15, fannkuch 1.76, nbody 1.45, chaos 3.45, deltablue 1.64). **The goal is reached on the first in the mean, on the second nearly, and there by two of six if each is asked for.**
- **Next**: 1. `pyperformance`: `nbody`, `deltablue`, `richards`, `fannkuch`: the ends of sections 17 and 18 say where the time of the first three is. `Bounce` and `Mandelbrot` are one loop of code that is as good as PyPy's: only another form of it (several at once, less memory) would gain. 2. the compiler's time: large functions take
  10 to 150 ms (`re`: 1 to 2 s in all), on the program's own thread (`deltablue` 0.4 s, `DeltaBlue` 0.75 s in all). 3. the key types of new dicts, more natives. 4. the back end: stages 0 to 3 of `backend-structure.md` (on `claude/05-backend-design`) are done (`mir-x64.md`, 5a); 4 (`.s` with `.cfi_*` and `.loc`) and 5 (allocators that can be exchanged, `copy`) are for 0.6.
- **The compiler has its own thread** (`mir-thread.md`, 6): the first round takes 0.35 of the time. `,wait` is as before, for tests. `Havlak`'s memory is found and mended (7). **Next**: 1. `Bounce` is measured (`mir-bench.md`, 15): nothing is built, the owner decides; 2. the old unit goes on while the new one is made;
  3. no new unit where nothing useful was learnt: built (`mir-functions.md`, 22); the baseline's notes of what fields, items, globals and calls give: built too (23): 73 units of 336 are made again where it was 151 of 417. To look at: what these 73 are for. `,blank` and `,anew` are without the two, to compare within one VM.
- **Merged with `claude/05-next` at `d6043aec8`, 2027-01-01; before that at `4a6f35cfa` and at `b7c09f5c0`** (2026-12-31; its CI had not run): `mir-functions.md`, 19; what that had made slower or left out is done (20): `Json`, `Bounce`, `Towers`, loops over dicts, `s += t`. `tests/golden` of `barrier_moves` and `std_http_server` is older than these programs there.
- **The optimising JIT, in this order** (the owner: P2 is not waited for; the coordinating session took the order): 1. *measure* whether the record of `runtime/vm/record.inc` (P0), given to the first compile, saves compiles; now a unit learns by itself (`Session.shared`, `mir.inc: seen`).
  2. a thread for the compiler: built (above); 3. on by default: limits of time and code, the build. Threads in the VM are 0.6's: the code has
  the addresses of registers, frames and the collector's state in it. For the turns of 0.5, `unit_last`, `mir_nested` and `mir_held` have to be put aside with the rest (`threads.inc`): not done, not tried.
- **`x ** 2.0`** is a product where that is what `pow` gives (`int.hpp`, `squared`), and **the compiler says so**, by the owner's word: where it sees a constant 2 it calls `fsquare` (C++) or `mir_square` (MIR's JIT, `unit.py`, `power`). `pow` with an exponent that is not known, the interpreter and the baseline call the library's. `x * x` alone is another number for 0.085% of the floats.
- `why,stats` says what the VM did for the code and how often: look there first.
- A copy of a build's directory is newer than the sources: touch `runtime/vm/vm.cpp` and `jit/*`, or the VM's part is not built again.
- **Reads that were done before** are left out since 2026-12-31 (`snkbe/loads.py`, `mir-vm.md`, 7). `Bounce` gains, no other: MIR's code has a small part of most programs'
  time. So functions as units come first.

**Where**: `snkpy/unit.py` (`ALLOWED`, `HELPED`, `step`, `more`, `do`, `write_ways`), `snkpy/inline.py`; `runtime/vm/jit/mir.inc` (`optimise`, `mir_do`,
`mir_place`). No pass knows Python's operations, and that stays so (the owner's decision).

**What was learnt the hard way**

- Look where the time is before anything: `pow` was 63% of `nbody`. No `perf` here: a library put before the VM (`LD_PRELOAD`) that notes the instruction at each `SIGPROF`, with the addresses of `,code`, does it.
- What compiling costs is best told by `valgrind --tool=callgrind` on a program that calls `Session.compile` over an image: the clock's noise is larger than most changes.
- With the stress collector run one of the programs at a time: several at once take more than the 5 s that each run may.
- A name `vm N` has one signature: with a second it is `vm N_2`, which `mir_place` reads as another number.
- A list's kind is `Unit.list_kind(r)`: that of an image's type is 0 where only the items' type is known.
- `SNAKEHEAD_VM_MIR=1000,code` prints where each piece of code lies: a profiler can name it, and its instructions.
- **A unit that ends in an exception of the compiler's own (`IndexError`) looks like a refusal**: `,stats` prints it now. Run `alloc_test.py` with images too: it goes through every function of them.
- A program of the corpus that is killed (-9) has taken the machine's memory: most likely something wrote where it should not. `upto=N` by halves finds the unit, and a watchpoint of gdb on the word that is wrong finds the instruction (the addresses are the same at each run).
- `SNAKEHEAD_VM_JIT=1` is part of what the tests set: without it a fault may not show.
- `deltablue` wants runs of a second and more, or the figure is of the warm-up.
- The stress collector (a build with `SNAKEHEAD_GC_STRESS`) runs units too; with them, `test.py makes`, `generators`, `mixed`, `cases` and `entries` are the ones to run: `python runtime/vm/build.py -o DIR3 --jit --gc-stress --native-link=DIR/mir.o`.
- `bench/vm_jit/rivals.py` wants `luajit` (`apt-get install luajit`). LuaJIT's times have two values by the process: more than three runs.
- The same code is up to 20% faster or slower by where it lies.
- The benchmarks find what the test programs do not: they have more types, classes and functions. Run them (`bench/vm_jit/rivals.py`) before anything is said to be right.
- To find why a unit is given up: `SNAKEHEAD_VM_MIR=1000,why,stats`; the instruction it is left at is often not the cause but a call of a function that has no unit.
- The number behind an instruction is an operation for `DYN` and `DYN2` alone, a type for most others.
- What an instruction reads has to be known of every opcode, or registers are not written back (`front.py: READS`, `R_ANY`).
- What goes into other functions has to be right in a function's middle: the marks in an instruction's fields that are no registers (`moved`), and the pcs behind a body, which the VM does not have (`in_function`).
- One instruction that is refused in a body that went in takes the unit around it with it, unless the unit is made again without it (`avoids`): after a change to what goes in, run all of `are-we-fast-yet`, not only what was to gain.
- **A change that gives the compiler its types sooner finds errors that were there**: run `test.py corpus`, not the other programs alone.
- `core("or", ..)` is of truth values; of words it is `either`.
- `corpus`: `aobench.py` writes how long it took, and "differs" now and then.
- A copied build directory has its own trap: `touch runtime/vm/vm.cpp` and see that `,stats` has what was added.
- A register that nothing reads later is still read by today's JIT if a `MOV` made it the same as another (`find_twins`).
- An instruction's result may go to an operand's register: what it asks of the operands' types it asks before (`checks`).
- A write by the runtime's streams gives up the turn of a program's thread: nothing in `mir.inc` writes so while it is at work (`mir_say`).
- **To look at a unit**: `SNAKEHEAD_VM_MIR_KEEP=FILE`, then `replay.py FILE --at N --places`. Two runs of `vm_jit_test.py` at once write into one directory: one after the other. After a change to `runtime/`, run `EXE run` of anything once before the tests: it makes its VM anew, which takes longer than they wait.
- What the runtime frees at once (`gc::release`: a str that grew) must be in no register of the VM any more, though no one reads it: the collector does.
- An instruction's guards come before anything it stores, and before the call of the VM.
- Where a register's type is not known (`UNSET`, `K_CLASH`) but it is live, its value is written all the same.
- An int from a list, a call or a field may be a large one: `K_INT`, not `K_SMALL`.
- An Enum's member is an int in a register and an object as an `Any`.
- The compiler is built with ints of 64 bits: a set of registers is one int, so functions with more than 62 are refused, with what is put in counted.
- Two VMs built apart differ by up to 20% on the same code: compare two ways within one VM, by turns, and by medians.
- The random programs hardly ever have one object by two names: `test.py same` does.
- **arm64**: `runtime/vm/build.py --jit --target aarch64-linux-gnu -o DIR` (with `g++-aarch64-linux-gnu`) and `qemu-aarch64-static -L /usr/aarch64-linux-gnu DIR/shvm` show in two minutes whether the VM still builds and runs there.
- `snakehead` finds its library by where it is: a copy of it elsewhere compiles no program that wants a module, and `random --objects` says `no image`.
- **All at once: `python tests/vm_mir_test.py [--set all]`**, which builds a VM and runs every test of this page, as the CI does. Nothing is known to differ.
- A native that is added to the VM needs its line in `natives.sig`: `backend/tests/natives_test.py` says so. Run it, and `py_test.py`, after a merge of the VM's branches.
- `backend/tests/any_test.py` fails since before this branch: the compiler makes one function with a union's parameter where it made one for each type.

**To build and test** (`EXE` = `_build/default/compiler/ocaml/src/cli/main.exe`, by `dune build ./compiler/ocaml/src/cli/main.exe`; python 3.14):

```
python runtime/vm/build.py --mir EXE -o DIR [--ship --loading] [--cxx g++ --jit-cxx clang++]    # as any shvm is built
python backend/vm/build.py --snakehead EXE -o DIR                      # 75 s, then 4 to 30 s: it compiles what changed
mypy --strict -p snkbe -p snkgen -p snkpy -p snkx64                        # in backend/
snakehead check mir_lib.py                                             # beside copies of snkbe, snkgen, snkpy, snkx64: the subset (the build says it too)
python backend/vm/test.py --shvm DIR/shvm --snakehead EXE two|same|functions|methods|values|anys|makes|slices|generators|mixed|cases|entries|apart|operators|truths|dropped|threads|divided|memory|random|lose     # random also with --lists, --dynamic, --objects, --calls (these two are the widest)
python backend/vm/test.py ... corpus --images DIR2                     # 70 s, then 30 s: the images are kept (of one EXE)
python backend/tests/py_test.py; x64_test.py --seeds 0:300; conformance.py --backend x64; insts_test.py; alloc_test.py IMAGES
python3.14 tests/vm_jit_test.py --shvm DIR/shvm --snakehead EXE        # with SNAKEHEAD_VM_MIR=1 as well, which also tests a VM without the compiler
python3.14 bench/vm_jit/mir.py --shvm DIR/shvm --snakehead EXE --json FILE         # 12 minutes; the machine must be idle
python3.14 bench/vm_jit/rivals.py --shvm DIR/shvm --snakehead EXE [--aot CHECKOUT] --sets awfy pyperformance        # beside PyPy, LuaJIT and C++; 8 minutes
```
