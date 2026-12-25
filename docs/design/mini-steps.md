# The mini collector in short steps

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a trial** (2026-12-25), for programs compiled to C++, behind `SNAKEHEAD_GC_MINI_STEPS` (`runtime/mcu/build.py --gc-steps`). No board has it by
itself, and the register VM does not have it yet (section 6).

The mini collector (`runtime/src/gc/mini.cpp`) stops the program for a whole collection. On a Game Boy Advance, a frame of which is 16.7 ms, that is several
frames with a scene of some hundred objects. With this option it marks and sweeps a little at a time.

## 1. What it gives

`runtime/mcu/bench/frames.py` on the GBA (mGBA's core, `--arena 131072`): a scene of linked objects stays, and each of 1,500 frames makes a list and 6 small
objects and stores one into the scene. A frame's own work is about 1 ms.

| objects live | longest frame before | by steps | mean before | by steps |
|---|---|---|---|---|
| 50 | 6.5 ms | 3.4 ms | 0.99 ms | 1.36 ms |
| 200 | 17.2 ms | 3.7 ms | 1.05 ms | 1.38 ms |
| 800 | 100 ms | 2.9 ms | 1.46 ms | 1.47 ms |
| 1,500 | 151 ms | 3.6 ms | 1.49 ms | 1.88 ms |

One step takes at most 1.4 ms: a part of the mark 1.1, of the sweep 1.4, the roots at the mark's start 0.2, and its end 0.7. None of them grew with the number of
objects live. A frame has as many steps as it allocates enough for, two or three here.

**What it costs.** 4.1 KB of code. The mean frame of this program, which allocates all the time, takes up to a third longer. And room: the program goes on
while the mark is under way, and what dies meanwhile stays until the next one.

**Where there is no room it is as before.** An allocation that finds nothing ends the mark at once, and collects whole if that is not enough:

| arena | objects live | of the arena | longest frame before | by steps |
|---|---|---|---|---|
| 64 KiB | 800 | 65% | 86 ms | 29 ms |
| 96 KiB | 800 | 44% | 97 ms | 3.2 ms |
| 96 KiB | 1,500 | 82% | 129 ms | 133 ms |
| 128 KiB | 1,500 | 60% | 151 ms | 3.6 ms |

**And holes lie elsewhere.** Three programs of the corpus that just fitted in 256 KiB (`dyn_dict_items`, `io_mixed_text`, `std_tempfile`) end for want of memory with the
steps: 58 to 171 KB are free, but no block of the 24 to 64 KB asked for, as what the C stack may refer to stays where it is when the arena is compacted. Ending the sweep before a
large block is taken did not change that.

So this is no bound that holds always: a compaction, too, is done whole. It is for a program that keeps two fifths of its arena free.

## 2. How it works

**The barrier was there.** Compiled code tests `marking()` at every store of a reference, on a board too: the test comes with the headers, and
the mini collector always answered no. Now it answers yes while a mark is under way, and what is stored is marked at once (`log_slow`; there is no log). A new
object is given to the mark as it is adopted. So a store that hides an object behind one already traced is heard of, as in the incremental collector.

| | when | whole or in parts |
|---|---|---|
| the mark begins: roots, tracers | a safe point, once a quarter of the arena, as much as is live, or half of what was free was allocated: the least | whole; the roots are precise there |
| the mark | each step 48 units: a reference traced, or an object taken from the stack | parts; a long list 16 elements at a time |
| the mark ends: roots again, generators' frames again, finalizers, identities | when nothing is left to trace | whole |
| the sweep | each step 12 free runs, and more where an allocation finds nothing in what is swept | parts |

**The pace.** The work left is taken to be the last mark's and a quarter, or what the bytes in use suggest, if that is more. The steps are laid so that it is done
when half of the free room is taken. A host that has time to spare gives it: `collect_within(ns)` goes on until it is used up.

**A long list** is traced in pieces, as the incremental collector does (`Type::trace_range`), with what it holds in between. That also keeps the mark stack, 512 entries,
from overflowing, after which all marked blocks from the first that had no room are traced again: this was most of the 100 ms at 800 objects.

**A collection that is asked for** (`gc.collect()`), and one that compacts, give up the mark under way and make their own: what died since it began is freed too.

**Jobs.** The heaps of a program are one arena here. What a store asks, whether a mark is under way, goes along when the current heap changes (`Heap::Scope`).

## 3. Tests

- `SNAKEHEAD_GC_MINI_STEPS_TEST=1` in the environment, on a PC: a step of one unit at every safe point, and **each mark is checked by a whole one**; an object that the steps
  missed ends the program. With the barrier taken out the check finds it. With three of five calls of it left out it finds nothing in the same program: most objects are heard of
  twice, when they are made and when they are stored.
- `tests/corpus_test.py --gc-mini --gc-steps` runs the corpus so in a 256 KiB arena (the whole of it, 2026-12-25: no mark missed an object, and but for the three above every program does
  what it does with the collector as it was), `tests/runtime_test.py --gc-mini --gc-steps` the runtime's tests.

## 4. What was looked at and left

- **The sweep alone in parts**, as a first and smaller piece: of 100 ms it is a few.
- **A step by the clock** instead of by work: a board's clock may be coarse, and the units keep within a third of each other.

## 5. What is left

1. The pace where room is short: a mark that begins earlier, so that 65% live is within the steps as well.
2. The steps' size by the board: 48 units are 1 ms on the GBA, and about an eighth of that on an RP2040 (an estimate by the clocks, not measured).
3. FreeRTOS, where other tasks' stacks are scanned at the mark's end, whole: not measured.
4. The mean time: which part the third is of.

## 6. The register VM

It has the stores (`shade_word`), the safe points and the roots of its own that the incremental collector needs ([vm-in-programs.md](vm-in-programs.md), 4), all left out of a build with the
mini collector, which finds the VM's references by scanning memory. They would come in with this option. What it adds to a board's VM is to be measured first.
