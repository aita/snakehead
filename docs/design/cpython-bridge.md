# CPython's libraries, through a linked CPython

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: planned; nothing is built** (checked 2026-12-25). First as an experiment, in 0.5 (proposed). What is
marked **Decided** is so; the rest is proposed. Figures are from small stand-alone prototypes over CPython 3.14.6 on a
shared machine, not from Snakehead's runtime: they show the order of size only.

A desktop program may link a real CPython and use its packages as they are: numpy, PyTorch, PySide6, pygame-ce. This note says
how the objects of the two meet, what is copied, what is not, and what must hold for the experiment to stay.

## 1. Decisions

- **A linked CPython, not a C API of our own** (Decided). Each of the usual extensions has a half written in Python that
  uses the whole language, and most wheels are built for one version of CPython and read its structures. The real one runs
  them; to write the API anew would be five to ten times the work, and slower when done.
- **The packages people use work as they are** (Decided). That is the aim the rest serves.
- **Only a program that imports through it depends on CPython** (Decided). For every other, the generated code, the
  runtime, the size and the speed stay as they are.
- **Copies and proxies at the border are accepted** (Decided), where the result stays CPython's or an error says why
  not. No difference is silent.
- **A mode with rules, as cgo's** (Decided that there is one; its rules, section 6, are proposed).
- **What it is judged by** (Decided): numpy, PyTorch, PySide6 and pygame-ce.
- **Beside it**, a library bound with nanobind or pybind11 can be compiled for Snakehead without any CPython:
  [cpp-bindings.md](cpp-bindings.md).
- **Desktop only**: Linux, Windows, macOS. Elsewhere `snakehead.array` stands in for numpy.
- **Classes deriving from CPython's belong to the first experiment** (proposed): PySide6 is of no use without them.

## 2. A CPython object in Snakehead

It is an `Any` whose descriptor forwards each operation to CPython (`PyObject_GetAttr`, `PyObject_Call`, `PyNumber_*`, ...).
Dynamic code dispatches on descriptors already, so no syntax is new.

| Operation | |
|---|---|
| attributes, calls, operators, items, `len`, `for`, `with`, `str`, `repr`, `hash`, a dict's key | as in CPython |
| `is` | as in CPython: one handle for one object |
| `isinstance`, `except` and annotations with a CPython class | as in CPython; its built-in exceptions are ours of the same name |
| an exact `int`, `float`, `bool`, `str`, `bytes`, `None` | converted; a subclass (`numpy.float64`) stays an object |
| a CPython list or dict | stays CPython's, read in place; checked and copied where typed code asks for a `list[int]` |
| pickling | later, by one pickler over both |
| a library that reads our functions' bytecode or source | not possible: an error |

An attribute read took 24 ns, a call about 70 ns, giving the interpreter lock back and taking it again 95 ns. The checker
sees `Any`; a package's stubs never decide a layout.

## 3. A Snakehead value in CPython

| Value | How it crosses |
|---|---|
| int, float, bool, None | converted |
| str, bytes, tuple, frozenset | copied; no program sees it, as they do not change (`is` after a round trip aside) |
| `array.array`, `bytearray`, `memoryview`, `snakehead.array` | **not copied**: lent by the buffer protocol; a resize meanwhile is a `BufferError`, as in CPython |
| list, dict, set | copied in, checked, written back (below) |
| a function, a bound method, a lambda | a callable object |
| an object of a compiled class | a proxy: a write through it changes the object itself |
| an object of a class deriving from CPython's | itself (section 4) |

**Copy in, check, write back.** The container is converted, with those inside it, and a table remembers which object became
which. After a normal return:

1. *Kept?* If CPython still holds the temporary list, later changes would not be seen by both: that raises, and the message
   says how to pass it otherwise.
2. *Changed?* Then it is written back through the table: after `random.shuffle(xs)` the same objects stand in the new order.
3. While the call runs the container is lent: a callback that touches it raises.

A `list[int]` costs 50 to 60 ns an item to copy in, 7 to 9 ns to copy back: 0.06 ms for a thousand, 52 ms for a million.
Numba copies lists in and reflects the changes too, and its documentation says that this does not scale to nested
containers. So the experiment measures nested lists, and the build reports the places that copy (section 7).

Not taken:

- A list that is a proxy: `json.dumps`, `heapq.heappush` and `isinstance(xs, list)` refuse it or answer otherwise.
- A subclass of `list` over our storage: C code reads an empty list, and `v + [4]` gave `[4]`, silently.
- A `list[Any]` that moves to CPython's storage at its first crossing, and is shared from then on. It would save the
  copies, but needs a state in the list's object, and so a second runtime for these programs. Later, if the copies prove
  to matter.

## 4. A class that derives from a CPython class

Forwarding every call and attribute through a proxy would be slow. Instead the class is a real CPython type, as
Cython's `cdef class` and mypyc's native classes are:

- **Its methods are compiled functions** in the type's method table. The library calls an override as it calls any other.
- **Its own fields lie typed in the instance**, behind the base's part. `self.x += self.vx` does not touch CPython. From
  CPython they are read and written through descriptors that convert.
- **The base's methods and attributes** (`self.update()`) go through CPython, at CPython's cost.
- **Within Snakehead** a method is called directly unless a subclass overrides it, as Cython's `cpdef` does.

The size of the base's part need not be known when compiling: CPython 3.12 and later place a type's data behind it
(a negative `basicsize`, `PyObject_GetTypeData`). So a base written in Python serves as well.

| Override, called from the library's side | CPython | Compiled |
|---|---|---|
| empty | 100 to 118 ns | 86 to 99 ns |
| updates three fields a hundred times | 9.5 to 11.2 µs | 0.22 to 0.23 µs |

(A prototype written by hand; the base a small class in Python.)

**To be proven first:**

- PySide6 makes its classes with a metaclass of its own, which may refuse a type made this way. Then the metaclass is
  called as Python calls it, with the compiled functions in the class's dict, and the fields hang on a hidden slot.
- Fields that hold Snakehead objects: they are roots for our collector as long as the instance lives.
- A base that takes over assignment: `torch.nn.Module` has a `__setattr__` that registers parameters and submodules. A
  field of a class under such a base is set and read through CPython, as the base expects, unless the program says that
  it is the class's own.
- `class W(QWidget, Mixin)`: several bases, of which one at most may bring fields of a fixed layout.

## 5. Lifetimes and threads

- **Two collectors.** A handle owns one reference. Our collector never releases it itself, as that may run Python code:
  it queues it, and the bridge releases it the next time it holds the interpreter.
- **Cycles through both** are found by neither and leak: a widget holds a callback that holds the widget's owner. A type
  that we make tells CPython's collector (`tp_traverse`, `tp_clear`) which CPython objects its fields hold, as Cython
  writes for each class; that frees the cycles that pass through such fields alone. The rest is reported in a checking
  build first; a pass that traces both sides comes later, if it is needed.
- **The interpreter lock** is taken at a thread's first crossing and kept until its next safe point or blocking call.
  Other threads of Snakehead run without it. A thread inside CPython counts as stopped, so no collection waits for numpy.
- **The build with the lock is the default**, the free-threaded one a choice where every package has wheels for it.
- **State that exists twice.** A standard module that both sides use as one (`random`, `logging`, `warnings`) is declared as
  CPython's, and the bridge warns of one that was not. CPython's `sys.stdout` and `sys.stderr` write to our streams;
  Ctrl+C reaches a running call; `SystemExit` and `atexit` pass over.

## 6. The mode with rules

cgo lends Go's memory to C under rules, and checks them when asked. A function or a package may be declared so:

| Rule | What falls away |
|---|---|
| what is lent is not kept after the call | the test whether it was kept |
| it is not changed, unless the declaration says so | the test for changes, and the writing back |
| the library does not call back into the program | what a callback needs: lending, roots for its frames |

- **What can be seen when compiling is an error then**, as Cython's `nogil` refuses Python objects.
- **A checking build tests the rest** and names the call that breaks a rule; a release build trusts the declaration.
- **Declarations for common packages** come with Snakehead, so that few write their own.
- The first copy stays where CPython wants a real `list`: its items are objects, ours are numbers. Bulk data goes in
  arrays.

The declarations stand in the project's file, not in the source, which stays plain Python. Their form is open.

## 7. Seeing the border

`snakehead check --bridge` (the name is open) lists each line that crosses to CPython, how (converted, lent, copied, proxied) and why;
a copy of a list in a loop gets a warning. It is `cython -a`'s idea: who sees the crossings can take them out of the inner loop.

## 8. Building and shipping

- **One CPython version per Snakehead release**, 3.14 now, as its shared library beside the program. The project's own
  environment serves in development, a relocatable build in a product.
- **Its price**: about 26 MB before the packages, and about 50 ms, spent at the first import that needs it.
- **Which packages are compiled and which run on CPython** is said in `pyproject.toml`: `compile`, `bridge`, or `auto`, which
  compiles pure Python that the checker accepts. What a bridged package imports is bridged too: one module never
  has two copies.
- **Resolving and installing** are uv's or pip's.
- The licences of CPython, of what its build brings, and of the packages join the program's notices. PySide6 and pygame-ce are under the LGPL, whose terms a product has to meet: to be
  checked before anything is bundled.

## 9. The first experiment

A branch beside the releases, with the four packages of section 1. Each tests something of its own:

| Package | What it tests |
|---|---|
| numpy | buffers without a copy, operators, slices, a long call beside the collector |
| pygame-ce | many small calls a frame, a class under `pygame.sprite.Sprite`, a Surface's pixels as a buffer |
| PySide6 | a metaclass of its own, overrides called from C++, callbacks, cycles, the main thread's event loop |
| PyTorch | a class under `torch.nn.Module`, `with torch.no_grad()`, tensors beside numpy's arrays, a very large package |

Of PyTorch the eager mode is meant. `torch.compile` and `torch.jit.script` read a function's bytecode or source, and a
compiled function has neither. `DataLoader` with worker processes starts Python again and passes it the program's
objects: to be looked at.

In this order:

1. A class derived from `QWidget`, with a typed field and an override, and one derived from `nn.Module`: do both work?
2. Objects, calls, operators, exceptions, on the real runtime: a loop of pygame-ce that draws, against CPython.
3. Lists, dicts and sets copied in, checked and written back; nested ones measured.
4. Buffers both ways, with numpy, a Surface and a tensor; proxies of compiled objects.
5. `tp_traverse` for our types; the report of cycles.

It ends if one of these holds:

- a program without such an import differs by one byte;
- an attribute read or a call costs more than 150 ns;
- among about 30 small programs, run by CPython and compiled, one differs silently;
- a collection waits for a thread inside numpy;
- the classes of PySide6 or PyTorch cannot be derived from.

After it: the mode with rules, the report of section 7, packages and products, pickling.

## 10. Open

1. How a list that a library keeps is passed on purpose: a list made as CPython's from the start is proposed.
2. The form of the declarations of section 6.
3. Whether cycles through both collectors need the pass that traces both sides.

What is not planned: a `Python.h` of our own, wheels loaded without CPython, one collector for both, a list that
only looks like CPython's.
