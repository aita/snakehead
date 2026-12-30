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
- **That a loop is taken does not make it fast.** `CD` and `Havlak` have dozens in use and stay as they were. I take two reasons for it, neither measured: most time is in functions that a loop calls and that are not taken, and the code for objects loads every field and length anew.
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
