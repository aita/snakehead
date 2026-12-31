# MIR to x86-64, a small trial

It asks whether a JIT can go from MIR straight to machine code, with no level between, and still be near clang. An experiment in `backend/snkx64/`, which nothing uses: it is not in the VM, and it takes ints of 64 bits, floats, branches and calls only.

- **The code is good enough.** Guarded loops took between 0.3 and 1.4 of clang's time, and are 2 to 13 times as fast as the VM with today's JIT.
- **No level between was needed for this.** That is said of x86-64 and of numbers, not of the collector, of polls or of arm64 (section 4).
- **It compiles too slowly.** Machine code takes 2 to 3.5 µs an instruction, and what comes before it takes 0.6 to 11 ms a function. Step 0 aimed at 1 µs a value for all of it. The cause is how MIR is held and expanded, not how code is made from it.
- **Guards matter more here than through C.** The general form, which clang makes good, is slow without it: of the five dynamic loops four were slower than the VM's JIT and one was no faster. [mir-step4.md](mir-step4.md) had left that open.

## 1. How

`snkx64/` had 3 files: an encoder (`asm.py`), the registers (`alloc.py`), and the instructions (`emit.py`); section 5a has what became of them.

- **Order**: a loop's blocks stand together. An exit (a call of the general form, then a return) is placed for the allocation right behind the last block that goes there, so that what it needs does not live through the loop; its code is written at the end.
- **Registers**: linear scan. A value has one interval and one place, a register or the stack, for all its life. Hints put a block's parameter where its argument is, so that a loop's edge mostly moves nothing.
- **Instructions**: one MIR instruction at a time. A comparison or an overflow used once, by the branch behind it, becomes flags. Constants go into the instruction; a multiplication by a power of two is not special.
- **`ranges` gained one rule**: a division or a remainder by a power of two becomes a shift or a mask, where the number is known not to be negative. It is for every back end. Without it `int_loop` and `collatz` spent their time in `idiv`.

## 2. How fast

Milliseconds, the fastest of 9 (`backend/bench/x64.py SHVM`), of two runs on a noisy machine:

| | VM + JIT | general: x64 | clang | guarded: x64 | clang | bytes, guarded |
|---|---|---|---|---|---|---|
| int_loop | 15.5, 13.1 | 9.9, 16.6 | 6.9, 8.8 | **7.0, 7.0** | 5.7, 5.7 | 224 |
| float_loop | 44.5, 39.1 | 30.7, 29.1 | 37.6, 37.8 | **17.1, 17.8** | 38.7, 40.6 | 192 |
| fib(30) | not measured | 6.7, 10.4 | 5.4, 6.7 | **4.1, 6.1** | 5.9, 6.6 | 256 |
| poly, of ints | 27.5, 28.8 | 27.3, 48.2 | 11.2, 18.2 | **4.0, 5.7** | 5.3, 6.3 | 704 |
| poly, of floats | 38.3, 40.1 | 65.1, 48.4 | 25.8, 22.8 | **6.1, 6.2** | 19.0, 18.9 | 368 |
| collatz | 61.1, 60.9 | 156.5, 131.7 | 23.8, 27.8 | **23.5, 30.3** | 16.5, 21.0 | 320 |
| mandel | 19.7, 19.3 | 47.4, 55.4 | 12.1, 16.3 | **3.1, 3.4** | 2.5, 2.6 | 1024 |
| turns | 40.6, 39.4 | 64.5, 48.4 | 26.3, 26.0 | **3.1, 5.8** | 4.0, 4.2 | 944 |

- `float_loop` and `poly` of floats are faster than clang's. Why was not looked into; it is no sign that this back end is the better one.
- Step 0's own machine code had `mandel` 4.6, `turns` 7.9 and `poly` of ints 9.9.
- As in [mir-any.md](mir-any.md), there is no poll and no collector here, which the VM's figures include.

## 3. How long it takes to compile

**Since then it is 15 to 54 times as fast: [mir-fast.md](mir-fast.md).** What follows is how it was.

`tests/subset_x64.py`, the whole way from bytecode compiled by `snakehead build --release`; one function, without the general form it leaves to; medians, µs, the second of two runs:

| | instructions | translate | expand to simplify | `ranges`, simplify | machine code | of it, registers | all |
|---|---|---|---|---|---|---|---|
| int_loop | 28 | 234 | 799 | 1,642 | 80 | 60 | 2,800 |
| float_loop | 20 | 148 | 234 | 272 | 63 | 40 | 700 |
| fib | 26 | 131 | 270 | 157 | 61 | 39 | 600 |
| poly, of ints | 66 | 227 | 1,087 | 1,728 | 144 | 92 | 3,200 |
| poly, of floats | 34 | 179 | 1,294 | 504 | 84 | 53 | 2,100 |
| collatz | 37 | 238 | 776 | 870 | 99 | 74 | 2,000 |
| mandel | 85 | 1,553 | 7,078 | 2,441 | 295 | 176 | 11,400 |
| turns | 86 | 526 | 6,645 | 3,133 | 206 | 128 | 10,500 |

The instructions are those left at the end. The first compilation in a process takes up to 2.2 times as long. CPython takes 3 to 5 times as long and makes the same bytes.

- **Machine code is 2 to 10% of it**, more than half of that for registers. Values are found by their names, in dicts of strings. Step 0 numbered them, and took about 0.5 µs a value.
- **Expanding makes much that is taken out again**: `mandel` and `turns` have versions of blocks, each with every macro written out.
- **`ranges` sweeps over all blocks until nothing changes.** For `int_loop` that is some 300 visits of blocks for 28 instructions. A list of the blocks that have to be looked at again would do.
- It pays off late: for `poly` of ints after about 800,000 rounds of the loop, for `mandel` after one run of 20 ms.

## 4. Is a level between needed? (**[Proposed]**)

**Not by what was seen here.** What such a level is for was done without it:

| | here |
|---|---|
| instructions that become one (compare and branch) | a count of uses, looked at when the branch is written |
| operands that have to be in certain registers | `rax`, `rdx` and `r11` belong to no value; a move more at a division |
| code out of the way | an order of the blocks |
| parallel moves | made when an edge is written |

What would ask for one, and was not tried:

1. **A second machine.** arm64 has other operands for constants and addresses. The order and the registers do not know x86-64 but for its list of registers, and could be shared.
2. **Maps for the collector at calls and polls.** They need to know where each value is. One place for its whole life makes that simple.
3. **A value that moves**, to memory over a call and back in a loop. Then moves are instructions that later work wants to see.

So the proposal is: no new level for now; **first give MIR a form that is held in numbers and arrays**, with the text and the names as they are. It would serve every pass, and this back end with them.

## 5. Is it right?

- Random programs, 800 of them, each with all registers, with 5 and with 2 of each kind, before and after `ranges`: the interpreter's results. Each runs in a process of its own;
- each predicate of `icmp` with a constant on either side or none, as a value and before a branch: 9,360 comparisons;
- the functions of `tests/py_test.py`, in both forms: 108 calls gave what the VM prints. 210 want the runtime, which the test does not have, and were left out. **So lists, strs, large ints and most ways out of a guard are not tested as machine code**;
- the tests are known to notice: a register used again too early, moves in the wrong order, a comparison turned wrongly, and `ranges`' new rule used on negative numbers. That `rax` was given to a value they did not notice.
- **every instruction that computes, on every type and on edge values** (`tests/conformance.py --backend x64`, 2026-12-31): the interpreter's results, for each function that `snkx64` takes, with all registers, with `rcx` alone and with none, and
  again with each edge value as a constant. It found what the random programs do not make: `sdiv`, `srem`, `ashr`, `lshr` of `i8` and `stof` from `i8` were worked out as if the byte had no sign, and `srem` of the least `i64` by -1 stopped the program.
  Those of `i8` are refused now, `srem` asks for -1 first. **No code of the VM's JIT had them**: a bool is all that is an `i8` there, and of 27,757 pieces of code (the images of `test.py corpus`) none was refused for it; its divisors are tagged ints, which are even.
- **every instruction of the processor's that is used** (`tests/insts_test.py`): `snkx64/insts.py` has a line for each, with its operands, its encoding as Intel's manual writes it, and what else it reads and writes. 16,800 of them, with registers, words of the frame,
  memory with an index, constants and random numbers, are what LLVM's assembler makes of their text (`snkx64/listing.py`), and so are whole random functions, jumps and constants included. What a line says is read and written is tested by running it. A new line is tested with nothing written;
- **the allocation of registers** (`tests/alloc_test.py`, `snkgen/check.py`): the code is walked with what is in each register and slot, whoever placed it there. 1,800 allocations of random functions and those of the JIT's units of some images are right. Of 3,600 that were broken on purpose, those that it does not
  notice do no harm: their code was run. **It does notice a value in `rax`.**

## 5a. How it is laid out since 2026-12-31

By the plan `backend-structure.md` (on `claude/05-backend-design`; its D1 to D7 are the owner's decisions), stages 0 to 3. `snkgen/` knows no processor, and imports nothing of `snkx64/`.

```text
 MIR (Flat)
   | snkgen/select.py    which rule writes each instruction, what it takes in, folded addresses: a table beside the function. What has no rule is refused here
   | snkgen/alloc.py     where each value is
   | snkgen/write.py     rows: blocks, frame, edges, calls; each instruction by its rule (snkx64/rules.py, with snkx64/write.py)
   v
 rows (snkgen/rows.py) --> snkx64/encode.py --> bytes, and where they want an address: the JIT
                       +-> snkx64/listing.py -> text for an assembler
```

- **To add an instruction of the processor's**: a line in `snkx64/insts.py`. **To take one of MIR's**: a line in the table at the end of `snkx64/rules.py`, and a function if none does; `tests/conformance.py --backend x64` tests it, with nothing written.
  **Several that become one**: a rule with no types, and where it applies in `X64.fuse`. They have to be neighbours still.
- `TARGET.takes(shapes, shape)` says beforehand whether there is a rule. Two things are said of a function alone, and also before anything is written: a loop with two ways in, and an index of fewer than 64 bits that is not constant.
- **A rule says which registers it writes beside its results** (`breaks`), and which it borrows (`lends`: shifts, `rcx`). `snkx64/check.py` compares that with the rows, by what `insts.py` says of each instruction; `alloc_test.py` runs it. Today's allocation does not need it: three registers are kept free.
- **The same code to the byte** as before stage 3, in 2,644 units of the JIT and 1,000 allocations of random functions. **Compiling takes 2 to 5% less** (`deltablue` 367 to 347 ms, the fastest of 11, by turns): the rows cost 3 to 7% at first; one list that is kept,
  5 numbers a row, and addresses folded in one walk with lists in place of dicts more than paid for them.
- By the way: a comparison of 32 bits, or of `f32`, just before its branch was taken and compared 64 bits. It is refused now. The JIT has none.

## 6. Not done

The VM: its frames, polls, the collector, errors. arm64. Shifts by a number that is not constant, ints of 32 bits, `switch`, `slot`, more than two results: refused with a reason. Loops turned so that their test is at the end. Values that move.
