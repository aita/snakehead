# The mini collector in short steps

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a trial** (2026-12-25), for programs compiled to C++, behind `SNAKEHEAD_GC_MINI_STEPS` (`runtime/mcu/build.py --gc-steps`). No board has it by
itself, and the register VM does not have it yet (section 6).

The mini collector (`runtime/src/gc/mini.cpp`) stops the program for a whole collection. On a Game Boy Advance, a frame of which is 16.7 ms, that is several
frames with a scene of some hundred objects. With this option it marks and sweeps a little at a time.

## 1. What it gives

`runtime/mcu/bench/frames.py` on the GBA (mGBA's core): a scene of linked objects stays, and each of 1,500 frames makes a list and 6 small
objects and stores one into the scene. A frame's own work is about 1 ms. "Live" is the scene's share of the arena, of which 7 to 9% are the collector's own
bitmaps and its mark stack.

| arena | objects | live | longest frame before | by steps | mean before | by steps |
|---|---|---|---|---|---|---|
| 128 KiB | 50 | 2% | 6.7 ms | 3.0 ms | 0.99 ms | 1.06 ms |
| 128 KiB | 200 | 8% | 18 ms | 2.9 ms | 1.05 ms | 1.21 ms |
| 128 KiB | 800 | 33% | 57 ms | 3.3 ms | 1.21 ms | 1.34 ms |
| 128 KiB | 1,500 | 60% | 95 ms | 4.1 ms | 1.26 ms | 2.26 ms |
| 64 KiB | 500 | 40% | 35 ms | 3.7 ms | 1.20 ms | 1.68 ms |
| 64 KiB | 800 | 65% | 50 ms | 5.0 ms | 1.45 ms | 3.16 ms |
| 64 KiB | 900 | 73% | 53 ms | 6.1 ms | 1.72 ms | 3.89 ms |
| 64 KiB | 1,000 | 80% | 55 ms | 25 ms | 2.36 ms | 5.56 ms |
| 96 KiB | 1,500 | 82% | 80 ms | 18 ms | 1.72 ms | 4.09 ms |

One step takes at most 1.4 ms: a part of the mark 1.1, of the sweep 1.4, the roots at the mark's start 0.2, and its end 0.7. None of them grew with the number of
objects live. A frame has as many steps as it allocates enough for, two or three where there is room; where there is little, a safe point takes up to four at once.

**What it costs.** 5.2 KB of code. The mean frame of this program, which allocates all the time, takes up to a sixth longer in 128 KiB with a third live or less, and about twice as long past 60% live,
where one mark follows the other. And room: the program goes on while the mark is under way, and what dies meanwhile stays until the next one.

**Where there is no room left it is as before.** An allocation that finds nothing ends the mark at once, and collects whole if that is not enough. In this program that
begins between 73% and 80% live.

**And holes lie elsewhere.** Three programs of the corpus that just fitted in 256 KiB (`dyn_dict_items`, `io_mixed_text`, `std_tempfile`) end for want of memory with the
steps: 58 to 171 KB are free, but no block of the 24 to 64 KB asked for, as what the C stack may refer to stays where it is when the arena is compacted. Ending the sweep before a
large block is taken did not change that.

So this is no bound that holds always: a compaction, too, is done whole. It is for a program that keeps a quarter of its arena free.

## 2. How it works

**The barrier was there.** Compiled code tests `marking()` at every store of a reference, on a board too: the test comes with the headers, and
the mini collector always answered no. Now it answers yes while a mark is under way, and what is stored is marked at once (`log_slow`; there is no log). A new
object is given to the mark as it is adopted. So a store that hides an object behind one already traced is heard of, as in the incremental collector.

| | when | whole or in parts |
|---|---|---|
| the mark begins: roots, tracers | a safe point, once a quarter of the arena or as much as is live was allocated, whichever is more; or before that, when the room left is twice what the program takes beside a mark at 64 bytes a step | whole; the roots are precise there |
| the mark | each step 48 units: a reference traced, or an object taken from the stack | parts; a long list 16 elements at a time |
| the mark ends: roots again, generators' frames again, finalizers, identities | when nothing is left to trace | whole |
| the sweep | each step 12 free runs, and more where an allocation finds nothing in what is swept | parts |

**The pace.** The work left is the last mark's, an eighth more, and something for what was allocated since; a whole collection says it as well. The steps are laid so that the mark ends
before the room does, of which a twenty-fourth of the arena and an eighth of the rest are kept back: the last free bytes lie in pieces too small for most of what is
asked for. What is
allocated beside a mark is marked too, a unit for every 12 bytes or so, and counts as work: with a step for each 576 bytes the mark would never end, and with one for each 1,000
it took 128 steps where 10 do (section 6). So a step is due after 256 bytes at most. A step that comes late, as more was allocated since the last than it is for, does the parts of up to four.

*The sweep has a pace too*, as no mark can begin before it ends: it is laid to take a sixteenth of what the last one left free. At 256 bytes a step, whatever the room, it took all of it at
73% live, and every third mark or so was ended by an allocation.

A host that has time to spare gives it: `collect_within(ns)` goes on until it is used up.

**A long list** is traced in pieces, as the incremental collector does (`Type::trace_range`), with what it holds in between. That also keeps the mark stack, 512 entries,
from overflowing, after which all marked blocks from the first that had no room are traced again. A whole collection does the same since (half of the stack's free room at a time, lists in one
another to a depth of six): before, 800 objects in one list took 100 ms where it takes 57, and 1,500 took 151 where it takes 95; one of 500, which had room, takes 7% longer.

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

1. Past three quarters live: smaller pieces of what is free would have to serve, or a frame to wait for the collector.
2. The steps' size by the board: 48 units are 1 ms on the GBA, and about an eighth of that on an RP2040 (an estimate by the clocks, not measured).
3. FreeRTOS, where other tasks' stacks are scanned at the mark's end, whole: not measured.
4. The mean time: which part the third is of. A mark that begins later costs less of it (at 32 bytes a step instead of 64, 1.48 for 1.69 ms at 700 objects in 64 KiB) and has the longer frames
   (7.6 for 3.4 ms).

## 6. The register VM

With `runtime/mcu/build.py --vm --gc-steps` (and `runtime/vm/build.py --config 'build.gc="mini"' --gc-steps`, for tests; without the JIT) the VM steps at its own safe points, the back edge of a loop
and every 64th return. All that this needs it has for the incremental collector ([vm-in-programs.md](vm-in-programs.md), 4):

- *The barrier* is `shade_word`, at every store into the heap. An object made while a mark is under way is marked at once, as some stores of one just made are plain ones: a set's new table.
  Without that the tests found three programs with an object missed.
- *The roots* are the VM's own trace of its registers, globals, constants and generators, at a safe point of its only loop. So the rest of the memory, 20 KB in the program below, is not scanned at a mark's
  end: 11 to 19 ms were the longest frames with that scan. Where a native has called the program back, or a host's entry lies between, all of the memory is scanned.

The same program on the GBA with a 128 KiB arena, timed by `time.perf_counter_ns()`:

| objects | longest frame before | by steps | mean before | by steps |
|---|---|---|---|---|
| 50 | 19 ms | 6.7 ms | 2.5 ms | 2.7 ms |
| 200 | 45 ms | 6.1 ms | 2.6 ms | 2.9 ms |
| 800 | 127 ms | 6.2 ms | 3.1 ms | 3.1 ms |
| 1,500 | 185 ms | 7.6 ms | 2.9 ms | 4.4 ms |

It costs 6.9 KB of code (254,388 to 261,268 bytes), most of it the collector's. On the GBA that is in the fast RAM, which it did not fit; so what runs at the start or seldom is in the
cartridge now, and dynamic code's table of answers has 128 heads on a board (512 bytes) instead of 1,024. A build without the steps has 5 KB more for its stack by that.

`tests/vm_test.py --gc steps` runs the VM's tests with each mark checked.
