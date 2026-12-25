# A compiled program that holds the VM

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-25). Nothing of it is built; the measurements are of trials that were not kept.

A program compiled to C++ loads a module as bytecode and runs it on the VM, in one heap: a list that one
side makes, the other changes ([SPEC.md](../../SPEC.md) 10, item 5 of 0.4). Three steps: the VM on the
desktop's collector, the form of an `Any`, the objects. Each is useful if the next one slips (section 6).

## 1. What makes it smaller than it looks

A loaded module is dynamic code, compiled alone ([loading.md](loading.md), section 9): it knows no type of
the program's, and what it finds there is looked up by name. So **only `Any`s cross**, and the compiled side of
that border exists: dynamic code in C++ reads a class through its `ClassTable`, a typed list through its `ListKind`, a function
through its `FuncObj` (`runtime/include/snakehead/dynamic.hpp`). The VM needs no layout of a compiled class, of
a value class or of a `list[tuple[int, str]]`: it asks the functions that C++'s dynamic code asks.

What it does need is that an `Any` means the same thing in both, and that one collector sees both.

## 2. Recommendation

| | proposal | instead of |
|---|---|---|
| words of no known kind, in registers and on the C stack under a nested loop | the desktop's collector learns to tell a word that is an object | exact maps of the registers |
| an `Any` in a list, a dict, a set or a tuple | the runtime's 16 bytes, in both | one word in both |
| an `Any` in a register of the VM | the NaN box, as now; converted where it is loaded and stored | 16 bytes |
| the VM's own containers of `Any`s, on a desktop | the runtime's: `list[Any]`, `dict[Any, Any]`, set, tuple | a second kind, converted at the border |
| boards | nothing changes: mini collector, one word everywhere | |

## 3. Step 1: the VM on the desktop's collector

**What differs.** The mini collector stops the program, inside an allocation if need be, and scans the C stack. The
desktop's ([gc.hpp](../../runtime/include/snakehead/gc/gc.hpp), "The contract") collects only at safe points, step by
step while the program goes on, scans no stack, moves nothing, and has to hear of every reference stored while it marks.

### Roots

*Registers.* A frame's typed registers are traced by their types; temporaries, and `Optional[int]`s in fields, are
words of no known kind. Two ways:

| | a word asked whether it is an object | exact maps |
|---|---|---|
| how | the page table says whose the page is, the page whether a cell starts there and is taken | the check of loaded images (`verify.cpp`) knows each register's kind at each jump target; its result kept as a table |
| cost | 0.6 ns a word (trial: 200,000 words, one in 49 an object): 1,000 registers take less than 1 µs a mark | nothing while marking; a check of every image at load, the program's own too, and tables beside the code |
| how sure | a dead temporary may keep an object. It cannot free one: nothing moves | a wrong map frees a live object |
| work | about 60 lines in the collector | a rule for each instruction and native that the check does not follow yet |

The first. The second stays possible, for the web or for threads, and changes nothing else.

*The C stack.* A native of the VM may call the program (a sort's key, an `__eq__` in a dict): 41 places start a
nested loop, whose safe points may collect while the C++ frames below hold references in locals. Where the stack
can be scanned, the part between the outer loop and the nested one is, by the same question. On the web, no
collection runs while such a call is under way, as under a host's frame today. A compiled function's frames are not in this: they
have their shadow stack.

### The barrier

A reference stored into an object while a mark is under way is handed to `shade()`; one in a register or a global is not, as
the roots are traced again at the mark's end.

- *C++ of the VM*: lists and dicts are the runtime's and do it already. About 80 stores into fields, closures' captures
  and iterators do not; `shaded()` is used at 8 places. They go through one function, which on the mini collector is
  the plain store.
- *The interpreter*: `SETF`, `SETFS`, `LSET` and `LAPPEND` of references.
- *The JIT*: a stencil that stores a reference tests the collector's flag, a compare with memory and a jump not taken; the
  rest is cold code. Stores of ints and floats known as such have none. A big int is a reference: an int store tests its low bit
  first, where the collector marks.
- *Generators* copy their registers without the barrier: their type is traced again at the end (`rescan`), as now.

A check to be written, on in the collector's debug builds: at a mark's end, before anything is freed, a second mark from the
roots alone, which must find nothing that the first missed. It names the object whose store was not told.

### Safe points

A step is due by the same flag that an interrupt raises, which `LOOP`, the `FOR` instructions and their stencils test already.
A return takes its step at every 64th, as now. Nothing in compiled code holds a reference only in a machine
register there: every result is written to its VM register.

### What it gives and costs

The two collectors by themselves, trees of 48-byte objects made and dropped beside a live set (one run each):

| live objects | desktop: ns an object | longest pause | mini: ns an object | longest pause |
|---|---|---|---|---|
| none | 4.1 | 0.03 ms | 13.2 | 0.8 ms |
| 260,000 | 15.6 | 0.34 ms | 18.5 | 6.8 ms |
| 1 million | 20.2 | 0.86 ms | 30.0 | 23 ms |
| 2 million | 25.9 | 1.6 ms | 34.0 | 42 ms |

- Expected in the VM: programs that allocate faster (`objects` takes 29 ns an object with the JIT, of which some 13 are the
  allocation), pauses 10 to 25 times shorter, and stores of references slower by the test, 1 to 2% of a program
  that stores much. To be measured.
- `gc.cpp` has 118 KB of text where `mini.cpp` has 26: shvm grows by 4%. A compiled program has it already.
- **The choice**: `runtime/vm/build.py --gc desktop|mini`, mini the default until `bench/vm_jit` and the pauses
  say otherwise. A program that holds the VM always has the desktop's. A board's build is the same text as before, checked by its size.

### Tests

The VM's corpus on both collectors, interpreted and at JIT threshold 1; with a step at every safe point (`SNAKEHEAD_GC_STRESS`) and the
check above; the freed cells poisoned (`SNAKEHEAD_GC_POISON`), under AddressSanitizer; `vm_jit_test.py`; pauses in `bench/vm_jit`.

## 4. Step 2: the form of an `Any`

Compiled code has 16 bytes: a type and a value. The VM has one word, a NaN box. A `list[Any]` cannot be shared while
its elements differ in width, so one form has to be chosen for what lies in the heap.

**Trial 1: one word in compiled code too** (the class `Any` rewritten as the VM's box, everything else as it is; dynamic
programs gave CPython's output). Instructions of one operation on a value of no known type, an empty loop's taken off (`bench/dynamic/ops.py`):

| | 16 bytes | one word | | 16 bytes | one word |
|---|---:|---:|---|---:|---:|
| int + 1 | 8 | 7 | `a[1]` | 15 | 26 |
| int % 5 | 8 | 74 | `a[1] = i` | 24 | 61 |
| read an attribute | 14 | 30 | walk a list | 76 | 117 |
| write an attribute | 22 | 51 | make a list | 347 | 272 |
| call a method | 78 | 105 | `d["b"]` | 84 | 163 |
| make an object | 83 | 103 | `len(a)` | 11 | 58 |

Records of mixed values (200,000 lists of a number, a float, a str or None, a bool and a dict; the fastest of 9 runs):

| | 16 bytes | one word |
|---|---|---|
| make them | 51.7 ms | 40.6 ms |
| read them, 10 times | 80.1 ms | 88.8 ms |
| walk 300,000 ints, 20 times | 16.3 ms | 11.9 ms |
| memory of the program | 114 MiB | 92 MiB |

The trial was not tuned, and some rows would come down. What would not is the reason for them: with 16 bytes the
type is at hand, with one word it is in the object, a load that often misses the cache, before each operation on an
object. The caches of item 6 begin with that comparison.

**Trial 2: the VM converts** between a slot of 16 bytes and its word, at a load and at a store. Beyond copying a word:

| | load | store |
|---|---|---|
| ints | 0.43 ns | 0.26 ns |
| strs | 0.51 ns | 0.38 ns |

**The proposal is 16 bytes in the heap, a word in the VM's registers.** Compiled code loses nothing, as is asked. The
VM pays half a nanosecond where dynamic code reads or stores an element, and memory: 16 bytes an element where it had 8. The
fields of the VM's own classes stay words, as no compiled code reads them by their place.

- *A list's slot* already has a type of its own (`detail::ListSlot`). The VM's container of words becomes a type chosen
  when it is built: the word on the mini collector, the runtime's `Any` on the desktop's.
- *A tuple* in an `Any` is a list's object under another tag, which a word cannot say. `tuple_of<Any>` gets a collector's type of
  its own, so that the header tells; a frozenset the same.
- *An int* of more than 48 bits is boxed when it is loaded into a register, as now.
- *A word for memory's sake* stays possible later behind the same slot type; it would be a decision about compiled
  code alone.

**Item 6's caches do not depend on more than this**: an `Any` of compiled code keeps its form. They can begin as soon as this is decided.

## 5. Step 3: the objects

| | who owns the form | what the other side does |
|---|---|---|
| str, bytes, int, float, exception | shared today | |
| `list[Any]`, `dict[Any, Any]`, set, tuple of `Any`s | the runtime | the VM uses them (step 2) |
| a typed list, a list of value classes, of tuples | the compiled program | the VM reads and changes it through its `ListKind`, by reference |
| an object of a compiled class, a value class in its box | the program | through its `ClassTable` |
| an object of a loaded class | the VM (`VObj`) | through a `ClassTable` that the VM fills in; its entries need the member's index beside the object, as one C++ function serves all of them |
| a function, a bound method | both: a `FuncObj` | `invoke` |
| a generator, an iterator | both: a `DynIterator` | its step |

**The VM's `Descriptor`s.** A `VClass` holds one already, which `isinstance`, `except` and an error's text read. A loaded
class may derive from a compiled one only where that has a glue class for it, as a host's has today; else it is an
error at the class statement. (Proposed: not in the first version, but for exceptions, whose layout is shared.)

**Calls.** The VM calls `FuncObj::invoke` with `Any`s in an array on the C stack, rooted. Compiled code calls a function of the
VM's the same way: `invoke` pushes a frame and runs a nested loop.

**Exceptions** are pending values in one context in both: a call returns with one pending, and each side tests. The traceback
takes entries from both. Nothing to convert.

**Roots.** The collector traces the shadow stack and the VM's registers, two root tracers. The order of the frames between
them does not matter to it. A nested loop's scan of the C stack passes over compiled frames too: harmless, as
it can only keep more.

**Recursion.** Both count into the context's depth, so that 500 calls of one side and 500 of the other are 1,000. The VM's array of
frames stays its own limit, and the native stack's check covers the nested loops.

**What a program pays.** One that imports no `importlib.import_module` links none of it: no VM, no check, no
class tables that it does not have today. One that does: the VM's text (`vm.o` alone is 1.1 MB without the JIT),
and the tables of the classes in the modules that it exports (`register=`).

**Threads** stay out: a VM runs on one thread, and a program with `threading` that loads modules is refused at first. What
keeps the way open: the VM's state in one structure reached from the context and not in globals (step 3 needs that for the depth
anyway, and the JIT's stencils read it by the frame), and stores through one function, where the shared heap's rule would go.

**Tests.** The loading work's own programs (its `tests/loading`) in the compiled form too, against CPython; the dynamic modules of the corpus, each run as a
loaded module of a compiled program; a generated test that passes each kind of value both ways, changes it on
one side and prints it on the other; collections at every safe point across nested calls.

## 6. The work, and what each step gives alone

The times are an agent's own working time, tests included, not a person's, and rough. Their basis: parts 2 to 4 of the JIT's work took about an hour and a half
together, the fixes after their review about one. Step 1 is of the size of those parts together; step 3 has no like, and is the least certain. The full CI and reviews are not in them.

| step | what changes | estimate | alone it gives |
|---|---|---|---|
| 1 | the collector's question about a word; the VM's stores, roots, nested loops; the JIT's store stencils; `--gc` | 2 to 3 hours | shorter pauses and faster allocation for `snakehead vm`, bundles and the REPL; one collector for a program with a VM in it |
| 2 | the VM's containers of `Any`s and all that reads them by words (`dynamic.inc`, sorts, dicts' variants, 5 to 8 stencils); a type of its own for a tuple | 2 to 3 hours | the VM and the runtime print, compare and copy the same containers: code that exists twice in `dynamic.inc` and `dynamic.cpp` can go. The caches of item 6 can start |
| 3 | class tables both ways, functions, iterators, the depth, the loader linked into a compiled program, the driver | 4 to 8 hours | the feature |

- **If 3 slips after 1**: a compiled program can hold the VM with values copied at the border (numbers, strs, lists and
  dicts of them), and objects passed as handles that only their own side can use. Enough for a configuration or
  a rule written as a module, not for a plug-in with callbacks on the program's objects.
- **If 2 turns out slower than expected in the VM**: the word stays the VM's form in `shvm` alone, by the same build choice, and only
  the VM inside a compiled program has the 16 bytes.

**The risk is in step 1's stores**: one that is missed frees a live object, rarely. Hence the second mark and the poisoned
cells over the whole corpus before anything is built on it. The risk in step 2 is its size: the words are read in many places, and the
compiler finds only those that the change of type breaks.

## 7. Questions

1. Is a loaded class deriving from a compiled one needed in the first version? (Proposed: exceptions only.)
2. May a program with `threading` load modules, the VM under one lock, or is it refused? (Proposed: refused in 0.4.)
3. Should `shvm` itself go to the desktop's collector by default if the numbers are as above? It then grows by 90 KB. (Proposed:
   yes, decided when step 1 is measured.)
