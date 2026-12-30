# MIR's JIT in the VM, a trial

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: an experiment, off by default.** The VM as it is built today does not hold it. It puts together what the other trials made: the translation with guards ([mir-step4.md](mir-step4.md), [mir-any.md](mir-any.md)), machine code ([mir-x64.md](mir-x64.md)) and the short way ([mir-fast.md](mir-fast.md)).

- **It runs, and the loops it takes are 1.5 to 4.8 times as fast** as with today's JIT alone.
- **It takes loops on numbers and reads of typed lists.** Of 14 benchmark parts 6 have none of their time there and stay as they were.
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
- **It calls nothing and makes no object.** So it needs no word with the collector, and no exception can start in it.
- **What an `Any` is taken to be** is what the register holds when the loop is compiled. That stands in for the record of types, which is not built. An `Any` from a list has nothing of the kind, so such an instruction ends the unit.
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

Stores of ints and objects in lists (they need the collector's barrier), fields, strs, dicts, calls. More than 62 registers in a function. arm64. The thread. The program's first image is read whole; a loaded module's as well.

How to try it:

```
python backend/vm/build.py --snakehead EXE -o DIR
SNAKEHEAD_VM_MIR=1000,stats,why DIR/shvm prog.shbc     # more in runtime/vm/jit/mir.inc
python backend/vm/test.py --shvm DIR/shvm --snakehead EXE random --seeds 100 --lists
```
