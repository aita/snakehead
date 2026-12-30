# C++ libraries bound with nanobind or pybind11, without CPython

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: planned; nothing is built** (checked 2026-12-25). What is marked **Decided** is so; the rest is proposed.

Many C++ libraries are given to Python by nanobind or pybind11. Such a binding is C++ that names functions and
classes; only the inside of the binding library talks to CPython. With another inside, the same binding, compiled again,
gives the library to Snakehead directly.

## 1. Decisions

- **Headers of our own with nanobind's and pybind11's interface**, over Snakehead's runtime (Decided). They take the place
  of the originals when a library is built for Snakehead. Under CPython the same source is built with the original.
- **No CPython** (Decided). So it serves the web, phones and consoles too, and costs no crossing into another runtime.
- **What a binding does with untyped objects** (`obj.attr("x")()`, `*args`, `**kwargs`) goes through the runtime's dynamic
  dispatch, as an `Any` does; the VM is not needed for it (Decided).
- **nanobind first**, as its interface is smaller, then pybind11 (proposed).

## 2. Beside the linked CPython

[cpython-bridge.md](cpython-bridge.md) links a real CPython. Both are wanted, for different libraries:

| | This | The linked CPython |
|---|---|---|
| Which libraries | bound with nanobind or pybind11, source at hand | any |
| What is needed | compile the library again | its wheel |
| Where | everywhere Snakehead compiles for | desktop |
| A call | near a C++ call: the types are known when compiling | about 70 ns, and conversions |
| Lists | a list becomes a `std::vector` by a copy, as in the originals | copied in and written back |
| Classes | the library's object behind a small object of ours; one collector | an object of CPython; two collectors |

**It does not replace the bridge.** numpy and pygame-ce use the C API or Cython, PySide6 a generator of its own, and PyTorch
binds its tensors by hand over the C API, with pybind11 for other parts only. (From memory; to be checked in their sources.)

A library is on one side or the other within a program: an object made here is not one that a bridged package's
own pybind11 knows.

## 3. How the compiler sees a library

A binding's types stand in C++ templates, which the compiler does not read. So:

1. The module's registration code is compiled and run once while building. It lists what it was given: names, signatures,
   defaults, classes and their bases, docstrings. (nanobind's own stub generator imports the module likewise.)
2. That becomes a stub, as a host's is ([docs/hosts.md](../hosts.md)). The checker and mypy read it.
3. A call in the program goes to the bound function through a typed entry that the registration instantiated, without
   building argument tuples. What the stub gives as `object`, and overloads that the types do not decide, go through the
   dynamic entry.

When compiling for another system, step 1 runs on the building machine, so the binding must compile there too.

## 4. What maps to what

| In the binding | In Snakehead |
|---|---|
| `NB_MODULE`, `PYBIND11_MODULE`, `def`, `def_submodule`, `attr` | a module, its functions, submodules, constants |
| `class_<T, Base>`, `init<...>`, `def_rw`, `def_prop_rw`, `def_static`, `enum_` | a class, its constructor, properties, static methods; an Enum |
| `"name"_a = 1`, `kw_only()`, overloads | the parameters' names, defaults and kinds; overloads tried in order, as the originals do |
| numbers, `bool`, `std::string`, `std::vector`, `std::map`, `std::optional`, `std::tuple` | converted at the call, as in the originals |
| `bind_vector`, `bind_map` | a class that shares the C++ container, no copy |
| `std::function` | a callable, both ways; what it holds is a root while the C++ side has it |
| `object`, `list`, `dict`, `handle` | an `Any`; an owned one is a root of the collector, where the originals count references |
| `std::unique_ptr`, `std::shared_ptr`, `rv_policy`, `keep_alive` | who frees the C++ object, and what is kept alive with it; it is freed when our object is collected |
| a trampoline (`NB_TRAMPOLINE`) | a class of the program overrides a virtual method of the library |
| C++ exceptions, `register_exception_translator` | the exceptions that the originals map them to |
| `ndarray`, `array_t` | a view of `snakehead.array` or another buffer, by its shape and strides |
| `gil_scoped_release` | the thread counts as stopped for the collector until the end of the scope |
| `gil_scoped_acquire` | the end of that; no lock is taken, as there is none |

**Differences that remain**, to be written in the documentation:

- An object is freed when it is collected, not when its last reference goes. A library whose destructor closes a file or a
  window needs its `close()` called, or a `with`.
- Snakehead's threads run at once. A library that relies on the interpreter lock to guard its state needs a lock of its
  own: a module not marked as safe without it (`nb::lock_self`, `py::mod_gil_not_used` and the like) is called under one lock.

**Refused, with a message when compiling**: a binding that calls the C API itself (`PyList_New`, `PyErr_SetString`,
`Py_INCREF`, `handle.ptr()`). There is no `Python.h`. If a few calls turn up in many bindings, those few may be offered by name.

## 5. Order

1. **A first slice, nanobind**: functions and classes with typed parameters, properties, enums, overloads, exceptions; the
   stub from the registration; one module that runs under both, by the same test program.
2. A real library: its binding is built unchanged, and what stops it is counted. This decides whether to go on.
3. `object` and its kin, callbacks, trampolines, `ndarray`.
4. pybind11's spelling over the same inside.

**It is worth keeping if** a binding of a real library compiles with no change but the build's, and a bound call from
typed code costs no more than a host function's with the same conversions.

It does not wait for the bridge, nor the bridge for it. When it is done is open; 0.4 does not have it.

## 6. Open

1. The real library of step 2.
2. How it is named in the project file, and how a library's own build (usually CMake) finds our headers in the originals' place.
3. Whether PyO3 (Rust) ever follows: its macros write C API calls themselves. Not planned.
4. If code of the originals is taken, for conversions say, their licences (BSD) join the notices.
