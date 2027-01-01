# MIR's JIT in the VM: benchmarks

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**What the trial of [mir-vm.md](mir-vm.md) does to whole programs**, 2026-12-30, on the branch `claude/05-mir-vm`; **section 4 has the state after it took objects and calls.** The owner: 「mir jitのベンチマーク取って」.

- **On loops of numbers it is 1.6 times as fast as today's JIT, at most 4.8.** On public programs it does nothing on the whole: 0.92 to 1.07 times by set, which is noise.
- **It takes few of their loops**: 17 of 181 that were hot, and gives most of these 17 up again. Where it takes the loop that matters, `Mandelbrot` and `Sieve`, it gains 1.3 to 1.8.
- **What stands in the way is known** (section 3): fields first, then `None` and `is`, then calls.
- **The measurement found a fault**, now mended: a loop that is left at the same instruction each round was kept. `Bounce` with hints took 438 ms in place of 152.

## 1. How it was measured

`bench/vm_jit/mir.py`; five runs by turns, on a virtual machine with 4 CPUs of a Xeon at 2.1 GHz. **It is noisy**: the same program on the same engine moved by 20%, at times by a factor of two. So a ratio between 0.85 and 1.2 says nothing, and several programs of which no loop was taken show such ratios.

- One `shvm` for all three ways, so that only the environment differs. The interpreter is it with `SNAKEHEAD_VM_JIT=off`.
- **The first columns** are the fastest iteration, milliseconds. **"All"** is a number of iterations that fill 0.8 s with today's JIT, 5 at least, from the start of the process: with warming up, compiling, and the 5 to 13 ms in which the compiler starts and reads the image. The small loops are all of the second kind.
- CPython 3.14.6 and PyPy 3.11 (7.3.23) run the programs as they are published, without the hints.
- The loops taken are those still in use at the end.
- Rows with a star were measured again after the fault was mended, three runs.

## 2. The figures

### Small loops (`bench/vm_jit/typed.py 3`, `anys.py 20`)

| | interpreter | JIT | **MIR** | CPython | PyPy | JIT / MIR |
|---|---:|---:|---:|---:|---:|---:|
| fib | 33.9 | 14.3 | **12.6** | 54.8 | 66.9 | 1.13 |
| float loop | 58.2 | 43.3 | **22.7** | 217.4 | 17.1 | 1.91 |
| int loop | 108.0 | 14.0 | **7.6** | 753.9 | 10.4 | 1.84 |
| sieve | 166.9 | 59.1 | **43.0** | 590.4 | 122.7 | 1.37 |
| matmul | 338.7 | 123.9 | **104.5** | 1302.7 | 107.7 | 1.19 |
| words | 58.5 | 46.2 | **40.1** | 76.1 | 62.7 | 1.15 |
| objects | 78.2 | 45.0 | **41.8** | 181.3 | 5.7 | 1.08 |
| poly int | 105.2 | 22.7 | **17.9** | 216.4 | 6.4 | 1.27 |
| poly float | 136.6 | 31.8 | **10.9** | 272.6 | 65.4 | 2.92 |
| collatz | 203.1 | 48.2 | **37.1** | 483.7 | 24.8 | 1.30 |
| total mixed | 178.0 | 29.9 | **34.1** | 242.2 | 8.0 | 0.88 |
| total int | 147.5 | 27.1 | **28.2** | 247.9 | 42.6 | 0.96 |
| mandel | 104.2 | 19.8 | **4.3** | 101.4 | 12.1 | 4.60 |
| turns | 137.1 | 38.6 | **8.1** | 262.5 | 16.4 | 4.77 |
| geometric mean | | | | | | 1.60 |

### are-we-fast-yet, without hints

| | interpreter | JIT | **MIR** | CPython | PyPy | JIT / MIR | all: JIT | MIR | PyPy | JIT / MIR | loops taken, not |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 1094.3 | 294.8 | **291.6** | 1389.7 | 70.1 | 1.01 | 1524 | 1552 | 473 | 0.98 | 0, 3 |
| DeltaBlue | 204.6 | 72.9 | **68.4** | 181.6 | 52.6 | 1.07 | 547 | 538 | 755 | 1.02 | 0, 12 |
| Json | 754.4 | 112.1 | **108.7** | 371.4 | 121.7 | 1.03 | 628 | 608 | 1001 | 1.03 | 0, 6 |
| CD | 461.9 | 152.7 | **149.0** | 721.4 | 164.7 | 1.02 | 815 | 799 | 1606 | 1.02 | 0, 11 |
| Havlak | 1593.2 | 739.0 | **742.4** | 4055.5 | 612.7 | 1.00 | 4119 | 4244 | 3598 | 0.97 | 0, 15 |
| Bounce * | 815.3 | 153.1 | **198.3** | 1784.9 | 59.8 | 0.77 | 836 | 1030 | 449 | 0.81 | 0, 4 |
| List | 108.4 | 19.4 | **22.8** | 145.5 | 131.4 | 0.85 | 870 | 897 | 5039 | 0.97 | 0, 2 |
| Permute | 260.0 | 39.3 | **39.5** | 392.3 | 129.3 | 1.00 | 428 | 374 | 1266 | 1.14 | 0, 2 |
| Queens * | 475.6 | 67.5 | **66.2** | 679.2 | 86.6 | 1.02 | 348 | 375 | 504 | 0.93 | 0, 3 |
| Sieve | 269.8 | 72.7 | **45.3** | 942.8 | 60.7 | 1.61 | 819 | 596 | 727 | 1.37 | 2, 1 |
| Storage | 143.4 | 102.7 | **84.8** | 441.6 | 63.8 | 1.21 | 522 | 498 | 397 | 1.05 | 0, 1 |
| Towers | 147.8 | 27.8 | **29.0** | 324.1 | 126.9 | 0.96 | 381 | 398 | 1788 | 0.96 | 0, 2 |
| Mandelbrot | 167.6 | 61.5 | **36.2** | 655.1 | 44.8 | 1.70 | 821 | 493 | 563 | 1.67 | 2, 0 |
| NBody | 255.0 | 50.5 | **56.3** | 864.2 | 96.7 | 0.90 | 728 | 788 | 1571 | 0.92 | 0, 4 |
| geometric mean | | | | | | 1.06 | | | | 1.04 | |

### are-we-fast-yet, with hints

| | interpreter | JIT | **MIR** | CPython | PyPy | JIT / MIR | all: JIT | MIR | PyPy | JIT / MIR | loops taken, not |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 741.5 | 132.6 | **136.9** | 1358.6 | 66.6 | 0.97 | 749 | 701 | 469 | 1.07 | 0, 3 |
| CD | 295.1 | 81.9 | **85.8** | 603.0 | 137.0 | 0.95 | 619 | 636 | 1777 | 0.97 | 0, 32 |
| Havlak | 2189.6 | 771.5 | **745.4** | 2848.3 | 561.5 | 1.04 | 3942 | 3924 | 3245 | 1.00 | 0, 39 |
| Bounce * | 810.7 | 182.5 | **169.7** | 2210.1 | 59.7 | 1.08 | 962 | 904 | 350 | 1.06 | 0, 4 |
| List | 110.7 | 21.9 | **19.5** | 262.1 | 132.6 | 1.12 | 463 | 429 | 2601 | 1.08 | 0, 2 |
| Permute | 134.5 | 33.8 | **34.6** | 367.6 | 129.2 | 0.98 | 705 | 703 | 2601 | 1.00 | 0, 2 |
| Queens * | 217.6 | 46.3 | **55.8** | 381.9 | 87.5 | 0.83 | 416 | 494 | 765 | 0.84 | 0, 3 |
| Sieve | 269.9 | 70.0 | **53.0** | 783.0 | 59.5 | 1.32 | 970 | 747 | 854 | 1.30 | 2, 1 |
| Storage | 164.0 | 91.2 | **93.9** | 265.0 | 63.7 | 0.97 | 681 | 724 | 532 | 0.94 | 0, 3 |
| Towers | 126.8 | 24.4 | **26.0** | 207.3 | 126.1 | 0.94 | 431 | 449 | 2109 | 0.96 | 0, 2 |
| Mandelbrot | 159.8 | 72.9 | **41.5** | 621.6 | 35.6 | 1.76 | 760 | 452 | 461 | 1.68 | 2, 0 |
| NBody | 253.2 | 45.7 | **45.7** | 923.7 | 101.8 | 1.00 | 751 | 679 | 1460 | 1.11 | 0, 4 |
| geometric mean | | | | | | 1.06 | | | | 1.07 | |

### pyperformance, without hints

| | interpreter | JIT | **MIR** | CPython | PyPy | JIT / MIR | all: JIT | MIR | PyPy | JIT / MIR | loops taken, not |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| richards | 14.7 | 3.4 | **4.2** | 32.2 | 0.9 | 0.82 | 243 | 273 | 148 | 0.89 | 0, 3 |
| nqueens | 62.4 | 34.9 | **33.9** | 59.4 | 35.0 | 1.03 | 758 | 747 | 808 | 1.01 | 0, 6 |
| fannkuch | 168.5 | 119.7 | **118.6** | 266.8 | 65.3 | 1.01 | 739 | 675 | 374 | 1.10 | 0, 4 |
| nbody * | 29.8 | 8.4 | **8.9** | 69.5 | 7.4 | 0.93 | 421 | 473 | 401 | 0.89 | 0, 3 |
| chaos | 28.4 | 11.3 | **11.3** | 37.8 | 7.1 | 1.00 | 649 | 726 | 498 | 0.89 | 0, 9 |
| deltablue | 3.0 | 1.1 | **1.3** | 2.3 | 0.6 | 0.80 | 77 | 99 | 271 | 0.77 | 0, 14 |
| geometric mean | | | | | | 0.93 | | | | 0.92 | |

**Not measured:**

| | why |
|---|---|
| are-we-fast-yet with hints: DeltaBlue, Json | there is no copy with hints of them |
| pyperformance with hints | there are none |
| the other programs of pyperformance | `bench/pyperformance` has these six, which need no module that the VM lacks and no pyperf. Others were not tried |

## 3. What the loops want

Of the 181 loops that were hot in these 32 images, so many have in them an instruction that the unit does not take (a loop can have several):

| instruction | loops |
|---|---:|
| `GETF`, a field read | 101 |
| `LOADNIL`, `None` | 80 |
| `CALL` of a known function | 72 |
| `IS` | 61 |
| a dynamic operation (some are taken) | 36 |
| `LGET`, an item of a list of `Any`s | 25 |
| `NEW` | 23 |
| `CALLN`, a native | 20 |
| `LSET`, `CHECK`, `LAPPEND`, `SETF`, `LSETI` | 16 to 19 each |
| `CALLF`, `CALLV` | 15, 12 |

**Proposed next**: reads of fields with `None` and `is`, which need no word with the collector; then `LGET`; then calls. Calls are in 72 loops, and most of those have fields too, so fields alone will not be enough for whole programs.

## 4. With objects, stores, `Any`s and calls (2026-12-30, later)

The same measurement (`mir.py`, three runs) of the branch `claude/05-mir-objects`, with what section 3 asks for ([mir-vm.md](mir-vm.md), section 6; [mir-calls.md](mir-calls.md)). "It was" is section 2's.

- **134 loops of the public programs are in use at the end, where 17 were**; 110 are refused, and 18 codes were given up on the way.
- **Whole programs gain little yet**: 1.10 without hints and 1.13 with them (geometric means of the fastest iteration; 1.06 both before), pyperformance 1.00 (0.93). What gains is `Mandelbrot`, `NBody`, `Bounce`, `Sieve`, `chaos`: 1.2 to 2.2.
- **That a loop is taken does not make it fast.** `CD` and `Havlak` have dozens in use and stay as they were. Their loops in use hold 1 to 19% of the time; that these load every field anew hardly matters (both measured since: [mir-vm.md](mir-vm.md), section 7).
- **The noise is what it was.** `Permute` with hints has no loop in use and shows 0.81; run again by turns, with MIR's JIT and without, it is the same.
- **Loops that are mostly the VM's own work lose a little** (`words`: strs and a dict).

| | JIT | **MIR** | PyPy | JIT / MIR | it was |
|---|---:|---:|---:|---:|---:|
| fib | 13.5 | **12.0** | 69.4 | 1.12 | 1.13 |
| float_loop | 47.8 | **20.9** | 14.4 | 2.29 | 1.91 |
| int_loop | 17.2 | **6.6** | 8.0 | 2.61 | 1.84 |
| sieve | 64.7 | **40.9** | 142.3 | 1.58 | 1.37 |
| matmul | 111.0 | **83.1** | 89.8 | 1.34 | 1.19 |
| words | 36.6 | **43.0** | 61.8 | 0.85 | 1.15 |
| objects | 33.2 | **20.4** | 4.8 | 1.63 | 1.08 |
| poly_int | 110.1 | **18.2** | 7.4 | 6.05 | * |
| poly_float | 114.9 | **10.1** | 57.4 | 11.38 | * |
| collatz | 281.9 | **26.8** | 29.3 | 10.52 | * |
| total_mixed | 25.2 | **31.1** | 9.8 | 0.81 | * |
| total_int | 21.3 | **27.1** | 45.7 | 0.79 | * |
| mandel | 70.7 | **73.9** | 14.1 | 0.96 | * |
| turns | 76.2 | **9.0** | 19.4 | 8.47 | * |

\* `anys.py` cannot be compared with section 2. The compiler now makes one function for ints and floats, with a union as the parameter's type, where it made one for each; today's JIT is 2 to 6 times as slow on it (`poly_int` 110 ms, it was 23; `collatz` 282, it was 48), and MIR's about as fast as it was. That is the compiler's change and not this branch's: the VM of the branch before shows the same.

| | JIT | **MIR** | JIT / MIR | it was | all: JIT / MIR | it was | loops in use, not |
|---|---:|---:|---:|---:|---:|---:|---:|
| Richards, without hints | 254.0 | **267.0** | 0.95 | 1.01 | 0.99 | 0.98 | 0, 2 |
| DeltaBlue, without hints | 59.7 | **71.7** | 0.83 | 1.07 | 0.87 | 1.02 | 7, 12 |
| Json, without hints | 127.8 | **121.0** | 1.06 | 1.03 | 1.14 | 1.03 | 5, 5 |
| CD, without hints | 151.1 | **153.8** | 0.98 | 1.02 | 0.97 | 1.02 | 6, 8 |
| Havlak, without hints | 850.1 | **899.0** | 0.95 | 1.00 | 1.01 | 0.97 | 9, 11 |
| Bounce, without hints | 194.4 | **148.5** | 1.31 | 0.77 | 1.24 | 0.81 | 3, 1 |
| List, without hints | 24.2 | **18.2** | 1.33 | 0.85 | 1.24 | 0.97 | 1, 1 |
| Permute, without hints | 41.4 | **39.7** | 1.04 | 1.00 | 0.95 | 1.14 | 1, 2 |
| Queens, without hints | 54.2 | **67.9** | 0.80 | 1.02 | 0.86 | 0.93 | 1, 2 |
| Sieve, without hints | 58.6 | **45.7** | 1.28 | 1.61 | 1.23 | 1.37 | 2, 1 |
| Storage, without hints | 74.8 | **91.1** | 0.82 | 1.21 | 0.96 | 1.05 | 0, 2 |
| Towers, without hints | 29.9 | **27.2** | 1.10 | 0.96 | 0.98 | 0.96 | 1, 2 |
| Mandelbrot, without hints | 61.4 | **34.0** | 1.81 | 1.70 | 1.70 | 1.67 | 3, 0 |
| NBody, without hints | 57.6 | **36.1** | 1.60 | 0.90 | 1.39 | 0.92 | 3, 1 |
| Richards, with hints | 167.3 | **144.0** | 1.16 | 0.97 | 1.10 | 1.07 | 1, 1 |
| CD, with hints | 81.8 | **76.5** | 1.07 | 0.95 | 0.94 | 0.97 | 26, 11 |
| Havlak, with hints | 776.8 | **764.2** | 1.02 | 1.04 | 1.01 | 1.00 | 30, 13 |
| Bounce, with hints | 194.4 | **154.9** | 1.26 | 1.08 | 1.22 | 1.06 | 3, 1 |
| List, with hints | 19.1 | **22.8** | 0.84 | 1.12 | 0.95 | 1.08 | 1, 1 |
| Permute, with hints | 33.2 | **41.0** | 0.81 | 0.98 | 0.85 | 1.00 | 0, 2 |
| Queens, with hints | 56.7 | **48.3** | 1.17 | 0.83 | 1.16 | 0.84 | 0, 1 |
| Sieve, with hints | 58.4 | **45.5** | 1.28 | 1.32 | 1.22 | 1.30 | 2, 1 |
| Storage, with hints | 87.9 | **86.9** | 1.01 | 0.97 | 1.08 | 0.94 | 1, 1 |
| Towers, with hints | 22.4 | **27.4** | 0.82 | 0.94 | 0.98 | 0.96 | 1, 1 |
| Mandelbrot, with hints | 74.0 | **33.3** | 2.22 | 1.76 | 2.19 | 1.68 | 3, 0 |
| NBody, with hints | 52.5 | **36.0** | 1.46 | 1.00 | 1.53 | 1.11 | 3, 1 |
| richards, pyperformance | 3.4 | **3.4** | 1.01 | 0.82 | 0.97 | 0.89 | 1, 1 |
| nqueens, pyperformance | 33.4 | **41.1** | 0.81 | 1.03 | 0.85 | 1.01 | 0, 5 |
| fannkuch, pyperformance | 136.8 | **148.9** | 0.92 | 1.01 | 0.95 | 1.10 | 1, 3 |
| nbody, pyperformance | 9.6 | **8.0** | 1.20 | 0.93 | 1.14 | 0.89 | 3, 0 |
| chaos, pyperformance | 10.7 | **7.9** | 1.34 | 1.00 | 1.31 | 0.89 | 10, 3 |
| deltablue, pyperformance | 0.7 | **0.8** | 0.84 | 0.80 | 0.70 | 0.77 | 6, 14 |

**What stops the loops now**, by the reason that the compiler gives (two shorter runs; a loop can have several): a call of a function that cannot go in 49, of a method that several classes have 19, of a function value or a generator 6, an attribute or another operation of an `Any` 12, an `Any` as a class or another type 17. Among the functions that cannot go in most are recursive or long.

## 5. Beside PyPy and LuaJIT (2026-12-31)

The owner: 「mIRの当面の目標はpypy, lua jitより早くする」. are-we-fast-yet in each engine's own language, on one machine, by turns (`bench/vm_jit/rivals.py`; three runs of 0.8 s each): the fastest iteration in ms, and in brackets the median of the runs' second halves. PyPy 7.3.23, LuaJIT 2.1 (Ubuntu's, of 2023-12-23). A ratio above 1: MIR's JIT is ahead. **Within 20% nothing is said.**

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 273.0 (289.5) | 240.2 (296.8) | 146.9 (183.4) | 63.3 (73.1) | 378.1 (432.5) | 0.26 | 1.57 | 0.43 | 2.57 |
| DeltaBlue | 57.5 (72.3) | 69.4 (78.2) | – | 50.1 (55.3) | 135.8 (162.6) | 0.72 | 1.96 | – | – |
| Json | 99.6 (127.1) | 113.6 (129.0) | – | 84.8 (144.6) | 74.6 (82.9) | 0.75 | 0.66 | – | – |
| CD | 171.2 (189.1) | 164.0 (189.9) | 82.0 (98.2) | 144.1 (161.9) | 247.3 (300.3) | 0.88 | 1.51 | 1.76 | 3.02 |
| Havlak | 895.6 (1028.9) | 981.2 (1085.1) | 680.5 (745.3) | 597.1 (615.4) | 2667.3 (3347.2) | 0.61 | 2.72 | 0.88 | 3.92 |
| Bounce | 163.5 (177.6) | 114.5 (124.9) | 115.8 (120.5) | 54.4 (59.0) | 130.7 (148.7) | 0.48 | 1.14 | 0.47 | 1.13 |
| List | 21.7 (24.8) | 22.5 (25.3) | 23.5 (23.8) | 128.3 (133.1) | 62.8 (66.3) | 5.71 | 2.79 | 5.46 | 2.67 |
| Permute | 46.0 (51.5) | 45.3 (52.0) | 36.4 (40.8) | 124.2 (131.5) | 10.2 (16.2) | 2.74 | 0.22 | 3.41 | 0.28 |
| Queens | 65.6 (70.1) | 71.5 (72.1) | 61.5 (62.4) | 82.4 (88.1) | 40.2 (42.8) | 1.15 | 0.56 | 1.34 | 0.65 |
| Sieve | 58.7 (75.8) | 52.8 (60.0) | 57.9 (74.0) | 58.8 (61.4) | 57.2 (62.0) | 1.11 | 1.08 | 1.02 | 0.99 |
| Storage | 89.1 (94.2) | 87.6 (90.8) | 102.7 (106.3) | 60.4 (62.6) | 121.0 (139.8) | 0.69 | 1.38 | 0.59 | 1.18 |
| Towers | 29.5 (31.6) | 29.7 (31.9) | 26.4 (29.1) | 133.5 (138.3) | 16.6 (20.8) | 4.50 | 0.56 | 5.05 | 0.63 |
| Mandelbrot | 61.4 (75.5) | 39.7 (47.5) | 39.9 (43.0) | 35.9 (42.4) | 29.9 (32.6) | 0.90 | 0.75 | 0.90 | 0.75 |
| NBody | 51.7 (58.0) | 41.3 (45.4) | 41.8 (45.9) | 94.0 (106.4) | 36.8 (38.2) | 2.28 | 0.89 | 2.25 | 0.88 |

- **On the whole it is level with both**: geometric means 1.12 (PyPy) and 1.05 (LuaJIT) without hints, 1.38 and 1.19 with them (12 programs). That is not the goal yet: program by program, without hints, PyPy is well ahead in 6 of the 14 and LuaJIT in 5.
- **Much of this is today's JIT**: in 9 of the 14 programs under a tenth of the time is in MIR's code ([mir-vm.md](mir-vm.md), section 7).

**Where it is behind, and why** (samples of 1 ms, without hints):

| | against | where the time is |
|---|---|---|
| Permute 0.22, Queens 0.56, Towers 0.56 | LuaJIT | 93 to 97% in today's JIT: short functions that call themselves and each other |
| Richards 0.26, Json 0.75 and 0.66 | PyPy; both | 69 and 68% in today's JIT, 27 and 29% in the VM; `Richards`' loop is left at each round, at a call it does not have |
| Bounce 0.48 | PyPy | 86% in MIR's own code; 10% is the VM called for one instruction |
| Havlak 0.61, Storage 0.69, DeltaBlue 0.72 | PyPy | 59, 78 and 48% in the VM: new objects and the collector |
| Mandelbrot 0.75 | LuaJIT | all in MIR's own code |
| NBody 0.89 | LuaJIT | 64% in MIR's code; about 25% is the VM called for one instruction or native, `sqrt` by the source |

**The order of work that follows ([Proposed])**, by what it can bring:

1. **`sqrt` and `abs` as instructions**, not calls of the VM. Small; `NBody` would pass LuaJIT if most of that quarter goes.
2. **Functions as units** ([mir-calls.md](mir-calls.md), section 6): `Permute`, `Queens`, `Towers`, `Richards`, `Json`, five of the ten that are behind. The large one, with a design first.
3. **Objects and the collector**: `Havlak`, `Storage`, `DeltaBlue`. This is the VM's runtime, where MIR's code cannot help but by making fewer objects.
4. **MIR's own code** for `Bounce` and `Mandelbrot`: what it does worse than PyPy there was not looked at.

Leaving out more reads is not in the list: it helps none of these.

## 6. With functions as units, step 1 (2026-12-31, later)

The same measurement of the same day's code with [mir-functions.md](mir-functions.md)'s first step; the columns are section 5's.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 239.1 (306.5) | 250.7 (290.5) | 159.6 (180.1) | 66.8 (74.5) | 389.3 (433.1) | 0.27 | 1.55 | 0.42 | 2.44 |
| DeltaBlue | 61.9 (73.3) | 64.6 (73.0) | – | 48.7 (53.0) | 133.6 (171.5) | 0.75 | 2.07 | – | – |
| Json | 118.2 (119.5) | 118.8 (126.8) | – | 83.4 (131.9) | 69.3 (74.9) | 0.70 | 0.58 | – | – |
| CD | 166.7 (185.9) | 185.1 (191.4) | 92.6 (109.4) | 156.7 (163.7) | 259.4 (283.7) | 0.85 | 1.40 | 1.69 | 2.80 |
| Havlak | 850.0 (1061.1) | 882.5 (996.2) | 756.1 (840.5) | 621.3 (660.5) | 3067.9 (3530.6) | 0.70 | 3.48 | 0.82 | 4.06 |
| Bounce | 188.7 (206.9) | 89.6 (98.9) | 76.3 (93.8) | 54.3 (59.0) | 134.7 (145.6) | 0.61 | 1.50 | 0.71 | 1.76 |
| List | 19.2 (25.5) | 7.4 (9.5) | 10.9 (11.4) | 131.2 (138.4) | 62.1 (65.4) | 17.68 | 8.37 | 12.05 | 5.71 |
| Permute | 39.4 (51.0) | 24.7 (28.7) | 15.3 (17.2) | 124.9 (130.0) | 12.1 (14.6) | 5.06 | 0.49 | 8.18 | 0.79 |
| Queens | 54.8 (63.7) | 21.2 (27.5) | 21.8 (23.1) | 81.1 (90.4) | 36.8 (42.2) | 3.83 | 1.74 | 3.72 | 1.69 |
| Sieve | 70.6 (75.3) | 28.6 (35.8) | 32.7 (37.0) | 61.7 (66.9) | 56.3 (61.4) | 2.15 | 1.97 | 1.88 | 1.72 |
| Storage | 91.9 (146.4) | 76.6 (86.3) | 81.4 (91.4) | 63.1 (66.0) | 122.5 (125.4) | 0.82 | 1.60 | 0.78 | 1.50 |
| Towers | 29.7 (31.8) | 19.2 (20.5) | 17.3 (17.7) | 134.8 (145.1) | 21.1 (23.7) | 7.03 | 1.10 | 7.79 | 1.22 |
| Mandelbrot | 61.7 (73.9) | 33.6 (40.5) | 39.3 (43.2) | 41.8 (45.3) | 34.1 (38.6) | 1.24 | 1.02 | 1.06 | 0.87 |
| NBody | 51.0 (57.3) | 27.3 (35.6) | 30.9 (35.2) | 110.9 (118.1) | 36.1 (38.3) | 4.07 | 1.32 | 3.59 | 1.17 |

- **Geometric means: 1.65 (PyPy) and 1.55 (LuaJIT) without hints**, where they were 1.12 and 1.05; 2.08 and 1.80 with them (1.38 and 1.19).
- **`Queens`, `Towers` and `List` gain 1.5 to 3 times over today's JIT**, `Permute` 1.6 without hints and 2.6 with them. Of LuaJIT `Queens` is ahead now; `Towers` is level.
- **Still behind, without hints, by more than 20%**: PyPy in `Richards`, `DeltaBlue`, `Json`, `Havlak`, `Bounce`; LuaJIT in `Permute` and `Json`. `Storage` (0.82) is just within the noise.
- `Richards`, `Json`, `CD`, `DeltaBlue` and `Havlak` are as they were: their functions are refused or left, by the table in mir-functions.md, section 9.

## 7. With step 2 (2026-12-31, later still)

The same measurement (0.7 s a run) with [mir-functions.md](mir-functions.md), section 10; the machine was noisier than before.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 285.3 (327.8) | 312.3 (330.4) | 171.1 (192.1) | 62.0 (75.0) | 392.7 (437.0) | 0.20 | 1.26 | 0.36 | 2.30 |
| DeltaBlue | 69.3 (77.7) | 68.5 (75.8) | – | 52.4 (58.7) | 140.7 (193.4) | 0.77 | 2.05 | – | – |
| Json | 125.8 (129.5) | 95.1 (102.2) | – | 89.2 (147.8) | 79.9 (117.7) | 0.94 | 0.84 | – | – |
| CD | 176.0 (187.3) | 179.2 (201.4) | 95.6 (109.3) | 143.2 (168.8) | 252.2 (290.0) | 0.80 | 1.41 | 1.50 | 2.64 |
| Havlak | 989.8 (1105.1) | 944.1 (1081.2) | 787.3 (853.0) | 622.8 (658.2) | 3180.3 (4041.5) | 0.66 | 3.37 | 0.79 | 4.04 |
| Bounce | 179.9 (276.9) | 91.0 (98.1) | 97.9 (131.3) | 54.9 (58.4) | 121.4 (172.8) | 0.60 | 1.33 | 0.56 | 1.24 |
| List | 23.8 (25.0) | 10.1 (10.8) | 12.2 (12.5) | 129.3 (135.6) | 60.9 (66.0) | 12.86 | 6.06 | 10.55 | 4.97 |
| Permute | 45.0 (52.5) | 26.6 (29.1) | 16.0 (17.6) | 124.7 (146.8) | 13.8 (14.8) | 4.68 | 0.52 | 7.81 | 0.86 |
| Queens | 66.0 (70.7) | 28.0 (30.0) | 17.4 (18.8) | 83.6 (89.8) | 34.6 (42.3) | 2.99 | 1.24 | 4.80 | 1.99 |
| Sieve | 65.8 (75.1) | 37.0 (40.2) | 33.1 (41.7) | 61.6 (67.1) | 56.7 (63.9) | 1.66 | 1.53 | 1.86 | 1.71 |
| Storage | 88.2 (100.9) | 67.6 (130.4) | 91.3 (146.1) | 65.9 (69.4) | 137.9 (184.7) | 0.97 | 2.04 | 0.72 | 1.51 |
| Towers | 29.4 (38.3) | 21.0 (39.5) | 14.7 (29.6) | 139.1 (179.7) | 20.5 (26.9) | 6.62 | 0.98 | 9.49 | 1.40 |
| Mandelbrot | 75.5 (102.3) | 40.7 (49.0) | 42.8 (50.8) | 42.6 (47.6) | 38.5 (41.7) | 1.05 | 0.95 | 0.99 | 0.90 |
| NBody | 58.8 (83.0) | 35.1 (61.9) | 33.4 (55.6) | 99.8 (120.2) | 40.3 (48.1) | 2.85 | 1.15 | 2.99 | 1.21 |

- **Only `Json` gained for certain**: 95 ms where it was 119, by turns with today's JIT, which stayed at about 120. It is level with PyPy and LuaJIT now, within the noise.
- **The means are lower: 1.49 and 1.45 without hints (1.65 and 1.55), 1.98 and 1.78 with them (2.08 and 1.80). How much of that is the noise cannot be told.** Against today's JIT, which both runs have, MIR's went from 1.50 to 1.48. The two VMs by turns, 15 runs of 8 programs without hints: medians between 0.92 and 1.37, and `Mandelbrot`, whose code is the same, 0.97 by the median and 0.83 by the fastest. So no loss is shown, and one of some per cent, by the test at each stored reference, is not excluded.
- `Richards` without hints may be some 5 to 10% slower than by today's JIT (0.91 here, 0.91 to 1.02 in shorter runs): its functions are tried and given up.

## 8. With `Any`s' attributes and methods, and function values (2026-12-31, night)

The same measurement (1 s a run) with [mir-functions.md](mir-functions.md), section 11.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 253.2 (304.2) | 212.7 (350.8) | 172.7 (180.4) | 58.8 (73.4) | 344.2 (405.6) | 0.28 | 1.62 | 0.34 | 1.99 |
| DeltaBlue | 67.5 (77.0) | 54.7 (65.0) | – | 55.2 (62.6) | 171.2 (237.3) | 1.01 | 3.13 | – | – |
| Json | 99.2 (122.7) | 65.5 (83.8) | – | 80.4 (120.9) | 70.0 (79.4) | 1.23 | 1.07 | – | – |
| CD | 149.2 (175.6) | 93.6 (95.7) | 73.9 (91.3) | 163.5 (168.9) | 253.2 (290.6) | 1.75 | 2.70 | 2.21 | 3.43 |
| Havlak | 881.8 (1095.5) | 892.5 (1020.4) | 817.9 (845.5) | 649.3 (687.7) | 2986.9 (3725.5) | 0.73 | 3.35 | 0.79 | 3.65 |
| Bounce | 188.2 (205.3) | 96.6 (135.0) | 97.2 (107.2) | 50.8 (56.7) | 146.6 (172.7) | 0.53 | 1.52 | 0.52 | 1.51 |
| List | 21.9 (24.8) | 8.3 (10.7) | 9.7 (12.4) | 139.2 (144.1) | 51.4 (55.5) | 16.81 | 6.21 | 14.30 | 5.28 |
| Permute | 44.3 (50.2) | 25.6 (32.1) | 16.4 (17.6) | 136.7 (149.8) | 12.5 (15.4) | 5.33 | 0.49 | 8.31 | 0.76 |
| Queens | 52.1 (67.1) | 31.6 (35.1) | 18.1 (19.5) | 92.1 (98.4) | 43.2 (44.0) | 2.91 | 1.37 | 5.08 | 2.38 |
| Sieve | 73.0 (78.6) | 29.2 (38.4) | 33.4 (35.5) | 59.2 (66.5) | 59.1 (63.0) | 2.03 | 2.03 | 1.77 | 1.77 |
| Storage | 89.7 (97.9) | 80.1 (86.9) | 83.4 (90.5) | 66.9 (71.0) | 125.5 (137.7) | 0.84 | 1.57 | 0.80 | 1.51 |
| Towers | 28.7 (30.2) | 21.4 (23.5) | 14.7 (17.9) | 130.7 (135.4) | 18.8 (21.1) | 6.12 | 0.88 | 8.88 | 1.28 |
| Mandelbrot | 61.9 (78.3) | 38.2 (40.8) | 33.6 (40.4) | 39.7 (44.4) | 31.5 (36.1) | 1.04 | 0.83 | 1.18 | 0.94 |
| NBody | 54.5 (58.2) | 31.4 (35.3) | 33.3 (35.1) | 108.8 (119.9) | 36.0 (38.7) | 3.46 | 1.15 | 3.26 | 1.08 |

- **Geometric means: 1.73 (PyPy) and 1.61 (LuaJIT) without hints** (1.49 and 1.45); 2.14 and 1.81 with them (1.98 and 1.78).
- **`CD` takes half the time** (94 ms, 179 before) and is ahead of both. `DeltaBlue` is level with PyPy (0.77 before), `Json` ahead of it (0.94) and level with LuaJIT.
- **Still behind PyPy by more than 10%, without hints**: `Richards` (0.28), `Bounce` (0.53), `Havlak` (0.73), `Storage` (0.84). **Behind LuaJIT**: `Permute` (0.49), `Mandelbrot` (0.83), `Towers` (0.88).
- `Richards`: two of its four task functions have no unit (mir-functions.md, section 11), and the VM runs them. The median of its runs (351 ms) is far from the fastest (213): not explained.
- `Havlak` is as fast as with today's JIT. Most of its time is the VM's: new objects and function values, and the collector, which has 25 to 30% with either. It compiles for 0.25 to 0.3 s first.
- The machine was as noisy as before: the same VM's times differed by up to a factor of 2 for some seconds. So these are the fastest iterations, and differences under some 10% say nothing.

## 9. With better machine code, and all of `Richards` (2026-12-31, last)

The same measurement (1 s a run) with [mir-functions.md](mir-functions.md), section 12.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 234.7 (283.0) | 73.8 (94.4) | 45.8 (53.6) | 57.3 (70.1) | 340.3 (411.9) | 0.78 | 4.61 | 1.25 | 7.42 |
| DeltaBlue | 57.9 (72.0) | 51.4 (65.8) | – | 52.7 (58.2) | 145.0 (179.2) | 1.03 | 2.82 | – | – |
| Json | 99.0 (127.1) | 59.6 (71.8) | – | 73.8 (119.8) | 67.2 (74.8) | 1.24 | 1.13 | – | – |
| CD | 160.9 (184.8) | 71.2 (87.9) | 68.1 (86.6) | 157.4 (177.7) | 236.8 (288.8) | 2.21 | 3.33 | 2.31 | 3.48 |
| Havlak | 1009.9 (1160.6) | 861.0 (932.2) | 819.3 (894.1) | 657.5 (713.5) | 3244.3 (3814.9) | 0.76 | 3.77 | 0.80 | 3.96 |
| Bounce | 171.1 (293.0) | 73.7 (76.7) | 59.3 (72.5) | 51.7 (60.6) | 118.8 (148.9) | 0.70 | 1.61 | 0.87 | 2.00 |
| List | 18.8 (25.0) | 8.0 (9.9) | 6.9 (8.9) | 138.6 (144.0) | 53.6 (63.7) | 17.24 | 6.67 | 20.00 | 7.73 |
| Permute | 38.8 (49.7) | 27.2 (31.8) | 15.4 (16.4) | 134.8 (141.5) | 12.5 (16.0) | 4.97 | 0.46 | 8.74 | 0.81 |
| Queens | 52.7 (67.3) | 31.9 (55.5) | 13.5 (15.1) | 86.7 (87.9) | 44.4 (45.2) | 2.72 | 1.39 | 6.41 | 3.28 |
| Sieve | 68.3 (75.3) | 29.3 (37.0) | 28.9 (34.6) | 60.7 (62.2) | 47.8 (55.0) | 2.07 | 1.63 | 2.10 | 1.66 |
| Storage | 76.1 (91.9) | 80.2 (85.8) | 85.3 (87.7) | 63.3 (66.3) | 122.0 (125.7) | 0.79 | 1.52 | 0.74 | 1.43 |
| Towers | 24.3 (28.0) | 17.8 (22.0) | 14.4 (18.5) | 136.2 (142.3) | 19.7 (20.8) | 7.64 | 1.10 | 9.47 | 1.37 |
| Mandelbrot | 61.4 (72.5) | 33.9 (43.1) | 33.8 (40.9) | 35.6 (42.8) | 34.1 (36.2) | 1.05 | 1.00 | 1.05 | 1.01 |
| NBody | 45.2 (51.6) | 32.0 (32.8) | 25.2 (30.7) | 113.8 (118.2) | 38.0 (40.4) | 3.56 | 1.19 | 4.52 | 1.51 |

- **Geometric means: 1.96 (PyPy) and 1.81 (LuaJIT) without hints** (1.73 and 1.61); 2.71 and 2.29 with them (2.14 and 1.81).
- **`Richards`: 74 ms, 213 before**; with hints 46, and ahead of PyPy. `Bounce`: 74, 97 before.
- The other gains, of 10 to 25%, are as large as the noise. Two VMs by turns say: `Bounce` 1.28, `NBody` 1.13, `Json` 1.10, the other seven of that run within 4%.
- **Still behind PyPy by more than 10%, without hints**: `Bounce` (0.70), `Havlak` (0.76), `Richards` (0.78), `Storage` (0.79). **Behind LuaJIT**: `Permute` (0.46).
- `Storage` is the one that is no faster than by today's JIT: 88% of its time is the VM's, which makes lists and frees them.

## 10. With new objects in the code, and better code (2026-12-31, night)

The same measurement (0.7 s a run) with [mir-functions.md](mir-functions.md), section 13. Another machine of the same kind than before: PyPy and LuaJIT are up to 25% faster on it than in section 9, so only the ratios can be compared.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 253.1 (255.6) | 53.6 (54.8) | 43.6 (44.3) | 59.9 (62.6) | 359.4 (361.9) | 1.12 | 6.70 | 1.37 | 8.24 |
| DeltaBlue | 53.4 (56.4) | 30.1 (35.5) | – | 38.8 (43.3) | 111.6 (132.1) | 1.29 | 3.70 | – | – |
| Json | 102.6 (104.6) | 52.1 (53.4) | – | 76.8 (120.6) | 62.0 (63.7) | 1.47 | 1.19 | – | – |
| CD | 155.7 (170.4) | 57.5 (59.4) | 63.0 (69.1) | 132.7 (136.8) | 238.8 (248.2) | 2.31 | 4.15 | 2.11 | 3.79 |
| Havlak | 885.5 (1218.2) | 627.8 (743.2) | 710.2 (1091.5) | 480.5 (507.9) | 2496.2 (3263.3) | 0.77 | 3.98 | 0.68 | 3.51 |
| Bounce | 158.7 (160.6) | 45.8 (46.5) | 48.8 (49.2) | 50.1 (52.0) | 127.8 (138.1) | 1.09 | 2.79 | 1.03 | 2.62 |
| List | 20.1 (21.1) | 6.3 (8.7) | 6.2 (6.7) | 117.5 (145.9) | 54.2 (58.1) | 18.67 | 8.61 | 18.93 | 8.73 |
| Permute | 41.6 (43.0) | 23.3 (24.3) | 12.1 (12.5) | 118.2 (130.6) | 9.2 (13.3) | 5.07 | 0.39 | 9.73 | 0.76 |
| Queens | 55.1 (59.7) | 24.2 (25.5) | 12.0 (17.9) | 80.2 (87.0) | 40.1 (42.2) | 3.32 | 1.66 | 6.66 | 3.33 |
| Sieve | 62.4 (64.3) | 29.1 (30.2) | 29.4 (30.6) | 57.2 (59.5) | 51.0 (53.2) | 1.97 | 1.75 | 1.95 | 1.73 |
| Storage | 54.2 (60.1) | 35.3 (37.3) | 60.1 (67.0) | 60.4 (66.1) | 107.2 (112.1) | 1.71 | 3.03 | 1.00 | 1.78 |
| Towers | 26.2 (26.9) | 18.6 (19.6) | 13.6 (13.9) | 124.9 (150.5) | 17.7 (18.9) | 6.70 | 0.95 | 9.16 | 1.30 |
| Mandelbrot | 66.1 (66.6) | 35.7 (36.3) | 35.6 (36.0) | 38.0 (38.3) | 32.2 (32.7) | 1.06 | 0.90 | 1.07 | 0.91 |
| NBody | 48.7 (60.3) | 24.4 (25.5) | 24.4 (26.0) | 102.4 (108.6) | 34.1 (37.1) | 4.19 | 1.40 | 4.20 | 1.40 |

- **Geometric means: 2.32 (PyPy) and 2.16 (LuaJIT) without hints** (1.96 and 1.81); 2.76 and 2.38 with them (2.71 and 2.29).
- **Behind PyPy without hints: `Havlak` alone** (0.77). `Mandelbrot` (1.06), `Bounce` (1.09) and `Richards` (1.12) are level with it, by the rule of section 5. **Behind LuaJIT**: `Permute` (0.39).
- Two VMs by turns, on this machine, the one of section 9 and this: `Storage` 69 and 35 ms, `Richards` 74 and 54, `Bounce` 65 and 46, `Havlak` 736 and 612, `Permute` 27 and 24, `NBody` 27 and 24.
- **With hints `Storage`, `CD` and `Havlak` are slower than without**: `Storage` 60 ms and 35. Why was not looked at.
- **After mir-functions.md, section 14**: one run by turns with PyPy gives the mean 2.26, the same within the noise. `pyperformance`'s six are there: 0.57 to 1.15 of PyPy.

## 11. With generators, list functions, and the collector while code runs (2026-12-31, `claude/05-mir-objects`)

The same measurement (0.7 s a run) with [mir-functions.md](mir-functions.md), sections 14 to 16, and the collector of `claude/05-gc-speed`.

| | JIT | MIR | MIR, hints | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | PyPy / hints | LuaJIT / hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 252.1 (255.8) | 51.6 (52.2) | 34.4 (35.0) | 59.2 (61.6) | 365.2 (369.4) | 1.15 | 7.07 | 1.72 | 10.61 |
| DeltaBlue | 55.1 (59.9) | 19.3 (25.6) | – | 40.0 (46.2) | 110.7 (131.1) | 2.07 | 5.73 | – | – |
| Json | 99.7 (100.5) | 44.7 (49.4) | – | 75.3 (121.8) | 66.8 (69.1) | 1.68 | 1.49 | – | – |
| CD | 152.1 (153.5) | 55.1 (55.8) | 41.3 (42.7) | 126.2 (135.3) | 235.1 (240.5) | 2.29 | 4.26 | 3.06 | 5.70 |
| Havlak | 587.0 (594.7) | 445.3 (494.7) | 379.6 (437.3) | 452.4 (466.4) | 1748.3 (2628.8) | 1.02 | 3.93 | 1.19 | 4.61 |
| Bounce | 170.5 (173.2) | 47.9 (48.5) | 46.7 (47.2) | 49.4 (52.8) | 127.9 (138.9) | 1.03 | 2.67 | 1.06 | 2.74 |
| List | 20.5 (21.3) | 5.9 (9.4) | 6.6 (6.9) | 116.9 (123.5) | 55.0 (60.2) | 19.79 | 9.31 | 17.63 | 8.30 |
| Permute | 41.7 (42.1) | 11.7 (11.8) | 10.6 (10.7) | 113.0 (116.3) | 9.2 (16.2) | 9.69 | 0.79 | 10.65 | 0.86 |
| Queens | 56.0 (57.0) | 15.5 (15.9) | 10.5 (10.8) | 77.4 (78.8) | 37.4 (53.8) | 4.99 | 2.41 | 7.36 | 3.56 |
| Sieve | 62.1 (63.0) | 27.3 (27.9) | 27.4 (27.9) | 56.6 (58.4) | 50.6 (51.1) | 2.07 | 1.85 | 2.07 | 1.85 |
| Storage | 50.3 (50.9) | 28.3 (29.9) | 45.3 (47.3) | 54.5 (56.7) | 106.7 (108.0) | 1.93 | 3.77 | 1.20 | 2.36 |
| Towers | 26.1 (26.2) | 13.2 (13.4) | 12.6 (12.8) | 112.0 (114.7) | 17.6 (20.8) | 8.49 | 1.33 | 8.86 | 1.39 |
| Mandelbrot | 65.4 (65.9) | 35.5 (35.7) | 35.6 (35.7) | 37.5 (37.8) | 31.7 (32.2) | 1.06 | 0.89 | 1.05 | 0.89 |
| NBody | 48.5 (48.6) | 13.9 (14.1) | 13.9 (14.1) | 97.8 (102.6) | 33.8 (34.0) | 7.02 | 2.43 | 7.03 | 2.43 |

- **Geometric means: 2.85 (PyPy) and 2.68 (LuaJIT) without hints** (2.32 and 2.16); 3.27 and 2.82 with them (2.76 and 2.38).
- **None is behind PyPy.** Level with it: `Havlak` (1.02), `Bounce` (1.03), `Mandelbrot` (1.06); `Richards` has 1.15, 1.72 with hints. **Behind LuaJIT**: `Permute` (0.79), `Mandelbrot` (0.89).
- `Storage` is still slower with hints than without; not looked at.

`pyperformance`, the fastest of three turns, in ms:

| | MIR | PyPy | PyPy / MIR | section 14 of mir-functions.md |
|---|---:|---:|---:|---:|
| richards | 0.840 | 0.996 | 1.18 | 0.96 |
| nqueens | 22.251 | 30.659 | 1.38 | 0.88 |
| fannkuch | 44.707 | 63.036 | 1.41 | 0.57 |
| nbody | 5.146 | 6.727 | 1.31 | 1.15 |
| chaos | 1.880 | 6.475 | 3.44 | 0.97 |
| deltablue | 0.265 | 0.287 | 1.08 | 0.90 |

**The mean is 1.50** (0.89 before): ahead in all six, but twice as fast in `chaos` alone.

## 12. Beside Snakehead's C++, and with methods of a few classes in the code (2026-12-31, `claude/05-mir-objects`)

The owner: 「mirとc++のどちらが速い？」. The same measurement (`rivals.py --aot`), with two columns more: the same Python program by way of C++ (`snakehead build --cc clang --release`, of `4a2f323a9`, `claude/05-next`), without hints and with them;
and "by hand", `are-we-fast-yet`'s own C++. Another machine of the same kind than section 11's, so its times are not to be compared with those there; "before" is section 16's state (`39f531463`), measured here. MIR is that of section 17 of [mir-functions.md](mir-functions.md) (`6b06fa7bc`).
Fastest iterations, ms; a ratio above 1: MIR's JIT is ahead. **The time in which the JIT warms up and compiles is not in them.** C++ needs none.

| | MIR before | MIR | MIR, hints | C++ | C++, hints | by hand | PyPy | LuaJIT | PyPy / MIR | LuaJIT / MIR | C++ / MIR | C++ / MIR, hints |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 48.0 | 44.9 | 31.7 | 43.7 | 45.1 | 31.4 | 60.1 | 434.7 | 1.34 | 9.68 | 0.97 | 1.42 |
| DeltaBlue | 19.5 | 21.5 | – | 25.9 | – | 5.5 | 52.8 | 137.5 | 2.46 | 6.41 | 1.21 | – |
| Json | 41.4 | 42.9 | – | 23.2 | – | 14.2 | 82.1 | 66.2 | 1.92 | 1.54 | 0.54 | – |
| CD | 65.8 | 41.9 | 43.5 | 40.5 | 15.8 | 12.5 | 159.1 | 237.6 | 3.80 | 5.67 | 0.97 | 0.36 |
| Havlak | 509.7 | 495.1 | 472.9 | 306.4 | 267.6 | 83.1 | 539.9 | 2258.1 | 1.09 | 4.56 | 0.62 | 0.57 |
| Bounce | 45.1 | 44.7 | 43.7 | 31.0 | 25.7 | 20.3 | 51.8 | 119.1 | 1.16 | 2.67 | 0.69 | 0.59 |
| List | 5.9 | 5.5 | 6.2 | 5.9 | 6.7 | 3.0 | 138.7 | 51.8 | 25.05 | 9.35 | 1.07 | 1.08 |
| Permute | 10.6 | 10.5 | 9.6 | 21.3 | 18.2 | 3.9 | 135.4 | 12.3 | 12.89 | 1.17 | 2.03 | 1.90 |
| Queens | 18.1 | 13.1 | 9.9 | 12.1 | 13.3 | 5.1 | 85.5 | 36.5 | 6.52 | 2.79 | 0.92 | 1.35 |
| Sieve | 25.7 | 28.4 | 28.1 | 23.7 | 23.8 | 17.0 | 57.8 | 47.3 | 2.04 | 1.67 | 0.84 | 0.85 |
| Storage | 27.5 | 31.3 | 47.1 | 26.2 | 27.8 | 33.9 | 63.7 | 104.5 | 2.03 | 3.34 | 0.84 | 0.59 |
| Towers | 12.4 | 4.4 | 4.2 | 11.2 | 12.5 | 5.0 | 128.5 | 16.5 | 29.11 | 3.75 | 2.53 | 2.95 |
| Mandelbrot | 33.1 | 33.4 | 33.3 | 33.0 | 30.3 | 31.4 | 35.6 | 38.2 | 1.07 | 1.15 | 0.99 | 0.91 |
| NBody | 13.2 | 13.2 | 13.0 | 11.9 | 15.2 | 9.1 | 110.3 | 31.5 | 8.37 | 2.39 | 0.90 | 1.16 |

- **MIR's JIT and Snakehead's C++ are level**: 0.99 without hints and 0.98 with them, in the mean; before this section's work 0.91 and 0.79. Program by program they are not: `Permute` and `Towers` are twice as fast with the JIT,
  `Json`, `Havlak` and `CD` with hints 1.6 to 2.8 times as fast by C++. **C++ by hand is twice as fast as either** (0.49).
- PyPy: 3.63 in the mean without hints and 4.06 with them (3.41 and 3.69 before, on this machine). LuaJIT: 3.20 and 3.29. None is behind either.

`pyperformance`, the fastest of five turns:

| | MIR before | MIR | C++ | PyPy | PyPy / MIR | C++ / MIR |
|---|---:|---:|---:|---:|---:|---:|
| richards | 0.805 | 0.633 | 0.801 | 0.940 | 1.48 | 1.27 |
| nqueens | 22.146 | 19.644 | 17.837 | 34.410 | 1.75 | 0.91 |
| fannkuch | 36.753 | 36.224 | 39.797 | 67.803 | 1.87 | 1.10 |
| nbody | 4.780 | 4.784 | 3.802 | 6.427 | 1.34 | 0.79 |
| chaos | 2.317 | 1.798 | 2.315 | 7.079 | 3.94 | 1.29 |
| deltablue | 0.249 | 0.160 | 0.150 | 0.280 | 1.75 | 0.94 |

- **The mean is 1.89 of PyPy** (1.73 before, on this machine) and 1.03 of C++ (0.90). **So the goal, twice PyPy, is nearly reached in the mean here, and by `chaos` alone** if each is asked for; `nbody` and `richards` are the furthest from it.
- "Before" is from another run than the rest, an hour and a half apart, so what changed is better seen by turns, the VM from before and this one, the fastest of 4 to 7 runs each: `richards` 0.79 to 0.63, `deltablue` 0.249 to 0.160,
  `CD` 51 to 40, `DeltaBlue` 24 to 17. **`chaos` did not change** (1.79 and 1.81): the table's difference is noise, and with it some of the mean's.
- `DeltaBlue` compiles for 0.8 s in all, longer than one of these runs lasts: the table does not show how fast it gets.
- **The machine is noisy**: the medians are up to 1.4 times the fastest, and the same program by C++ took 3.8 ms once and 4.9 another time (`nbody`). Within 20% nothing is said.

## 13. With items of tuples, and lengths that are told (2026-12-31, `claude/05-mir-objects`)

[mir-functions.md](mir-functions.md), section 18. Another machine of the same kind, and slower, than section 12's: its times are not to be compared with those there. `pyperformance`, the fastest of five turns, ms; "before" is `f59d97e09`, by the same command some two hours earlier.
**`pow` is the library's again** in "MIR"; the version that worked some powers out by itself, and was taken out, had 3.769 ms for `nbody` and 1.99 in the mean.

| | MIR before | MIR | PyPy, before | PyPy | PyPy / MIR before | PyPy / MIR |
|---|---:|---:|---:|---:|---:|---:|
| richards | 0.688 | 0.714 | 1.174 | 1.180 | 1.71 | 1.65 |
| nqueens | 23.488 | 17.729 | 36.332 | 38.133 | 1.55 | 2.15 |
| fannkuch | 44.782 | 45.455 | 77.852 | 79.864 | 1.74 | 1.76 |
| nbody | 6.114 | 5.495 | 7.790 | 7.963 | 1.27 | 1.45 |
| chaos | 2.255 | 2.252 | 7.703 | 7.775 | 3.42 | 3.45 |
| deltablue | 0.201 | 0.199 | 0.312 | 0.326 | 1.55 | 1.64 |

- **The mean is 1.93 of PyPy** (1.77 before, on this machine). Two are twice as fast: `chaos` and `nqueens`. The furthest from it is `nbody`, of whose time 60% is the C library's `pow`, which PyPy calls too.
- The two VMs by turns, the fastest of five: `nbody` 6.13 to 5.50, `nqueens` 23.6 to 17.5; the other four within 2%.
- `are-we-fast-yet` without hints, by turns, the fastest of three runs (with the powers still in): thirteen within 2%, `Towers` 5.1 and 5.5. No PyPy, LuaJIT or C++ beside them this time.

## 14. With the programs as their authors wrote them (2027-01-01, `d738226a9`)

**The figures of `pyperformance` above are of programs that were edited**: the lines after `if __name__ == "__main__":` were a loop of ours, and `nqueens`, `nbody` and `chaos` were called by other functions than their own (found by `claude/05-bench-originals`, `ade614ce6`, `bench/ORIGINALS.md`).
Of the originals, byte for byte, beside that branch's `pyperf.py`, the fastest of some four runs by turns, ms; the machine has 4 processors, nothing else ran:

| | MIR | the baseline | PyPy | PyPy / MIR | edited, section 13 |
|---|---:|---:|---:|---:|---:|
| richards | 2.794 | 4.695 | 1.002 | 0.36 | 1.65 |
| nqueens | 15.057 | 34.401 | 29.785 | 1.98 | 2.15 |
| fannkuch | 39.882 | 118.931 | 61.836 | 1.55 | 1.76 |
| nbody | 45.737 | 44.991 | 6.799 | 0.15 | 1.45 |
| chaos | 7.333 | 8.610 | 6.341 | 0.86 | 3.45 |
| deltablue | 0.368 | 0.566 | 0.299 | 0.81 | 1.64 |

**The mean is 0.70 of PyPy, where the edited programs had 1.93. So the goal, twice PyPy, is not reached on `pyperformance`, nor nearly**, and what sections 12 and 13 say of it does not hold of the originals. The compiler's inference learns less there, and more is left to the JIT: the same `nbody` has most of its loops refused.
What stops it: **`nbody`: one thing, a loop over a value of no known type** (`advance`, "a generator", three loops of four); `richards`: attributes of `Any`s by the VM, 5 and 4 million times in 400 rounds (the pc 31 of `schedule`, 40 of `IdleTask.fn`); `chaos`: an `Any` as another type, and
`get_random_trafo`, which has the VM run an operation each time. `deltablue` was not looked into.
`are-we-fast-yet` without hints runs the original code (but two lines of its harness); with hints its programs were rewritten too, so those columns do not hold either.

## 15. `Bounce` (2027-01-01, `d738226a9`)

The owner's question: why is it slow? `are-we-fast-yet` without hints, the fastest round and in brackets the median of 60, four runs by turns, ms; nothing else ran:

| before the merge | MIR now | PyPy | the baseline |
|---:|---:|---:|---:|
| 46.6 (48.1) | 49.5 (51.5) | 48.0 (49.9) | 105.2 (108.1) |

- **The 6% since the merge are where the code lies, not what it is.** The inner loop has 105 instructions (all its ways) where it had 104, and takes the same part of the time, 89 and 90%. The same code put 0, 16, 32 or 48 bytes behind a multiple of 64 takes 46.4, 41.8, 42.8 and 42.6 ms, and in a second measurement 48.3, 43.3, 44.9 and 44.3:
  so the place is worth a tenth, and 42 is less than before the merge. With hints the order of the four is another (46.0, 47.9, 44.0, 45.7). Why a place is good is not known: no counter of the processor's can be read here.
- **Beside the baseline it is twice as fast, beside PyPy level.** One step of a ball takes 3.3 ns. Without a bounce these are 56 instructions, 17 of them jumps.
- **What could go**, by reading the loop; what each would gain is not measured: the length is asked for twice, by the loop and by the index (4 instructions); three jumps that another order of the blocks would save; whether the collector or somebody else wants something, each round (4); whether the fields are small ints (8), which only knowledge of the fields would save.
  The branches of the four walls depend on the data, and PyPy has the same; what they cost is not known.

**[Proposed]**: 1. loops' heads at a multiple of 64 and the blocks in an order with fewer jumps: small, in `write.py` and `mir.inc`, but the measurement above says that it has to be tried on all programs, as it may lose as well; 2. the second question for the length by `ranges.py`: small to middle. Both together might give 5 to 15% by guess, not twice.

**What each check costs, measured** (2027-01-01, `07b7f907` before it was rebased; same machine type): the loop's own instructions, as the JIT gives them without hints (`replay.py --rows`), in a program of their own, with some taken out. ms for 3,000 times 50 rounds of 100 balls, with what sets up the balls, the fastest of 60; the four numbers are the loop's head 0, 16, 32 and 48 bytes behind a multiple of 64. "No walls": the balls stand still, so no jump is hard to foresee.

| | as in the benchmark | no walls |
|---|---:|---:|
| as it is | 40.6 43.8 39.9 43.8 | 34.0 34.2 34.3 34.7 |
| the length asked for once | 42.2 39.6 38.6 39.6 | 32.4 32.3 32.4 32.9 |
| the two questions of the VM's in each round taken out | 36.2 40.8 38.2 39.1 | 30.5 30.9 30.9 31.0 |
| both | 35.1 37.6 37.3 45.5 | 28.8 29.0 29.1 29.3 |
| no question whether a field is a small int | 35.1 36.9 45.3 37.6 | 30.2 30.3 30.8 31.0 |
| ... whether the sum is too large | 39.5 39.0 38.4 40.5 | 30.4 30.4 30.6 31.2 |
| ... whether the item is `None` | 40.0 39.3 39.1 40.2 | 32.3 32.2 32.4 33.0 |
| none of these | 29.9 36.9 33.7 39.0 | 21.3 21.5 22.0 22.3 |

- **The place matters only where the walls do**: without them the four are within 3%, with them 10 to 30% apart, and not in the same order from one version to the next. So it is most likely how the processor foresees those jumps, and a head at a multiple of 64 is no remedy. **The 6% are of that size and no regression of the code.**
- **The walls are 6 to 9 of 40 to 44 ms.** In whole programs, with the balls standing still: MIR 42.7 to 34.7 ms, PyPy 51.9 to 35.1 (the fastest of three runs, in which the machine was noisy). So with PyPy too the rest is level.
- **What can go without knowing more**: the second length (about 2 ms), and one question to the VM where there are two (at most half of 3.5). Together 3 to 4 ms, 7 to 9%. What the fields hold (small ints, no `None`) is another 6 to 8, and is only to be had where the class promises it. Twice PyPy is not in this loop.

## 16. `nbody` and `richards` as their authors wrote them (2027-01-01, after the merge of `claude/05-next` at `4a6f35cfa`)

`pyperformance`'s originals beside the `pyperf.py` of `claude/05-bench-originals`, the fastest of four runs by turns, ms; nothing else ran. "Before" is the VM of `d738226a9` with the same images:

| | before | now | PyPy | PyPy / before | PyPy / now |
|---|---:|---:|---:|---:|---:|
| richards | 2.652 | 2.099 | 1.098 | 0.41 | 0.52 |
| nqueens | 15.397 | 14.758 | 33.418 | 2.17 | 2.26 |
| fannkuch | 37.815 | 36.886 | 65.855 | 1.74 | 1.79 |
| nbody | 43.291 | 12.194 | 6.443 | 0.15 | 0.53 |
| chaos | 7.042 | 6.938 | 7.705 | 1.09 | 1.11 |
| deltablue | 0.361 | 0.286 | 0.288 | 0.80 | 1.00 |

**The mean is 1.04 of PyPy** (0.77 before on this machine; 0.70 in section 14, on another). Twice PyPy is not reached but by `nqueens`.

- **A loop whose values are taken apart** was refused for a mark on its step that only says that they are (`RESUME`, 0x200). `a, b = x` (`Unpack`) is in the code now (`unit.py`, `unpack`): of a tuple, or of a list of `Any`s, of so many items, the items are read and no tuple is made; the VM does the rest.
  A guard on what an item is leaves where all are in their variables, as an iterator must not be asked twice.
- **An attribute of an `Any` is found by up to four classes in the code**, where it was two (`known_class`, `mir_dyn`): `richards` has four kinds of tasks. `&`, `|` and `^` of small ints are in the code too.
- **What is left in `nbody`**: the C library's `pow`, 200,000 times a round: 3.0 ms by itself, and a third of the samples. PyPy calls it too, and it stays (the owner). Twice PyPy would be 3.2 ms a round, so it is not to be had there. The rest is the code: each `v[0] -= x` asks for the list's type and length, and for the number's, twice.
- **What is left in `richards`**: half is in `schedule`, its calls of a method by four classes among it (two are found in the code, the others by `mir_target`, 7%). Not looked into further.

**Tested**: `test.py apart` is new (all that can be taken apart, iterators, loops in which the lists change, one to six classes at one place, bits of ints of all sizes), 158 ways, with the stress collector too; the other programs; some 350 random ones; the repository's, where none differs.

## 17. The originals once more, and how much hangs on the types (2027-01-01, `claude/05-mir-objects`)

As in section 16, the fastest of five runs by turns of at least a second each, ms; nothing else ran. "Before" is the VM of `f065786ca`; "now" has the changes of section 24 ([mir-functions.md](mir-functions.md)). The images are those of this branch's compiler, and those of this branch **merged with `claude/05-originals-speed`** (`433f429fb`; a trial that is not pushed):

| | before | now | now, merged images | PyPy | PyPy / now | PyPy / now, merged |
|---|---:|---:|---:|---:|---:|---:|
| richards | 2.086 | 2.008 | 0.475 | 0.945 | 0.47 | 1.99 |
| nqueens | 14.514 | 13.170 | 13.327 | 27.153 | 2.06 | 2.04 |
| fannkuch | 35.552 | 27.528 | 27.474 | 60.555 | 2.20 | 2.20 |
| nbody | 11.545 | 11.535 | 4.493 | 6.369 | 0.55 | 1.42 |
| chaos | 6.989 | 6.793 | 2.547 | 6.630 | 0.98 | 2.60 |
| deltablue | 0.293 | 0.286 | 0.160 | 0.263 | 0.92 | 1.65 |

**The mean is 1.95 of PyPy with the merged compiler, and 1.01 with this branch's alone** (0.94 before, on this machine and day). None is behind PyPy when merged; twice PyPy and more are `nqueens`, `fannkuch` and `chaos`, `richards` just not.

- **Most of it is types, not the JIT**: the merged images with the VM as it was before gave 1.63, and this work the rest. What gives the types is the inference of `claude/05-originals-speed` together with this branch's `taken_for` (`vmgen.ml`); either alone leaves `richards` above 2 ms.
- **What is left**: `nbody`: 3.0 of its 4.5 ms are the C library's `pow`, which stays (the owner), so 1.42 is near what is to be had; `deltablue`: the growing of lists and `mir_records`, and its compiling takes 0.4 s.
- `are-we-fast-yet` without hints is as it was: 1.3% slower in the mean than before the types came from memory, `Towers` 9%. That was measured with a build a few mendings older.

## 18. On the tree of `claude/05-next` (2027-01-01, merged at `d6043aec8`)

That tree has `claude/05-originals-speed` in it, so the images are this branch's own again. As in section 17, five runs by turns:

| | now | PyPy | PyPy / now |
|---|---:|---:|---:|
| richards | 0.487 | 0.933 | 1.92 |
| nqueens | 12.616 | 28.533 | 2.26 |
| fannkuch | 27.064 | 62.420 | 2.31 |
| nbody | 4.538 | 6.404 | 1.41 |
| chaos | 2.333 | 6.681 | 2.86 |
| deltablue | 0.155 | 0.255 | 1.65 |

**The mean is 2.01 of PyPy, and none is behind it.** `chaos` had 5.2 ms right after the merge: the compiler asks for the number of what goes to `math.sqrt` now (`real`), which MIR's JIT refused. A `shvm` whose own part is built by GCC 13 is within 2% on four of them and 7 to 12% slower on `nqueens` and `fannkuch` (one run each).

**are-we-fast-yet** without hints on the same tree, the fastest of three runs, PyPy / MIR: Richards 1.41, DeltaBlue 3.10, Json 1.47, CD 5.41, Havlak 2.45, Bounce 1.14, List 17.9, Permute 10.2, Queens 5.44, Sieve 1.93, Storage 2.04, Towers 20.1, Mandelbrot 1.08, NBody 7.15; the mean 3.59. **None is behind PyPy.** With hints three programs do not compile (`Richards`, `Havlak`, `CD`: lists of typed objects given to dynamic code); the other nine are at 4.40.

## 19. With the inference of `claude/05-infer-reach` (2027-01-01; a trial merge of `060e04891`, not pushed)

The originals, the fastest of four runs by turns; the machine was some 15 to 20% slower than for section 18, PyPy too, so only the columns here compare:

| | this branch | with that inference | PyPy | PyPy / this | PyPy / with it |
|---|---:|---:|---:|---:|---:|
| richards | 0.582 | 0.504 | 1.097 | 1.89 | 2.18 |
| nqueens | 15.185 | 15.215 | 36.137 | 2.38 | 2.38 |
| fannkuch | 32.033 | 28.967 | 78.185 | 2.44 | 2.70 |
| nbody | 5.567 | 5.661 | 7.789 | 1.40 | 1.38 |
| chaos | 2.905 | 1.738 | 7.859 | 2.71 | 4.52 |
| deltablue | 0.190 | 0.176 | 0.324 | 1.70 | 1.84 |

**The mean is 2.33 of PyPy, where it was 2.03.** `are-we-fast-yet` without hints: 3.77, the least `Mandelbrot` with 1.06 and `Bounce` with 1.08; with hints `Mandelbrot` has 1.02 (two runs). `tests/vm_mir_test.py` passes on that tree.
