# The mini collector in short steps

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a trial** (2026-12-25), for programs compiled to C++, behind `SNAKEHEAD_GC_MINI_STEPS` (`runtime/mcu/build.py --gc-steps`). No board has it by
itself, and the register VM does not have it yet (section 6).

The mini collector (`runtime/src/gc/mini.cpp`) stops the program for a whole collection. On a Game Boy Advance, a frame of which is 16.7 ms, that is several
frames with a scene of some hundred objects. With this option it marks and sweeps a little at a time.

## 1. What it gives

`runtime/mcu/bench/frames.py` on the GBA (mGBA's core): a scene of linked objects stays, and each of 1,500 frames makes a list and 6 small
objects and stores one into the scene. A frame's own work is about 1 ms. "Live" is the scene's share of the arena, about a tenth of which is the collector's own
bitmaps and its mark stack.

| arena | objects | live | longest frame before | by steps | mean before | by steps |
|---|---|---|---|---|---|---|
| 128 KiB | 50 | 2% | 6.5 ms | 4.1 ms | 0.99 ms | 1.37 ms |
| 128 KiB | 200 | 8% | 17 ms | 4.4 ms | 1.05 ms | 1.43 ms |
| 128 KiB | 800 | 33% | 100 ms | 3.0 ms | 1.46 ms | 1.48 ms |
| 128 KiB | 1,500 | 60% | 151 ms | 3.9 ms | 1.49 ms | 2.27 ms |
| 64 KiB | 500 | 40% | 32 ms | 3.6 ms | 1.17 ms | 1.71 ms |
| 64 KiB | 800 | 65% | 85 ms | 5.3 ms | 1.88 ms | 3.11 ms |
| 64 KiB | 900 | 73% | 88 ms | 6.7 ms | 2.32 ms | 3.84 ms |
| 64 KiB | 1,000 | 80% | 91 ms | 25 ms | 3.37 ms | 5.47 ms |
| 96 KiB | 1,500 | 82% | 129 ms | 21 ms | 2.33 ms | 4.09 ms |

One step takes at most 1.4 ms: a part of the mark 1.1, of the sweep 1.4, the roots at the mark's start 0.2, and its end 0.7. None of them grew with the number of
objects live. A frame has as many steps as it allocates enough for, two or three where there is room; where there is little, a safe point takes up to four at once.

**What it costs.** 5.2 KB of code. The mean frame of this program, which allocates all the time, takes a third longer with room, and two thirds longer past 60% live,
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
asked for. A step that comes late, as more was allocated since the last than it is for, does the parts of up to four.

*The sweep has a pace too*, as no mark can begin before it ends: it is laid to take a sixteenth of what the last one left free. At 256 bytes a step, whatever the room, it took all of it at
73% live, and every third mark or so was ended by an allocation.

A host that has time to spare gives it: `collect_within(ns)` goes on until it is used up.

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

1. Past three quarters live: smaller pieces of what is free would have to serve, or a frame to wait for the collector.
2. The steps' size by the board: 48 units are 1 ms on the GBA, and about an eighth of that on an RP2040 (an estimate by the clocks, not measured).
3. FreeRTOS, where other tasks' stacks are scanned at the mark's end, whole: not measured.
4. The mean time: which part the third is of. A mark that begins later costs less of it (at 32 bytes a step instead of 64, 1.48 for 1.69 ms at 700 objects in 64 KiB) and has the longer frames
   (7.6 for 3.4 ms).

## 6. The register VM

It has the stores (`shade_word`), the safe points and the roots of its own that the incremental collector needs ([vm-in-programs.md](vm-in-programs.md), 4), all left out of a build with the
mini collector, which finds the VM's references by scanning memory. They would come in with this option. What it adds to a board's VM is to be measured first.
