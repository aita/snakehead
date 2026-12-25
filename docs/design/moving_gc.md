# A moving mini collector: mostly-copying compaction

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Stages 1 to 4 of section 6 are built. Not built: stage 5 (the pause and the
REPL's arena measured on the board) and a compaction before an allocation fails (section 3.4).

The mini collector ([microcontroller.md](microcontroller.md), section 2) never moved an object.
In a small arena its free space broke into holes too small for the next string or list buffer,
while there was enough free memory in total (microcontroller.md, open point 11). Now, when an allocation finds no
block large enough, it moves the objects that only precise references reach, and leaves in place the
ones a conservative word points at ("mostly-copying", Bartlett 1988). This note gives the measurements
behind that, what the runtime and the VM had to change, and the order of the work.

## 1. The problem, measured

`churn.py` (microcontroller.md, section 9.1) keeps six 500-node lists and makes strings, lists and
dicts each round. On QEMU's Cortex-M3 (32-bit) it needs a 176 KiB arena, and 172 KiB fails:

```
gc-mini: 1514 bytes asked for: live 99432, free 64408, largest free block 1440 (arena 163840)
```

64 KB is free, but no block takes a 1.5 KB string. Two allocation policies were tried and dropped
(microcontroller.md, open point 11): address-ordered free lists, and pages of one cell size. Each
moved the threshold by a few KiB, as much as the timing of the collections moves it. About 60–70%
of the arena is live when churn fails. At that share, a collector that never moves objects keeps
leaving holes that are too small.

## 2. What moving would gain: the measurement

`SNAKEHEAD_GC_MINI_MEASURE` builds the collector with a measurement (`runtime/mcu/build.py
--gc-measure`, `runtime/vm/build.py --gc-measure`). Each collection records two things:

- **Pins: which live blocks a moving collector would have to leave in place.**
  - A block is pinned by a root when a word of the RAM scanned conservatively points into it:
    data, bss, the stacks, the C heap.
  - A block is pinned by a slot when an untyped slot of a heap object points into it.
    `mini::mark_maybe` marks the VM's Words, and `mini::scan_block` marks the words of a block.
  - A block is pinned by a value when a trace marks a reference without its field
    (`Tracer::mark`): a move could not update it. Since stage 2 the measurement counts these too.
  - A field (`Tracer::edge`) pins nothing.
- **The largest free block a sliding compaction would leave.** The compaction slides every
  unpinned live block down, in address order, over the pinned ones. It is computed twice: once
  with all the pins, and once with only the roots' pins.

An allocation that fails prints the figures, and so does the exit, with `SNAKEHEAD_GC_MINI_REPORT`.

**`churn.py`, C++ path, QEMU (32-bit), at the failing allocation:**

| Arena | Live | Largest free block now | Pinned (of which by roots) | Largest after compaction, all pins | Largest after compaction, roots' pins only |
|---|---|---|---|---|---|
| 144 KiB | 75,448 B | 1,256 B | 10,784 B (1,640 B) | 2,328 B | 28,088 B |
| 160 KiB | 99,432 B | 1,296 B | 10,800 B (1,608 B) | 1,984 B | 21,680 B |
| 172 KiB | 99,432 B | 1,440 B | 10,800 B (1,608 B) | 4,696 B | 17,576 B |

Peak live over a whole run: 107,808 B; at most 3.1 KB pinned by roots.

**`churn.py` on the VM (`shvm`, 64-bit host), at the failing allocation:**

| Arena | Live | Largest free block now | Pinned (of which by roots) | Largest after compaction, all pins | Largest after compaction, roots' pins only |
|---|---|---|---|---|---|
| 160 KiB | 100,256 B | 2,032 B | 87,408 B (2,408 B) | 2,032 B | 14,736 B |
| 192 KiB | 132,288 B | 1,488 B | 119,408 B (2,408 B) | 1,904 B | 13,648 B |
| 224 KiB | 148,288 B | 1,944 B | 135,408 B (2,408 B) | 1,944 B | 11,096 B |

The VM needs 256 KiB; its peak live is 148,288 B.

What the figures say:

- **Roots pin little.** On both paths, the stacks, data and the C heap point into 2–3 KB of live
  blocks, about 20 blocks on the C++ path.
- **Untyped slots pin a lot.** On the C++ path, about 300 of the 320 pinned blocks are pinned by
  `scan_block`: the conservative trace of list buffers added for `list.sort(key=)`
  (microcontroller.md, section 9.9). They are the elements of every list, scattered over the
  arena, so compaction with them pinned gains nothing (2–5 KB). The VM pins 80–90% of its live
  data, because every Word of its objects and lists is traced with `mark_maybe`.
- **With only the roots' pins, compaction leaves 11–28 KB in one block, against a 1.5–2 KB
  request.** The arena then needs about the peak live set plus a little. For churn on QEMU that
  is about 128 KiB (121 KB usable for 108 KB live) instead of 176 KiB, 27% less. For churn on the
  VM it is about 192 KiB instead of 256 KiB. These are estimates from the simulation, not runs.
- **Moving only the list buffers does not help.** They have one owner each, so moving them would
  be the least work. But in churn only 6 KB of them live, and with only buffers moving, the
  largest free block stays at 1,024 B. The holes lie between nodes and strings.

So the plan is worth doing only with precise traces of heap objects, on both paths. Root
scanning can stay conservative.

**After stage 2 (precise heap traces on the C++ path), `churn.py`, QEMU, at the failing
allocation:**

| Arena | Live | Largest free block now | Pinned (by roots; by values) | Largest after compaction |
|---|---|---|---|---|
| 144 KiB | 84,488 B | 1,264 B | 3,112 B (3,112 B; 0 B) | 16,736 B |
| 160 KiB | 92,240 B | 1,424 B | 3,112 B (3,112 B; 0 B) | 21,360 B |
| 164 KiB | 93,464 B | 1,312 B | 3,136 B (3,136 B; 0 B) | 35,432 B |
| 168 KiB | 97,808 B | 1,224 B | 3,112 B (3,112 B; 0 B) | 24,432 B |

- **Only the roots pin now:** about 3.1 KB, and no slot or value pins. With all pins, compaction
  would leave 17–35 KB in one block, as the roots-only simulation before predicted.
- **The non-moving collector gains a little by itself.** Churn now runs in 172 KiB (176 KiB
  before): the conservative trace of buffers kept dead objects alive through stale words in a
  list's spare capacity.

## 3. The design

### 3.1 Pins and moves

A collection marks as today. Each mark also records where it came from: a conservative word
(roots, and the untyped slots that remain) and a trace's `mark()` of a value set a **pin** bit for
the block. A field (`edge`) and the collector's own tables do not. After the mark, if the
collector compacts (section 3.4), every live block without a pin may move. A pinned block stays
where it is, and so does whatever it holds a pointer into: a conservative word may be an interior
pointer, and `find_block` already maps it to its block.

The pins cost no memory. A block is at least two granules, and the bitmaps' bits are read only at
a block's start, so the bits of its second granule are spare. The mark bitmap's spare bit is the
pin of this collection, and the sweep clears it. Nothing is pinned for life: an object asked its
identity keeps its number in a table whose key the compaction forwards (section 4.4).

### 3.2 Sliding, in place

A microcontroller has no room for a to-space, so the compaction slides the blocks within the
arena, as Lisp 2 does. It does not copy them into free blocks, as Bartlett's collector does. The
order is the measurement's: blocks keep their address order, each unpinned live block goes to
the cursor, and a pinned block moves the cursor past itself. A block only ever moves down, so
copying in address order never overwrites a block not yet moved. A block's cursor is never past
its own start, so it never reaches a pinned block after it: the slide needs no fitting test. The
gap before a pinned block stays free. A gap is never one granule (smaller than a free block's
link and size): it is the size of the dead and free blocks slid over, each at least two.

### 3.3 Forwarding without a header word

The header is one word, the type pointer, padded to 8 bytes. On a 32-bit core the padding is 4
spare bytes; on a 64-bit host there are none. So the forwarding addresses go in a side table, not
in the objects:

- **The moving granules.** While the compaction runs, the alloc bitmap has a bit for every
  granule of a block that moves, not only for its start. (Outside a compaction, and for other
  blocks, alloc keeps its bit at the start only. A dead block's start bit is cleared early, as the
  sweep would clear it.)
- **`cursor_at`**: one 32-bit entry per chunk of 64 granules (512 bytes): where a moving granule
  at the chunk's start would go. A moving block that starts before the chunk counts the granules
  it has inside the chunk. The table lives in the mark stack, which is free between the mark and
  the sweep: 2 KB on a 32-bit core covers a 256 KiB arena. A larger arena gets larger chunks.
- **`destination(s)`**: `cursor_at[chunk]` plus a popcount of the moving granules of the chunk
  before `s`. In a chunk where a pinned block starts (marked by the entry's top bit), the count
  starts again at the end of the last pinned block before `s`. A pinned block stays where it is.
- **`forward(p)`**: `p` minus the distance its block moves. An interior pointer moves by as much
  as its block.

A first pass over the bitmaps tells whether anything moves at all; a second fills the table and
the moving granules' bits.

### 3.4 When to compact

Compaction costs about two more passes over the live data: one to update the references, one to
move the bytes. So it runs only when it pays:

- **When an allocation fails after a collection, and the free bytes would hold it.** That was
  the out-of-memory error. A second collection then compacts, and the allocation is retried. An
  arena that is simply full still fails at once.
- **Not done yet: when the largest free block falls under a set fraction of the free bytes**
  after a collection (a `mini::Port` setting). This would avoid the failing case and its pause in
  the middle of an allocation.

Pause estimate on an RP2040 at 133 MHz, for a 128 KiB arena with 100 KB live:

- The move is a `memmove` of under 100 KB: about 1–2 ms.
- The update pass touches each precise reference once, about the cost of the mark (churn's
  collections take 0.1–0.3 ms on the desktop).

Measured on the desktop in stage 3 (section 6.1). The board is stage 5.

### 3.5 The phases

1. **Mark.** As today, with pin bits.
2. **Plan.** Two passes over the bitmaps: whether anything moves, then `cursor_at` and the
   moving granules' alloc bits (section 3.3).
3. **Update.** Every precise reference is rewritten through `forward`:
   - the reference fields of every live object, through its type's trace in a new mode,
     `Tracer::Mode::update` (section 4.1). The objects are still where they were, so a trace
     must read what it reaches through a field before it changes that field: `HeapVec`'s
     elements are traced before its block (section 4.2);
   - the precise roots: `Root`s, root tracers, and the collector's own tables (`kept`,
     `finalizable`, `rescans`);
   - the words a conservative scan found are never rewritten: their blocks are pinned.
4. **Move.** The blocks are copied in address order (`memmove`; a vtable pointer is a code
   address and moves with its object), and each block's bits go with it. The gaps get a start
   bit each.
5. **Sweep.** As after any mark: the space above the last block, and the gaps before pinned
   blocks, become the free blocks.

## 4. What the runtime must change

### 4.1 Traces that give the field's address

`Tracer::mark(const Object *)` gives the collector a value. To rewrite a reference, the
collector needs the field's address.

- **Generated classes.** Their traces already pass through `snakehead::trace(Tracer&, T* const&)`
  (`core.hpp`), which has that address. The compiler's `trace_fields` calls `snakehead::trace`
  for each field (`compiler/ocaml/src/lower/decls.ml`, `trace_method`), so generated code needs no
  change.
- **The runtime's own traces.** About 57 places in `runtime/include` and `runtime/src` call
  `t.mark(x)` on a field, and `t.slot(&x)` exists for one of them. They change to
  `t.edge(x)` (a new name, which takes the field by reference: `edge(T* const&)`, its rvalue
  overload deleted, so a computed value does not compile; `mark` stays for values that are not
  fields). In marking mode `edge(x)` does what `mark(x)` does; in updating mode it stores
  `forward(x)` into `x`. The precise collector's `edge` is `mark`. Stage 2 moved 42 calls.
- **Fields declared `const`.** `trace_fields` is a `const` member, so `edge` takes a
  `const_cast` of the field's address. This is legal only for fields of a heap object, which is
  never a `const` object.
- **`Any`** (`any.hpp`): its `p_` when it holds an object.
- **`Ref<T>` and `member<T>`**: their pointer.

### 4.2 Derived pointers

A derived pointer points into an object, not at its header. Such a field must be recomputed after
its object moves.

- **`HeapVec<T>`.** Its `data_` points 16 bytes into its `buffer_`. `trace_buffer` becomes:
  update `buffer_` through `edge`, then set `data_ = payload(buffer_)`. Every trace calls it
  after it traces the elements, which it reads through `data_` (lists, dicts, sets, bytearrays,
  the sort's scratch).
- **Others.** The audit found no other derived field in `runtime/include` (no other `T* data_`,
  `char*` or `string_view` member of a heap type). It must be repeated for the hosts' stubs and
  for `runtime/src`.
- **The stack.** Derived pointers in C++ locals (an iterator, a `string_view`, a `T*` into a
  list's elements) are conservative roots, and they pin the block they point into. This is the
  case `find_block` was written for.

### 4.2a Tagged references: the int word

Python's int of any size (SPEC.md 10, Snakehead 0.2; docs/design/integers.md) keeps an int in a
64-bit word: a small one as its value times two, a big one as its `Big`'s address plus 1 (the
low bits `01`). Once `Int` is that word, an int field, an `int` element of a list, dict or tuple,
and an `int` register can hold a reference, and a trace that skips them would let a `Big` be
freed or leave its old address behind a move.

`Tracer::tagged_edge(field, mask, tag)` is the edge of such a word: when `(field & mask) == tag`,
the object at `field - tag` is marked, and on a compaction the whole 64-bit word is moved by as
much as its block moved (the tag stays, and so do the high bits on a 32-bit target); any other
word (a small integer, a bool's 3 or 7) is no reference and is left alone. The precise collector
marks; the mini collector also rewrites. Tested by `runtime/tests/gc_mini/test_tagged.cpp`
(`tests/gc_mini_test.py`): a `Big`-like payload reached only through a tagged word survives the
collections and moves, and the word follows it.

The conservative scan already finds a `Big` from such a word on a stack (an address plus 1 is a
pointer into its block), and pins it there.

`Int` is that word now (0.2): `trace(Tracer&, const Int&)` (`core.hpp`) calls `tagged_edge(word, 3, 1)` for a big
one, and so the traces of int fields, `list[int]`, dict values and tuple elements do. The VM does the same with its int
registers, its lists, dict values and tuples of ints (`trace_int_word`, `vm.cpp`), and with the box of an `Any` that holds an int
too large for its word (`intbox_class`).

### 4.3 The buffers that `list.sort` sets aside

`list.sort(key=...)` keeps a list's elements and its keys in buffers that no owner traces while a
key function runs (microcontroller.md, section 9.9). Before stage 2 every `Buffer` was traced
conservatively to cover that case, and so every list's elements were pinned: most of the pins
measured on the C++ path.

Instead, the sort keeps its two buffers in a small heap object of its own,
`detail::SortScratch<T, K>` (`list.hpp`), whose `trace_fields` traces the elements and the keys
precisely. The sort keeps it in its frame of the shadow stack, and a conservative stack scan finds it too (and pins it, 3 words
plus header); after a fatal error's jump over the frame it is garbage, so no root can go stale. `Buffer` has no
trace function of its own again (stage 2, done). A key of a host type with no `trace` is not
traced, as before under the precise collector.

### 4.4 Identity

`id(x)` and the dynamic code's `object.__hash__` (`dynamic.cpp` and the VM's `dynamic.inc`,
`hash_of`) must stay the same while an object lives, and a moved object has a new address. So
neither is the address: both are `gc::identity(o)`, a number the collector gives at the first
ask (`builtins.hpp`, `identity_of`, `id_number`, `identity_hash`).

- **The table.** The mini collector keeps the numbers in `ids` (`mini.cpp`): entries of the
  object's address, complemented as the collector's other tables are (a plain address in the C
  heap would pin the object for the conservative scan), and its number. The entries are sorted by
  key, so a lookup is a binary search. A new entry is inserted into the array: few objects are
  asked their identity, and each only once.
- **What a collection does to it.** After the mark, the entries of the unreached objects are
  dropped. The compaction's update phase rewrites each key through `forward`. A slide keeps the
  blocks in address order, so the table stays sorted, and neither step allocates.
- **The numbers.** Odd, `2n + 1`, under the collector's lock. Memory outside the arena (an object
  in its function's frame, which never moves) gives its address, which is even, so the two never
  meet. `object.__hash__` is a number's half (consecutive numbers fill a table's slots), or an
  address rotated right by 4 bits, as CPython rotates its id.
- **Why not pin.** A pin for life, which the first version of stage 3 set for every object asked
  its `id` or its hash, keeps the object where it is until it dies. The VM hashes every object it
  uses as a dict key or a set element, and each such pin is a hole the compaction cannot close.
- The default collector (`gc.cpp`) never moves an object, but it gives the same numbers, from a
  table of each heap that only the heap's thread uses (no lock; the numbers in blocks of 4096
  from a process counter, one atomic add per block). Its mark's end drops the dead entries,
  `adopt_heap` takes a job heap's, and eager freeing (`release`) drops a freed cell's.

### 4.5 The VM's untyped Words

Before stage 4 the VM marked every Word of its objects and lists conservatively. That was 80–90% of its live data
pinned. The image has the types to do better; the plan was:

- **Objects (`VObj`).** A class has `field_types` in its image's type table (`vm.cpp`, `VClass`).
  A field of a reference type is precise. An int, float or bool field is not a reference at all.
  An `Any` field holds an object only when its NaN-box tag says so (`any_kind(w) == A_OBJ`).
- **Lists.** `K_I`, `K_F` and `K_B` lists hold no references. `K_R` lists are already the
  runtime's `list<Object*>`, traced precisely. `K_W` lists (`list<Word>`) are traced
  conservatively today. A list of `Any`s can be decoded by the Words' tags, as an `Any` field
  can. A list of another untyped element needs its element kind recorded in the list, as the
  kinds of the other lists are.
- **Dicts.** Their keys are ints or strs (precise already), or `Any`s of dynamic code (by their
  tags). Their values are raw Words of the dict's value type, and the dict does not record that
  type today: it gets a value kind, given when the dict is made, as a list has its kind.
- **Registers.** The register file and a suspended generator's registers were conservative, as a
  stack is. Done in stage 4 for the registers of variables (below); temporaries stay so.

**Done in stage 4: the objects.** `trace_vobj` (`vm.cpp`) traces a script class's fields by
their declared types (`trace_typed`): no reference in an int, float, bool or None field; an `edge`
for a field of a reference type; for an `Any`, an `edge` when the NaN-box holds a reference. An
`Optional` of an int, float or bool, and a tuple's fields (one class for every tuple, with no
types recorded), stay conservative. This was enough for churn, whose pins were its linked nodes:

| `churn.py` on the VM (`shvm`, 64-bit host) | Pinned at the failing allocation | Smallest arena |
|---|---|---|
| after stage 3 | 100,176 B (roots 2,440 B) | 224 KiB |
| after stage 4 | 4,400 B (roots 2,440 B) | **192 KiB** |

At 176 KiB the arena is 90% live (148 KB) and the roots' pins alone leave no 2 KB block.

**Done in stage 4: the containers.** The rest of the heap's Words, each by what records its
kind where the object is made:

- **`K_W` lists, dynamic code's dict values, `AnyKey`s.** These hold `Any`s only (the compiler
  refuses a `list[int]` where a `list[Any]` is expected), so `Word::trace_fields`, the element
  trace the runtime's containers call, decodes the NaN-box: an `edge` for a reference, nothing
  for an int, float, bool or None. The two lists that hold raw Words for a while (a sort's
  elements and keys, and dynamic code's merge positions) get a variant type that marks them
  conservatively (`hold_raw`).
- **Typed code's dicts.** `NEWDICT`'s C operand now carries the values' list kind plus 1. The
  dict gets a variant of `VDictS`'s or `VDictI`'s collector type (`dict_variant`): values traced
  as `Any`s (a raw reference is a valid `Any`) for `K_W` and `K_R`, as ints for `K_I` (4.2a), or not at all for
  `K_F` and `K_B`. The variant keeps the plain type's descriptor, and the type tests accept it
  (`is_dict_s`, `is_dict_type_i`). A dict made without a kind (a native's copy) keeps the plain
  type, whose values are marked conservatively.
- **Tuples.** A tuple records its shape (`VObj::tref`, in the 4 bytes after `nfields`): an entry
  in `tuple_shapes`, how each field is traced (an int, nothing, an `Any`, conservatively, a
  reference). The loader gives each tuple type of an image its shape, and equal shapes share one
  entry, so the table does not grow with each REPL chunk. `NEWTUP` and `DITEMS` carry the type
  index in a word after the instruction (since image version 9), and dynamic code's tuples are marked
  as tuples of `Any`s.
- **Sets of dynamic code, dict views, dynamic iterators, bound methods.** A set's table field,
  the keys of its table (not the hashes), a view's dict, an iterator's source and a function
  value's `self` are traced as `Any`s or references.

Still conservative: an `Optional` of an int, float or bool, the dicts natives make, and the
registers below. On a program whose
live data is dicts of records, tuples and lists of `Any`s (records of 600 steps, keyed by int and
str, with 20 short-lived lists per step), the smallest arena went from 192 KiB to **112 KiB**
(steps of 8 to 16 KiB); churn's from 192 KiB to **176 KiB**.

**Verification.** `tests/vm_test.py --corpus` with `SNAKEHEAD_GC_MINI_MOVE=1` and
`SNAKEHEAD_GC_MINI_STRESS=1` and `=7`: all pass. With the update of reference fields removed (the
field marked but not rewritten), `typed_lists.py` fails and churn crashes, so the suites see a
missed field. Likewise for the containers: with `Word::trace_fields` marking without rewriting,
six of the VM's tests (the dynamic ones and `typed_sets.py`) and seven corpus programs fail.

**Done in stage 4: the registers.** A function's variables get their registers before its code
(`compile_body`), and a temporary is always above them, so such a register only ever holds its
variable's values, or the 0 a call clears it to (`push_frame`). The image (since version 10) lists
these registers with their variables' types (a cell, a 1-tuple, for a variable a closure shares
and changes; a method's `self` as its class), after a function's handlers (`Func::rtypes`). They
are traced by those types in three places:

- **A generator's saved registers** (`trace_gen`) and **a closure's captures** (`trace_fn`: a
  capture goes to the register after the parameters, so it has that register's type).
- **The register file.** It is left out of the conservative scan (`gc::mini::exclude_range`) and
  traced by a root tracer of the VM (`trace_register_file`): each frame's typed registers by their
  types, and every other register up to the highest one used conservatively (the temporaries, a
  native's arguments, what an ended frame left). A register in two frames' windows (a caller's
  argument, the callee's parameter) is traced once, by the callee's type.

A temporary register stays conservative: one register holds values of several types over a
function. Typing temporaries needs a type per register per instruction that can collect (a stack
map), which costs flash for little: a temporary is live only within a statement.

**A check.** While marking, a typed register that should hold a reference must be null, outside
the arena, or an object's start (`gc::mini::is_reference`); otherwise the VM stops with "a register
of the VM holds a value of another type than its variable's", rather than let a compaction rewrite
an integer. The suites never hit it; with the registers' update removed they fail in 20 of the
VM's tests and most corpus programs, several of them on this check (a stale value of a moved
object).

| On the VM (`shvm`, 64-bit host), at the failing allocation | Pinned before | Pinned after | Scanned per collection |
|---|---|---|---|
| `churn.py`, 160 KiB arena | 2,440 B | 2,176 B | 752 KB → 240 KB |
| dicts and tuples (above), 104 KiB arena | 944 B | 616 B | 747 KB → 229 KB |

The arena thresholds did not move (176 and 112 KiB): there, the live data fills the arena. What
did is the conservative scan: on the desktop the register file is 512 KiB of bss, now read only up
to the registers in use, which shortened churn's last pause from 505 to 331 µs. On the RP2040 the
register file is 4 KiB.

### 4.6 What stays as it is

- **Conservative roots.** For a collection that compacts, data, bss, the stacks and the C heap stay conservative (a local
  in a register is not rewritten), and they pin
  (all but the collector's own state, whose `lo` pointer used to pin the arena's first block).
  That is the "mostly" in mostly-copying, and the measured cost is 2–3 KB.
  A desktop build without the host allocator (`SNAKEHEAD_GC_MINI_NO_HOST_MALLOC`) has a C heap
  no range can name (the system's, on Linux part of it `mmap()`ed), which is not scanned: it never compacts
  (`may_move()`), since a reference only that heap held would not be updated.
- **A free block one granule too big.** `take()` gives it whole, as its spare granule cannot be a
  block. The block's size is what the start bits say, so the allocation zeroes and counts the
  spare granule, the sweep frees it with the block and a compaction moves it with the block
  (`runtime/tests/gc_mini/test_spare_granule.cpp`).
- **The precise default collector.** `gc.cpp` on desktops does not change.
- **The API.** `gc.hpp` keeps its API; `edge` is an addition to `Tracer`.

## 5. Verification

- **A moving stress mode.** On Linux, `SNAKEHEAD_GC_MINI_STRESS=N` already collects before every
  N-th allocation. Its moving form compacts at each of those collections, moving every unpinned
  block, even with no fragmentation to gain from. The old copy of each moved block is then
  poisoned (`0xdb`). A reference that a trace failed to give as an `edge` then reads poison.
  Running the corpus (`tests/corpus_test.py --gc-mini`) and the VM's tests (`tests/vm_test.py`)
  this way finds the missed fields, as the stress runs of section 9.9 found the untraced sort
  buffers.
- **A trace audit in the precise collector.** `gc.cpp`'s test mode already checks marks against
  a stop-the-world mark. The conversion of `mark` to `edge` is checked by running the default
  collector's suites unchanged: in marking mode the two are the same.
- **The arena thresholds.** `churn.py` on QEMU, and the corpus's `jobs_many` and
  `vm_dynamic_sets` (which need 512 and 384 KiB today), are measured before and after.

## 6. Stages

1. **The measurement.** Done: `SNAKEHEAD_GC_MINI_MEASURE` and the figures above.
2. **Precise heap traces.** Done: `Tracer::edge`, the runtime's traces moved to it, `HeapVec`'s
   derived pointer, and the sort's scratch object (sections 4.1 to 4.3). Measured again (section
   2): the C++ path's slot and value pins are zero.
3. **Compaction on the C++ path.** Done: sections 3.2 to 3.5, identity numbers for `id()` (section 4.4), the moving
   stress mode (`SNAKEHEAD_GC_MINI_MOVE=1`), the corpus with it, and churn's threshold on QEMU
   (section 6.1).
4. **The VM's precise traces.** Done for script-class objects, lists, dicts, tuples and the
   dynamic code's objects (section 4.5), with the VM's suites and corpus in the moving stress
   mode, and the variables' registers (in frames, generators and closures' captures); the
   temporaries stay conservative.
5. **On the board.** Not done: the pause on the RP2040, and the Pico's arena for the REPL. This closes
   the microcontroller part of SPEC.md 10.

### 6.1 Stage 3, measured

**Arena thresholds** (the smallest arena, in steps of 4 KiB, that runs the program):

| Program | Before (non-moving) | With compaction |
|---|---|---|
| `churn.py`, C++ path, QEMU (32-bit) | 172 KiB (176 before stage 2) | **124 KiB** (120 KiB: the live data fills it) |
| `churn.py`, VM, `shvm` (64-bit host) | 256 KiB before stage 2, 224 KiB after | 224 KiB; 192 KiB after stage 4's objects, **176 KiB** after its containers (section 4.5) |

On churn's C++ path the arena went down by 28%, as section 2's simulation predicted (about 128
KiB). The peak live data is 108 KB, so the arena now needs the live data plus 15%.

**Pauses**, churn on the desktop (x86-64, `SNAKEHEAD_GC_MINI_REPORT=1`, a 256 KiB arena, 110–117
KB live), with `SNAKEHEAD_GC_MINI_MOVE=1` to compact at each collection:

| Build | A collection | A compacting collection |
|---|---|---|
| release | 0.15 ms | 0.42 ms |
| dev (`-O0`-like) | 0.26–0.5 ms | 1.0 ms |

So compaction costs about 1.8 times a collection. It runs only when an allocation would fail
otherwise; churn in 124 KiB on QEMU compacts rarely. The RP2040's figure is stage 5.

**Code size.** The Pico's image grew by 2.0 KB of text (440,112 to 442,128 B).

**Verification.**

- The corpus with `--gc-mini`, `SNAKEHEAD_GC_MINI_STRESS=1` and `SNAKEHEAD_GC_MINI_MOVE=1` (a
  compaction before every allocation, the old copies poisoned): the same as CPython, but for the
  known `shadow_math` and the arena-bound `jobs_many`.
- The VM's suites and its corpus (`tests/vm_test.py --corpus`) the same way: all pass. The VM's
  own objects are pinned by their Words, but the runtime's objects it uses move.
- `tests/cases/id_identity.py` takes the ids of objects only a list holds, frees what lies below
  them, and allocates more: with `SNAKEHEAD_GC_MINI_MOVE=1` it fails if the ids were addresses.
  `runtime/tests/gc_mini/test_identity.cpp` asks objects their numbers, sees them moved by a
  compaction with the same numbers, and fails if the update phase does not forward the table.
- The runtime's suites under the precise collector, where `edge` is `mark`.

**What the dev build shows.** `vm_dynamic_sets` (the corpus's build of `tests/vm/cases/dynamic_sets.py`)
still needs more than 256 KiB in the dev build: its `fuzz()` has a 53 KB frame at `-O0`, whose
stale slots pin about 18 KB of blocks scattered over the arena. Its release build runs in 256
KiB with two collections. Conservative roots are cheap in an optimised build, not in any build.

## 7. Alternatives considered

- **Allocation policies only** (address-ordered first fit, size-class pages). Tried; they gain
  less than the noise (section 1).
- **Moving only list buffers.** Least work, but no gain on churn (section 2).
- **Copying into a to-space (Cheney, Bartlett).** It needs free space the size of what is copied,
  which a small arena does not have when it needs compaction most.
- **Precise roots instead of conservative ones** (register maps). Not needed for moving: the
  roots pin 2–3 KB. (Compiled code has the shadow stack that the precise collector needs, so a collection at a
  safe point, which moves nothing, uses it: [microcontroller.md](microcontroller.md), "Marking".)
- **A larger header with a forwarding word.** It would cost 4–8 bytes per object, every object,
  all the time. The side table lives in the mark stack, and the pins in spare bitmap bits: the
  compaction costs no memory at all.
