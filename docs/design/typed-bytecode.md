# Types and ranges noted in the bytecode: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), on the branch `claude/05-typed-bytecode` alone, on top of [opt-jit.md](opt-jit.md). To be thrown away. The compiler writes no note unless
`SNAKEHEAD_VM_NOTES` is set, and its images are then the same bytes as before; the VM reads none unless an option says so.

**The question.** The compiler knows more than an instruction says. If the bytecode carried the item type of lists and the range of ints, how many tests could the JIT leave out, and what would it cost?

**Result.**

1. **The kind of a list of fixed-width items is worth noting**: loops over `list[u8]`, `list[i32]` and `list[f32]` are 2.5 to 3.4 times as fast in **today's JIT**, and about 10 times in the optimising tier. The
   instruction (`LGETV`, `LSETV`) does not say the width, so today's JIT calls a function for each item and the tier leaves the loop.
2. **Ranges are not worth noting**: 1% (26 loops, geometric mean). The tier finds the same ranges by itself and more: 5%, or 8% with a guess about items. Leaving out every overflow and tag test, right or wrong, would give 16%.

## 1. The notes

A `NOP` with operands, which the VM has always skipped: no new instruction and no new image version.

| `Bx & 3` | says of register A | where |
|---|---|---|
| 1 | its range in the whole function: 0 or -2**n to 2**m - 1, from `Ranges.local` | the function's start, if it has a loop |
| 2 | the kind of the fixed-width list in it | the same |
| 3 | its range at the head of the loop that begins here (a `range()`'s hidden counter) | before the loop |

**None is believed.**

- **A kind**: the list object's type is tested, once before the loop where the list does not change (the tier) or at each item (the baseline). Another kind: the interpreter does the instruction.
- **A range**: what comes into the loop is tested once before it. That each round keeps to the range is proven in the SSA; a note that cannot be proven is dropped, and the tests stay.

## 2. The variants

| `SNAKEHEAD_VM_OPT=1000,...` | |
|---|---|
| `notes` | the notes, checked as above |
| `range` | no notes: the tier's own ranges, by widening and from what branches show, with a guard of 24, 31 or 46 bits on what comes into the loop |
| `look` | a list's kind without a note: that of the object in the register when the loop is compiled, tested as a noted one is |
| `items` | an int out of a list, a field or a global is taken to be 0 to 2**30 - 1. **This costs nothing**: one `test` with another constant asks for the tag and the range. Wrong too often: the loop is compiled again without it |
| `unsafe=N` | tests left out without proof, to see what they cost at most. **Wrong code** |

`SNAKEHEAD_VM_JIT=kinds`: the baseline takes the notes of kinds.

## 3. Speed

`bench/vm_jit/compare.py --scale 16 --runs 13`, the fastest run, as a part of the tier's time without all this (smaller is better). A shared machine with 4 CPUs, clang 18. The same engine twice differs by up to 3%, once 9%.

| | notes | range, look | with items | no overflow or tag test at all |
|---|---|---|---|---|
| **fixed widths:** bytes_blur (`u8`) | 0.10 | 0.08 | 0.08 | 0.08 |
| total32 (`i32`) | 0.11 | 0.10 | 0.10 | 0.08 |
| saxpy32 (`f32`) | 0.10 | 0.08 | 0.08 | 0.08 |
| **plain ints:** histogram | 0.93 | 0.86 | 0.75 | 0.50 |
| total | 0.94 | 0.94 | 0.95 | 0.51 |
| life | 0.99 | 0.95 | 0.81 | 0.51 |
| bubble | 0.99 | 0.83 | 0.83 | 0.62 |
| tally | 1.02 | 0.98 | 0.79 | 0.73 |
| hail | **1.28** | **1.15** | 0.99 | 1.03 |
| **geometric mean of the 26 loops without fixed widths** | 0.99 | 0.95 | 0.92 | 0.84 |

- **`hail` is slower with fewer tests**, repeatedly, typed and untyped. Why was not found.
- **Loops over floats gain nothing**: they have few of these tests.

**Today's JIT** (`--programs ranges --scale 8 --runs 15`):

| | JIT, ms | with noted kinds |
|---|---|---|
| bytes_blur | 57.1 | 0.40 |
| total32 | 23.5 | 0.29 |
| saxpy32 | 25.1 | 0.33 |

For ranges only the limit was measured, with stencils that do not test ints: 8% (18 loops), 25 to 32% in the two loops that only count. Using a note would need the proof of section 1, which the baseline has no pass for, and a second set of
stencils. Not built.

**Why the notes of ranges give so little:**

- What the compiler can prove, the tier can too: constants, masks, remainders, a `range()`'s bounds. What the tier lacks, the values that come in, it reads from the registers when it compiles.
- What neither can prove is most of the rest: a sum that grows (`t += x`), and the items of a `list[int]`, any of which may be a big int. The compiler has no range for the items of a list, a parameter or a result
  ([program-ranges.md](program-ranges.md)). If it had, an item's note would still need a test at each load, at the price of today's.
- A bound that the compiler has by counting a loop's rounds cannot be proven from one round to the next, so such a note is dropped.
- Code without hints has no such notes: its locals are `Any`s.

## 4. What it costs

| | |
|---|---|
| **the compiler** | 34 lines in `vmgen.ml`; `Ranges` was there. No time that shows on the largest file of `tests/corpus` |
| **images** | 0.09% (64 programs, 6.61 MB: 1,117 notes of ranges, 325 of loops, 48 of kinds) |
| **the interpreter** | one `NOP` a note, a call or a loop's start: nothing measurable |
| **the VM's text** | 23 KB more (0.7%) for all of it, the options to measure with included |
| **kinds in the baseline** | about 70 lines, 11 stencils |
| **kinds in the tier** | about 120 lines, with `u8(x)` and its like |
| **ranges in the tier** | 314 lines (`opt_range.inc`), used by `range` and `notes` alike: a note needs the same analysis to be checked |
| **compiling a loop** | no difference beyond the noise (4.0 to 4.4 ms for the five programs' loops) |
| **the Python port** | not done. The port has `ranges.py` already, so it is the same 34 lines again, and the lists of equal images would change once |

**A real form** would not be this `NOP`: in a loaded module the `NOP` behind a new list names its type already (`verify.cpp`). A kind belongs in the instruction (`LGETV` has no bits left: a word more, or an instruction for each kind).

## 5. Is it right?

| what | result |
|---|---|
| random programs (`tests/vm_opt_test.py`, now with fixed-width lists too) with true notes, each in 9 or 10 ways, against the interpreter | 237 the same, 7 too slow to compare |
| **with untrue notes** (`--notes lies`: four in five are given another register, range, kind or meaning) | 391 the same, 5 too slow |
| the tier's own ranges, no notes | 149 the same, 3 too slow |
| 1,794 programs of `tests/corpus`, `tests/cases` and `tests/vm/cases` with everything on, against the JIT without | 1,679 the same, 106 do not compile for the VM, 9 differ from themselves |
| `tests/vm_jit_test.py`, all off | the one failure that [opt-jit.md](opt-jit.md) 4 has |
| 33 programs compiled without `SNAKEHEAD_VM_NOTES`, by this compiler and the one before | the same bytes |

After the loop's end was corrected in [opt-jit.md](opt-jit.md) (5, "found by reading"), 183 random programs, half with untrue notes, and the 1,794 of the corpora were run again: no difference.

**The test with untrue notes is a weak one for ranges**: with a VM made to believe them (`,believe`) it noticed 2 programs of 60, as few random loops reach the end of 62 bits just where a note lies.

**Not tested**: AddressSanitizer, the stress collector, threads, damaged files other than their notes.

## 6. What this says (**[Proposed]**)

1. **Take the kinds, apart from the rest**: they help today's JIT, for little code. Whether by the compiler or by a cell that remembers the list's kind, as dynamic code's cells do, is open: the cell needs no change of image or port. It was not built.
2. **Leave ranges out of the bytecode.** If the tier is built, its own analysis and the guess about items belong in it.
3. **A larger gain may be in the lists**: were the compiler to prove that a `list[int]` holds small items only and keep it as 32-bit ones, the load would need no tag test and the range would be true by the storage. Not measured.
