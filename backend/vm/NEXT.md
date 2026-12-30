# MIR's JIT: where it stands, for whoever goes on

2026-12-30, branch `claude/05-mir-vm`. The pages to read first: `docs/design/mir-vm.md` (what is built), `mir-bench.md` (what it gives and what loops
want), `mir-fast.md` (the numbers' form), `mir-thread.md` (the thread, decided to come with the optimiser, not built).

**Next**: take more loops. By the count in `mir-bench.md`, 3: `GETF` with `LOADNIL` and `IS`; `LGET` and typed stores; then `CALL`.

- **Where**: `snkpy/unit.py` (`ALLOWED`, `step`, `one`, `write`); the operations themselves are in `front.py: one` and their bodies in `ops.py`. No pass knows
  Python's operations, and that stays so (the owner's decision).
- `GETF`: `front.py` reads a field at 16 + 8 c, the layout of the tests' runtime. The VM's is `VClass::field_offset`, and a dynamic object may
  have its fields elsewhere: read `runtime/vm/jit/stencils.cpp` (GETF, GETFC, SETFS) and `jit.inc` before anything is written.
- `None`: a register's type `K_NONE` has no value in the unit so far (`kind_now` holds it as a word). In the VM it is the word 0.
- Stores of references and ints need the collector's barrier (`J_marking`, `h_store`): leave while it marks, or call.
- `CALL`: a unit has one way in. Either the body goes into it, or there is a way back in behind the call.
- **Types**: what an `Any` is comes from the registers when the loop is compiled. The baseline's cells have classes and callees (`jit.inc`), and would tell
  more; the record of `jit.md` 9.3 is not built.

**What was learnt the hard way**

- What an instruction reads has to be known of every opcode, or registers are not written back (`front.py: READS`, `R_ANY`).
- An int from a list, a call or a field may be a large one: `K_INT`, not `K_SMALL`.
- An Enum's member is an int in a register and an object as an `Any`.
- The compiler is built with ints of 64 bits: a set of registers is one int, so functions with more than 62 are refused.
- The order of a set of strs changes from run to run: a program that prints one "differs".

**To build and test** (`EXE` = `_build/default/compiler/ocaml/src/cli/main.exe`; python 3.14):

```
python backend/vm/build.py --snakehead EXE -o DIR                      # 2 minutes, then 30 s to 2 minutes
mypy --strict -p snkbe -p snkpy -p snkx64                              # in backend/
snakehead check mir_lib.py                                             # beside copies of snkbe, snkpy, snkx64: the subset
python backend/vm/test.py --shvm DIR/shvm --snakehead EXE two|random|lose|corpus   # random also with --lists, --dynamic; corpus takes 10 minutes
python backend/tests/py_test.py; any_test.py; x64_test.py --seeds 0:300
python3.14 tests/vm_jit_test.py --shvm DIR/shvm --snakehead EXE        # with SNAKEHEAD_VM_MIR=1 as well
python3.14 bench/vm_jit/mir.py --shvm DIR/shvm --snakehead EXE --json FILE         # 12 minutes; the machine must be idle
```
