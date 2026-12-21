# The CPython bridge (planned)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note, not a description of what is built: nothing below is implemented. It plans how a
compiled program uses CPython's ecosystem (NumPy first; SciPy, pandas and Pillow later) by
embedding CPython in the program's process. The owner's decisions of 2026-12-21 are marked
**Decided**; the rest is proposed.

## Decisions

- **CB1. A bridge to an embedded CPython, not a compatible C API** (Decided). Snakehead does not
  implement CPython's C API (no cpyext). NumPy reads the C API's structures directly (`ob_refcnt`,
  `ob_type`, the `tp_*` slots, subclassing), and most of it is Python that uses the whole
  language (metaclasses, `__array_function__`, the import system). Emulating that means
  rebuilding CPython, against Snakehead's own object model (tagged integers, no reference
  counts, a collector that moves objects on microcontrollers). PyPy's cpyext and GraalPy show the
  cost. The real CPython runs the libraries instead, as PyO3, JPype, PythonCall.jl and Pyodide's
  proxies do.
- **CB2. Only the bridge depends on libpython** (Decided). The generated code and the runtime
  stay free of CPython (no `Python.h`, no libpython; SPEC 1). The bridge is an optional library,
  linked only into a program that imports through it, as `snakehead.ffi` is.
- **CB3. Desktop only.** Windows, Linux and macOS. The web, mobile and microcontroller products
  ship no CPython (SPEC 1); there NumPy-like code uses `snakehead.array`, the NumPy-compatible
  subset written in Snakehead, not the bridge.
- **CB4. Two independent collectors.** CPython keeps its reference counts and its cycle
  collector, Snakehead its own. A bridge value holds one strong reference.
- **CB5. Containers cross the boundary explicitly** (Decided, (a)). See "Values across the
  boundary".
- **CB6. When:** Snakehead 0.5 to 0.6 (Decided).

## The same source under CPython

The rule that one `.py` runs under CPython and compiled holds. `import numpy as np` is the real
NumPy under CPython; compiled, it is NumPy through the bridge. Which imports go to the bridge is
declared in `snakehead.build` (a list of module names), and an import of an undeclared module
outside the subset stays an error that names the declaration.

## Bridge values are dynamic values

A CPython object is held as an `Any` whose descriptor is the bridge's. Snakehead 0.2's dynamic
code already dispatches every operation on an `Any` through the runtime's table
(`snakehead::dyn::eval`); the bridge adds one descriptor whose entries call CPython:

| Operation | CPython |
|---|---|
| attribute read, write | `PyObject_GetAttr`, `PyObject_SetAttr` |
| call (positional and keyword) | `PyObject_Call` / vectorcall |
| `+ - * / // % ** @ & \| ^ << >>`, unary | `PyNumber_*` |
| comparisons | `PyObject_RichCompare` |
| indexing, slicing, item store and delete | `PyObject_GetItem`, `PyObject_SetItem`, `PyObject_DelItem` |
| truth, `len`, `str`, `repr`, `hash` | `PyObject_IsTrue`, `PyObject_Size`, `PyObject_Str`, `PyObject_Repr`, `PyObject_Hash` |
| `for`, `iter`, `next` | `PyObject_GetIter`, `PyIter_Next` |

So `a * 2`, `a.shape` and `a[1:]` need no new syntax. Typed code sees a bridge value as `Any`;
typed stubs for NumPy are a later question (Q3). An ndarray stays a CPython object: its data is
never copied implicitly.

## Values across the boundary

**Into CPython.**

| Snakehead value | CPython object | How |
|---|---|---|
| None, bool, float | `None`, `bool`, `float` | converted |
| int (a small word or a big integer) | `int` | converted (`PyLong_FromNativeBytes` for big ones) |
| str, bytes | `str`, `bytes` | converted |
| a tuple or frozenset of such values | `tuple`, `frozenset` | converted, element by element |
| a bridge value | its object | passed as it is |
| list, dict, set, bytearray, any other mutable container | — | **only explicitly** (below) |
| an instance of a compiled class | — | later, as a proxy (phase P7) |

**Mutable containers (CB5).** CPython shares a list it is passed; a copy would hide a change made
on either side, a difference SPEC 8.1 does not allow. So passing one implicitly is a compile
error, with a hint, and the program says which it means:

- `snakehead.cpython.copy(xs)`: compiled, a conversion (element by element, with a memo table that
  keeps shared and cyclic references); under CPython, a copy (`list(xs)`, `dict(xs)`, ...). Both
  copy, so both give the same result.
- `snakehead.cpython.share(xs)`: compiled, a proxy that CPython sees as a sequence or mapping
  over the Snakehead container; under CPython, `xs` itself. Both share.
- A container made right there (a display, a comprehension) that nothing else references is
  converted implicitly: no one can see the copy (`np.array([1, 2, 3])`).
- A CPython container made from the start (`snakehead.cpython.list()`) is a bridge value and is
  shared as one.

These are the three ways pybind11 and nanobind exchange values (type casters, bindings,
wrappers), chosen there per C++ type; here per call, since one list type serves both uses. A
library that tests for an exact `list` (`PyList_Check`) does not accept a proxy; `copy()` is the
way there.

**Out of CPython.** None, bool, int, float, str and bytes are converted; everything else stays a
bridge value. `snakehead.cpython.to_list(v)` and its siblings copy explicitly.

## Exceptions

A failed CPython call leaves CPython's exception set; the bridge takes it
(`PyErr_GetRaisedException`, not the deprecated `PyErr_Fetch`) and makes it Snakehead's pending
exception (SPEC 4.7), so the call is tested as every call is. A built-in exception class maps
to Snakehead's class of the same name, so `except ValueError` catches NumPy's `ValueError`; any
other is a `snakehead.cpython.Error` holding the CPython exception object, its type name and
message. The traceback joins CPython's frames to Snakehead's.

## References and the collectors

- The bridge's handle type owns one strong reference; borrowed references never leave the
  bridge's C code, where new and borrowed references are distinct types.
- **A collected bridge value is not released in the collector.** `Py_DECREF` may run a
  finalizer and so arbitrary Python. The collector puts the reference on the release queue of
  SPEC 5.3 T6 (lock-free, many producers), and the bridge drains it the next time it holds the
  interpreter: at its next call, or at an idle point.
- CPython is initialised once and finalised once, after every bridge value is released; no
  reference is released after finalisation.

## Threads and the interpreter lock

- Each bridge call takes CPython's thread state and lock for the calling thread
  (`PyGILState_Ensure` or a thread state kept per Snakehead thread) and gives them back.
  Snakehead's threads keep running without a lock elsewhere (SPEC 5.3 T1).
- **A thread inside a bridge call counts as stopped** for Snakehead's collector, its roots in its
  shadow stack, as a thread waiting at a synchronisation point does (SPEC 5.3 T3 already makes
  every call into Python one). A long NumPy computation therefore does not hold up a collection
  that stops every thread at its safe points (Snakehead 0.3).
- A CPython callback into Snakehead (a proxy's method, a key function) re-enters through the same
  host entry as any other; its rules come with phase P7.
- Free-threaded CPython 3.14 (no interpreter lock) is Q2.

## How it is built

- In C, as the runtime's core (C11, no C++ standard library), so that backends other than C++
  can use it.
- Against CPython's limited API (`Py_LIMITED_API`) where it can, so that one build serves several
  CPython versions; where NumPy's buffers need more, the full API of one version.
- Which CPython, and which `site-packages` (a virtual environment), is configured at start-up
  (`PyConfig`), from the build or the environment.

## Phases

| Phase | Work | Done when |
|---|---|---|
| P1 | Embedding: link, `PyConfig`, start-up and shutdown, thread state and lock | CPython runs in the process |
| P2 | The handle and the descriptor; the release queue; the collector's stopped state | a CPython object is held safely |
| P3 | Imports declared in `snakehead.build`; the operations of the table above; exceptions | a CPython module is used from Snakehead |
| P4 | Conversions both ways; `copy()` with the memo table; the compile error and its hint; implicit conversion of fresh displays | values and containers cross as CB5 says |
| P5 | NumPy: `import numpy`, arrays, operators, indexing and slicing, functions | NumPy is usable |
| P6 | The buffer protocol: an ndarray's data seen by `snakehead.array`, and the reverse, with the owner kept alive | large arrays cross without a copy |
| P7 | Proxies: `share()` (sequence, mapping, iterator) first, then compiled classes seen from CPython (number protocol, attributes), with the collector's and CPython's cycles across them | CPython uses Snakehead objects |

P7 shares its ground with two other plans that expose compiled code to CPython: the module record
of compiled modules (a signature as data and a thunk per function) and the registration output
for hosts (each class's parent, descriptor, overrides and properties). It is built on those, not
beside them.

## Not done

- CPython's C API on Snakehead's objects (CB1).
- One collector for both runtimes.
- An ndarray written in Snakehead (that is `snakehead.array`, without the bridge).
- CPython's bytecode run by Snakehead's VM.
- Subinterpreters.

## Questions

- **Q1.** Where the declaration of bridged modules lives: `snakehead.build` alone, or also a
  marker in the source (`# snakehead: cpython numpy`).
- **Q2.** Free-threaded CPython 3.14: supported, and whether bridge calls then skip the lock.
- **Q3.** Typed stubs for NumPy (its own `.pyi` files are large and generic), or `Any` for good.
- **Q4.** How `share()` keeps CPython's semantics where a library mutates a shared list while
  Snakehead iterates it (CPython raises nothing for a list; Snakehead's checks are best effort).
