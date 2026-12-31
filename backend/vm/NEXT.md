# MIR's JIT: where it stands, for whoever goes on

2026-12-31, branch `claude/05-mir-objects` (from `claude/05-mir-vm`). The pages to read first: `docs/design/mir-vm.md` (what is built; section 6 is the newest),
`mir-calls.md` (calls), `mir-bench.md` (what it gives and what loops want; section 4), `mir-fast.md` (the numbers' form), `mir-thread.md` (the thread, decided
to come with the optimiser, not built).

**Done since the first trial**: fields, `None`, `is`; stores and lists of `Any`s; short functions put into the loop; what the VM does for the code (objects, strs,
dicts, natives). **Next**, by what stops loops now:

- **The goal** (the owner): twice as fast as PyPy, on `pyperformance` too, and no benchmark given up that is behind. The benchmarks are not changed; the collector stays exact.
- **Where it stands** (`docs/design/mir-functions.md`, 9 to 17; `mir-bench.md`, 12): `are-we-fast-yet` without hints 3.63 of PyPy and 3.20 of LuaJIT, none behind; `Havlak`, `Mandelbrot`,
  `Bounce` are level with PyPy (1.07 to 1.16). `pyperformance`: 1.89 (richards 1.48, nqueens 1.75, fannkuch 1.87, nbody 1.34, chaos 3.94, deltablue 1.75). **The goal is reached on the first in the mean, on the second not quite, and there by `chaos` alone if each is asked for.**
  Snakehead's own C++ is level with it on both (0.99 and 1.03).
- **Next**: 1. `pyperformance`: `nbody`, `richards`, `nqueens`, `deltablue`: the end of section 17 says where the time of two of them is; the other two were not looked at yet.
  `Bounce` and `Mandelbrot` are one loop of code that is as good as PyPy's: only another form of it (several at once, less memory) would gain. 2. the compiler's time: large functions take
  10 to 150 ms (`re`: 1 to 2 s in all), on the program's own thread, and since section 17 more code is made (`deltablue` 0.5 s, `DeltaBlue` 0.8 s in all). 3. the key types of new dicts, more natives.
- `why,stats` says what the VM did for the code and how often: look there first.
- A copy of a build's directory is newer than the sources: touch `runtime/vm/vm.cpp` and `jit/*`, or the VM's part is not built again.
- **Reads that were done before** are left out since 2026-12-31 (`snkbe/loads.py`, `mir-vm.md`, 7). `Bounce` gains, no other: MIR's code has a small part of most programs'
  time. So functions as units come first.

**Where**: `snkpy/unit.py` (`ALLOWED`, `HELPED`, `step`, `more`, `do`, `write_ways`), `snkpy/inline.py`; `runtime/vm/jit/mir.inc` (`optimise`, `mir_do`,
`mir_place`). No pass knows Python's operations, and that stays so (the owner's decision).

**What was learnt the hard way**

- A name `vm N` has one signature: with a second it is `vm N_2`, which `mir_place` reads as another number.
- A list's kind is `Unit.list_kind(r)`: that of an image's type is 0 where only the items' type is known.
- `SNAKEHEAD_VM_MIR=1000,code` prints where each piece of code lies: a profiler can name it, and its instructions.
- The stress collector (a build with `SNAKEHEAD_GC_STRESS`) runs units too; with them, `test.py makes`, `generators`, `mixed` and `cases` are the ones to run: `python runtime/vm/build.py -o DIR3 --jit --gc-stress --native-link=DIR/mir.o`.
- `bench/vm_jit/rivals.py` wants `luajit` (`apt-get install luajit`). LuaJIT's times have two values by the process: more than three runs.
- The same code is up to 20% faster or slower by where it lies.
- The benchmarks find what the test programs do not: they have more types, classes and functions. Run them (`bench/vm_jit/rivals.py`) before anything is said to be right.
- To find why a unit is given up: `SNAKEHEAD_VM_MIR=1000,why,stats`; the instruction it is left at is often not the cause but a call of a function that has no unit.
- The number behind an instruction is an operation for `DYN` and `DYN2` alone, a type for most others.
- What an instruction reads has to be known of every opcode, or registers are not written back (`front.py: READS`, `R_ANY`).
- What goes into other functions has to be right in a function's middle: the marks in an instruction's fields that are no registers (`moved`), and the pcs behind a body, which the VM does not have (`in_function`).
- One instruction that is refused in a body that went in takes the unit around it with it, unless the unit is made again without it (`avoids`): after a change to what goes in, run all of `are-we-fast-yet`, not only what was to gain.
- A register that nothing reads later is still read by today's JIT if a `MOV` made it the same as another (`find_twins`).
- An instruction's guards come before anything it stores, and before the call of the VM.
- Where a register's type is not known (`UNSET`, `K_CLASH`) but it is live, its value is written all the same.
- An int from a list, a call or a field may be a large one: `K_INT`, not `K_SMALL`.
- An Enum's member is an int in a register and an object as an `Any`.
- The compiler is built with ints of 64 bits: a set of registers is one int, so functions with more than 62 are refused, with what is put in counted.
- Two VMs built apart differ by up to 20% on the same code: compare two ways within one VM, by turns, and by medians.
- The random programs hardly ever have one object by two names: `test.py same` does.
- `snakehead` finds its library by where it is: a copy of it elsewhere compiles no program that wants a module, and `random --objects` says `no image`.
- The order of a set of strs changes from run to run: a program that prints one "differs" (`dyn_typed_sets.py`, `dynamic_set_looked_for.py`, `dynamic_typed_set_changes.py`).
- A native that is added to the VM needs its line in `natives.sig`: `backend/tests/natives_test.py` says so. Run it, and `py_test.py`, after a merge of the VM's branches.
- `backend/tests/any_test.py` fails since before this branch: the compiler makes one function with a union's parameter where it made one for each type.

**To build and test** (`EXE` = `_build/default/compiler/ocaml/src/cli/main.exe`, by `dune build ./compiler/ocaml/src/cli/main.exe`; python 3.14):

```
python backend/vm/build.py --snakehead EXE -o DIR                      # 75 s, then 4 to 30 s: it compiles what changed
mypy --strict -p snkbe -p snkpy -p snkx64                              # in backend/
snakehead check mir_lib.py                                             # beside copies of snkbe, snkpy, snkx64: the subset (the build says it too)
python backend/vm/test.py --shvm DIR/shvm --snakehead EXE two|same|functions|methods|values|anys|makes|slices|generators|mixed|cases|random|lose     # random also with --lists, --dynamic, --objects, --calls (these two are the widest)
python backend/vm/test.py ... corpus --images DIR2                     # 70 s, then 30 s: the images are kept (of one EXE)
python backend/tests/py_test.py; x64_test.py --seeds 0:300
python3.14 tests/vm_jit_test.py --shvm DIR/shvm --snakehead EXE        # with SNAKEHEAD_VM_MIR=1 as well, which also tests a VM without the compiler
python3.14 bench/vm_jit/mir.py --shvm DIR/shvm --snakehead EXE --json FILE         # 12 minutes; the machine must be idle
python3.14 bench/vm_jit/rivals.py --shvm DIR/shvm --snakehead EXE [--aot CHECKOUT] --sets awfy pyperformance        # beside PyPy, LuaJIT and C++; 8 minutes
```
