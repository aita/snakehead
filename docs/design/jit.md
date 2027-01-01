# A baseline JIT for the register VM, by copy-and-patch

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built, on by default on x86-64 Linux** (checked 2026-12-26) **and on arm64 Linux and macOS** (2026-12-31; on a Mac one program was run:
section 8). Everywhere else the VM interprets. Section 9 is a design for after 0.4: tiers above this JIT, and
it beside compiled code.

The register VM ([microcontroller.md](microcontroller.md)) has a baseline JIT on x86-64 Linux: one
stencil per instruction, compiled by clang when the VM is built, copied into a code cache and patched
at run time, as CPython 3.13's JIT does.

**Result.** Typed code runs 2.6 times as fast as interpreted (1.3 to 7.1), at 2.6 times the time of the
compiled C++ path; dynamic code 2.9 times (2.3 to 3.7). Code whose time is the runtime's (generators,
texts, exceptions, big integers) gains 1.2 times and loses nothing. Against CPython 3.14 that is 7.5, 7.8 and
1.5 times. Compiling takes 20 to 40 microseconds a function. The price is 160 KB in the VM, about 2,800
lines, a clang at build time and a second place where each fast path is written.

## 1. Use

```bash
python runtime/vm/build.py                           # with the JIT where it can be: x86-64 Linux, arm64 Linux or macOS, and a clang
python runtime/vm/build.py --no-jit                  # without; --jit: an error where it cannot be
SNAKEHEAD_VM_JIT=stats build/vm/shvm prog.shbc        # off | N | stats | stats,N
```

`SNAKEHEAD_VM_JIT=N` compiles a function after N calls, returns into it and loop rounds (1,000
by default; 1: at once), `off`, `0`, `no` or `false` interprets, `stats` prints what was compiled and at which instructions
compiled code was left.

The stencils are compiled by build.py's `--cxx` where that is a clang, else by the `clang++` on the PATH (or
`--jit-cxx CLANG`); the VM itself may be GCC's. Where there is no clang, shvm is built without the JIT, and
build.py says so, once a directory. The same goes for the shvms that `snakehead run`, `repl` and
`build --vm --standalone` build; `SNAKEHEAD_SHVM_JIT=0` or `1` in the environment is `--no-jit` or `--jit` for
these. A VM of another profile than `desktop`, for another system, or for one program (`--uses`) has none.

The JIT is for hosts that may make code at run time. It is not for microcontrollers, iOS or
browsers, and jit.inc refuses to compile for them.

## 2. How it works

| file | what it is |
|---|---|
| `runtime/vm/jit/stencils.cpp` | the stencils: a C++ function per instruction and per place its operands are in |
| `runtime/vm/jit/abi.hpp` | the layouts and the answer code that stencils and VM share |
| `runtime/vm/jit/build_stencils.py` | clang to assembly, hot and cold parts, the object's relocations: a header of bytes and holes, for `shvm` |
| `compiler/ocaml/src/driver/stencils.ml` | the same for a program compiled to C++ that holds the VM, whose build needs no Python; `tests/loading_test.py` compares the two |
| `runtime/vm/jit/jit.inc` | part of vm.cpp: the code cache, the compiler, the helpers |
| `runtime/vm/vm.cpp` | 100 lines under `#if SNAKEHEAD_VM_JIT` |

- **A stencil does the fast path only.** What it does not handle (a big integer, an overflow, an
  index out of range, a zero divisor, an unknown type) it leaves before changing anything: it
  returns the instruction's own pc. The dispatch loop runs that one instruction, its slow path and
  its error included, and enters the compiled code again at the next. So an instruction without a
  stencil needs no code at all, and slow paths are the interpreter's by construction.
- **What would leave at every round of a loop** has a second stencil instead, put with the cold code: the
  int operations and comparisons call the runtime there for a big int (`ARITH`, `COMPARE_JUMP`).
- **The way in** is a second jump table of the dispatch loop's: while the frame's function has compiled
  code, every entry leads to it. Which table is in use is settled at a call, a return and a loop's back
  edge, where `Func::countdown` counts down to the compile. With the JIT off another copy of the loop
  runs (`dispatch<false>`), the very one of a VM without the JIT.
- **One frame for both.** Compiled code uses the interpreter's frames and registers. Every result is
  written to its VM register, so leaving needs no reconstruction, and a function can be entered at
  any instruction. A loop that gets hot is entered in the middle.
- **Machine registers.** Each stencil takes and passes on the frame's registers, the frame, one
  integer or pointer word (`t`) and one float (`f`). The compiler tracks which VM registers' values
  these hold, within a basic block, and picks the stencil that reads its operand there. Loading one
  after an interpreted instruction is a read of the VM register.
- **Constants.** A small constant loaded in the same block becomes an immediate; `%` by a power of
  two becomes a mask.
- **Holes** are undefined symbols (`J_A`, `J_KI`, ...). With `-fno-pic -mcmodel=small` clang uses them
  as 32-bit displacements and immediates, so `R[A] = R[B] + R[C]` is three memory operands with no
  decoding left. A value that does not fit its hole is refused when the function is compiled, which
  then stays interpreted.
- **Calls** push the VM's frame and jump. The callee's RET jumps to an address in its frame's
  record, which only compiled code sets: a frame the interpreter pushed returns through it. No C
  stack is used, and the recursion limit is the VM's.
- **Generators.** `RESUME`, `YIELD`, `GEN` and a generator's end go from compiled code to compiled code
  as calls and returns do, their work done by two helpers (`h_resume`, `h_suspend`). Closing one,
  throwing into one and `StopIteration` are the interpreter's.
- **Heavier instructions** (dicts, strs, large objects, function values) call a helper, which does
  what the interpreter's case does with the same runtime functions, and says whether an exception is
  pending; the frame's `ip` is written before each helper.
- **Dynamic code.** Arithmetic and comparisons test for two 48-bit ints, then for floats. An
  attribute or a method call has an inline cache of the first four classes, in a cell of data: the first is
  compared in the instruction's own code, the others in its cold code.
- **Calls of dynamic code** stay in compiled code both ways. `DCALL` compares the class with its cell's and
  pushes the method's frame. What it does not take is `FILL`'s, in the cold code: `h_fill` fills the cell,
  or pushes the frame itself where a parameter has a type (its argument is converted into the window), a default or a
  keyword, and says where to go on: the callee's code, the instruction again, the next one, or out with an exception. A
  callee whose result has a type returns to `BOXED`, which makes an Any of it (`Func::boxes` says
  how; `M_BOXRET` in the frame's mode is the interpreter's word for the same).
- **What a dynamic stencil does not take** is not left to the interpreter but called: `KEEP`, in the cold code, calls
  `h_dyn`, which does the interpreter's case, and goes on with the next instruction. An operation without a stencil
  calls it at once. ("Dynamic calls" in section 3 has what that costs.)
- **What each cache and each fast path of dynamic code tests** ("Guards" below).
- **The collector**, the mini one, needs nothing new (on the desktop's, stores and loops test it: [vm-in-programs.md](vm-in-programs.md), 4). VM registers are always written, and what a stencil holds
  across a helper is on the C stack, which is scanned conservatively and pins what it finds.
  Compiled code never holds the address of a heap object; a constant is read from the image's table.
- **Write xor execute.** The cache is 32 MiB of address space reserved near the VM's own code, so
  that its variables and functions are in reach of 32-bit displacements. A page of it is readable and
  executable from when it holds code, and never writable: new code is written into pages apart, with what
  the cache's page held already, and these take its place in one `mremap` ("Threads"). Where no such region
  is free, or the system refuses executable memory, the VM interprets; it says so where
  `SNAKEHEAD_VM_JIT` is set.
- **Threads.** The VM runs a program on one thread, and has none of `threading`. What the JIT adds does not
  stand in the way of more: compiled code can run on one thread, in the very page that another adds a
  function to; one lock is held by whoever compiles or frees; a function's code is made known after it is
  whole; and an inline cache is one word a class, the class and what belongs to it, so that it is never read half
  old and half new. What is still one for the whole VM is the interpreter's as much: the frames, the
  registers and their counts (`nframes`, `regs_used`, `return_count`), whose addresses are in the
  stencils. A thread of the VM's own would have them in a record that the frame's points to.
- **Freeing.** Code that names a function defined anew, that function's own, and a REPL's chunk once it has
  run give their place in the cache back, for the next that fits (`forget`, `loaded_after`). A frame may
  still return into such code, or be in a call from it: it waits then until no frame is that
  function's (`free_retired`). Freeing is never wrong, only slower: what is called after all is
  interpreted, and compiled again once it is hot.

### Guards

A cell is a word for each of four classes that the VM fills (a fifth takes the place of one but the first), and what the stencil tests is all that is tested until it is filled
again. So a cell may only be filled with what the interpreter's own cache would do by that same test.

| stencil | learnt from | it tests | on another value |
|---|---|---|---|
| `DGETATTR`, `DSETATTR` | `dyn_attr_fast` and its `FieldEntry` of the instruction: only a field read or written as it is (`at`: an Any that is no union's; read also a str, an object of a class, or either or None; written of a class neither frozen nor a named tuple); in the cold code alone (`other_way`) one read as an int, a float or a bool, and one of a class that records its fields' writes | the object's class: the cell's first, then the others (`ATTR_MORE`, `SETATTR_MORE`); there the field's bit too where writes are recorded | `h_attr`: the interpreter's functions, and the cell again |
| `DCALL` | `dyn_direct` with the flags `D_DIRECT` alone: a script class's method, every argument by position, each parameter an Any, or of a type that the argument is converted to at each call (`h_convert`, from the cold code); the result an Any, or a type `BOXED` knows | the object's class, as above (`DCALL_MORE`); the callee has code; room for a frame | `h_fill`: the cell again, a frame pushed with conversions, or the call done by `dyn_exec` |
| `DCALLF` | `dyn_direct` as for `DCALL`, of a function value that is no bound method | the function: the cell's first, then the others (`DCALLF_MORE`); it has code; room for a frame | `h_fill` |
| `CALLF` | nothing: the function is in the value | it is no bound method and has code | `h_callf` |
| `DYN` of a call by keywords (`h_fill`), `CALLM` | nothing: the function is looked up at each call | | |
| `CALL` | the callee is in the code | the callee has code: none once it is defined anew | the interpreter, by the image's table |
| `DGETITEM`, `DSETITEM`, `DAPPEND` | nothing | a list of Anys by its type, which a list that typed code has a copy of does not have, or a bytes or bytearray; an int of 48 bits, in range; room | `h_dyn`; `h_fill` for `DAPPEND` |
| `DEQ`, `DNE`; `EQT_SAME`, `NET_SAME` for typed objects | `equal_fast`: a class without `__eq__` and `__ne__` in it and its bases, no dataclass, named tuple or exception | two numbers; None; two strs; both of the cell's first class or None, then of any of its classes (`EQ_MORE`, `NE_MORE`) | `h_dyn`, `h_eqt`, which fill the cell |
| `LSETW` | nothing | the same type: the static type of a list says nothing of a copy | the interpreter |
| `LAPPENDW` | nothing | the same, and room | `h_append` |
| `UNBOX_TYPE`, `ANYIS_TYPE` | the type of the image's table when the code is made | the object's type is that one; of a class then one of the cell's (`UNBOX_MORE`, `ANYIS_MORE`) | `h_unbox`, `h_anyis`, `h_more` |
| `UNBOX_CELL`, `ANYIS_CELL` | `any_unbox` where it gave the object itself and its type alone says so (`by_type`: a typed list neither lent nor a copy, a typed dict, a function, an object of a class); `any_isinstance` of a class, a list or a dict, its answer beside the type | the object's type | `h_unbox`, `h_anyis` |
| `UNBOX_CELL` of `method_there` | the object's class has the method, whose name is the constant loaded right before | the object's class | `h_method_there` |
| `GETFC`, `SETFS` | the object's class, by `h_getfc` and `h_setfs` | the class, as above (`GETFC_MORE`, `SETFS_MORE`), and the field's bit | the same helper |
| `DADD` and its like | nothing | two ints of 48 bits, or two of these and floats (`DAND` to `DSHR`: ints alone); the result fits | `h_dyn` |
| `DIS`, `DISNOT` | `h_is_any`: the program's classes but for named tuples | one side is None, a bool or missing, or both are the same such word; both of the cell's classes (`EQ_MORE`, `NE_MORE`) | `h_is_any` |
| `BOUND` | nothing | the local has a value | `h_dyn`, which raises |
| `GETFK`, `SETFK` | the class's layout when the code is made | nothing: typed code | |

`tests/vm_jit_test.py` runs these operations on objects of eleven kinds, a run of one and then of another, compiled
after 1, 7, 20 and 45 calls, against the interpreter: what a cell learnt from one class meets the next. The
first version of `h_attr` had conditions of its own, and had left out the frozen classes and the unions: a
store into a frozen dataclass's field succeeded once it was compiled, and a union's typed dict was read as one of Anys.
Compiling everything at the first call or nothing did not show the difference between the two.

## 3. Speed

`bench/vm_jit/measure.py`, the fastest of 7 runs (milliseconds; the median in brackets; 2026-12-25). A
shared 4-CPU virtual machine, clang 18, CPython 3.14.6 (a uv build, `PYTHON_JIT=0` and `1`). "interpreter" is a VM
built with `--no-jit`. `nbody`, `bintrees` and `aobench` are bench/'s programs with smaller sizes.

| ms | interpreter | JIT | C++ | CPython | CPython JIT | interpreter / JIT |
|---|---|---|---|---|---|---|
| fib | 14.4 (14.7) | 4.7 (5.1) | 3.0 (3.2) | 21.9 (22.4) | 21.4 (22.7) | 3.1 |
| float_loop | 21.4 (21.8) | 12.9 (13.2) | 10.9 (11.1) | 70.5 (72.6) | 72.5 (74.6) | 1.7 |
| int_loop | 32.0 (32.3) | 4.5 (5.1) | 2.1 (2.2) | 204.6 (227.4) | 213.4 (221.5) | 7.1 |
| sieve | 39.8 (41.5) | 12.6 (12.8) | 3.7 (3.8) | 117.0 (121.5) | 119.5 (128.1) | 3.2 |
| matmul | 9.3 (9.5) | 3.4 (3.4) | 1.4 (1.5) | 34.7 (36.3) | 33.0 (33.4) | 2.7 |
| words | 18.0 (18.5) | 13.6 (14.1) | 5.4 (5.5) | 25.8 (27.1) | 26.0 (27.4) | 1.3 |
| objects | 30.2 (31.4) | 14.7 (15.4) | 3.2 (3.3) | 64.3 (64.7) | 64.3 (66.5) | 2.1 |
| generators | 9.2 (9.5) | 7.3 (7.4) | 1.8 (1.9) | 14.1 (14.3) | 14.5 (14.7) | 1.3 |
| closures | 7.4 (7.5) | 4.4 (4.4) | 0.7 (0.8) | 19.2 (19.4) | 22.7 (23.5) | 1.7 |
| strings | 11.1 (11.2) | 10.8 (11.2) | 6.5 (6.6) | 14.0 (14.7) | 14.8 (15.2) | 1.0 |
| exceptions | 4.0 (4.1) | 3.3 (3.5) | 1.5 (1.5) | 4.0 (4.1) | 5.0 (5.1) | 1.2 |
| big | 12.9 (13.0) | 13.0 (13.1) | 10.2 (10.4) | 10.1 (10.3) | 12.0 (13.1) | 1.0 |
| item | 7.6 (8.1) | 6.9 (7.0) | 2.7 (3.0) | 6.0 (7.0) | 6.9 (7.1) | 1.1 |
| key | 6.5 (6.9) | 6.0 (6.3) | 2.3 (2.5) | 5.5 (5.7) | 6.5 (6.7) | 1.1 |
| here | 6.0 (6.3) | 5.3 (5.4) | 1.7 (1.8) | 6.0 (6.2) | 6.6 (6.7) | 1.1 |
| called | 9.0 (9.5) | 7.5 (7.9) | 2.2 (2.4) | 10.3 (10.5) | 10.7 (11.7) | 1.2 |
| deep | 28.8 (29.7) | 19.0 (19.9) | 9.2 (9.2) | 58.8 (60.4) | 69.8 (75.2) | 1.5 |
| own | 7.3 (7.7) | 6.2 (6.9) | 2.5 (2.6) | 18.9 (19.1) | 19.8 (20.6) | 1.2 |
| cleanup | 9.6 (10.3) | 7.6 (8.8) | 3.0 (3.2) | 25.1 (25.5) | 26.5 (27.3) | 1.3 |
| untyped | 3.9 (5.5) | 3.4 (5.4) | 1.9 (2.5) | 5.2 (5.9) | 5.6 (6.8) | 1.1 |
| factorials | 1.8 (2.0) | 1.8 (1.9) | 1.1 (1.1) | 2.8 (2.9) | 3.3 (3.4) | 1.0 |
| fibonacci | 10.0 (10.2) | 9.9 (11.2) | 2.6 (2.8) | 6.1 (6.2) | 6.6 (6.6) | 1.0 |
| texts | 8.6 (9.1) | 8.4 (9.1) | 3.7 (3.7) | 7.3 (7.4) | 7.6 (7.8) | 1.0 |
| small_generators | 5.9 (6.2) | 5.4 (5.5) | 1.2 (1.3) | 4.8 (5.0) | 4.9 (5.2) | 1.1 |
| comprehensions | 6.8 (7.0) | 6.3 (6.8) | 1.9 (2.0) | 6.6 (6.7) | 6.9 (7.0) | 1.1 |
| walks | 14.6 (15.1) | 10.1 (11.0) | 2.0 (2.1) | 9.8 (10.4) | 11.4 (11.7) | 1.4 |
| scopes | 3.2 (3.3) | 1.0 (1.1) | 0.3 (0.3) | 8.0 (8.1) | 9.2 (9.7) | 3.2 |
| sorts | 3.8 (3.9) | 3.8 (3.9) | 1.4 (1.5) | 3.8 (3.8) | 4.0 (4.2) | 1.0 |
| arith | 10.1 (10.6) | 4.3 (4.4) | 2.1 (2.2) | 46.0 (46.5) | 51.2 (51.6) | 2.3 |
| dfib | 3.3 (3.4) | 1.1 (1.1) | 0.7 (0.8) | 5.0 (5.1) | 5.3 (5.3) | 3.0 |
| dobjects | 17.3 (17.4) | 4.7 (4.8) | 1.4 (1.5) | 38.0 (39.1) | 42.7 (43.1) | 3.7 |
| dlist | 14.2 (14.6) | 5.3 (5.4) | 4.4 (4.6) | 49.4 (49.9) | 53.4 (53.9) | 2.7 |
| nbody | 70.1 (70.6) | 20.2 (20.3) | 5.1 (5.1) | 304.5 (312.1) | 400.2 (404.5) | 3.5 |
| bintrees | 80.7 (81.8) | 36.3 (37.2) | 19.4 (19.9) | 162.8 (164.8) | 163.6 (165.2) | 2.2 |
| aobench | 52.5 (53.4) | 23.8 (24.1) | 4.2 (4.3) | 219.0 (222.9) | 245.3 (257.0) | 2.2 |

| geometric mean of interpreter / | JIT | C++ | JIT / C++ | CPython / JIT |
|---|---|---|---|---|
| typed (fib to objects, nbody, bintrees, aobench) | 2.6 | 6.9 | 2.6 | 7.5 |
| dynamic (arith to dlist) | 2.9 | 5.5 | 1.9 | 7.8 |
| the runtime's time (generators to sorts) | 1.2 | 3.4 | 2.8 | 1.5 |

The interpreter itself became 1.2 times as fast with this ("Nothing slower" below): against the one before,
the JIT is 3.3 times as fast on typed code and 3.6 on dynamic.

- What remains is the runtime's: `words` is dict lookups, `objects` and `bintrees` allocation. A
  faster JIT would not help those.
- Dynamic code is at twice the time of the same source through the C++ path, whose dynamic operations
  have fast paths of their own since [dynamic-speed.md](dynamic-speed.md).

**Exceptions** (2026-12-25, another machine of the same kind; `bench/vm_jit/excs.py`, 100,000 rounds of
each, half of them raising; the fastest of 9 runs and the median, milliseconds, no JIT). A raise and
its handler (`item`) were about 2,200 instructions and are 1,450, most of them in five allocations: the exception, its
`args` (an object, its items and the text) and the traceback's entry. A small allocation in the mini
collector is about 100 instructions on a desktop now, where it was 250 (a mask of the sizes that have free
blocks, the first arena tried at once, the usual block taken without a call), an exception made of a str keeps that str
where it copied it, and the line of a traceback's entry is found by halving.

| ms | before | now | CPython 3.14.6 |
|---|---|---|---|
| item: `xs[i]` past the end | 9.7 (10.6) | 7.8 (9.3) | 6.1 (7.3) |
| key: a dict without the key | 9.1 (10.1) | 6.9 (7.8) | 5.6 (7.5) |
| here: `raise` in the frame that catches | 9.2 (10.0) | 6.4 (8.4) | 6.4 (7.7) |
| called: one frame below | 12.7 (14.7) | 10.2 (11.8) | 10.6 (14.6) |
| deep: ten frames below | 40.2 (48.8) | 36.6 (42.5) | 64.1 (74.6) |
| own: a class of the program's, with a field | 9.8 (12.9) | 7.9 (10.0) | 20.0 (21.2) |
| cleanup: past a `finally` | 12.4 (14.8) | 10.1 (13.2) | 26.0 (32.3) |
| untyped: `item` in dynamic code | 7.5 (9.2) | 5.8 (6.5) | 6.0 (9.1) |

**Dynamic calls** (2026-12-26, the machine of "Exceptions"). In whole programs without type hints
([bench/README.md](../../bench/README.md)) the JIT gained little at first: a method call with a typed parameter or
result left compiled code twice, and each `==`, `is`, `&` or item of a bytearray once. Milliseconds of an iteration, the fastest
(`Permute` and `List` move by a third between runs):

| ms | off | JIT, before | JIT | times compiled code was left, before | now |
|---|---|---|---|---|---|
| Richards | 1,669 | 1,371 | 347 | 97.4 million | 1.2 million |
| Bounce | 879 | 851 | 194 | 30.0 million | 0.26 million |
| DeltaBlue | 168 | 169 | 85 | 13.1 million | 0.20 million |
| CD | 505 | 336 | 130 | 19.4 million | 0.38 million |
| NBody | 713 | 257 | 228 | 1.3 million | 4 thousand |
| Permute | 323 | 164 | 50 | | |
| List | 118 | 48 | 24 | | |
| Storage, Towers, Queens | 117, 164, 383 | 77, 53, 69 | 76, 51, 66 | | |
| duum, 200 frames, loading included | 8,250 | 6,701 | 1,356 | 238 million | 0.23 million |

(The leaves are those of 3 iterations of Richards, DeltaBlue and CD and of one of Bounce and NBody. duum with the JIT
off took 11,864 before: its items of bytes and bytearrays are faster for the interpreter too.) Leaving less was not
what made duum faster: with nearly all leaves turned into calls of `h_dyn` it took as long as before. It
gained when `h_dyn` found the common cases first.

What still leaves is the collector's step (every 64th `RET`), calls of functions that are not compiled yet and lists that
grow. `h_dyn` was then 40% of duum's instructions and 12% of Richards's, some 75 for each `==`. What was asked most has a path of its own since,
in the cold code of its stencil or by a function of its own, which took duum from 1,928 to 1,356 ms and Richards from 400 to 347:

| operation | its path |
|---|---|
| `x[i]` of tuples, bytes and bytearrays, `x[i] = v` of bytearrays | `tuple_item` and `any_byte`, in the cold code of `DGETITEM` and `DSETITEM` (a bytearray in a VM with threads: `h_dyn`, under the lock) |
| `s.add(x)` of a set | `DSETADD`, which calls `set_add` |
| `-x`, `int(x)`, `len(x)` | `DNEG` (ints and floats), `DINT` (ints, bools, floats below 2^46), `DLEN` (lists of Anys) |
| `==`, `!=` | `same_value`, in the cold code of `DEQ` and `DNE`: None, two strs that are one or differ in length, and objects of a class whose `==` is `is`, which the cell remembers |
| `min`, `max` of two, `range`, `isinstance`, a bound of `range` | a helper of its own (`builtin_helper`), found by the name when the code is made. A module's own `len` or one it assigns later is no `Builtin` operation: the compiler has told them apart |
| the first value of a local, `unbound` | a constant; it was a builtin found by its name, 31 million times in Richards |

What stays `h_dyn`'s: items of dicts, strs that are equal in length, `==` of containers and of classes with an `__eq__`, all other
builtins, whose name is compared with the builtins' names one after the other (up to some 200 instructions), and calls with conversions (`h_fill`, 2% of
CD's and of duum's instructions).

**Loops with typed locals** (2026-12-26, another machine of the kind, about 1.6 times as slow). The compiler writes an inner loop of
dynamic code twice, once for the types its values have as a rule. That copy is typed code between tests, and its instructions had no
stencils: compiled code was left 65 million times in 150 frames of duum, at `UNBOX` (54 million) and `CMPIF` (11 million), and
each byte read or written was a call of a native.

| | before | now |
|---|---|---|
| duum, frames a second | 60 | 155 |
| pyperformance's nqueens, ms | 150 | 65 |
| fannkuch | 1,009 | 368 |
| richards | 22.9 | 20.8 |
| are-we-fast-yet's Mandelbrot | 121 | 100 |

| instruction | its path |
|---|---|
| `CMPIF` | an int up to 2^53 as a double (`IEQF` to `IGEF`); past it `h_cmpif`, exactly |
| `UNBOX`, `ANYIS` | the int of 48 bits, the float, the bool; an object of the very type (`sure_type`: a class of the program, str, a list of Anys, bytes, a bytearray); the rest (a subclass, an enum's member, the error) `h_unbox` and `h_more` |
| `GETFC`, `SETFS` | the field's bit in the word of the object that says which are set; the cell knows the class and the word's place |
| `CALLN` of `b.get` and `b.set` | `BGET`, `BSET` (`typed_byte`) |
| `LGETV`, `LSETV`, `LAPPENDV` | a stencil for the kind of list that the instruction names (`LGET_U8` and its like), which asks the object's type too; another kind, an error, a list that grows: a helper |
| `POWF`, an append that makes the list grow; `POWI`, `FDIVF`, `MODF`, `PARSEI`, `PARSEF`, `LIN`, `LFIND`, `ORD`, `DDEL`, a dict's keys, values and items as a list | a helper |
| `NOTNONE`, `CHECK` | one test (`NOTZERO`); the error is the interpreter's |

Not all of it was the JIT's. `set(x for x in xs)` with items of no known type was an error to the checker, which then took every name of
nqueens for an `Any`; and each `pop()` and `insert()` of a list that dynamic code holds looked for its native by name in the whole table, 60% of
fannkuch's instructions.

The branch after a `CMPIF` is `JF`'s own stencil, which reads the answer from `t`. One stencil for both was not made: duum compares so 71
thousand times a frame of 78 million instructions, so five instructions less each time would be half a percent.

**Several classes at one instruction, and what no cell held** (2026-12-26, that machine). A cell held the class met last, so an instruction
that meets three or four in turn asked the VM each time: most of pyperformance's richards. It holds four now. A count of what was asked
all the same (`SNAKEHEAD_VM_JIT=stats` says how often: "the cells asked for") showed instructions with one class whose cell stayed empty for ever:

- a field with a type of its own (an int, a float, a bool, an object of a class) read by dynamic code, which has to make an `Any` of it:
  2.3 million times an iteration in are-we-fast-yet's Richards;
- every field of a class that records its fields' writes, which a class does as soon as one field is not set on every way through `__init__`: all of richards's tasks.

Both are in the cells now, by way of the cold code. So are the functions that a call of a value goes to (`DCALLF`), objects compared by `is`,
and a class's own `append` and `add`. `==` of typed objects whose class has no `__eq__` looked for the method by its name each time (`EQT_SAME` does not).

| ms | one class | four | and these |
|---|---|---|---|
| pyperformance's richards | 21.2 | 12.6 | 7.9 |
| are-we-fast-yet's Richards | 565 | 569 | 429 |
| Towers | 87.9 | | 53.8 |
| DeltaBlue | 99.7 | 98.1 | 80.8 |
| Havlak | 1,394 | 1,402 | 1,360 |

The other programs of the three suites are within 5% of what they were. A cell takes 32 bytes for 16. The code of an instruction with
one is longer in the cold part: duum's 1,145 KB are 1,302 KB, richards's 35 KB 48.

**Slices.** `xs[a:b:c]` and `xs[a:b:c] = ys` of lists of `Any`s, whose bounds are None or ints of 48 bits, went the way of every slice: is there an
`__index__`, a member of an enum, a range; two fifths of fannkuch's instructions. `dyn_slice_fast` asks for the lists' type and
the bounds' and goes to the list; the interpreter does the same. fannkuch: 386 -> 235 ms (365 before the cells above).

**Three small ones of Havlak's**, 9.66 -> 8.56 billion instructions an iteration. What a call gives for a default that its def computed
(`omitted`) was an object made anew each time, found by its name among the builtins: it is one object, which compiled code loads as it does a constant.
`type(a) is type(b)` was `h_dyn`'s and is `h_is_any`'s. `[x] * n` asked for an operator method by its name eight times before it
multiplied the list. Left as they are: calls of function values where more than four functions come by, a tenth of its calls, by `h_fill`.

**Fields of a list or None** (2026-12-26). The compiler came to know that Permute's `self._v` is a `list[int]` or None, where it was a list of `Any`s,
and the VM was the slower for it: each use of the field is an `UNBOX` that only `any_unbox` did, 64% of the instructions. It makes the text of its error only
where there is one now, and what the type of the object decides is in a cell. `==` of two `Any`s that the compiler knows for no more, or of strs, is `DEQ`'s; two strs
of one length are compared by their first eight bytes there, which is all there is of most.

| million instructions | before | now |
|---|---|---|
| Permute, 100 | 958 | 297 |
| Queens, 100 | 507 | 184 |
| Json, 10 | 914 | 321 |
| CD, 20 | 498 | 418 |

**What typed code made of dynamic code asks** (2026-12-27). The more types the compiler finds, the more fields and parameters have one that code without types gives an
`Any` to. A method with such a parameter was in no cell (the argument has to be converted), and a store into such a field went by
`dyn_setattr`, which wrote out the text of an error that did not come. are-we-fast-yet's Richards had gone from 517 to 771 million instructions
with better inference, and is at 453 now: the converting call is in the cell, marked so that the cold code finds it and calls `h_convert`, once it is known that there is room for the frame (the interpreter converts them itself where there is none); numbers are stored
by `SETATTR_MORE`, objects by `plain_word`, which looks at the class.

What is left to the interpreter: `RAISE`, `RERAISE`, `NEWEXC`, `EXCSTR`, `PRINT`, `ECHO`, `BIND`, `BINDV` and `HALT`. `tests/vm_jit_test.py` holds
this list (`NOT_COMPILED`) and runs 16 common loops without hints and 13 with them, compiled after 100 calls or rounds: it fails where one leaves
compiled code at another instruction than the collector's step in a tenth of its rounds. `tests/loading_test.py` runs the same loops in modules
that a program imports while it runs. Against the VM before this it named five loops.

**Nothing slower** (2026-12-25, the machine of "Exceptions"; the fastest of 7 runs and the median,
milliseconds). "Before" is without the JIT; "off" is a VM with the JIT, switched off. `bench/vm_jit/mixed.py`
has the programs from `factorials` on: loops whose work is the runtime's.

| ms | before | off, before | JIT, before | without | off | JIT |
|---|---|---|---|---|---|---|
| generators | 9.0 (9.1) | 9.9 (11.0) | 9.8 (11.1) | 9.3 (9.8) | 9.6 (11.1) | 7.6 (8.2) |
| strings | 15.8 (16.0) | 16.0 (16.3) | 14.7 (15.0) | 11.2 (11.6) | 11.2 (12.6) | 10.8 (11.5) |
| exceptions | 5.4 (5.6) | 5.6 (6.1) | 4.5 (4.6) | 4.0 (4.1) | 4.0 (4.0) | 3.3 (3.5) |
| big | 18.2 (18.8) | 18.0 (18.5) | 17.5 (18.2) | 12.9 (13.3) | 13.0 (13.4) | 13.0 (14.4) |
| factorials | 2.4 (2.6) | 2.4 (2.6) | 2.2 (2.3) | 1.9 (2.4) | 1.7 (1.8) | 1.8 (2.5) |
| fibonacci (big) | 13.4 (15.9) | 13.4 (14.7) | 13.7 (14.1) | 10.1 (12.5) | 9.9 (10.0) | 10.0 (14.3) |
| texts | 12.3 (13.1) | 12.4 (14.8) | 12.0 (12.5) | 8.4 (9.1) | 8.6 (9.0) | 8.6 (9.6) |
| small_generators | 6.6 (7.5) | 6.8 (7.4) | 7.5 (7.9) | 5.8 (6.1) | 6.0 (6.3) | 5.6 (6.8) |
| comprehensions | 7.5 (10.0) | 8.0 (9.7) | 8.3 (9.0) | 6.7 (6.9) | 6.8 (7.2) | 6.6 (8.4) |
| walks | 19.0 (23.4) | 21.4 (21.8) | 11.8 (15.6) | 14.7 (15.0) | 14.4 (16.0) | 10.1 (13.8) |
| scopes | 4.1 (4.5) | 4.9 (5.1) | 1.0 (1.3) | 3.3 (3.4) | 3.2 (3.3) | 1.0 (1.2) |
| sorts | 4.1 (4.4) | 4.2 (4.3) | 3.7 (4.1) | 3.8 (4.2) | 3.9 (4.2) | 3.7 (3.9) |

- *The interpreter of a VM with the JIT.* It tested a flag at each instruction: 15% slower in `typed.py`
  than one without, and 23% more instructions (valgrind). Switched off, it is now as fast as one without,
  and runs no more instructions (3,030 million without, 2,963 off).
- *The interpreter itself* jumps from the end of each common instruction to the next one's code, no more
  from one place: 1.2 times as fast in `typed.py` and `dyn.py` by the same number of instructions, as each
  of the jumps is predicted by itself. It is more code (9 KB), so a board's VM keeps the one jump.
- The programs of the tests that run longer than 10 ms take up to 2 ms more with the JIT than without:
  the compiles of a program that ends before they pay.

## 4. Size and compile time

| | |
|---|---|
| stencils | 526, 41.6 KB of machine code, 2,720 holes |
| shvm's text | 2,401,277 bytes; with the JIT 2,563,564 (+162 KB, of which the dispatch loop's second copy is about 50) |
| building the stencils | about a second with clang 18 |
| dynamic calls and operations (section 3) | shvm's text +20 KB, a board's VM -64 bytes; compiled code Richards 47 to 61 KB, CD 124 to 161, duum 661 to 1,052 (its hot part 394 to 427) |
| compiled code | 45 to 65 bytes an instruction, 80 to 100 of dynamic code (`typed.py`: 323 instructions, 16.9 KB; `aobench`: 679, 30.2 KB) |
| memory beside the code | 8 bytes a word of bytecode (the entry table) and 16 bytes a dynamic attribute or method call |

A compile takes 20 to 40 µs a function, about 15 of them the system's (`mmap`, `mprotect`, `mremap`): with
two `mprotect`s, which would take the right to execute from code that runs, it was about 10. The
threshold is 1,000 for this: a function pays its compile back after some hundreds of calls. The benchmarks
of section 3 take the same time within 5% from 100 to 2,000, and the tests' short programs less with 1,000
than with 100 (`std_argparse`, 13 ms: 4 ms more than interpreted with 100, 1 ms with 1,000).

## 5. What helped and what did not

Each against the JIT without it, the fastest of 21 runs or more.

| | geometric mean | where |
|---|---|---|
| `t` and `f` passed between stencils | +13% | nbody +51%, int_loop +35%, matmul +26% |
| constants as immediates, `%` by a power of two as a mask | +5% | int_loop +101%; elsewhere noise to +12% |
| fields at offsets known when compiling, and `math.sqrt` as a stencil (measured together; medians of 5 runs) | | nbody from 66 to 30 ms; others within the noise |
| **a second float register** (`g`) | **+4%, not kept** | float_loop +29%, everything else within 10% either way |
| **tuning the threshold** | **nothing** | |

- The second float register needed 99 more stencils (410 to 509) for one benchmark. More registers is what an
  optimising tier with a register allocator would do; variants per stencil grow as a power.
- The calls of function values first left to the interpreter; a helper that pushes the frame
  (`PUSHED`) made `closures` go from 1.3 to 2.1 times the interpreter's speed.
- Two mistakes in this kind of code are worth knowing. A vtable slot scaled twice crashed only the
  programs that call through a vtable; and clang gives a stencil's hot path the saves of registers that
  only its slow call needs, so a slow call goes in a stencil of its own, reached by a tail call.

Not tried: inlining small callees.

### The same JIT, faster (2026-12-30)

What was left to gain without another tier: measured against 0.4's JIT on one machine (4 CPUs, shared), the VMs taking turns, the fastest of
14 runs or more in milliseconds. Every other part of `bench/vm_jit` is within 5% (`float_loop` too, whose code is the same: it takes 4% longer or not by where in
the cache it is, and 1.00 of the time at the place it had). CPython is 3.14.6 without its JIT.

| ms | before | now | | CPython |
|---|---|---|---|---|
| operators: `a + b`, a class with `__add__` | 25.1 | 7.6 | 3.3 | 20.2 |
| called_objects: `f(i)`, a class with `__call__` | 22.8 | 8.6 | 2.7 | 28.4 |
| digits: `x % 10`, `x // 10` | 4.3 | 2.1 | 2.1 | 30.2 |
| tuples: `return a, b` | 8.9 | 5.6 | 1.6 | 38.3 |
| chain: lists of new nodes | 6.6 | 4.6 | 1.4 | 31.4 |
| objects, bintrees, aobench | 11.4, 34.9, 20.8 | 8.7, 28.3, 18.2 | 1.31, 1.23, 1.14 | |
| fibonacci: `a, b = b, a + b` of big ints | 6.8 | 5.8 | 1.17 | 6.2 |
| generators, comprehensions | 7.5, 6.4 | 6.9, 5.7 | 1.09, 1.12 | |
| strings, walks (a dict's) | 9.0, 9.2 | 8.4, 8.4 | 1.07, 1.10 | |
| pyperformance's chaos, richards | 12.0, 3.66 | 8.7, 2.93 | 1.37, 1.25 | |
| its deltablue, nqueens, fannkuch, nbody | 1.12, 35.4, 126, 8.4 | 1.05, 33.7, 124, 8.4 | 1.06, 1.05, 1.02, 1.01 | |

- **An operator's method** ran in a dispatch loop of its own, under a host entry: 126 ns for a `a + b` that was 16 ns as `a.plus(b)`. `OPER`, the
  cold code of the arithmetic of dynamic code, pushes the method's frame (`h_oper`), above the caller's registers, so that the operands are still
  there when it returns `NotImplemented` (`operator_result`: the reflected method, then what the runtime does). What a class has for an operation is remembered by the class and the operation
  (`Found`). Left to the runtime: two objects of two classes, enums, dicts, sets, the modules whose methods decline by an exception, generators. A
  `__call__` is pushed as a method is (`call_method`).
- **Shared stencils.** `OPERS`, `OPERATED` and `LEAVES` are in the cache once, after the constants; an instruction's cold code is 15 bytes that lead there, for
  the 116 of `KEEP`. With one for each instruction the check of "functions defined anew" had failed (6,773 bytes of the cache for 5,714; now 5,325).
- **Cells of the heap.** `NEW_0` to `NEW_4` (objects of up to 80 bytes) and `TUPLE_1` to `TUPLE_4` do what `gc::allocate` does in it, while no mark and no sweep is under way and no step comes
  due; else, and with the mini collector, the function. `gc::allocate` itself divided by the cell's size where that is not a constant, the
  hottest place of `new_tuple` and `snk_rt_big_new`: it multiplies by the inverse that each page has. An object made so is not in the count that
  `host_call` compares to report a host's function that made objects of the program: one that calls the program back, which makes nothing else, is not reported.
- **`//` and `%` by a constant** below 2**31: the upper half of a product with 2**64 / K, exact for a word below 2**32; above, a division.
- **`DYNTO`** of a class, a str, a bool, or one of the first two and None has `UNBOX`'s stencils: 13% of richards's time was `dyn_to`.
- **A `for` over a generator** resumes and suspends it by two functions that call none and so save no registers.
- **`CALLN`** calls the native with no helper between; `a, b = b, a + b` makes no tuple (the compiler's; the interpreter gains too).

- **Lists of fixed-width items** (`list[u8]` to `list[f32]`). `LGETV`, `LSETV` and `LAPPENDV` did not say the kind of the list, and each was a call of a helper that looked for it by
  a row of comparisons. A word after the instruction names it now (image version 34). It is a hint: the stencil compares the object's type, so that a wrong word costs a call of the
  helper and nothing else. `bench/vm_jit/narrow.py`, the fastest of 15 runs, against the JIT above without it:

| ms | before | now | |
|---|---|---|---|
| bytes_blur: three reads and a store of `u8` | 44.4 | 16.0 | 2.8 |
| total32: reads of `i32` | 17.3 | 5.2 | 3.3 |
| scaled32: reads of `f32` | 18.2 | 6.4 | 2.9 |
| appended: appends of `u8` | 15.7 | 5.8 | 2.7 |

  It costs 3 KB of the VM's text, 15 stencils and 4 bytes of an image for each such instruction. The interpreter, which finds the kind from the object as before, takes the same time. Modules that are loaded
  have none of these instructions: their lists are lists of Anys.
- **Arithmetic of fixed widths.** `a * b` of two `u32` is a call of the native `fixed.op`, whose last argument, a constant, says the operation and the width. Where the JIT knows it, `+ - * & | ^` and the
  conversion (`u8(x)`), of 8, 16 and 32 bits, are two stencils: the operation with no test for overflow, as its low bits are right in any case, and the cut to the width. A big int is the native's, as are `//`,
  `%`, shifts and 64 bits. `f32(x)` is one stencil.
- **`==` and `!=` of strs** (`EQS`, `NES`): one object, another length, another hash where both are known, else up to 32 bytes of text; a longer one is the helper's.

`bench/vm_jit/fixed.py --scale 4`, the fastest of 15 runs, against the JIT above without these and without the kinds of lists; the rest of `bench/vm_jit` takes the same time, and the VM's text is 4 KB larger:

| ms | before | now | |
|---|---|---|---|
| fnv: `^` and `*` of `u32` | 14.7 | 3.5 | 4.2 |
| xorshift: `^`, `+` and shifts of `u32` | 13.3 | 8.0 | 1.7 |
| blur: `u8(x)`, and lists of them | 18.0 | 4.5 | 4.0 |
| dot: `*` and `+` of `i32`, and lists of them | 12.8 | 2.6 | 5.0 |
| mix: `f32(x)`, and lists of them | 9.8 | 2.3 | 4.3 |
| kinds: words compared | 8.1 | 2.6 | 3.1 |

| tried | gain | |
|---|---|---|
| a comparison of dynamic code and the `JF` after it as one stencil | 1.00 | not kept: 38 stencils more, 9 KB |
| `RET` leaves for the collector where a step is due, and every 1,024th time for the rest | fib 1.05 to 1.08, bintrees and aobench 1.02 to 1.04 | not kept: dropped generators are closed later than by the interpreter |
| ... every 64th time as now, asking first whether anything waits | 1.00 | not kept |
| each function's code at the start of a cache line | 1.00 | not kept |

## 6. Tests

| what | result |
|---|---|
| `tests/vm_test.py` with each function compiled at its first call, its host programs too | all OK |
| the corpus's and the VM's own programs, 1,345: compiled at the first call, after 50, with the JIT off, and by a VM without it | all as CPython |
| the same at the first call, the stencils by clang 14, 15, 16, 17, 18, 19 and 20, and the VM itself by GCC 13 | all as CPython |
| the same at the first call under AddressSanitizer (again 2026-12-26: 1,560 programs and `vm_jit_test.py`) | no report; one program out of its 60 s the first time, none since |
| `tests/vm_jit_test.py`: each operation with its operands in each place, on values at the limits; exceptions, recursion, generators (ended, left, closed, sent to), big ints, texts, callbacks | all OK, compiled at once, after 20 calls, and while collecting and moving |
| the same, a collection every 211 allocations with moving | 1,336 the same, 8 out of their 12 s; `gc_module` differs, as it does interpreted so |

The CI runs the corpus compiled at the first call in one job, with `vm_jit_test.py`, and with the JIT off in
another. Not run: other CPUs than this one, clang of another system, `perf` or a debugger's unwinding through
compiled code (it has no unwind information), code freed while a frame is still in it (no program
loads code in a running one yet).

`vm_jit_test.py` found one error that was not the JIT's, since fixed: the shared runtime compared a
negative int with a float wrongly (`num_cmp` in runtime/src/dynamic.cpp). The interpreter's fast path
hid it up to 48 bits.

## 7. What was decided, and what is open

**Decided (2026-12-25): on by default in 0.4 on x86-64 Linux; arm64 and macOS in 0.5** (SPEC.md 10). The
gain on dynamic code was the first reason: it needs no compiler on the user's machine and almost no
warm-up. For typed code a desktop has the C++ path, twice as fast again and more; the JIT matters there for
code that arrives at run time. What had to come first is done:

1. Section 3, "Nothing slower": generators in compiled code, big ints and texts by helpers.
2. The same: a second jump table, and a copy of the loop for a JIT switched off.
3. Section 2, "Threads" and "Freeing". A REPL that defines a function, its caller and a class 150
   times needs 3 KB of the cache, where each definition took 300 to 400 bytes more.

Open:

4. Unwind information, for debuggers and profilers.
5. One source for the fast paths. The stencils repeat what vm.cpp's cases say; the tests above are
   what keeps them equal. Generating both from one description would be the larger change.

An optimising tier is a separate question. These numbers say that it would mostly gain on float
code with many live values (nbody and aobench are 4 and 6 times C++'s time), partly by not
allocating small objects.

## 8. A second target

The compiler in jit.inc, the selection of stencils and the exits are the same everywhere. These differ.

**arm64 (Linux, macOS): built** (2026-12-31). The same stencils.cpp, compiled for arm64 Linux in every case: only the bytes are used, and a
Mac passes these arguments the same way.

- *Holes.* arm64 has no 32-bit displacement. What a register's offset, a number, an address and a word are written with is a macro for each processor at
  the top of stencils.cpp (`REG`, `HS`, `H`, `HP`, `H64`, `NEAR`). A register's offset is in the `ldr` or `str` itself, by inline assembly with a `:lo12:` operand, so a VM
  register costs one instruction. Numbers are `movz` and up to three `movk`; without `_nc` in the relocation jit.inc tests that the number fits, and leaves the function to the
  interpreter where it does not. Variables of the VM are `adrp` and an offset, within 4 GiB.
- *Jumps.* A test of one bit (`tbz`) reaches 32 KiB, less than a function's code may take, so build_stencils.py makes one that leaves its section an `and` into x15
  and a `cbz`, which reach 1 MiB. x15 is kept free for it, and x18, which is the system's on a Mac. A call reaches 128 MiB: a function further away has a jump of 16 bytes at the
  end of the code that calls it (`Far`). `-DSNAKEHEAD_VM_JIT_NO_REACH` makes every call go by one, to test them.
- *The instruction cache* is cleaned before the new pages take their place and again after it, and on Linux `membarrier` (`SYNC_CORE`) makes the other threads' processors
  forget what they had read of freed code.
- *macOS*: the cache is `MAP_JIT` memory, which a thread writes between `pthread_jit_write_protect_np(0)` and `(1)`, with no `mprotect` and no pages apart; then `sys_icache_invalidate`.
  A program signed with the hardened runtime needs the entitlement `com.apple.security.cs.allow-jit`; without it `mmap` refuses and the VM interprets.

| checked | how |
|---|---|
| x86-64 | the stencils' header is the same, byte for byte, as before; `vm_jit_test.py` all OK |
| arm64 Linux | under `qemu-user`: every program of `vm_jit_test.py` as CPython, at once, after 20 calls and while collecting, also with every call by a `Far`. Three of its limits fail for the emulator's sake: the memory held, executable memory refused (qemu makes code itself), and how often a cell is asked while the collector marks, whose steps are timed (x86-64's shvm fails that one under qemu too) |
| arm64 macOS | compiled and linked, with zig's copy of the system's headers; on GitHub's `macos-15` (2027-01-01) one small program ran compiled at its first calls, 23 functions, in a VM signed ad hoc, its stencils by Homebrew's LLVM 18. **Not run**: `vm_jit_test.py`, threads, a program signed with the hardened runtime |
| the stencils' clang, for arm64 | LLVM's 16 to 20 compile them. **Xcode's on GitHub's `macos-15` does not** (2027-01-01: `failed to perform tail call elimination on a call site marked musttail`; why is not known, as it is not to be had here). The builds try Homebrew's `llvm` after it; without one the VM interprets |

**Only a real processor shows** (the CI's jobs `arm64` and `macos`): the instruction cache and `membarrier`, as qemu needs neither; the order of memory between threads; every time; and on
a Mac all of `MAP_JIT`. No time was measured on arm64.

**Windows, x86-64.**

- *Stencils* can stay ELF code with the System V convention, since only their bytes are used: compile
  them with the Linux target, and declare the entry and the helpers `sysv_abi` in the VM. clang and
  clang-cl have that attribute, MSVC does not, so the VM itself would need clang.
- *Memory*: `VirtualAlloc2` with an address range near the module, `VirtualProtect`,
  `FlushInstructionCache`.
- *Fatal errors.* The runtime's fatal errors are `longjmp`s, which on Windows unwind the stack by its tables. The
  compiled code needs entries (`RtlAddFunctionTable`), so the few stencils that call a helper need a
  fixed frame that one entry can describe.
- *Control Flow Guard*, where the host has it on, needs the cache's entries registered as call
  targets.

Windows, by estimate, is mostly work around faults. It was not tried.

## 9. After 0.4: tiers, and a JIT beside compiled code

**Status: nothing built** (2026-12-27). Decided is what 9.10 says; the points of 9.1 are the owner's; the rest is **[Proposed]**.
Marks: **measured** (in these pages, linked), **read** (in the code at `eb2095e7`), *est.* (a guess, to be measured).

**In short.** The baseline JIT stays as it is and becomes the middle one of three tiers. The interpreter and it write down which types come by; an optimising
JIT makes code for those, tests them, and goes back to the interpreter where a test fails. It works on bytecode alone, whoever made that. Types that come
with the bytecode only choose which test is written, so a wrong one costs time and never a fault. Compiled code and the VM share a program
already; what is missing there is a cheaper border. First of all comes a measurement of what the optimising tier can gain at all, which SPEC.md 10 asks for.

### 9.1 The points agreed, held against the code

| point | holds? |
|---|---|
| Typed code compiled ahead of time, the JIT for dynamic code alone | The parts exist: a compiled program holds the VM, its JIT included, for modules that it loads ([vm-in-programs.md](vm-in-programs.md)). **For the program's own dynamic modules it gains little today**: over 12 programs without hints the VM with its JIT takes 1.28 of the compiled programs' time, and is the faster in four (Richards, Permute, Queens, Towers) (**measured**, [bench/README.md](../../bench/README.md), before the cells of four classes, which made Richards faster again). It pays once the optimising tier exists. The unit is a module, not a function (9.6) |
| The interpreter records the types it sees | In part (**read**). It keeps classes, at attributes and methods: the last one in an instruction's slot (`QSlot`), or a table of 256 entries where one pushes out another. The JIT's cells keep four at each instruction. Nothing is kept of operands, parameters, results or items |
| The baseline uses only what a function shows by itself | It uses more, at no cost: the types that the compiler found over the whole program are in the image, as typed instructions and registers' types. It infers nothing itself, and should not |
| Whole-program inference does not run inside the JIT | Holds. It runs before the image is made (`Front`), for each program run from source too, and that is the start's cost (next row) |
| The JIT for source apart from the JIT for bytecode | **Not as two JITs.** `shvm` never sees source or a tree: the compiler is another process, in OCaml until 0.5's port, and hands it an image. The split belongs before the image: how much is inferred when it is made (9.4). And prebuilt bytecode is the one with **more** types, as its inference was paid for at the build |
| Types in bytecode are tested or verified, not trusted | Holds for loaded modules, which are verified whole (`verify_image`). The program's own image is not: `verify_registers` looks at the kind of value that some instructions write. It is trusted as the program's code is. New information is never trusted, in either (9.4) |

### 9.2 What there is, and what stands in the way

Sections 2 to 4 describe it. For what follows these matter (**read**, but where marked):

- **Every result is written to its VM register.** So leaving is a `pc`, any instruction is a way in, the collector finds everything, and an optimiser has nothing to
  gain without giving part of that up. nbody and aobench are at 4 and 6 times C++'s time (**measured**, section 3).
- **What is known ends with the basic block**: one integer and one float are held in machine registers, no test covers the next instruction, no function is inlined.
- **`Any`s are unpacked and packed at each operation.** The one exception is the compiler's: an innermost loop written twice, by types guessed from what the loop
  does ([dynamic-speed.md](dynamic-speed.md), 5). It does not reach values that come out of lists, attributes and calls.
- It compiles on the program's own thread (the baseline alone: the optimising JIT has a thread of its own since 2027-01-01, [mir-thread.md](mir-thread.md)), needs a clang when the VM is built, is for x86-64 Linux, arm64 Linux and macOS, writes each fast path a second time,
  and has no unwind information (section 7). The VM runs one thread, and a program with `threading` loads no modules (9.11).

### 9.3 The tiers

| | interpreter | baseline (today's) | optimising |
|---|---|---|---|
| works on | the image | the image, one function | the image, the record, the functions called where they are small |
| assumes | nothing | the functions it calls and the classes' layouts, which `forget` undoes; for the rest it asks its cells at each instruction | what the record says, tested once where the value comes in |
| values | VM registers | VM registers, two copies in the machine's | machine registers, ints and floats unpacked |
| leaves | | to the interpreter, by `pc` | to the interpreter, by a recipe (9.5) |
| a compile | | 20 to 40 µs a function (**measured**) | not known; it sets the threshold |

**Up.** 1,000 calls and loop rounds to the baseline, as now. The baseline then has a second count, at a function's entry and at loops' back edges: one subtraction in memory each (*est.*; step 1
measures what it costs). A function goes up when the second count ends and its record has not changed over the last part of it. A loop
goes over at its head, in the middle of a run, since everything is in VM registers there.

**Down.** A guard that fails often (the count is measured) throws the code away; the next compile takes the general path at that guard. After a few such compiles the function stays in the baseline for good, so
that no program goes up and down for ever.

**The record** is one for all tiers:

- the baseline's cells as they are, for classes and callees;
- for the operands of an arithmetic operation, an item's index and a value read from a list: a few bits an instruction, ints, floats, others. The path for two ints writes nothing: only
  the float path and the cold code set their bit, so "ints alone" is bits that were never set, and costs the ints nothing;
- for parameters and results: a set of kinds in the function, written by the interpreter's calls and by the first compiled ones, not for ever.

It is the same record that a **build from a recorded run** needs (SPEC.md 10, "After 0.4", item 2). It is written once and serves both.

### 9.4 What the bytecode carries

One format and one JIT; the difference is who made the image:

| made by | types in it today (**read**) | proposed |
|---|---|---|
| `snakehead build --vm`: ahead of time | all that inference over the program found | the same, and hints from a recorded run |
| a run from source (`run`) | the same, and the program waits for it: `check` of a program that imports `argparse` takes 2.3 s (**measured**, [flow-types.md](flow-types.md), 9; how much of it is inference is not known) | an option of the run: for **dynamic** modules no inference over the program and no trying again; the record finds the types while it runs. Typed code is checked as always |
| `build --lib --vm`, for a program that loads it | almost none: its hints are taken off, since the program may pass anything | the hints kept as hints: what the author wrote is a good guess |
| the REPL | none at the prompt | as it is |

An image has the types of registers that hold one variable, of parameters, results, yields, fields and globals, and of what is boxed and unboxed. Beside
that comes one table a function, **hints**: a kind or a class for a parameter, a register at a `pc`, a result; whether a loop is long.

- **A hint chooses the guard and never replaces it.** So a false or hostile one costs a deoptimisation. Only its indexes are checked at load.
- **Proofs do not go in** (an index in range, no other name for a list, cannot raise): nothing would test them at run time. What the optimiser needs of these it finds again within the function.
- The types that instructions rely on already stay as they are: verified in a loaded module, trusted in the program's own image.
- A VM takes images of its own version alone, so the table is one new version (33 today) and no question of compatibility.

### 9.5 Deoptimisation

The hardest part, and wrong in ways that tests of results find late. What helps: the interpreter can go on at any `pc`, and compiled code takes over again at the instruction after.

- **A recipe for each exit**: the `pc`, and for each VM register that is not up to date where its value is (a machine register, the stack, a constant) and what form it has. An int out of 64 bits is packed as an `Any`, a tagged word or
  a big int, a float and a bool likewise. One routine reads all recipes; no code is made for each.
- **An exit is before an instruction that has done nothing yet.** So the interpreter does the whole instruction, its error included, as with today's stencils. After a call that raised, the same recipe is used, with the exception pending.
- **Inlined functions** need their frames: the recipe names them from the outside in, and the exit pushes them. The same for a traceback, `RecursionError`'s count and a collection, which must see what CPython's program would.
- **Objects not made** (they never leave the function) are made at the exit. Last, or not at all.
- **Code that is no longer true** while frames are in it: a function defined anew, a class whose objects hide a method, an image that adds a class. `forget` keeps such code until no frame is its own, which is
  right for the baseline, whose code asks each time. Optimised code must be left at the next return into it: a callee's `RET` jumps to an address in the frame's record (`jret`, **read**), so
  that address is changed to an exit's. No machine stack is rewritten. Where the callee is a helper that ran the program's code, a test of one flag after it does the same.

**Tests, before the optimiser has a single optimisation**: a mode that fails every n-th guard on purpose, over the corpus and `vm_jit_test.py`, against the interpreter; the same with a collection at each safe point; and random programs that mix
types (`tests/dynamic_random_test.py`). A recipe with one register left out, on purpose, must make them fail.

### 9.6 Compiled code and the VM in one program

Built: [vm-in-programs.md](vm-in-programs.md), section 3. What an optimising JIT adds:

| | today | then |
|---|---|---|
| **where a function lives** | a loaded module in the VM, the program's in C++ | the same, by module; the project file names the dynamic modules of the program's that go on the VM (after step 2). Not both forms of one function: its module's variables, `is` of the function and the way back from optimised code are on one side |
| **calls** | 83 ns from the program to the module, 77 the other way (**measured**), by name and `Any`s | the callee in the instruction's cell, and the function that takes a context and `Any`s ([loading.md](loading.md), 4) called at once. Later, for typed functions of ints, floats and objects, one that takes them as they are; the guard has tested them |
| **layouts** | strs, ints, typed lists and exceptions are the same objects. An `Any` is 16 bytes in C++ and a word in the VM; a list of `Any`s that has crossed has C++'s form, and each operation on it calls the runtime | stencils and optimised code for a list in C++'s form; a field of a compiled class by its offset, which the compiler writes into the class's table with the field's type. Neither changes a layout |
| **exceptions** | pending in one context; each side tests after a call | the same. Nothing unwinds a machine stack, so no tables are needed for a right result, only for debuggers (section 7) and on Windows (section 8) |
| **the collector** | VM registers are roots; stores go through the barrier; it moves nothing | **a reference is in its VM register at every call and every safe point**; ints and floats need not be. So there are no stack maps. Under the mini collector, or one that moves young objects, a reference is read again after a call |
| **recursion, Ctrl-C** | one depth for both; loops ask | inlined calls count too |

The price for a program is known: 3.0 MB more of text and about 45 seconds of a first build (**measured**, vm-in-programs.md, 3). It stays an option of the build, as decided. Where no code may be made at run time (iOS, consoles, the web, boards)
the module runs interpreted or is compiled to C++, with the same results.

### 9.7 Safety

- A loaded module is verified before anything of it is compiled. The JIT may take from the image what the check proved, and tests the rest. This keeps memory safe and is no sandbox (loading.md, 6).
- No page is writable and executable at once, as now. The cache has a limit (32 MiB); the optimiser gets one for its time and its code's size, since a function can be written to make it slow.
- Wrong code is the real risk, more than an attack. So: the interpreter is the reference; `SNAKEHEAD_VM_JIT` turns each tier off by itself, for a user who meets a fault; the optimiser is off by default until it has been through a release.

### 9.8 What makes the machine code

| way | for | against |
|---|---|---|
| more stencils | exists; small | a second float register took 99 more stencils for 4% (**measured**, section 5): variants grow as a power |
| an emitter and a register allocator of the VM's own, in C++ | nothing to wait for | x86-64 and arm64 by hand; to be thrown away once the next row exists |
| MIR and its native back end | decided: "it comes with MIR" (SPEC.md 10). One set of passes for the JIT, the C compiler and native code | **neither the back end nor an optimising pass exists** (**read**, `backend/`: an interpreter, WebAssembly and C). It is Python, so the VM would hold it compiled; its size and its time for a function are not known |

Decided: the third for the optimiser (9.10), and steps 0 to 3 before it, which need none. The baseline keeps its stencils: a compile there must stay at some tens of microseconds.

### 9.9 Steps

Each is measured before the next begins.

| | step | gain | risk |
|---|---|---|---|
| 0 | **What is there to gain?** The typed copies of are-we-fast-yet (`bench/awfy/typed.py`) on the VM with today's JIT, against the programs without hints there: what types alone give. Then one of them with its bytecode's work written by hand as the optimiser would | none; it says whether to go on. In compiled code the types give 3.01 times over 12 programs, 10.8 for Richards and 1.0 for Storage (**measured**); those programs were rewritten in more than hints ([ORIGINALS.md](../../bench/ORIGINALS.md)) | none |
| 1 | **The record**, and the second count; `stats` prints both. **Built as a sample, for a run that asks for it** ([bytecode-aot.md](bytecode-aot.md), 5.2) | none alone; the recorded build needs it too | low; must cost the baseline nothing that can be measured |
| 2 | **Loops and functions in two versions, made at run time**: behind a test of what the record says, typed instructions with today's stencils; the general code beside them. An exit writes a few registers back as `Any`s, the smallest recipe | the static form of it, with stencils for its instructions, took duum from 60 to 155 frames a second (**measured**, section 3); this one also reaches items, attributes and results. Not estimated | middle |
| 3 | **Small functions inlined** in these versions, with frames in the recipe. `semantic/small.ml` picks them already | not estimated; methods of a few instructions | middle to high: tracebacks, depth |
| 4 | **The optimiser on MIR**: values in machine registers through a loop, tests moved to its head | float code and tight loops, at 4 to 6 times C++'s time today; nothing where the time is the runtime's (section 3's third group) | high; waits for MIR's native back end and for threads in the VM (9.10) |
| 5 | **The border**: cells for calls that cross, lists in C++'s form, fields by offset | the 38 to 83 ns of a crossing | middle. Independent of 1 to 4 |
| 6 | **Hints in the image**; the run from source without inference | a start without warming up; the inference's part of the front end's time | low. After 2 |
| 7 | **Compiling on another thread** | no pause for a long compile; needed by 4 alone | middle: the record is read while it is written |

If step 0 shows little, 5 is still worth doing for loaded modules, and the recorded build takes the place of 2 to 4.

**Not to do**: inference over the program in the VM; a second JIT for source; both forms of one function; proofs from an image taken as true; an exit in the middle of an instruction.

### 9.10 Decided

By the owner, 2026-12-27:

1. **The order** of SPEC.md 10 stays: the build from a recorded run before the JIT. Steps 0 and 1 come first and serve both, with one record.
2. **The optimiser waits for MIR's native back end.** The VM gets no emitter of its own before that.
3. **A run from source without inference over the program** is an option, for dynamic modules. The default stays as it is until the gain is measured.
4. **The program's own dynamic modules on the VM**: named one by one in the project file, and only after step 2.
5. **Threads** are not part of this work, and it must not stand in their way (9.11). Threads in the VM are an item of their own (SPEC.md 10), so that a program with `threading` does not stay without the VM and its JIT. **It comes after 0.4 and before the optimising JIT** (step 4 of 9.9), which is then designed with threads from the start. Until then the VM gets no new state that is one for the whole process.

### 9.11 Threads: what this work keeps open

Today the VM runs one thread. The frames, the registers and their counts (`nframes`, `regs_used`, `return_count`) are one for the whole VM, and their addresses are in the stencils (section 2, "Threads"). The item
of its own makes them one record a thread, reached from the frame or the context. It comes before step 4. Until then, for what is built here (the first rule is decided, the others **[Proposed]**):

- **No new state for the whole process, and no address of it in new code.** What a thread has of its own (the second count's step, an exit's scratch room, the exception pending) is reached from the frame.
- **The record and the counts may be written by two threads at once**: each entry is one word, a class and what belongs to it together, as a cell is now. A lost count or bit costs time alone, since the record is never a proof.
- **Code is made known when it is whole**, under the lock that whoever compiles holds, as now.
- **A thread can be stopped at every safe point of optimised code**, with its references in VM registers (9.6). So a collection on another thread needs no more than one on its own.
- **Leaving code that is no longer true** changes `jret` in the frames of every thread, so it is done while the others are stopped.
- **What a guard proved of an object that other threads can reach ends at a safe point**, and its fields are read again there.

## Optimisations to take up

From a review of a catalogue of optimisation passes (<https://optdict.kumagi.com/>), 2026-12-26: what Snakehead does not do yet and could, in the
order of gain for the work. The order is an estimate; none is measured. No further gain for the speed of code without hints was found there.

1. **VM and JIT: small functions inlined** (0.5, with the work on the JIT). `semantic/small.ml` picks them already, for C++ alone. A traceback's
   lines and the recursion's depth stay as they are.
2. **JIT: `//` and `%` by a constant** as a multiplication and a shift: done (section 5).
3. **VM and JIT: a jump by a table** for a chain of `if`/`elif` or a `match` over int constants (0.5).
4. **VM and JIT: `len()`, globals and fields read once before a loop** that calls nothing (with the JIT). `semantic/touches.ml` knows what may
   change them. In a build with threads they are still read again at each round, as now.
5. **C++ and VM: an object made on the heap only on the paths where it escapes** (partial escape analysis, on the HIR; 0.5 or later). First count
   why `--report=escapes` leaves objects on the heap.
6. **VM: constants folded** (small, of little weight).

Not taken, since they change results: `x**2` as `x*x` for floats, fused multiply-add and other orders of float operations, and tail calls (a
traceback would lose its lines).
