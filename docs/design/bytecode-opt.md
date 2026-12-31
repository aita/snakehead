# Small functions and objects taken out of the VM's bytecode: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), but for section 7, which is built for 0.5. It is a prototype beside the compiler: `tools/vm_shrink/shrink.py` reads an image (`.shbc`) and writes another that any
shvm runs. **Section 7 is what came next**: the calls alone, in the compiler itself, for 0.5 and on by default. For sections 1 to 6 the compiler, the VM and the JIT are as they were. It tries points 1 and 5 of "Optimisations to take up" in [jit.md](jit.md), without MIR and without making machine code.

**Result.**
- **On programs made for it the gain is large**: `objects` takes 2.4 ms in place of 25 with the JIT, and 8.5 in place of 56 interpreted.
- **On 32 public benchmark programs it is 6 to 10%** (geometric mean). Nine gain 5% or more, the best 1.5 times. Nearly all comes from the calls.
- **Objects that need not be made hardly occur there**: one of the 14 programs of are-we-fast-yet, with hints, has 16 of 77; the others none or one.
- **With functions that may raise it would be 12 to 19%.** That needs the VM to know the frames that are gone, for tracebacks.

## 1. What it does

| pass | |
|---|---|
| **calls** | a `CALL` of a known function of at most 60 instructions, without a loop, a handler or a generator, and in which nothing can raise. Its registers are where its frame's would be, so arguments are not copied |
| **objects** | a `NEW` or a `NEWTUP` whose object is only read, written and moved within the function: each field becomes a register. Where ways join, and round a loop, the fields are passed on. SSA is made to find these, not kept |
| **cleaning** | moves passed on, results written where they are wanted, dead and unreachable instructions dropped |

The fields' registers lie under every callee's frame that is left, as such a frame covers what is above it. An object that two names hold is refused where one is written to after they met.

```bash
python tools/vm_shrink/shrink.py IN.shbc -o OUT.shbc     # --no-inline --no-objects --no-clean, --stats; --all: see 3
python tests/vm_shrink_test.py --shvm SHVM --seeds 200 [IMAGE.shbc...]
```

## 2. Speed

A shared machine with 4 CPUs. The shvm is the one of `claude/05-trace-jit` with its upper tiers off.

**Programs made for it** (one run of each, ms; `typed.py`, `ways.py`, `calls.py`, `dyn.py` at scale 2, `aobench` 48 × 48):

| | interpreter | shrunk | JIT | shrunk |
|---|---|---|---|---|
| objects | 55.9 | 8.5 | 25.3 | 2.4 |
| dropped | 35.0 | 4.5 | 16.2 | 1.6 |
| carried | 52.2 | 5.6 | 24.8 | 4.4 |
| tuples | 13.0 | 4.2 | 6.6 | 1.5 |
| dobjects, without hints | 34.1 | 13.0 | 9.8 | 5.1 |
| nearest | 5.5 | 2.7 | 1.6 | 0.7 |
| dice | 32.6 | 24.2 | 8.1 | 5.6 |
| aobench | 51.3 | 29.1 | 20.9 | 13.5 |
| loops without calls | | the same | | the same |

**Public programs**: are-we-fast-yet (14, and 12 of them with hints) and six of pyperformance, at the commits that `bench/` pins. How many times as fast, geometric mean, the fastest of 10 runs with the JIT, of one interpreted:

| | cleaning alone | and calls | and objects | functions that may raise too |
|---|---|---|---|---|
| JIT, 20 without hints | 1.01 | 1.06 | **1.06** | 1.12 |
| JIT, 12 with hints | 1.01 | 1.09 | **1.10** | 1.19 |
| interpreted, without hints | | | 1.06 | 1.14 |
| interpreted, with hints | | | 1.09 | 1.22 |

| the JIT, ms | as it was | shrunk | with those that may raise |
|---|---|---|---|
| Bounce | 164.9 | 105.5 | 105.8 |
| Richards | 253.1 | 214.3 | 203.5 |
| Richards, with hints | 142.1 | 107.1 | 94.0 |
| CD, with hints | 87.2 | 68.4 | 68.0 |
| pyperformance's richards | 3.7 | 2.8 | 2.6 |
| CD | 149.9 | 138.8 | 133.4 |
| Queens, with hints | 49.7 | 50.6 | 29.2 |
| Towers, with hints | 24.3 | 23.8 | 18.5 |
| Mandelbrot, NBody, Sieve, List, fannkuch, nqueens | | the same | the same |

**Beside the upper tiers of the other two experiments**, on the same 32 programs (the fastest of 5):

| times as fast as the JIT | without hints | with hints | from, to |
|---|---|---|---|
| shrunk | 1.06 | 1.09 | 0.97, 1.54 |
| the loop tier (`opt-jit.md` on `claude/05-opt-jit`) | 1.17 | 1.32 | 0.94, 3.04 |
| the loop tier, shrunk | 1.20 | 1.35 | 0.96, 3.06 |
| tracing | 1.24 | 1.64 | 0.77, 4.18 |
| tracing, shrunk | 1.22 | 1.42 | 0.78, 3.98 |

- **The two do not add up yet.** Bounce takes 81 ms with the loop tier, and 109 when it is shrunk first: a function taken in loses its registers' types, by which the tiers and the JIT find a field's place. Keeping the
  types, or saying the class in the instruction, would be the first thing to mend.
- **Tracing is not safe on whole programs**: Richards and Storage with hints are 0.77 times as fast as with the JIT alone.

## 3. How often there is something to do

1,669 images of the corpora and the test programs, the standard modules in them counted each time:

| | |
|---|---|
| calls of a known function | 120,666; **13% taken in**. 61% with functions that may raise, the images then 26% larger |
| calls by a class's table | 10,321, none taken in |
| `NEW` | 17,884; **1.5% gone** |
| the code | 9% fewer words, mostly unreachable ones |

What keeps a function out most often: it calls another that stays, a native, or a test of an `Any`'s type. What keeps an object: it is stored, returned, or passed to a function that is not taken in.

**With functions that may raise** (`--all`, to measure with only) 23 of the corpora's programs differ, in the frames of tracebacks and once in the depth at which `RecursionError` comes. No other output differs.

## 4. Is it right?

| | |
|---|---|
| random programs whose objects stay, are carried, met, stored into under two names, one in another | 1,400 the same, interpreted and compiled, 600 of them with the last version; 150 more on the mini collector |
| 1,667 programs of the corpora | the same, tracebacks too; 3 more differ from themselves, 3 are not read (a class with reflection's facts) |
| the public programs, which check their results | all right |
| the prototype broken on purpose in five ways | four noticed; the fifth it refuses itself |

**The first random programs were no test at all**: each loop was in a `try`, where no object is ever taken out, and they passed with the prototype broken. The ones above were written after that.

**Not the same as before**: a function taken in counts no level of the recursion limit, so `RecursionError` may come one call later. No program of the corpora shows it without `--all`.
**Not tried**: the REPL and modules loaded at run time, which may define a function anew; a board; the check of images from outside (`--verify`).

## 5. What it would cost

| | |
|---|---|
| code | 890 lines of Python here, with reading and writing the image. In the compiler perhaps as many of OCaml, one pass on a function's instructions before `write_func`; a guess |
| the VM | nothing. For functions that may raise: a table of the calls that are gone, read when a traceback is made, and a rule for the depth |
| at run time | no compiling, no more memory; works interpreted, on every processor and on boards |
| upkeep | what each instruction reads and writes, once more; a new instruction needs a line, and is refused without |
| the compiler's time | not measured: the prototype is Python, 0.3 s for the largest of the public programs |

## 6. Worth taking in? (**[Proposed]**)

1. **Taking in calls: yes, if functions that may raise come too.** 12 to 19% on whole programs, more interpreted, for no cost at run time. Without them 6 to 10%, which alone is a middling return for a new pass.
2. **Objects as registers: not for itself.** It is a tenth of the gain on whole programs at most. It is worth its lines only for programs of small value objects (vectors, pairs), where it gives 5 to 10 times.
   It is about 200 lines once the calls are there, so it may follow.
3. **It takes nothing from MIR**: the frames that are gone, the depth and the types of a function taken in are needed there too, and the order would be the same.
4. **For speed on numbers and on dynamic code it is no substitute** for a tier above the JIT, which gives 17 to 32% on the same programs.

**Next**, if it goes on: the table of frames in the VM, then the calls alone in `vmgen.ml`, measured on the same 32 programs; the class of a field's object kept in the instruction.

## 7. The calls, in the compiler

**For 0.5, on by default** (the owner, 2026-12-30: 「0.5 で有効にする」). `SNAKEHEAD_VM_INLINE=0` set when a program is compiled for the VM leaves it out: the image is then the same bytes as the 0.4 branch's (631 programs compared).
Functions that may raise are taken in too; objects are left alone.

**Result.** The 32 public programs of section 2 are **1.11 times as fast without hints and 1.17 times with** in the JIT, and as much interpreted. The best gains 1.9 times; what is below 1 is within the noise (0.97). Every output,
traceback and recursion depth that was compared is the same.

| | |
|---|---|
| `compiler/ocaml/src/vm/inline.ml` | the pass, some 460 lines, on the functions as `vmgen.ml` made them, before anything is written |
| `vmgen.ml` | a function is kept as it is (`Inline.raw`) until the image is written, and which natives and types are harmless |
| `compiler/python/vm/inline.py` | the same in the port of the compiler ([self-hosting-vm.md](self-hosting-vm.md)); a change in one is made in both, and `tests/selfhost_test.py` compares the images |
| `runtime/vm/vm.cpp` | 45 lines: a traceback's entries of the frames that are gone. No new instruction, no new image version |

**Which functions.** At most 60 instructions, no loop, no handler, no generator, and **nothing in it that may run the program's code or a host's**, once the functions it called are in: no call, no operation of an `Any`, no `==` or
`str()` of an object, no native but the plain ones (`math`, strs, ints).

- **So the recursion limit is exact for every frame that is left**: none ever stood above one that is gone. SPEC.md 4.3 has decided the same for the C++ path: a function that calls nothing counts no depth. A first version without this
  rule let a recursion go twice as deep.
- **At the very limit** the small function itself runs, where CPython raises (SPEC.md 8.1, item 3).
- **It costs no speed**: functions that call too gave 1.12 and 1.19 in the first version.

**An argument** copied from a register of the caller's is that register in what is taken in, where nothing writes either since and no other way joins before the call. The copy goes, and the JIT knows the type of the object that is worked on. The
first version lost it, and `Bounce` was slower with the loop tier than without this.

**Tracebacks.** An instruction's line, in the table that is there, may be a mark and a place at the table's end instead: the function it is of, the line in it, and the line of the call, which may be such a mark again, of an earlier place. It is read
only when an exception passes.

**A module that a program loads** is compiled as before, and so is a program that loads any, and the REPL. An image from outside with such a mark is refused (`verify.cpp`).
**For a board** (`--uses`), and with `SNAKEHEAD_VM_INLINE=small`, only functions of at most 6 instructions are taken in, which take about as much room as their call.

| the JIT, ms, the fastest of 7 | as it was | taken in | the loop tier | both |
|---|---|---|---|---|
| Queens, with hints | 50.1 | 27.0 | 52.6 | 28.0 |
| Bounce, with hints | 162.9 | 101.2 | 67.8 | 63.5 |
| Bounce | 161.6 | 101.7 | 79.2 | 63.8 |
| Richards, with hints | 141.1 | 100.0 | 145.6 | 97.8 |
| Towers, with hints | 24.3 | 18.3 | 24.4 | 18.1 |
| pyperformance's richards | 3.7 | 2.8 | 3.7 | 2.8 |
| CD, with hints | 87.0 | 75.0 | 87.6 | 73.5 |
| Mandelbrot, NBody, Sieve, nqueens, fannkuch | | the same | | |
| **geometric mean, without hints** | | 1.13 | 1.18 | **1.29** |
| **with hints** | | 1.18 | 1.33 | **1.54** |

(Measured before the rule on `Any`s, with the shvm of `claude/05-trace-jit`.)

| what it costs | |
|---|---|
| images | 7% larger over the 32 programs |
| compiling | 9 to 39 ms more a program, of 0.05 to 1.7 s; the first version took 28 to 77 |
| the VM | nothing at run time |

**Is it right?** `tests/vm_inline_test.py`: each program compiled with and without, run interpreted and compiled.

| | |
|---|---|
| the corpora, 1,723 programs that compile | 1,243 the same, 477 with nothing taken in, 3 differ from themselves |
| random programs, half of them functions in one another that raise, with the traceback printed | 500 the same, 200 more on the mini collector |
| `tests/vm_test.py`, `tests/vm_jit_test.py`, with it on and off | pass |
| `tests/selfhost_test.py --compiled`: the port's images against the compiler's, on CPython and compiled | 1,893 the same, none differs; 52 not ported before either |
| `tests/loading_test.py`; a module's image with a mark put in | passes; refused |

- **The corpora found an error that the random programs had not**: an argument `x if c else y`, whose two ways meet right before the call. Such arguments were then added to the random programs: 43 of 100 showed it, and none of 700 once it was mended.
- **Not tried on a real board**, nor under AddressSanitizer.

**The place of an instruction taken in** can be had to the line only: the function it is of, the line in it and the lines of the calls. When the JIT's record is written out (step P1 of `bytecode-aot.md` 5.1, on
`claude/05-bytecode-design`), a place there is a line from the function's start, a column and an operation, so the marks need the column and the operation too. Not done.

**Left for later**: methods by a class's table (`CALLV`).

## 8. Strs that grow in place

`s += t` and `s = s + a + b` of a `str` local in a loop put the text into the str's own object where nothing but the local holds it, as compiled code
does (`lower/eager.ml`, `snakehead::own::append`). Before, each made a new str of the whole text: 20,000 appends of a character took 1.15 µs each
on the VM and more the longer the str (3.4 µs at 100,000); now 13 ns at every length (17 ns interpreted; CPython 3.13: 38 ns).

Two instructions (image version 35): `APPEND s, t, room` and `SHARE s, room`. The room is a register beside the local's: the bytes that the object may
hold, or 0 where it may be held elsewhere too, so that the next `APPEND` copies. `Inline.grow` finds where, by registers, after all else is done
to a function's code: a local that a `CONCAT` in a loop adds to. An instruction that only looks at the text (`looks_at`, `looks_native`, a copy for the window of one that
does) leaves the room; before every other read of the local stands a `SHARE`, and after a write of another value the room is set to 0. So a read that the pass does
not know is safe. `s = s + a + f(x)` is two `APPEND`s only where no handler of the function can see `s` when `f` raises.

Not so: a generator's locals, a module's variables, a field (`self.s += t`), as in compiled code; and the code of a module that a program loads, which
`verify.cpp` proves before it runs: it would have to prove that no one else holds the object, and refuses both instructions. `SNAKEHEAD_VM_INLINE=0` does not turn this off.

`python tests/str_grow_random_test.py` compares random functions that keep, look at and lengthen strs with CPython.
