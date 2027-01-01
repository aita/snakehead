# A compiled program that holds the VM

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-25): the border (section 3; `runtime/vm/border.inc`, `tests/border_test.py`), the VM on the incremental collector
(section 4), and `importlib.import_module` in a compiled program (section 3, "In the product"; `tests/loading_test.py --compiled`). What is not is
listed at its place. The measurements of sections 1 to 3 are of trials that were not kept.

A program compiled to C++ loads a module as bytecode and runs it on the VM, in one heap: a list that one
side makes, the other changes ([SPEC.md](../../SPEC.md) 10, item 5 of 0.4). Two parts: the **border**, and the VM on the
incremental **collector**. One form of an `Any` in both is not a condition for either.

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
| words of no known kind, in registers and on the C stack under a nested loop | the incremental collector learns to tell a word that is an object | exact maps of the registers |
| boards | nothing changes: mini collector, words everywhere | |

## 3. The border

What crosses is one `Any`: `over(word)` gives the program's, `back(any)` the VM's (`runtime/vm/border.inc`, compiled into a VM
and a runtime built with `SNAKEHEAD_VM_BORDER` alone; the object code of every other build is the same as before, to the byte).

**An object keeps its address.** Nothing that can be changed is copied or wrapped, so `is`, `id()` and a list that holds itself
are right without further work. Two rules make it so:

1. **A list, a dict or a set of `Any`s that crosses becomes the runtime's own, where it is.** The objects have the same shape, a header and
   blocks (the VM makes a set as large as the runtime's): the blocks are made anew with 16 bytes a value, and the header's type is changed. That
   happens once for each; what it holds crosses with it, so what a container of the runtime's holds always has the runtime's form. A dict keeps its
   entries' places, the dead ones too, and its hashes and index; a set its slots. So the order stays, no `__hash__` runs, and a `for` that is under way goes on.
2. **The VM hands an operation on an object of the program's to the runtime** (`defer`): the dynamic operation of the same name that
   compiled dynamic code calls, `dyn::eval`. The runtime's containers, the program's classes, functions and iterators need no
   operation of their own in the VM. One test at the start of each dynamic operation finds such an object, by its collector's type.

| | what crosses |
|---|---|
| int, float, bool, None, str, bytes, a type | the value, or the same object |
| an exception | the same object, pending in one context: a call returns with one pending, and each side tests. Its args have the runtime's form from the moment the VM makes it (`argument_over`): one is read wherever it is caught, and it does not cross by `over`. An argument that cannot go over then is a copy, or its text. An exception of a class of the program's is an object of the program's |
| a tuple | a copy each way, equal and of the same hash; `is` tells two crossings apart |
| `list[Any]`, a dict, a set | the same object (rule 1) |
| a frozenset, a range, a dict's view | a copy, or a new view of the same dict |
| an object of a compiled class, a value class in its box, a typed list (a `FieldList`), a function, an iterator | the same object (rule 2) |
| a function of the VM's, a bound method, a built-in's method | a `FuncObj` at each crossing, told apart by the function it holds, as the runtime's `is` compares functions |
| an object of a loaded class | the same object. Its class gets a `ClassTable` when the first one crosses: fields, methods and properties by name, those of its bases too, and what a dataclass or a NamedTuple has without writing it. Attributes given later, and a class's own, are asked of the VM (`border::hooks`) |
| a loaded class as a value | the type; calling it makes an object |
| a list that typed code of the VM's holds | a `FieldList`, one a crossing, whose table of functions (`typed_kind`) reads and changes that same list; `is` and `id()` ask for it (`Hooks::behind`) |
| a generator or an iterator of the VM's | a `DynIterator`, one for each |

A `ClassTable`'s functions are given the object alone, and one C++ function would serve all methods. So there is a function for each of 128
places (12 KB or so), and the object's class says which member is at the place.

**What each side may rely on.**

| | holds |
|---|---|
| who changes a container's form | the VM alone, in `over`, once, from the VM's form to the runtime's; never back. The runtime sees none of the VM's form, so compiled code that holds a block of a container, or an iterator of its own, is never surprised |
| who holds a pointer into a block | on the VM's side C++ of the VM, while an operation runs, and no one between two instructions: registers, frames, generators and iterators hold the object, and a compiled instruction reads the block anew. An operation that may run code of the program, and then goes on with the container in the form it had, holds it by name (`Holding`): it does not go over |
| an iterator of the VM's | the object and a place in it, an index, which means the same in both forms: a dict keeps its entries, dead ones too, and a set its slots. Each step asks for the form |
| an operation of the VM's | asks for the form at its start (`defer`), and again after an `__index__` where it does not hold the container |
| what a shared container holds | the runtime's form, all of it: what goes in crosses first |
| the types of shared containers | are the program's from the first crossing on (`note_foreign`), also where none came back |

**What is the program's** (`foreign`). An object is the VM's own if its collector's type is one of the VM's kinds, or one of the runtime's that the VM has
operations for (`own_kind`); every other is the program's. Nothing is filed as it comes. A view that the VM made of a dict is the program's
once its dict is.

**Depth.** `over` gives a container its new form at once and fills it afterwards, from a list of what is left to do, so that a list nested 50,000 deep
crosses. `back` copies tuples within tuples by recursion, and ends a deep one with a RecursionError.

**What the compiler may take for granted.** Facts of the whole program are facts of the code that the compiler saw, and a loaded module is code that it did
not see. In a program that loads modules (`Front.loads`):

| fact | for the program's code |
|---|---|
| what a call of a function value may raise (`Effects.value_raises`) | **anything**, whatever its type: it may be a module's function |
| what an operation on an `Any` may raise | **anything** (`BaseException` is in the set, so an `except Exception` around it does not end it) |
| what running a function value or such an operation may change (Touches), its level, what escapes into it, whether it allocates | everything already, with modules or without |
| the types of parameters, fields and results; `None` where the type has none | holds: what comes in is converted, or is a TypeError (`dyn::to_...`), before typed code sees it |
| the range of an int | holds: a range comes from a function's own code, never from its callers |
| which classes derive from a class, and what they override | holds: a loaded class derives from the one below the program's that is there for it (loading.md, section 11) |
| that nobody sets a module's variable | holds: one that a loaded module can set has a function in its module that sets it (loading.md, section 9) |
| which function is recursive, and so counts its depth | holds: a function that a module may call is a value in the made module, and what the VM pushes is counted |
| what a function does with a list it is given (Given) | holds: a call of a function value counts as code that sees the list |
| that no other thread runs | holds: a program with threads loads no modules |

**What is refused**, by a TypeError before anything has changed (`can_go` looks at all that would cross; a list half converted would lose what cannot):

- a container while an operation of the VM's on it is under way: its own `sort()` with a key that gives it away, an `extend()` from a generator that does, its repr;
- any container, while a key of a dict or a set is hashed or compared by the program's code (an `__eq__` or a `__hash__` that hands one over): the table that asks is not known there;
- what holds a list that typed code of the module holds.

CPython has none of these. `tests/loading/holding.py` goes through the operations: the program gets the container, or it is refused and whole.

**The collector** (section 4) scans the C stack from the outermost entry into the VM on. When the VM calls compiled code, that code's safe points may collect too, with the
VM's frames and registers as roots.

**The VM's list instructions.** The compiler knows some lists of dynamic code by inference (`kept = []`), and `LGET`, `LSET` and `LAPPEND`
take them for the VM's without a test. In a VM with a border these three test the header's type first, in the interpreter and in the JIT's stencils
(`build_stencils.py --border`); the other list operations go through `visit_own_list`, which has one more element type there.

**A list that typed code holds.** A module of the standard library compiled with hints may hold a list while it crosses; its instructions are the
same three. A list that is lent (`dyn::lend`) has another type in its header and does not cross yet.

**A loaded class that derives from the program's** is of [loading.md](loading.md), section 11: its objects are C++'s, of a class that the compiler wrote below the program's.

### The rest

**In the product.** `Driver.Exports` writes one more module of dynamic code into the program: a function for each module that `modules` in `[exports]` names, which
gives a name's value as dynamic code reads it, and a call that hands the function to the VM (`importlib._provide`). So nothing in the C++ back end knows of
loading, but for one conversion: an `Any` becomes a typed `Callable` (`dyn::to_callable`), in such a program alone. A function, a class or a constant is
asked for once, a variable at each read. The program's first module imports it before all others, since one of them may load a module at its top; so it imports none of
the program's modules itself. A loaded module's import of one does, through that function, and runs it where the program has not yet. The names are known only once the program has been loaded, so the front end
runs twice. `Driver.Build` compiles `runtime/vm`'s three units with the runtime's, into the same cache, all with `SNAKEHEAD_VM_BORDER`,
`SNAKEHEAD_VM_LOADING` and `SNAKEHEAD_GC_CONSERVATIVE`; the JIT's stencils are made once for each clang, where the target is x86-64 Linux, arm64 Linux or arm64 macOS.

**Recursion.** Both count into the context's depth, so that 500 calls of one side and 500 of the other are 1,000: when the program calls the VM, the VM may push
as many frames as the context has levels left, and when the VM calls the program, what it pushed is taken from the context. The VM's array of
frames stays its own limit (50,001 after a higher `sys.setrecursionlimit()`), and the native stack's check covers the nested loops.

**Tracebacks** need nothing: the entries of both sides are the runtime's, and a return with an exception pending adds its own.

**Not yet**, by an error or an AttributeError: a class's attribute read from the class itself (`Shape.limit`), `throw()` and
`close()` of a generator, a call of the program's with more than 15 arguments.

**Differences that stay.** A tuple in an exception's args is a copy, as any that crosses, so the repr of one that leads back to itself through it goes one turn further. The repr of an `enumerate` names an iterator; `type(len).__name__` is
`function`; a typed `float` result that is whole is a float (`colorsys.rgb_to_hsv` gives 1.0 where CPython gives 1). A function that gives `None` where a `Callable`'s type says
an object raises the TypeError at the call, where CPython raises at the first use of it.

**What a program pays.** One that imports no `importlib.import_module` links none of it: no VM, no check, no
class tables that it does not have today. One that does: 3.0 MB more of text in the release profile (0.37 to 3.35 MB for a small program), the JIT with it,
and the tables of the classes in the modules that it exports (`modules` in `[exports]`). The first build compiles the VM, about 45 seconds.

**Speed.** The module's own code runs as fast as in shvm (`bench/vm_jit/dyn.py` as a module: every part within 3%, `dlist` 13.1 against 16.9 ms).
What crosses costs more, as each name is looked up by its text (release profile, ns, against CPython's): a call of the module's function by the program 83 (19; since then as
fast as CPython's or faster: [loading.md](loading.md), 4, "A call by the module's name"), of
the program's by the module 77 (24), an append to the program's list 64 (23), a read of a field of the program's object 38 (15). The inline caches of
compiled dynamic code (SPEC.md 10, item 6 of 0.4) are the place to bring them down.

**Threads** stay out: this VM runs on one thread (one that is not in a compiled program has threads: [vm-threads.md](vm-threads.md)), and a program with `threading` that loads modules is refused at first. What
keeps the way open: the VM's state reached from the context and not in globals, and stores through one function, where the shared heap's rule would go.

**Tests.** `tests/loading_test.py --compiled`: the programs of `tests/loading` against CPython; the programs of `tests/cases` that compile as modules, each imported by a
compiled program (578 of 615 print what CPython prints; the 37 others are dynamic code's limits, the same on the VM); damaged images. `--stress`: with a
collection at every safe point. `tests/border_test.py`: each kind of value both ways.

## 4. The VM on the incremental collector

**What differs.** The mini collector stops the program, inside an allocation if need be, and scans the C stack. The
incremental one ([gc.hpp](../../runtime/include/snakehead/gc/gc.hpp), "The contract") collects only at safe points, step by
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
nested loop, whose safe points may collect while the C++ frames below hold references in locals. The stack is then scanned from the step up to
the outermost loop, with the registers that a call saves. The question is wider there: a C++ frame may keep only an address inside an
object, so any address within a taken cell or a large object counts, one past its end too, and a big int's tagged word. Of a
container's block, which only its owner traces, the elements are marked as well. With an entry of the runtime's or a host's in between, whose frames
keep to the collector's contract and say nothing of what they hold, no collection runs, and so on the web, whose stack nobody can scan.

*The rest.* The mini collector scans the program's data and its C heap, and finds there whatever the VM keeps outside its objects. Here each
such place needs a root of its own, or a reason why it needs none:

| what holds a reference | what keeps the object |
|---|---|
| registers of the frames, and the generator that a frame runs | `trace_register_file` |
| a module's variables, a class's attributes, the list of an enum's members | `trace_statics`: they are all the linker's globals |
| an image's constants; a class's defaults and an enum member's values, which are the same objects | `trace_statics` |
| a function as a value (`Func::value`) | `trace_functions` |
| the exception raised, the one handled, those that an `except` put aside | the runtime's own trace of exceptions |
| a loaded module's object, `sys.path` | `trace_modules` (`loading.inc`) |
| a native's locals beneath a nested loop (41 places) | the scan of the C stack |
| a native's `std::vector` of words: a sort's, a call's arguments | nothing: no code of the program runs between its filling and its last use |
| the caches of instructions, method tables, the JIT's cells and targets | nothing: they name classes and functions, which are no objects of the heap |

A call's result is written to a register of the caller's frame. Of a call without arguments that register could be the one after the frame's
last, where the return, a safe point, no longer saw it: the compiler now counts it as the frame's.

### The barrier

A reference stored into an object while a mark is under way is told to the collector; one in a register or a global is not, as
the roots are traced again at the mark's end.

- *C++ of the VM*: lists and dicts are the runtime's and do it already. Every other store into the heap is written
  `shade_word(slot = value)`, which is the plain store on the mini collector. An object that was just made needs it too, unless nothing between its
  allocation and the store can run code of the program: `zip()` and `map()` make their tuple and then call each `__iter__`.
- *The JIT*: a stencil that stores what may be a reference tests the collector's flag, a compare with memory and a jump not taken. While a mark
  is under way the store is a call of the VM's (`STORE`). Stores of floats and bools have no test.
- *Generators* copy their registers without the barrier: their type is traced again at the end (`rescan`), as before.

### Safe points

`LOOP`, the `FOR` instructions and their stencils test whether a step is due beside the interrupt's flag, and a return at every 64th.
Nothing in compiled code holds a reference only in a machine register there: every result is written to its VM register.

### What it gives and costs

A tree program (`Node`s with two fields) that drops 200 trees of 8,191 objects beside a live set, with the JIT:

| live objects | incremental: ns an object | longest pause | mini: ns an object | longest pause |
|---|---|---|---|---|
| none | 22 to 34 | 0.1 to 0.3 ms | 22 to 23 | not measured |
| 260,000 | 38 to 40 | 0.2 to 0.4 ms | 34 to 50 | 12 ms |
| 1 million | 35 | 0.2 ms | 33 | 44 ms |
| 2 million | 32 to 57 | 0.1 to 0.9 ms | 29 | 43 ms |

(Two runs of each; the mini collector's pauses from one, by its own report. Its arena is 64 MiB, and it collected three times in a run.)

`bench/vm_jit` with the JIT, the mini collector's time over the incremental one's (the fastest of 7 runs; the geometric mean of the parts):

| program | | what stands out |
|---|---|---|
| `typed.py` | 1.02 | every part within 6% |
| `dyn.py` | 0.97 | `dlist` 5.5 to 6.3 ms: a list grown once, marked while it grows. Run 20 times it is faster (1.2 to 0.9 ms a list) |
| `mixed.py` | 1.10 | big ints, texts, small generators |
| `excs.py` | 1.56 | every part |
| `bintrees.py` | 1.06 | in 13 MB where the mini collector's program took 51 |
| `nbody.py` | 1.00 | |
| `aobench.py` | 1.19 | |

**When a mark starts.** As in a compiled program since 0.4 (memory.md, "When a mark starts"): once twice what is live was allocated, at least 2 MiB.
Measured before that, with a mark after once what is live: with 1 MiB at least `bintrees.py` was at 0.89 and `dyn.py` at 0.96, as their marks came too often. A higher
floor is no better: the heap then leaves the cache, and what the others gain is lost (the mean of the seven programs: 1.10, 1.12, 1.10, 1.08 and 1.05
with 1, 2, 4, 8 and 16 MiB, on a processor with 2 MiB of second-level cache for each core).

shvm has 164 KB more of text (2.57 to 2.73 MB).

**The choice**: `gc = "incremental"|"mini"`, of `repl`, `run` and `build` and of `runtime/vm/build.py`; the incremental one the default (`DEFAULT_GC` in `runtime/vm/profiles.py`), but for a board's profile. A program that holds the
VM will have the incremental one. With the mini collector the VM's object code is the same as before on a desktop, to the byte, with the JIT and without;
on a Cortex-M3 it is 342 bytes smaller.

### Tests

`build.py --config 'build.gc="incremental"' --gc-stress` has a whole collection at every safe point, or with `SNAKEHEAD_VM_GC_STEPS` set some small steps, and then **each mark is
checked by a second one** from the roots alone, before anything is freed (the collector's test mode); freed cells are poisoned. `vm_test.py --gc
checked` runs the VM's tests so.

The corpus alone did not show that the barrier was needed: with it taken out, one program of 1,365 failed. `tests/vm/cases/moved_references.py` and
`moved_references_dynamic.py` move the only reference to old objects about; they found two stores that had been missed, and fail with the VM's
barrier taken out, and with the JIT's. `collected_beneath.py` and `collected_beneath_dynamic.py` collect beneath `__eq__` and `__hash__` in dicts and
sets, beneath the `finally` of a dropped generator, in typed code with big ints and `Optional[int]`s. Without the scan of the C stack, or with one for
exact addresses alone, programs of the corpus fail; so does a test for each of the VM's roots above taken out, but for a generator's, which is a second root
of the same object. `tests/loading_test.py --gc checked` does the same for the modules that are loaded. Addresses within objects and one past their
end have unit tests (`runtime/tests/gc/test_gc_conservative.cpp`).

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
| A. the border (built) | the VM linked into a compiled program, class tables, functions, lists in place, the depth | 3 to 5 hours | the feature's trial, whole but for dicts and sets, in a program built with `gc = "mini"` |
| B. the VM on the incremental collector (built) | the collector's question about a word; the VM's stores, roots, nested loops; the JIT's store stencils; `gc` | 2 to 3 hours | shorter pauses and faster allocation for `snakehead build --vm`, bundles and the REPL |
| C. dicts and sets of `Any`s (built) | in place, as lists | 1 to 2 hours | nothing without A |
| D. in the product (built) | A on B; the loader (`verify.cpp`, modules registered by name) and the driver; tracebacks of both sides | 2 to 4 hours | the feature |

The order: a short A first (done: it found the list instructions without a test, and rule 1 in place of views); then B (done); then the rest.

**The risk is in B's stores**: one that is missed frees a live object, rarely. Hence the second mark and the poisoned
cells over the whole corpus before D.

## 7. Decided, and open

1. A loaded class derives from a compiled one only where it is an exception, in the first version. (Built for 0.5, of all classes: loading.md, section 11.)
2. A program with `threading` that loads modules is refused in 0.4, by an error that says so.
3. `shvm` takes either collector, by `gc`; the incremental one is the default on a PC (decided, 2026-12-25: the mini collector's pauses are too long), mini a board's.
