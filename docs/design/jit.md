# A baseline JIT for the register VM, by copy-and-patch

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (checked 2026-12-25). It is a build option for x86-64 Linux, off by default; on by
default is decided, for 0.4 (section 7).

The register VM ([microcontroller.md](microcontroller.md)) interprets. This is an experiment that
gives it a baseline JIT on x86-64 Linux: one stencil per instruction, compiled by clang when the
VM is built, copied into a code cache and patched at run time, as CPython 3.13's JIT does. It
measures what that gains, what it costs, and what a second target would need.

**Result.** Typed code runs 2.9 times as fast as interpreted (1.2 to 7.0), at twice the time of
the compiled C++ path; dynamic code 4.4 times (3.7 to 4.7). Code that is mostly generators, str
building, exceptions or big integers gains nothing and loses up to 9%. Compiling takes about a
microsecond an instruction. The price is 89 KB in the VM, about 2,100 lines, clang at build time and
a second place where each fast path is written. The recommendation is in section 7.

## 1. Use

```bash
python runtime/vm/build.py --jit -o build/vm-jit     # needs clang as --cxx, x86-64 Linux
SNAKEHEAD_VM_JIT=stats build/vm-jit/shvm prog.shbc    # off | N | stats | stats,N
```

`SNAKEHEAD_VM_JIT=N` compiles a function after N calls, returns into it and loop rounds (1,000
by default; 1: at once), `off` interprets, `stats` prints what was compiled and at which instructions
compiled code was left. `SNAKEHEAD_SHVM_JIT=1` in the environment makes build.py act as with
`--jit`, for the shvms that `snakehead vm --run` builds for a program's hosts.

The JIT is for hosts that may make code at run time. It is not for microcontrollers, iOS or
browsers, and jit.inc refuses to compile for them.

## 2. How it works

| file | what it is |
|---|---|
| `runtime/vm/jit/stencils.cpp` | the stencils: a C++ function per instruction and per place its operands are in |
| `runtime/vm/jit/abi.hpp` | the layouts and the answer code that stencils and VM share |
| `runtime/vm/jit/build_stencils.py` | clang to assembly, hot and cold parts, the object's relocations: a header of bytes and holes |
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
- **Heavier instructions** (dicts, natives, strs, `NEW`, function values) call a helper, which does
  what the interpreter's case does with the same runtime functions, and says whether an exception is
  pending; the frame's `ip` is written before each helper.
- **Dynamic code.** Arithmetic and comparisons test for two 48-bit ints, then for floats. An
  attribute or a method call has an inline cache of the last class, in a cell of data.
- **The collector** needs nothing new. VM registers are always written, and what a stencil holds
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
  whole; and an inline cache is one word, a class and what belongs to it, so that it is never read half
  old and half new. What is still one for the whole VM is the interpreter's as much: the frames, the
  registers and their counts (`nframes`, `regs_used`, `return_count`), whose addresses are in the
  stencils. A thread of the VM's own would have them in a record that the frame's points to.
- **Freeing.** Code that names a function defined anew, that function's own, and a REPL's chunk once it has
  run give their place in the cache back, for the next that fits (`forget`, `loaded_after`). A frame may
  still return into such code, or be in a call from it: it waits then until no frame is that
  function's (`free_retired`). Freeing is never wrong, only slower: what is called after all is
  interpreted, and compiled again once it is hot.

## 3. Speed

`bench/vm_jit/measure.py`, the fastest of 15 runs (milliseconds; the median in brackets). A shared
4-CPU virtual machine (Xeon, 2.8 GHz), clang 18, CPython 3.14.6 (a uv build, `PYTHON_JIT=0` and
`1`; `sys._jit.is_enabled()` is true with the second). Medians were up to twice the fastest here, so
ratios use the fastest. `nbody`, `bintrees` and `aobench` are bench/'s programs with smaller sizes.

| ms | interpreter | JIT | C++ | CPython | CPython JIT | interpreter / JIT |
|---|---|---|---|---|---|---|
| fib | 24.8 (32.3) | 5.1 (10.1) | 4.3 (5.1) | 32.8 (58.0) | 32.5 (50.0) | 4.9 |
| float_loop | 37.3 (53.5) | 16.8 (18.8) | 14.7 (15.3) | 107.8 (137.0) | 106.2 (171.2) | 2.2 |
| int_loop | 55.0 (62.7) | 7.9 (11.8) | 4.2 (6.4) | 335.9 (416.3) | 357.5 (455.2) | 7.0 |
| sieve | 73.7 (117.5) | 25.6 (47.6) | 18.0 (24.8) | 224.5 (290.8) | 260.5 (393.1) | 2.9 |
| matmul | 17.7 (33.5) | 5.3 (9.0) | 5.1 (6.0) | 45.9 (52.6) | 63.0 (103.5) | 3.3 |
| words | 32.9 (59.2) | 27.2 (50.2) | 8.9 (12.5) | 39.3 (46.8) | 43.7 (68.0) | 1.2 |
| objects | 54.6 (96.5) | 25.9 (48.0) | 8.1 (14.3) | 100.7 (128.3) | 100.7 (152.5) | 2.1 |
| generators | 12.4 (13.2) | 13.5 (14.3) | 2.3 (2.3) | 20.8 (22.0) | 21.4 (22.3) | 0.9 |
| closures | 11.3 (11.6) | 5.5 (5.8) | 1.8 (1.9) | 26.9 (28.2) | 34.5 (35.9) | 2.1 |
| strings | 20.8 (21.4) | 22.3 (24.3) | 13.1 (13.6) | 22.6 (23.9) | 23.8 (24.3) | 0.9 |
| exceptions | 47.6 (48.4) | 46.4 (49.4) | 4.5 (4.9) | 6.7 (7.0) | 8.1 (8.3) | 1.0 |
| big | 23.5 (24.2) | 25.1 (26.8) | 15.0 (15.7) | 14.9 (16.0) | 18.3 (19.0) | 0.9 |
| arith | 47.3 (52.0) | 10.0 (10.8) | 53.3 (55.8) | 71.6 (76.2) | 80.5 (86.3) | 4.7 |
| dfib | 8.0 (8.2) | 1.7 (1.8) | 7.0 (7.4) | 7.6 (8.4) | 7.5 (7.9) | 4.7 |
| dobjects | 46.3 (51.7) | 10.0 (10.7) | 102.9 (109.4) | 59.0 (67.3) | 81.0 (83.9) | 4.6 |
| dlist | 64.3 (68.1) | 17.2 (18.9) | 65.0 (69.2) | 74.3 (83.7) | 83.8 (93.0) | 3.7 |
| nbody | 117.3 (126.6) | 28.4 (29.3) | 9.5 (11.8) | 430.5 (468.5) | 585.9 (652.1) | 4.1 |
| bintrees | 151.6 (166.9) | 70.2 (75.7) | 37.7 (45.1) | 245.9 (281.5) | 251.8 (279.0) | 2.2 |
| aobench | 95.2 (101.3) | 39.5 (72.5) | 6.9 (10.4) | 331.3 (368.4) | 375.6 (555.3) | 2.4 |

| geometric mean of interpreter / | JIT | C++ | JIT / C++ | CPython / JIT |
|---|---|---|---|---|
| typed (fib to objects, nbody, bintrees, aobench) | 2.9 | 5.8 | 2.0 | 7.1 |
| dynamic (arith to dlist) | 4.4 | 0.8 | 0.2 | 5.3 |
| no stencils (generators to big) | 1.1 | 3.9 | 3.5 | 0.9 |

- `matmul`, `float_loop` and `fib` are within 20% of the C++ path's time, `sieve` 1.4 times it and
  `int_loop` 1.9.
- What remains is the runtime's: `words` is dict lookups, `objects` and `bintrees` allocation. A
  faster JIT would not help those.
- Dynamic code with the JIT was about five times as fast as the same source through the C++ path, whose
  dynamic operations were calls of the runtime then. They are faster since: that path now takes less
  time than the interpreting VM in all five programs of [dynamic-speed.md](dynamic-speed.md),
  section 9 (in four of them where every name is an `Any`). The JIT has not been measured against it again.
- `generators`, `strings` and `big` were 7 to 9% slower than interpreted: they left the compiled code
  every iteration. They do not any more: "Nothing slower" below.
- `exceptions` took 46 ms on the VM then, with or without the JIT, against CPython's 7. Raising was a
  `longjmp` and an entry of the runtime for each; since exceptions are pending values
  ([exceptions.md](exceptions.md)) it is a return from the dispatch loop: "Exceptions" below.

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
| stencils | 420, 30.9 KB of machine code, 2,197 holes |
| shvm's text | 1,452,623 bytes; with the JIT 1,541,910 (+89 KB) |
| building the stencils | 1.3 s with clang 18 |
| compiled code | 40 to 70 bytes an instruction (`typed.py`: 430 instructions, 17.3 KB; `aobench`: 744, 29.7 KB) |
| compiling | 0.36 ms for `typed.py`'s 12 functions, 0.34 ms for `aobench`'s 22: 0.5 to 1.5 µs an instruction, two `mprotect`s a function included |
| memory beside the code | 8 bytes a word of bytecode (the entry table) and 32 bytes a dynamic attribute or method call |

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

Not tried: joining a comparison with the jump after it for dynamic code, inlining allocation, inlining
small callees.

## 6. Tests

| what | result |
|---|---|
| `tests/vm_test.py --corpus` with the JIT, each function compiled at its first call | all OK; 419 of 419 corpus programs as CPython |
| the same without `--corpus`, compiled after 30 | all OK |
| `tests/vm_jit_test.py`: each operation with its operands in each place, on values at the limits; exceptions, recursion, generators (ended, left, closed, sent to), big ints, texts, callbacks | all OK, compiled at once, after 20 calls, and while collecting and moving |
| the VM's 447 test images, a collection every 41 allocations with moving, against the interpreter so | 438 the same; the other 9 ran out of the time limit there and are the same at every 2,003 |

The first two ran the host programs with shvms built with the JIT, module-form hosts included.
Not run: other CPUs than this one, clang other than 18, a sanitizer build, `perf` or a debugger's
unwinding through compiled code (it has no unwind information).

`vm_jit_test.py` found one error that was not the JIT's, since fixed: the shared runtime compared a
negative int with a float wrongly (`num_cmp` in runtime/src/dynamic.cpp). The interpreter's fast path
hid it up to 48 bits.

## 7. Recommendation

**Worth keeping as an option, not yet as a default.** The gain on dynamic code is the reason: it is
where the VM has no other way to be fast (the C++ path was slower there when measured: section 3), and it needs no compiler
on the user's machine and almost no warm-up. For typed code a desktop has the C++ path, twice as fast
again; the JIT matters there only for code that arrives at run time.

**Decided (2026-12-25): on by default in 0.4 on x86-64 Linux; arm64 and macOS in 0.5.** SPEC.md 10 has the order: nothing slower (1 and 2 below), then threads and
freed code (3), then arm64 and macOS (section 8). 4 and 5 are open.

Before it can be on by default:

1. Done (section 3, "Nothing slower"): generators in compiled code, big ints and texts by helpers.
2. Done (the same): a second jump table, and a copy of the loop for a JIT switched off.
3. Done (section 2, "Threads" and "Freeing"). A REPL that defines a function, its caller and a class 150
   times needs 3 KB of the cache, where each definition took 300 to 400 bytes more.
4. Unwind information, for debuggers and profilers.
5. One source for the fast paths. The stencils repeat what vm.cpp's cases say; the tests above are
   what keeps them equal. Generating both from one description would be the larger change.

An optimising tier is a separate question. These numbers say that it would mostly gain on float
code with many live values (nbody and aobench are 3 and 6 times C++'s time), partly by not
allocating small objects.

## 8. A second target

The compiler in jit.inc, the selection of stencils and the exits are the same everywhere. These differ.

**arm64 (Linux, macOS).**

- *Holes.* arm64 has no 32-bit displacement. A register's offset fits the scaled 12-bit field of
  `ldr`/`str` (up to 32 KiB; a frame's registers need 2 KiB), but clang makes an `adrp` and an `add`
  for a symbol's address: each operand would cost two more instructions. Inline assembly with a
  `:lo12:` operand gives the field a relocation (`R_AARCH64_LDST64_ABS_LO12_NC`). Constants need
  `movz`/`movk` (`MOVW_UABS_G0` to `G3`).
- *Relocations* to fill in: those, `CALL26` and `JUMP26` (128 MiB of reach), `CONDBR19` (1 MiB) and
  `ADR_PREL_PG_HI21`. A helper further than 128 MiB needs a trampoline, so the cache must be nearer
  or have one per helper.
- *The instruction cache* must be cleared after a copy (`__builtin___clear_cache`).
- *macOS* wants `MAP_JIT` memory, `pthread_jit_write_protect_np` around the copy in place of
  `mprotect`, and an entitlement in a hardened, signed application.
- *build_stencils.py* parses x86-64 assembly (jumps, their inverses) and x86-64 relocation numbers:
  both per target. Inline assembly in stencils.cpp too (`movabs`, `lea`, `cvtsi2sd`, `sqrtsd`).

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

The estimate is that arm64 is mostly work in build_stencils.py and in stencils.cpp's inline assembly,
and Windows mostly work around faults. Neither was tried.
