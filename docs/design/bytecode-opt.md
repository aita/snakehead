# Small functions and objects taken out of the VM's bytecode: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), on the branch `claude/05-bytecode-opt` alone. It is a prototype beside the compiler: `tools/vm_shrink/shrink.py` reads an image (`.shbc`) and writes another that any
shvm runs. The compiler, the VM and the JIT are as they were. It tries points 1 and 5 of "Optimisations to take up" in [jit.md](jit.md), without MIR and without making machine code.

**Result.**
- **On programs made for it the gain is large**: `objects` takes 2.4 ms in place of 25 with the JIT, and 8.5 in place of 56 interpreted.
- **On 32 public benchmark programs it is 6 to 10%** (geometric mean). Eleven gain 5% or more, the best 1.5 times. Nearly all comes from the calls.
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
- **Tracing is not safe on whole programs**: Richards and Storage with hints are 0.77 to 0.79 times as fast as with the JIT alone.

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
| random programs whose objects stay, are carried, met, stored into under two names, one in another | 1,360 the same, interpreted and compiled, 600 of them with the last version; 150 more on the mini collector |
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
