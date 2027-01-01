# MIR: `Any`, tried

A trial that asks whether guards are worth their trouble. [mir-step4.md](mir-step4.md) found that for typed ints they are not. It is an experiment in `backend/`, which nothing in the compiler uses.

**For dynamic code they are, where the types can be told.** Through C, the guarded form of a loop on `Any`s took between a sixth and nine tenths of the time of the general form, and an eighth to two thirds of the VM's with today's JIT. One loop of seven, whose list mixes ints and floats, gained nothing by them. **The passes were not changed**: all of it is in the
translation from bytecode (`snkpy/front.py`) and in macros (`snkpy/ops.py`).

## 1. How

- **The general form** holds an `Any` as the VM does, in one word (an int of 48 bits, a float, or an address), and asks at each operation what it is. Ints and floats are done in place, the rest by the runtime.
- **A run of the general form records** the kinds of value that each operand had, by instruction.
- **The guarded form believes the record.** Where an operand was always an int, always a float or always a list of `Any`s, it tests that once and holds what is in it. From there on it is typed code, with the operations of [mir-step3.md](mir-step3.md), and `ranges` does the rest.
- **It becomes an `Any` again only** where the code is left, where it is returned or passed on, and where ways with different types meet. So making one costs nothing on the usual way.
- **A block has a version for each set of types** it is reached with, up to four. A loop whose variable starts as the int 0 and goes on as a float is there twice, and the first leads into the second. Step 0 had found this to matter; here it is a few lines in the walk that finds the types.

Leaving is what it was: a call of the general form from that instruction on, now with each `Any` made anew.

## 2. How fast

`bench/vm_jit/anys.py 20`, milliseconds. The VM's column is its own run with its JIT, the fastest of 7; the others are MIR through C and clang `-O2`, the fastest of 9 (`backend/bench/anys.py`). Two runs of all of it, on a noisy machine:

| | VM + JIT | general | guarded |
|---|---|---|---|
| poly, of ints | 28.9, 27.6 | 6.2, 6.1 | **4.5, 4.5** |
| poly, of floats | 34.3, 38.3 | 21.6, 22.9 | **19.0, 19.7** |
| collatz (its types are found by inference) | 50.5, 59.1 | 25.4, 25.3 | **20.8, 16.6** |
| a list's sum, ints and floats | 28.5, 30.8 | 15.9, 21.7 | 19.7, 19.7 |
| a list's sum, ints | 21.6, 25.4 | 15.2, 11.1 | 9.2, 10.0 |
| mandel: ints that become floats | 19.8, 18.0 | 9.2, 11.7 | **2.7, 2.8** |
| turns: an int that becomes a float half way | 40.5, 36.3 | 27.9, 24.7 | **4.5, 4.6** |

- **Where the type is known for the whole loop, much is gained**: `mandel` and `turns`, 4 and 6 times. Without versions of blocks both would hold `Any`s all the way (not measured here).
- **Where the kinds are mixed at one place, nothing is**: the sum of ints and floats. Its operand has two kinds in the record and stays an `Any`.
- **The general form through a good compiler is ahead of today's JIT already**, 1.4 to 4.7 times. Part of that is what stands in the VM's way and not in this one's: it polls in loops and writes its registers.

**What these figures are not:** a JIT's. clang is a better back end than one that has a hundred microseconds, there is no poll and no collector, and the lists are read through a small runtime made for the measurement. Step 0's own machine code for the same functions was between today's JIT and
these figures (`mandel` 4.6, `turns` 7.9, `poly` of ints 9.9; its report is on `claude/05-mir-step0`).

## 3. Is it right?

- 44 results of 24 calls, the VM's own output: also with types that no run had recorded (a list of strs, `None`, ints beyond 48 and 64 bits, lists that are empty), and what raises;
- 232 guards, each failing at the first or third time it is asked, 268 runs that left the code: the same results. This tests that every `Any` is made anew from what the guarded form held;
- the 16 typed functions and their 185 guards as before.

(A guard is counted for each call it was tried with.) Calls of functions that no recorded call was of have the general form alone. Not tested: random dynamic programs, as step 0 had; the C is only compared between the two forms.

## 4. What it says for the plan (**[Proposed]**)

1. **Guards and the record are worth building, for `Any`.** For typed code `ranges` is enough; its guards can be left out until something else needs them.
2. **Types are the translator's business and no pass's.** Neither the record nor versions nor `Any`s are known below it. This is as the owner decided for `py`'s operations.
3. **Versions by types belong to it from the start.** They cost little here and gave the most. Where they are not limited by a record they grow fast: 4 versions of general code for `mandel` were too much to be tested, so there is one where nothing was recorded.
4. **Mixed kinds** want a test that leads to one version or another, in place of a guard. Not tried.

## 5. Not done

Attributes, methods and calls of dynamic code; strs, dicts, sets; the record made by the VM itself; when to give a guarded form up; the size of the code (the general form is written out again from each exit, and for `Any`s it is long).
