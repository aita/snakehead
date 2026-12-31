# MIR's JIT in the VM, a trial

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: an experiment, off by default.** The VM as it is built today does not hold it. It puts together what the other trials made: the translation with guards ([mir-step4.md](mir-step4.md), [mir-any.md](mir-any.md)), machine code ([mir-x64.md](mir-x64.md)) and the short way ([mir-fast.md](mir-fast.md)).

- **It runs, and the loops it takes are 1.5 to 4.8 times as fast** as with today's JIT alone.
- **It takes loops on numbers, objects, lists, strs and dicts, with the short functions they call** (since 2026-12-30, section 6; the figures of sections 2 and 3 are from before: numbers and reads of typed lists). What it does not take: a call of a long or a recursive function, or of one that cannot be told.
- **Right on 1,800 random programs and 1,709 of the repository's**, after the errors of mine that these tests found.
- **It is large**: 2.8 MB more in the VM. Nothing was done about that.

## 1. How

```text
 today's JIT compiles a function; at the head of each loop it counts
   the count ends --> request: the image, function, pc, the registers' words
                      the compiler (Python, compiled by Snakehead) --> bytes, and where addresses go
   the VM puts the code in its cache, and enters it at that loop's head from then on
 the code ends: it writes back the registers it changed, and answers the pc from which the interpreter goes on
```

- **A unit is one loop**, those within it included (`snkpy/unit.py`). It is the guarded form of the translation. In place of a call of the general form, leaving writes registers and gives a pc. Nothing in MIR or its passes changed for that: these are stores and a `return`.
- **It leaves** where a guard fails, where the loop ends, before an instruction it has no code for, and at a loop's head if the VM wants a safe point.
- **It runs no code of the program but what was put into it**, so the collector took no step while it ran. (At first it called nothing at all; section 6. Since [mir-functions.md](mir-functions.md), section 16, the collector does take steps while code is under way, and scans the C stack for it.)
- **What an `Any` is taken to be** is what the register holds when the loop is compiled. That stands in for the record of types, which is not built. An `Any` from a list, a field or a global is recorded as the code runs (section 6).
- **After 200 failed guards, or as many instructions that it has no code for, the code is dropped**, and the loop is compiled again for what it holds then, three times at most.
- The compiler and a runtime of its own are one object in the VM that shows two functions, as in step 0 (`backend/vm/build.py`).

**It is made ready for a thread** ([mir-thread.md](mir-thread.md)): numbers go in and come out, no pointer of the VM's is followed, and the code cache's lock is held only while the code is put in place. The thread, and the count of what changed meanwhile, are not built.

## 2. How fast

Whole programs, beside CPython and PyPy: [mir-bench.md](mir-bench.md).

Milliseconds, the fastest of 7, two runs on a noisy machine, compiling included (`bench/vm_jit/typed.py 3`, `anys.py 20`):

| | today's JIT | with MIR's | |
|---|---|---|---|
| turns: an int that becomes a float | 34, 41 | 8.0, 8.4 | **4.2, 4.8** |
| mandel | 16, 20 | 4.3, 4.5 | **3.7, 4.4** |
| poly, of floats | 31, 36 | 9.6, 10.7 | **3.2, 3.4** |
| float_loop | 38, 42 | 18, 18 | 2.1, 2.3 |
| int_loop | 13, 14 | 6.5, 6.5 | 2.0, 2.2 |
| collatz | 51, 61 | 32, 35 | 1.6, 1.7 |
| poly, of ints | 24, 26 | 14, 16 | 1.6, 1.6 |
| sieve | 58, 60 | 39, 40 | 1.5, 1.5 |
| matmul | 95, 104 | 85, 86 | 1.1, 1.2 |
| fib, words, objects | | | 1.0 to 1.2 |
| a list's sum, `Any`s | 23 to 30 | 27 to 33 | **0.8 to 1.0** |

- **The last three rows are loops with calls, objects, or `Any`s from a list**: refused, as each round would leave. Those that are refused still count their rounds, which may be what the last row pays; that was not looked into.
- `collatz` and `poly` of ints are slower than the same code outside the VM (24 to 30, and 5 to 9 ms). The polls and the test for 48 bits are part of it. How much of it was not measured.

**Compiling**, with ints of 64 bits in the compiler:

| | |
|---|---|
| a loop, 300 of them one after another | 0.43 to 0.6 ms (19 guards each) |
| the first | 1.0 to 2.4 ms |
| starting the compiler and reading the image | 5 to 12 ms, once |
| a program with 300 such loops that each run briefly | 27 ms without, 158 with |

- **That is longer than in [mir-fast.md](mir-fast.md)**: there one function was compiled again and again. Here each is new, the caches are cold, and the types of the whole function are found first.
- **So a loop has to be hot indeed**, or the thread has to come. The threshold here is 1,000 rounds, which was not tuned.
- Reading the image is a trial's way: the VM has it all in memory, and should give what is asked for.

## 3. Is it right?

`backend/vm/test.py`, against the interpreter, each program in 7 to 9 ways: with 2, 3 and 4 registers of each kind, with each guard or a chosen one failing every so many times:

| | |
|---|---|
| random programs: numbers; with lists; without hints, ints and floats mixed | 1,782 the same, 16 too slow, 2 that do not compile. 20,000 loops compiled. (The third error below was mended after 1,200 of them) |
| the two loops of step 0, each guard in turn | 146 ways, none differs |
| `tests/corpus`, `tests/cases`, `tests/vm/cases`, 3 ways | 1,709 the same; 9 differ from themselves; 111 do not compile for the VM; 1 prints a set, whose order is another in each run |
| of those, programs with a loop that was compiled | **217**, 1,986 loops |
| `tests/vm_jit_test.py`, by this VM with loops compiled at once, and by one without the compiler in it | all right |
| a register that is not written back, on purpose | 47 of 58 programs noticed |

**What the tests found**, all in the translation and all mended:

1. An int read from a list was taken to be a small one.
2. The registers that `yield` and some calls read were not known, so they were not written back.
3. An Enum's member that becomes an `Any` was taken for an int.
4. What the walk over the bytecode cannot tell and what cannot be read at all were one and the same.

Not tested: the stress collector, AddressSanitizer, the VM in a compiled program, a REPL that defines functions anew.

## 4. What it says (**[Proposed]**)

1. **The way holds from bytecode to code that runs in the VM.** What was measured outside is there inside, less some of it.
2. **What it takes matters more now than how good the code is.** In the repository's own programs one in eight has a loop that is taken at all. First the record of types and lists of `Any`s, then fields, then calls.
3. **Calls need an answer.** A loop that calls has either the call's body in it, or a way back into the unit behind the call. Today's units have one way in.
4. **The thread and the size come before it is anything but a trial.** 2.8 MB is nearly as much as the VM (3.2). Before the linker takes out what is not used, 2.35 MB is the compiler's own code, made by `-O3`. The text parser is in it, since the ops are read as text when it starts. `-Oz`, and ops made ready when the VM is built, are to be tried.

## 5. Not done

Calls of long, recursive and several functions, function values, generators; attributes and methods of `Any`s; dicts whose keys are objects. More than 62 registers in a function. arm64. The thread. The program's first image is read whole; a loaded module's as well.

## 6. Objects, `Any`s and calls (2026-12-30)

On the branch `claude/05-mir-objects`. Calls have a page of their own: [mir-calls.md](mir-calls.md).

- **Fields**: where an object's fields start is a number that the VM gives with the request, or it says that this depends (a host's class), and then no field is taken. An exception's fields are left. A field that its class records the writes of (dynamic code's) is asked for its bit first.
- **`None`** is known as such and has no value; it is the word 0 where the code is left. **`is`** compares words. Two things of which nothing is known may both be types, which the VM compares in another way: the code is left there.
- **Stores** need the collector's barrier only while it marks. It starts to mark at a safe point alone, and the code has none within: at a loop's head it leaves for one. So a loop that stores references asks once, when it is entered, and is not entered while the collector marks.
- **What an `Any` is** that was just read is not known when the loop is compiled first. That code stores each such word at a place of the loop's, one for each instruction. Where one is wanted as a number it is left, and compiled again at once with what was found, eight times at most. The compiler gets words and never follows one.
- **The VM does the rest that runs no code of the program**: new objects, lists, tuples, the operations on strs, dicts with ints or strs as keys, and the natives whose effects are known (`natives.sig`). The code writes what the instruction reads to the VM's registers, calls one function (`mir_do`), and reads the result. An allocation never collects by itself, so nothing else has to be written.
- **When it is given up**: after 200 failures as before, but at once where the last way out was before an instruction it does not have, as another code would be no better. If it was entered with other types than it was made for, it is compiled for these at once, 8 times at most.

**What the tests found** (all mended):

1. Today's JIT keeps a value in the processor's registers under the name of any VM register that a `MOV` gave it, one that nothing reads later too. So such a one has to be written where the code is left (`find_twins`).
2. A counter that is no declared variable was lost where a handler joins the code: the types there are now those before each instruction that the handler covers.
3. An op that had stored was followed by a forced failure, and was done twice: what stores comes after every guard of an instruction.
4. "The blocks that lead back to the head" were also those of a loop around it, so that an inner loop was given up for what the outer one has.

How to try it:

```
python backend/vm/build.py --snakehead EXE -o DIR
SNAKEHEAD_VM_MIR=1000,stats,why DIR/shvm prog.shbc     # `only=PC`: the loops there alone; more in runtime/vm/jit/mir.inc
python backend/vm/test.py --shvm DIR/shvm --snakehead EXE random --seeds 100 --lists     # or --dynamic, --objects, --calls
```

## 7. What was read is not read again (2026-12-31)

A pass, `snkbe/loads.py`: a load that a path has done already, or whose place was just written, is left out. **It is worth it for one program of the public ones, `Bounce` (1.2 times as fast); for the others nothing can be told from the noise.** So it stays as small as it is, and what comes next is functions as units ([mir-calls.md](mir-calls.md), section 6).

**What was measured first**, before anything was built:

| a round of a loop, ns | as written | the reads taken out by hand |
|---|---:|---:|
| fields that are only read | 1.7 to 1.9 | 1.5 to 1.9 |
| a list in a field, two items | 1.7 to 2.3 | 1.5 to 1.9 |
| two fields read, added to and written | 2.0 to 2.5 | 0.9 to 1.2 (the writes stay) |

A read by itself costs almost nothing. What costs is to read back what the round before wrote. Neither of the hot loops looked at (`Bounce`, `NBody`) does that to a place that could be kept: they go to another object each round, or `NBody` writes the same field of a second object that may be the first.

**And how much of a program's time is in MIR's code** (samples of 1 ms): `Mandelbrot` 100%, `Sieve` 97 to 99, `Bounce` 88, `NBody` 72, `List` 39 to 46, `pyperformance`'s `nbody` 25; the other 21 of the 32 programs at most 19%, most of them under 5. `Permute`, `Queens` and `Towers` are 83 to 97% in today's JIT. **This settles section 4 of [mir-bench.md](mir-bench.md)**: `CD` and `Havlak` stay as they were because their loops in use hold 1 to 19% of the time, not because of what these loops read.

**What it gives**, one VM for both ways, by turns, 11 runs, medians:

| | without, ms | with, ms | |
|---|---:|---:|---:|
| Bounce | 149.8 | 125.3 | **1.20** |
| Bounce, with hints | 156.4 | 124.7 | **1.25** |
| Mandelbrot (the same code: this is the noise) | 42.9 | 43.0 | 1.00 |
| NBody | 44.7 | 45.2 | 0.99 |
| NBody, with hints | 43.9 | 44.5 | 0.99 |
| Sieve | 58.2 | 60.6 | 0.96 |

The code of 237 loops is 3% smaller, and compiling takes as long as before.

- **Two VMs built apart cannot be compared**: `Mandelbrot` with the same bytes showed 0.80. One VM and a switch can.
- **Results that are worked out again** (`x & 1`, a comparison) were left out as well for a trial: no more was gained, so that is not in. An item of a list is therefore still read again: its address is worked out anew.
- **How it knows**: a load or a store says which memory it means, `field`, `global`, `size`, `items`, `vm`, or `fixed`, which nothing writes. One that says nothing, as the polls, is never left out. In `field` and `size` a base is where an object starts, so two offsets are two places. The pass knows no operation of Python's; the caller names these regions. What the VM does for the code writes no object that was there, but for `append` and natives that say so (`vm.do_apart`).

**Is it right?** 900 random programs (893 the same, 5 too slow, 2 that do not compile), the repository's 1,713, and `test.py same`, which is new: one object by two names. It was needed: a pass that forgets that two names may be one object went unseen by 40 random programs with objects. Of five ways to break the pass on purpose the new test finds four. The fifth forgets stores to items, which changes nothing while items are read again.

**Not done**: a value kept in a register around a loop; `sqrt`, a call of the VM's in `NBody`, which spends 22% of its time in the VM (how much of that is `sqrt` was not measured).
