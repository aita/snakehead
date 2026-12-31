# Arenas: memory given back at one moment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (checked 2026-12-25). Nothing on this page is built, and the decisions of section 9 are open. `gc.freeze()` ([freeze.md](freeze.md), a trial) takes a scene out of
the collections with nothing new to learn, which was this page's case.

This note is about memory that a
program gives back as a whole (a level of a game, a menu, a request), beside the collector. The numbers are the
Game Boy Advance's under an emulator (`runtime/mcu`, the mini collector); a pause of the incremental collector is
bounded already ([memory.md](../memory.md)).

## 1. What was measured first

**A scene** is the case to judge by: what it allocates is of no use when the game moves on. A program of three
scenes in turn (60 to 200 objects that refer to each other, rows of ints, a dict of names), 100 changes, 30 frames
each, with one small object kept from every change, in 128 KiB:

| at a change | peak of the heap | the change, µs (longest) | largest free block after it (least) | bytes live after it |
|---|---|---|---|---|
| nothing: the collector when it is due | 58 KB | 0 | 32 KB | the old scene waits for the next collection |
| a collection that scans the stack for roots | 58 KB | 20,500 (27,100) | 22 KB | 22.7 KB: the scene just left is still there |
| the same, compacting | 58 KB | 148,500 (278,100) | 34 KB | 22.7 KB |
| **`gc.collect()`, whose roots are precise** | 40 KB | 3,300 (4,900) | 115 KB | 5.5 KB |
| an arena of 64 KiB beside a heap of 64 KiB (a prototype without the check) | 42 KB | 410 (420) | the heap's own | 5.5 KB |

Making a scene takes 74 to 120 ms in every row. So:

- Most of what an arena promises at a change is had without one, once the collection's roots are precise: a stale word on
  the stack kept a whole dead scene. Compiled code has its roots in the shadow stack at every safe point.
- What an arena still wins: 3 ms at a change (of 80 to 120 that the next scene takes to make), and holes: a heap that
  many small survivors are spread over keeps them, an arena has none.
- The larger half may be the pauses while a scene runs. A collection with 200 objects of a scene live took 23 ms, more
  than a frame. In an arena they are alive by definition: nothing to mark or to sweep but what they refer to in the
  heap (section 4).

**Garbage of a frame** is a small part. The shooter (`runtime/mcu/games/gba/shooter.py`), 1,800 frames: a list a frame
(24 bytes, and its buffer in every second one), 192 shots, 71 sparks and 71 invaders that lived over many frames, 3 strs. The escape
analysis has the temporary objects in the C++ frame already (`snakehead check --report=escapes`); what it leaves on the
heap is stored in a list or a field.

## 2. The order of the steps

1. **`gc.collect()`** where a scene is left. It is there: a safe point, so its roots are the shadow stack's on every
   collector. It is most of the gain for a scene, with nothing to learn and nothing that can go wrong.
2. **`with arena(n):`** (section 3), if the pauses of a running scene ask for it.
3. **Automatic regions** (section 6), for speed on every target.

## 3. The explicit arena

```python
from snakehead.runtime import arena, heap

def main() -> None:
    scene = Next.TITLE
    while scene is not Next.QUIT:
        with arena(64 * 1024):
            scene = run(scene)      # an enum's member leaves the block, nothing else
```

- **What it is.** While the block runs, what this thread allocates comes from the arena, callees included. At
  the end all of it is given back at once. Under CPython both are context managers that do nothing.
- **The storage** belongs to the `with` statement: taken from the heap at its first run and used again by the next.
  Arenas nest as a stack. An allocation that finds no room goes to the heap, as any other, and is
  collected (counted, for a report): an estimate that was too small costs speed, not the program.
- **In it:** objects of classes, strs, bytes, tuples, containers with their storage, closures, ints past 64 bits.
- **Never in it,** without a word of the program's: a host's objects, exceptions (with their tracebacks), generators (in
  the first version), thread and job objects, what a module's initialisation makes, the runtime's caches, and the storage
  of a container that was made outside. *Storage follows its owner*: an outer list that grows inside the block grows in
  the heap, and an inner list that grows inside a nested block grows in its own arena. The owner's address says
  which: a range test at a growth, which is no hot path.
- **`with heap():`** inside switches back, for what shall live on. To an outer arena by name (`with level:` inside
  `with frame:`) is left out until somebody needs it.

### The check at the end

A dangling reference must be impossible in a release build too, and the stack must not be read for it, as a stale word is
no reference. Three rules do it:

1. **Stores are logged.** A store of a reference names its holder already (`snakehead::stored(holder, v)`,
   `stored_global(v)`). Where the value is in an arena younger than the holder's, the slot's address goes to the arena's
   log. At the end each logged slot is read again: one that still refers into the arena is an error. What passes by
   that barrier (`stored_new`, moves of whole buffers, the frame of a generator resumed inside) is made outside the
   arena in the first version, or its object is logged as a whole. A log that is full costs one precise mark of what lives outside.
2. **Names.** A name bound inside the block whose type can hold a reference may not be read after it, nor may the
   block return one: a compile error, which says `with heap():`. Ints, floats, bools and enums pass. The shadow
   stack's slots of such names are cleared at the end.
3. **While it is active** the arena is a root that is walked precisely, so the heap's objects it refers to stay. After it
   its range is allocated to nobody: a stale word there is harmless.

The error is a `RuntimeError` that names the field, the module variable or the container that still refers into the
arena, and the class of the object. **The arena is not freed then, as the program may catch the error and use the
reference:** the heap adopts it, and its objects are collected as any other. The next run of the block takes new storage.
The ordinary mistake is a cache filled inside (`functools.cache`, a dict of a module), and the message says
`with heap():`.

A `Handle<T>` of a host, a `gc::Ref` that a host's code writes, and an object given to another thread are checked at
once, not at the end: each goes through a function of the runtime, which raises there. The numbers that `id()` gave to
objects of the arena are dropped with it.

The barrier is written only in a program that uses `arena` (the compiler sees the whole of it), so no other program
pays. Its cost in one that does is not measured.

## 4. Collections while a scene runs

An arena's objects are alive until its end, so a collection need not mark or sweep them: it needs the references that go
*out* of the arena into the heap. The same log can hold them, with the holder in the arena and the value in the heap (the first
stores of a constructor too). A collection then costs the heap's live objects, some 16 µs each on the GBA, and the log.

Open: the log's size for a scene whose objects refer to the heap a lot (a bit for each 128 bytes of the arena, set at a
store and walked at a collection, is bounded where a list of slots is not), and whether a scene leaves the heap
anything to collect at all. In the measured program it does not: with the scene in its arena, the heap had 5.5 KB live, some
3 ms, instead of 23.

## 5. Other spellings

| | `with arena(n):` | `a.allocate(Enemy, 3, name="boss")` | `a.move(Enemy(3))` |
|---|---|---|---|
| what goes in | all that is allocated in the block | the object and what its `__init__` allocates; not the arguments | the fresh value written there, made in place |
| typed under mypy `--strict` | yes | yes, by `Callable[P, T]` | yes, the identity |
| empty containers | as written | `a.allocate(list[int])` | `a.move([])` |
| displays, comprehensions, f-strings | as written | no: a constructor call only | yes |
| what a reader must know | the block | which calls | which values are "fresh", and that a name cannot be moved while another refers to it |

**The recommendation is `with arena(n)` and `with heap()` alone.** The two others put the same objects in the same
arena, with the same barrier and the same check, and need more of the reader; most of a scene is allocated by functions that know nothing of the
arena. Both invite an arena kept in a field and freed by a `reset()`, whose end no block shows: a local of some caller
may hold an object then, and the rule on names cannot reach it. That lifetime is left out.

One form is worth keeping in mind: **`heap.move(best)`**, the way out for a result that was made inside. It copies the storage of
a value that nothing else refers to, and what it holds in the arena with it, or is an error that names what else is held. With sole
ownership no program can tell. It would replace `with heap():` where the best of many candidates is known only at the
end. Not in a first version.

## 6. Automatic regions

No word in the program: where the compiler proves that what a function or an iteration allocates does not
leave it, it takes the storage from a region with a mark at the start and a release at the end. It changes speed and
memory, nothing else, on every target.

- Objects of classes have it already (they are in the C++ frame). What it would add are lists, tuples, strs and dicts
  made and used up in one function. No region is handed to a callee in a first version.
- `--report=escapes` says for each site what kept it out, and `@noalloc` counts such a site as none.
- In the shooter it would find nothing: its one list a frame is stored in a field. Before any code, the
  sites of the corpus have to be counted.

## 7. Fragmentation and locality

- The mini collector compacts when an allocation finds no block. Asked for at a scene's change it took 150 to 280 ms on the GBA with
  23 KB live. After `gc.collect()` there was little left for it to do: 115 of 123 KB were one block. A program has no
  way to ask for it, and the measurement does not call for one.
- The compaction slides in the order of the addresses, so what was made together stays together.
- An arena lays objects in the order they are made. A list that grows in it leaves its old storage behind as waste until
  the end: at most as much again as the last one takes.

## 8. Data without references

A pool whose items are named by a number and a generation (a *slot map*: `add` gives a handle, `get` refuses one whose
slot was given to another, `remove` is O(1), the live items lie dense for a loop) gives the collector nothing to
follow. It can be written today on lists of ints. 64 actors that move and age, 1.6 of them replaced in a frame, 32 KiB arena:

| | a frame | collections in 600 frames | longest | one with them live |
|---|---|---|---|---|
| objects in a list | 2.49 ms | 55 | 3.6 ms | 2.2 ms |
| objects used again from a spare list | 2.36 ms | 50 | 2.4 ms | 1.9 ms |
| a slot map on lists of ints | 4.45 ms | 0 | | 1.8 ms |

- **It is slower on this console, not faster:** each field is a list's element, with its index tested and 64-bit
  arithmetic, where an object's field is a load. It wins where pauses matter more than the frame's time, and it
  should be measured again on [records](records.md), which lay the fields of one item side by side.
- A plain list used as a spare list gives most of the gain with nothing new.
- Trees and graphs (links as indices: parent, first child, next sibling) are an example to write in the documentation, on
  the slot map, not a module: their shapes differ. A linked list of indices has no use that `collections.deque` lacks.

## 9. What has to be decided

1. Whether `with arena(n)` is wanted at all, now that `gc.collect()` does most of it. Its case is the pause of a running scene (section 4), not the change.
2. An arena that is full: on into the heap (recommended), or a MemoryError.
3. The name of a slot map's module, if it is wanted at all; the measurement does not ask for it.
