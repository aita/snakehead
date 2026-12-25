# `gc.freeze()`: what is alive stays

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a trial** (2026-12-25). `gc.freeze()`, `gc.unfreeze()` and `gc.get_freeze_count()` are accepted by the compiler and the VM. They save work in a
board's compiled program (`runtime/mcu/build.py`); everywhere else they collect once and count.

A game makes a scene, then runs it for minutes. What the scene is made of stays alive, and the mini collector marks all of it at every collection: 95 ms for
1,500 objects on the GBA. CPython has a word for this. `gc.freeze()` moves what is there to a generation that no collection looks at. Nothing the program prints changes by it.

```python
def run(level: Level) -> None:
    build(level)
    gc.freeze()        # the scene is alive until unfreeze()
    while level.running:
        frame(level)
    gc.unfreeze()
```

## 1. What it gives

`runtime/mcu/bench/frames.py` on the GBA (mGBA's core, a 128 KiB arena), 1,000 frames with the scene frozen before them. A frame makes a list and 6 objects and
stores one into the scene: into the same 20 objects in turn, or into all of them.

| objects | 20 of them changed: longest frame | frozen | all changed: longest frame | frozen |
|---|---|---|---|---|
| 200 | 11 ms | 6.3 ms | 18 ms | 21 ms |
| 800 | 33 ms | 12 ms | 55 ms | 66 ms |
| 1,500 | 52 ms | 7.0 ms | 78 ms | 69 ms |

- **What the pause depends on** is no longer the scene, but the arena's size (the sweep) and what is not frozen: the frame's garbage and the objects changed since.
- **When to use it:** once a large scene is made of which a frame changes little. One all of whose objects change again and again gains nothing or loses: 66 ms for 55 at 800 objects.
- **The mean frame** is 10% longer at 50 objects (1.09 ms for 0.99), as each store asks whether its holder is frozen, and shorter where a scene is large and little of it changes (1,500: 1.07 ms for 1.21).
- **Code:** up to 4.8 KB, only in a program that calls `freeze()`. Another's is as it was.
- **With the collector's steps** ([mini-steps.md](mini-steps.md)) both can be built. The steps alone keep that program under 4 ms and cost more of the mean time where much is alive (1.9 ms at
  1,500 objects).

## 2. How it works

- **Frozen** is a bit of a block. The collector's bitmaps have a bit for each 8 bytes, and only those of a block's start were in use; a block is 16 bytes at least. So the second bit
  of `shifted` is free, and no memory is added.
- **A collection** begins with the frozen blocks marked, 32 at a time by whole words. They are not traced, not swept, not moved.
- **A frozen object that is changed** may refer to one that is not frozen. A store names its holder in all generated code and in the runtime's containers, for programs with threads
  (`stored(holder, v)`, `HeapVec::publish_block`, `Ref`). At the same places, `gc::changed(holder)` puts a frozen holder into a list of those to trace. When a collection finds that such an object
  refers to frozen ones alone again, it leaves the list.
- **A block of numbers counts too:** a frozen `list[int]` that grows has a new block, which the list must keep. The barrier of a mark by steps does not need to hear of that; this one does.
- **A generator's frame** changes without a barrier. Frozen generators are traced each time.
- **`freeze()` collects first.** CPython's does not, and its documentation tells the program to. What is garbage then would stay until `unfreeze()`.
- **`get_freeze_count()`** counts this collector's objects. CPython counts its own, so the number differs; it is 0 before a freeze and after `unfreeze()` in both.

If an object is frozen by mistake, memory is lost until `unfreeze()`. Nothing dangles.

**The incremental collector** (a PC's, by itself) works in short steps whatever is alive, so there a freeze would save time in the whole, not in the pauses. It is not built.

**The VM on a board** counts only, too. Its stores name the slot (`shade_word(slot = value)`), so the barrier has its place when it is wanted.

## 3. Tests

`tests/corpus_test.py --gc-mini --gc-freeze` with `SNAKEHEAD_GC_MINI_FREEZE_TEST=N` in the environment collects at every Nth safe point, ever fewer in a long loop, and freezes what is left; at every eighth time
it gives all back. **Each mark is checked by a whole one** that knows nothing of the freeze: an object that it reaches and the first did not ends the program. `tests/cases/gc_freeze.py` changes frozen
objects in each way there is. With the call for a new block taken out, or the one for a store, that program fails. The whole
corpus ran so (2026-12-25). It found one store that named the wrong holder, a field assigned through a Protocol, which was a fault of programs with threads too. Five programs differ, as something
dropped and then frozen is let go of late: a generator's `finally`, a cursor's lock, a file that was never closed, a mapping's view.

## 4. What it does to `with arena(n)`

[arenas.md](arenas.md) proposes memory that is given back at one moment. Its case was the pause of a running scene, as `gc.collect()` does most of the rest.

| | `gc.freeze()` | `with arena(n)` |
|---|---|---|
| says | this is alive | this dies together |
| when that is wrong | memory is kept too long | a reference dangles: a check at the end, a log of stores, rules for names |
| new to the language | nothing | two context managers, compile errors |
| a scene's pauses | gone, but for the sweep | gone |
| a change of scene | `gc.collect()`, 3 ms | 0.4 ms |
| holes left behind | the collector's | none |

So `with arena(n)` has lost its case, unless holes in the heap are measured to be one.

## 5. What has to be decided

1. Whether the VM of a board takes it.
2. Whether `freeze()` should compact first: the frozen blocks stay where they are, and holes among them stay until `unfreeze()`.

## 6. Beside it: text literals in ROM

Measured by reading, kept here for later (after 0.4.0, as it changes the C++ that is printed): with the mini collector each evaluation of a str literal makes a new object in the arena
(`str::of_literal` in `runtime/src/str.cpp`), where the incremental collector makes each once, outside the heap. On a 32-bit machine a `StrObject` holds no hash, so that it can lie in ROM (`str.hpp`), and the collector passes by
what is outside its arena. A constant object for each literal would take 16 bytes of ROM and no RAM. A long literal that is not all ASCII fills a table when it is first indexed, and needs that filled by the compiler.
