# A compiled program that holds the VM

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (2026-12-25): a trial of the border on the mini collector (section 3; `runtime/vm/border.inc`,
`tests/border_test.py`), not reachable from a program's code yet. The rest is decided and not built. The measurements are of trials
that were not kept.

A program compiled to C++ loads a module as bytecode and runs it on the VM, in one heap: a list that one
side makes, the other changes ([SPEC.md](../../SPEC.md) 10, item 5 of 0.4). Two parts that do not wait for each other: the
**border**, tried first with the mini collector (`--gc mini`, which a compiled program can be built with today), and the VM on the
desktop's **collector**. One form of an `Any` in both is not a condition for either.

## 1. What makes it smaller than it looks

A loaded module is dynamic code, compiled alone ([loading.md](loading.md), section 9): it knows no type of
the program's, and what it finds there is looked up by name. So **only `Any`s cross**, and the compiled side of
that border exists: dynamic code in C++ reads a class through its `ClassTable`, a typed list through its `ListKind`, a function
through its `FuncObj` (`runtime/include/snakehead/dynamic.hpp`). The VM needs no layout of a compiled class, of
a value class or of a `list[tuple[int, str]]`: it asks the functions that C++'s dynamic code asks.

The VM is on the same runtime already: strs, ints, typed lists and exceptions are the same objects in both.

## 2. Recommendation

| | proposal | instead of |
|---|---|---|
| an `Any` | each side keeps its form, 16 bytes and one word; converted at the border, as `to_any` and `from_any` do now | one form in both: a question of speed, for later (section 5) |
| containers of `Any`s | the runtime's form from the first crossing on, in place | a copy, whose changes the other side does not see; or a view |
| words of no known kind, in registers and on the C stack under a nested loop | the desktop's collector learns to tell a word that is an object | exact maps of the registers |
| boards | nothing changes: mini collector, words everywhere | |

## 3. The border

What crosses is one `Any`: `over(word)` gives the program's, `back(any)` the VM's (`runtime/vm/border.inc`, compiled into a VM
built with `SNAKEHEAD_VM_BORDER` alone; the object code of every other build is the same as before, to the byte).

**An object keeps its address.** Nothing that can be changed is copied or wrapped, so `is`, `id()` and a list that holds itself
are right without further work. Two rules make it so:

1. **A list of `Any`s that crosses becomes the runtime's own, where it is.** The two list objects have the same shape, a header and a
   block: the block is made anew with 16 bytes an element, and the header's type is changed. That happens once for a list; its
   elements cross with it, so what a container of the runtime's holds always has the runtime's form.
2. **The VM hands an operation on an object of the program's to the runtime** (`defer`): the dynamic operation of the same name that
   compiled dynamic code calls, `dyn::eval`. The runtime's containers, the program's classes, functions and iterators need no
   operation of their own in the VM. One test at the start of each dynamic operation finds such an object, by its collector's type.

| | what crosses |
|---|---|
| int, float, bool, None, str, bytes, a type | the value, or the same object |
| an exception | the same object, pending in one context: a call returns with one pending, and each side tests |
| a tuple | a copy each way, equal and of the same hash; `is` tells two crossings apart |
| `list[Any]` | the same object (rule 1) |
| an object of a compiled class, a value class in its box, a typed list (a `FieldList`), a function, an iterator | the same object (rule 2) |
| a function of the VM's, a bound method | a `FuncObj` at each crossing, told apart by the function it holds, as the runtime's `is` compares functions |
| an object of a loaded class | the same object. Its class gets a `ClassTable` when the first one crosses: fields, methods and properties by name, those of its bases too |
| a loaded class as a value | the type; calling it is to be done |
| a dict, a set, a generator or an iterator of the VM's | **not yet**: a TypeError that says so. The first two as a list, by rule 1; the others in a `DynIterator` |

A `ClassTable`'s functions are given the object alone, and one C++ function would serve all methods. So there is a function for each of 128
places (12 KB or so), and the object's class says which member is at the place. No change of the runtime, and none in a program without
the VM.

**The VM's list instructions.** The compiler knows some lists of dynamic code by inference (`kept = []`), and `LGET`, `LSET` and `LAPPEND`
take them for the VM's without a test. In a VM with a border these three test the header's type first; the other list operations go through
`visit_own_list`, which has one more element type there. The JIT's stencils of the three need the same test (section 6, D).

**A list that typed code holds.** A module of the standard library compiled with hints may hold a list while it crosses; its instructions are the
same three. A list that is lent (`dyn::lend`) has another type in its header and does not cross yet.

A loaded class may derive from a compiled one only where it is an exception (decided, for the first version); else it is an
error at the class statement.

### The rest

**Recursion.** Both count into the context's depth, so that 500 calls of one side and 500 of the other are 1,000. The VM's array of
frames stays its own limit, and the native stack's check covers the nested loops.

**The trial with the mini collector** needs nothing of section 4: it scans the C stack and the VM's registers, and stops the
program. It is for the trial only: such a program has an arena of a fixed size (8 MiB unless told), no threads, and our benchmarks ran 4 to 5 times slower in it than with the
desktop's collector.

**What a program pays.** One that imports no `importlib.import_module` links none of it: no VM, no check, no
class tables that it does not have today. One that does: the VM's text (`vm.o` alone is 1.1 MB without the JIT),
and the tables of the classes in the modules that it exports (`register=`).

**Threads** stay out: a VM runs on one thread, and a program with `threading` that loads modules is refused at first. What
keeps the way open: the VM's state reached from the context and not in globals, and stores through one function, where the shared heap's rule would go.

**Tests.** The loading work's own programs (its `tests/loading`) in the compiled form too, against CPython; the dynamic modules of the corpus, each run as a
loaded module of a compiled program; a generated test that passes each kind of value both ways, changes it on
one side and prints it on the other; collections at every safe point across nested calls.

## 4. The VM on the desktop's collector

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
can be scanned, the part between the outer loop and the nested one is, with the registers that a call saves. The question is wider there: a
C++ frame may keep only an address inside an object (a list's block, a str's characters), so any address within a taken cell or a large
object counts, one past its end too, and a big int's tagged word. On the web, no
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

## 5. Later: one form of an `Any`

Not needed for the feature, and the caches of item 6 need not wait: **compiled code's `Any` stays as it is**. What was measured for the
question of speed:

**One word in compiled code too** (the class `Any` rewritten as the VM's box, everything else as it is; dynamic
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

So a word in compiled code buys memory with time. The other way, 16 bytes in the VM's lists too, would let its fast paths and stencils
work on shared lists at the price of the conversion above and of twice the memory. Worth trying only if programs are found that spend
their time in shared lists.

## 6. The work, and what each part gives alone

The times are an agent's own working time, tests included, not a person's, and rough. Their basis: parts 2 to 4 of the JIT's work took about an hour and a half
together, the fixes after their review about one. The collector is of the size of those parts together; the border has no like, and is
less certain. The full CI and reviews are not in them.

| part | what changes | estimate | alone it gives |
|---|---|---|---|
| A. the border, on the mini collector (lists, functions and objects: built) | the VM linked into a compiled program, class tables, functions, lists in place, the depth | 3 to 5 hours | the feature's trial, whole but for dicts and sets, in a program built with `--gc mini` |
| B. the VM on the desktop's collector | the collector's question about a word; the VM's stores, roots, nested loops; the JIT's store stencils; `--gc` | 2 to 3 hours | shorter pauses and faster allocation for `snakehead vm`, bundles and the REPL |
| C. dicts and sets of `Any`s | in place, as lists | 1 to 2 hours | nothing without A |
| D. in the product | A on B; the loader (`verify.cpp`, modules registered by name) and the driver; tracebacks of both sides | 2 to 4 hours | the feature |

The order: a short A first (done: it found the list instructions without a test, and rule 1 in place of views); then B, then the rest.

- **If B slips**: A works with `--gc mini` alone, too slow and too small for a product.
- **If C slips**: a dict at the border is a TypeError that says so.

**The risk is in B's stores**: one that is missed frees a live object, rarely. Hence the second mark and the poisoned
cells over the whole corpus before D.

## 7. Decided, and open

1. A loaded class derives from a compiled one only where it is an exception, in the first version.
2. A program with `threading` that loads modules is refused in 0.4, by an error that says so.
3. Open: whether `shvm` itself goes to the desktop's collector by default. It then grows by 90 KB. Decided when B is measured.
