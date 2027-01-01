# MIR for a JIT: compiling 15 to 54 times as fast

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: an experiment in `backend/`**, which nothing uses; it is not in the VM. The owner: 「jitコンパイルも早くして」 (2026-12-30). [mir-x64.md](mir-x64.md), section 3, had 0.6 to 11 ms for one function. The aim is step 0's budget, 1 µs a value for everything.

- **0.04 to 0.27 ms a function now**, 15 to 54 times as fast, and 0.03 to 0.24 ms with ints of 64 bits in the compiler.
- **That is 1.0 to 1.4 µs a value** with ints of 64 bits, 1.1 to 1.8 without. The aim is nearly met, not met.
- **The code made is as good or a little shorter**, and the results are the same.

## 1. What made it fast

The whole way from bytecode to machine code of one guarded function, µs, compiled by `snakehead build --release`:

| | before | numbers | exits late | small ints known | fewer lists | ints of 64 bits | values |
|---|---|---|---|---|---|---|---|
| int_loop | 2,800 | 263 | 272 | 120 | **103** | 73 | 56 |
| float_loop | 700 | 91 | 100 | 47 | **41** | 32 | 30 |
| fib | 600 | 89 | 86 | 53 | **40** | 36 | 27 |
| poly, of ints | 3,300 | 390 | 302 | 143 | **104** | 91 | 91 |
| poly, of floats | 1,900 | 214 | 178 | 80 | **65** | 56 | 52 |
| collatz | 1,800 | 264 | 271 | 124 | **96** | 85 | 64 |
| mandel | 10,300 | 1,406 | 919 | 347 | **271** | 236 | 170 |
| turns | 10,000 | 1,075 | 591 | 228 | **186** | 155 | 142 |

The first three columns are medians of one run, the others the least of five runs' medians, on a noisy machine: neighbours that differ by 20% say nothing. "Values" are all that the compiler made for the function, with constants and parameters.

1. **A profile found no one place.** Names as strings, a small object for each operand, copies of instructions, and the collector behind them were everywhere.
2. **Numbers** (`snkbe/flat.py`, `shape.py`). A value, an instruction, an edge and a block is a number, and lists say what is known of it. What an instruction is, is a *shape*, made once: no pass compares a name or asks the table. A value that turns out to be another is noted, and not replaced everywhere.
3. **An op's body is made ready once** (a template: expanded, its own tests threaded) and copied with other numbers. While it is copied, what is constant is worked out, and a block with one way in or a parameter that is always the same is not made. So four passes have nothing left to do on the JIT's way.
4. **What a guard leaves with is written last.** Of `mandel`'s 673 instructions 446 only made `Any`s for 30 exits, and most of these guards never fail. Now an exit is written when the ranges are known, if it is still there.
5. **An int that is known to be small is not asked again.** The translation knows it of what a guarded operation gave. No pass was told of it: there are ops for small ints, `fast_add` and its like.
6. **`ranges` looks at a block again only if something it reads changed**, and lets a number grow in steps at a loop's head alone. For all test programs that took a fifth fewer visits for the same code.
7. **Fewer small lists**: 2,600 for a function at first.

## 2. The form

- **It is MIR all the same.** `flatten` and `unflatten` go between it and the named form. The text, the verifier and the interpreter are the named form's, and are what the tests use.
- **There is one `ranges`, one translation and one back end.** The named form's pass calls the same code. The old expander and three small passes stay for templates and for the ways ahead of time.
- `translate(.., direct=True)` gives, in the named form, just what the JIT's way makes, so that it can be read and run.

## 3. Is it right?

- The functions of `tests/py_test.py`, by the old way and by the JIT's: 328 results are the VM's, and 314 guards, each made to fail, 724 runs, give the same;
- dynamic code: 44 results, 147 guards, 170 runs. There are fewer guards than before, since fewer are made;
- machine code: 700 random programs with 3 numbers of registers, 9,360 comparisons, 216 calls of functions;
- **1,488 images of the corpus**, each function in both forms, 161,894 translations against the version before: what was translated is translated still (84,772), and 3 more. Only the translation was run, not the code;
- CPython, the compiled program and the one with ints of 64 bits make the same bytes for the eight functions.

**One mistake of mine was found by the corpus alone**: a change to the translation had been put in by half, and a parameter that is an Enum's member was taken for an int. No test program had one.

**The speed of the code** (`bench/x64.py`, two runs) is within the noise of what it was: guarded `int_loop` 7.1, `poly` of ints 4.9 and 8.8, `mandel` 3.5, `turns` 3.2 and 5.2 ms.

## 4. What is left

| | now | what might be done |
|---|---|---|
| translation | 35 to 40% | types are found twice, for the general and for the guarded form |
| ranges | 35 to 45% | fewer visits; a loop that is not left is gone through three times or so |
| registers and code | 15 to 25% | |
| in all of these: the collector and making lists | about 30% | lists that are kept from one compile to the next. Holding the collector off gained nothing here: fresh memory is slow as well |

- **The first compile in a process** takes 0.1 to 0.7 ms, as templates are made. They could be made when the JIT's thread starts ([mir-thread.md](mir-thread.md)), or when the VM is built.
- **Ints of 64 bits** save 10 to 30%. The code is written so that no number goes beyond them.
- Not measured: functions with many blocks, and compiling within the VM, where caches are colder.
