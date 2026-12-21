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

**Mutable containers (CB5).** CPython shares a list it is passed; a copy that either side could
see would be a difference SPEC 8.1 does not allow.

- **Explicit forms** (Decided, (a)):
  - `snakehead.cpython.copy(xs)`: compiled, a conversion; under CPython, a copy (`list(xs)`,
    `dict(xs)`, ...). Both copy.
  - `snakehead.cpython.share(xs)`: compiled, a proxy that CPython sees as a sequence or mapping
    over the Snakehead container; under CPython, `xs` itself. Both share.
  - A container made from the start as a CPython one (`snakehead.cpython.list()`) is a bridge
    value and is shared as one.
  - These are pybind11's and nanobind's three ways (type casters, bindings, wrappers), chosen
    there per C++ type and here per call, since one list type serves both uses.
- **Otherwise: copy in, check, write back** (Decided, 2026-12-21, for every API, not only
  NumPy's).
  1. **Copy in.** The container is converted, nested containers too, with a memo table both
     ways (Snakehead value to CPython object and back).
  2. **Check, after a normal return.** Each temporary container the call was given:
     - **Retained?** A reference count above the bridge's own one means CPython kept it. That
       cannot be made CPython's, so it raises (`"numpy.array kept a list passed by copy; use
       snakehead.cpython.share()"`). `np.array([a, b], dtype=object)` is such a call. Not
       checked after an exception, whose traceback may hold the container.
     - **Changed?** Only to skip the write-back: correctness needs the retention check alone, and
       writing back an unchanged container gives the same result. No Python code runs (no
       `__eq__`):
       - a dict by a dict watcher (`PyDict_AddWatcher`, 3.12), in O(1). CPython offers watchers
         for dicts only; none for lists, sets or bytearrays.
       - a list by its length and one `memcmp` of its item array against the pointers it was
         given. Reading `ob_item` is outside the limited API, so this is in the per-version build;
         the limited-API build compares with `PyList_GetItem`.
       - a set by its size and its items' pointers as a set; a bytearray by `memcmp`.
       - The items given are held by a strong reference for the call, so a freed item's address
         cannot come back as a new object and look unchanged.
       - Rejected: a list subclass that intercepts mutation (`type(xs) is list` fails, and
         `PyList_SetItem` bypasses it); write-protected pages; a proxy by default; moving the
         container to CPython's side.
  3. **Write back.** A container that was changed but not retained is written back. Elements
     are mapped back through the memo, so `random.shuffle(xs)` leaves the same Snakehead objects
     in the new order; only objects CPython made are converted. An element the container's type
     cannot hold raises `TypeError`, as dynamic code's boundary does (SPEC 8.1's "compiled
     raises where CPython succeeds").
  4. **Lent while the call runs.** The Snakehead container is marked lent; a callback into
     Snakehead that touches it raises, as CPython's `list.sort` raises `ValueError("list
     modified during sort")`. Another Snakehead thread sees the change at once when the call
     returns, one of the orders free-threaded CPython may give (SPEC 5.3 T7).

  Unseen by either side, the copy gives CPython's result: reading calls (`np.array(xs)`,
  `pd.DataFrame(rows)`, `json.dumps(d)`) pass the check; mutating ones (`random.shuffle(xs)`,
  `heapq.heappush(h, x)`, `bisect.insort(xs, x)`) are written back; retaining ones raise.
- **Declarations** speed this up and move errors earlier.
  - A parameter declared `consumes` (read, not kept) skips the check.
  - One declared `retains` asks for `share()` at compile time.
  - The bridge ships NumPy's: its `array_like` parameters consume, with a list of exceptions.
  - A program adds others in `snakehead.build`.
- The check costs what the copy costs, O(elements): at worst twice a plain copy.

**Out of CPython.** None, bool, int, float, str and bytes are converted; everything else stays a
bridge value. `snakehead.cpython.to_list(v)` and its siblings copy explicitly.

## Side effects outside the arguments

The two runtimes each keep state CPython keeps once.

- **Modules with state** (Decided, (a)): one module, one implementation, as the VM-modules note
  has it.
  - A standard module that both the program and a bridged library use as one state (`random`'s
    generator, `logging`'s configuration, `warnings`' filters) is declared in `snakehead.build`.
  - The program's own import of it then goes to CPython's module too.
  - After each bridged import, the bridge looks for such modules in CPython's `sys.modules`
    that Snakehead also provides and that were not declared, and warns.
- **Standard output and error.** CPython's `sys.stdout` and `sys.stderr` are replaced by bridge
  files that write to Snakehead's streams, so `print` on either side keeps CPython's order.
- **Ctrl+C.** CPython installs no signal handler (`PyConfig`). Snakehead receives SIGINT (SPEC
  4.6); during a bridge call it calls `PyErr_SetInterrupt`, and the `KeyboardInterrupt` comes back
  as any exception does.
- **`sys.argv`**, the environment and the working directory are the process's; `sys.argv` is set
  from Snakehead's at start-up.
- **`SystemExit`** from CPython becomes Snakehead's. CPython's `atexit` functions run from
  `Py_Finalize` at a fixed point of Snakehead's exit.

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
- Which CPython, and which `site-packages`, is configured at start-up ("Packages" below says which)
  (`PyConfig`), from the build or the environment.

## Packages: compile or bridge (owner, 2026-12-21)

A third-party package is either **compiled** by Snakehead with the program or **bridged**, run by
CPython. The choice is made per package when it is installed.

| | compile | bridge |
|---|---|---|
| What | the package's `.py` compiled with the program: typed where it ships `py.typed`, otherwise the whole package as dynamic code | run by the embedded CPython |
| Which packages | pure Python that the checker accepts | any; the only way for C extensions (NumPy) |
| Where it runs | everywhere: desktop, web, mobile, microcontrollers | desktop only (CB3) |

**Modes** (Decided). `compile`, `bridge` or `auto`, written in `pyproject.toml`:

```toml
[tool.snakehead.dependencies]
numpy = "bridge"
attrs = "compile"
```

A package with no mode is **`auto`**. It is compiled when it is pure Python and the checker
accepts it, and bridged otherwise. The mode chosen and the reason are printed and kept in the
lock file.

**Dependencies of a bridged package are bridged** (Decided, for now).
- CPython imports them, so compiling them too would give one module two implementations.
- The resolver takes this closure itself ("requests is bridged, so urllib3, idna, certifi and
  charset_normalizer are too").
- A dependency marked `compile` that a bridged package needs is an error at install and at
  build. It names the chain and asks for `bridge`, or for `export` once it exists.
- **`export` (later, after P7):** a compiled module that CPython imports too, through the module
  record of compiled modules. One implementation serves both, and subclassing from CPython is
  opted into per class.
- Two copies of one module, one compiled and one bridged, are never made: class identity and
  module state would split (`except urllib3.exceptions.HTTPError` would miss CPython's).

**A bridged import in compiled code.**
- A name in the bridged closure is resolved before the search path (the program's directory,
  `paths=`, `stdlib/`).
- `import urllib3` runs `PyImport_ImportModule` at that statement and binds a bridge value.
  Submodules and `from ... import` work through attributes.
- To use it fully, phase P3 adds:
  - `except C:` with a bridged class, matched by `PyErr_GivenExceptionMatches`;
  - `isinstance` with one, by `PyObject_IsInstance`;
  - a bridged class in an annotation: checked from the package's annotations or stubs (Q3),
    held as a bridge value, and tested by `PyObject_IsInstance` where it enters a typed place.
- A compiled class deriving from a bridged one is a compile error that suggests moving the
  class to bridged code.

**`snakehead pip`** (Decided), as `uv pip` is to uv:
- **pip's commands:** `snakehead pip install X [--compile | --bridge | --auto]`, `install -r`,
  `uninstall`, `list`, `show`, `freeze`.
- **Project commands:** `snakehead add`, `remove`, `lock`, `sync`, which keep
  `pyproject.toml`'s modes and the lock file.
- **At install it:**
  - finds or makes the project's `.venv`, with CPython 3.14, fetched as `uv python install`
    does. The same CPython serves CPython runs, the test oracle and the bridge;
  - records the mode and resolves the bridged closure, reporting it;
  - runs the checker on the package for `auto`, and says why one is bridged (a C extension, a
    feature dynamic code lacks);
  - warns when a target of the project (web, mobile) cannot carry a bridged package;
  - may compile compiled packages ahead into the build cache, keyed by version and toolchain,
    in the form of Snakehead 0.3's shared packages.
- **Resolution, download and installation are uv's, or pip's where uv is missing** (Decided, (a)).
  Snakehead has no resolver of its own.

**One venv holds every package**, in both modes, since CPython runs all of them in
development.
- A compiled package's input is the `.py` the venv installed (its `RECORD`), so CPython and the
  compiler read the same files.
- A plain `pip install` into the venv works too; the build then reads the installed
  distributions (`importlib.metadata`) and settles their modes.

**Products.**
- Desktop: the relocatable CPython of the same version (python-build-standalone, or Windows'
  embeddable package) and the bridged packages at their locked versions are bundled. CPython
  starts isolated (no user site, `PYTHONPATH` ignored). Their licences join the product's
  third-party notices. Another OS's wheels come from `pip download --platform`.
- Web, mobile and microcontrollers: every package must be compiled, or the build fails naming
  the bridged ones and why.
- `pip install` while a product runs is not offered; a development REPL may run pip as a
  subprocess.

## Phases

| Phase | Work | Done when |
|---|---|---|
| P1 | Embedding: link, `PyConfig`, start-up and shutdown, thread state and lock | CPython runs in the process |
| P2 | The handle and the descriptor; the release queue; the collector's stopped state | a CPython object is held safely |
| P3 | Bridged imports (the closure before the search path); the operations of the table above; exceptions; `except`, `isinstance` and annotations with bridged classes | a CPython module is used from Snakehead |
| P4 | Conversions both ways with the memo table; `copy()`; copy in, check and write back; declarations (NumPy's shipped); the shared-module declaration and check; stdout, stderr and Ctrl+C | values and containers cross as CB5 says |
| P4b | `snakehead pip` and the project commands over uv or pip; modes and `auto`'s check; the lock file; bundling for desktop products | packages are installed and shipped in both modes |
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

## Questions (decided 2026-12-21)

- ~~**Q1.** Where bridged modules are declared~~ **Decided:**
  - In `pyproject.toml`'s `[tool.snakehead.dependencies]` and the lock file that resolves it
    (`auto`'s choices and the bridged closure included). `snakehead.build` reads them.
  - The standard modules shared with CPython are declared there too:
    `[tool.snakehead] cpython-shared = ["random"]`.
  - No marker in the source: which modules are bridged depends on the environment, not the file,
    and two places deciding one file's meaning could disagree.
- ~~**Q2.** Free-threaded CPython~~ **Decided: both builds; the one with the interpreter lock by
  default, the free-threaded one by choice.**
  - With the lock, bridge calls from Snakehead's lock-free threads queue on it; NumPy releases
    it in long computations.
  - The free-threaded build needs `cp314t` wheels of every bridged package. `snakehead pip`
    checks that before the build may be chosen.
  - It also needs a per-version build: the limited API does not cover free-threaded CPython in
    3.14.
  - The checks hold in both: `Py_REFCNT` (local plus shared counts) and dict watchers. The
    bridge uses `Py_BEGIN_CRITICAL_SECTION` inside.
  - Checked again against the CPython of the time when the bridge is built.
- ~~**Q3.** Typed stubs for NumPy~~ **Decided: `Any` in Snakehead's checker; static types are
  mypy's.**
  - The same `.py` is checked by mypy under CPython with NumPy's own stubs (generics,
    overloads, protocols), which Snakehead's checker does not redo.
  - Snakehead reads only class names from stubs, for `except`, `isinstance` and annotations,
    which are tested at run time by `PyObject_IsInstance` (P3).
  - `snakehead.narrow(T, x)` turns a bridge value into a typed one.
- ~~**Q4.** A shared container changed from CPython~~ **Decided: CPython is one more thread.**
  This is a question of memory safety too: a compiled loop may be reading a container's buffer
  that a CPython append reallocates.
  - `share()` promotes the container, as SPEC 5.3 T7 promotes a store into shared state.
  - Every proxy operation calls Snakehead's own container operation under T7's lock. There is no
    second implementation.
  - Iteration while it changes therefore behaves as Snakehead's does, which is CPython's: a list
    reads on by index, and a dict that changes size raises `RuntimeError`.
  - The analyses treat a bridge call as one that may change any shared object (SPEC 5.3 T3
    already makes it a synchronisation point). Facts about shared containers (hoisted
    invariants, removed bounds checks) do not cross it.
