# Loading libraries while a program runs

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided, for 0.4** (checked 2026-12-25). A is built ([docs/hosts.md](../hosts.md), "snakehead.ffi"), and B, for programs that
run on the register VM ([docs/usage.md](../usage.md), "Modules loaded while a program runs"); section 9 says what building them settled. C is not.

What a program may load after it has started, how it says so in Python, and what is checked: a C library
chosen at run time, a module as bytecode, and a compiled module in a development build.

## 1. Four things are called loading

| | What is loaded | By whom | Where it works |
|---|---|---|---|
| A | a C library, its functions known from a cdef | any program | Windows, Linux, macOS, Android |
| B | a Python module as VM bytecode (an image) | a program with the VM linked in | everywhere, the web and iOS included |
| C | a module Snakehead compiled, while it is being developed | a development build | Windows, Linux |
| D | a module Snakehead compiled, shipped apart from the program | nobody now | see section 5 |

Each has its own mechanism because each has a different thing in common with the program: A shares the
C ABI, B the VM's instruction set, C the whole C++ of the runtime.

**Extensions are B.** Mods, user scripts and plug-ins that ship after the program are
bytecode. It is the one form that needs no compiler, no matching toolchain and no permission to make
pages executable, and that a host can limit (section 6).

## 2. A: a C library chosen at run time

Today every library of `snakehead.ffi` is opened before `main` from the project file's entry, and one
that is missing ends the program. That is right for a library the program cannot do without. It cannot
express an optional library, a path the user gives, or one library picked among several.

cffi has the form for it, its out-of-line ABI mode, and the same files run under CPython:

```python
# tiny_build.py
ffibuilder.cdef("int tiny_add(int a, int b);")
ffibuilder.set_source("_tiny", None)          # None: no C source, so no library named either
```

```python
from _tiny import ffi

try:
    lib = ffi.dlopen(path)                    # None: what the process already holds
except OSError:
    lib = None
if lib is not None:
    print(lib.tiny_add(1, 2))
    ffi.dlclose(lib)
```

- **Static types are kept.** The cdef is read when the program is compiled, so `lib.tiny_add` is
  checked as today; only the address comes later. `ffi.dlopen` gives a value of a type of its own per
  generated module, an object of the heap holding the handle and a slot per function. It can be
  stored, passed and be `None`.
- **A function is looked up at its first use**, as cffi does: a missing one raises
  cffi's `ffi.error` there (`symbol 'f' not found in library ...`), not at `dlopen`.
- **What is lost** is the check against the header: with no C source there is no C translation unit, so
  a wrong cdef is not found. `...` in a struct or a constant, which leaves something to the header, is
  an error in this mode.
- **Closing.** `ffi.dlclose` closes; a call afterwards raises `ffi.error`. A `lib` that is only dropped leaves the library open
  until the process ends, where cffi closes it when the object is collected: a finalizer that closed it could run while a callback or a pointer
  into the library is still alive. A function taken from the library (`f = lib.f`) tests the closed
  mark too.
- **Search.** A path with a separator is opened as it is; a bare name goes to the system's loader, on
  Windows only in the safe directories, as now.
- The web and iOS have no such call: `dlopen` raises `OSError` there, so the optional-library pattern
  above still runs.

## 3. B: a module as bytecode

The VM already loads images one after another, each linked to what the earlier ones defined (its REPL
works so). What is missing is a way to ask for it, and the checks.

**In Python**, nothing new: a directory on `sys.path` and `importlib.import_module(name)`. Under CPython
it finds `name.py`; under Snakehead `name.shbc`, made by `snakehead vm` from that file. The value is a
module of dynamic type, so its attributes are `Any`.

```python
sys.path.insert(0, "plugins")
for name in names:
    importlib.import_module(name).register(app)
```

- **`sys.path` starts empty**, where CPython's holds the script's directory and `PYTHONPATH`: nothing is
  loaded from a directory that the program has not named. A listed difference.
- **Order**: `sys.modules`, then the modules linked into the program (compiled, then frozen bytecode),
  then `sys.path`. A module the program holds can therefore not be replaced by a file.
- **What an image is checked for** before anything of it runs: the instruction set's version, a hash of
  the runtime's layouts, a hash of the interface of each compiled module it imports, and the
  bytecode itself. Registers, jump targets and constant indexes in range are not enough: the registers
  are typed and hold no tag ([microcontroller.md](microcontroller.md)), so a number read as a reference
  would be followed. The verifier therefore checks the types of every instruction's operands, every
  field's offset and every class's layout. A failure is an
  `ImportError` that names the difference. Today's VM checks at load the image's version, the ranges of its
  tables, that each instruction is a known one and whole, and the kind of value that some instructions write to a register
  (`verify_registers`), but no jump target and no operand's type; an image from outside the
  program must be verified, once, at load.
- **What a plug-in may import** from compiled code is what the program exports,
  by module (the reflection configuration).
- **Unloading**: none. An image's code is data of the heap: when neither `sys.modules` nor any object
  of its classes refers to it, it is collected. Images read in place from flash stay.
- **With threads** (0.3): one import at a time under the module's lock, as CPython; the image is
  published to other threads only after it is linked.
- **With the JIT**: nothing. Code is compiled from the loaded image, where the system allows it.

## 4. C: a compiled module in a development build

Decided: the executable keeps the runtime, the edited modules are shared libraries built by the same
toolchain, checked by a key. And:

- **The thunk takes the context**: `Any (*)(Context*, const Any* args, std::size_t n)`. The VM has the context in hand, and a
  module's code entered this way needs no thread-local read to find it. (Functions called directly
  in C++ still read it, by the decided way.)
- **The runtime stays in the executable**, not in a third library. Once the core is separate with a C
  ABI, a shared `snakehead_core` becomes possible; it would make every allocation's slow path and every
  container call an indirect one in all programs, to serve development builds only.

## 5. D: what the new core changes for shipped native modules

Decided: none are built; one built later takes the executable's toolchain. The
reason: the module and the runtime meet in C++. When the core is mini-C++ with a C ABI and can be
translated to C, a module generated **as C** meets it in C: the object header, the context's first
fields, and a versioned table of the core's functions. Then any C compiler would do.

It would still freeze those layouts for good, and generic containers would cross only by their
representation. So the decision stands; the condition for reopening it is a program that needs native
speed in a part shipped separately, after the translation to C exists. Until then, keep the way open at
no cost: **the core's functions take the context as a parameter and never call back through C++**.

## 6. Limits a host can set

- A build option, `loading=`, names what the program may load: `"c"`, `"image"`, both, or nothing.
  The default is what its source uses: a program without `ffi.dlopen` and without a computed import has no loader
  in it.
- An image runs with the VM's limits (recursion, and later instructions and memory), and a host may refuse
  modules by name before they are found. `snakehead.ffi` is refused in images unless the host
  allows it: a plug-in that can open a C library is not limited by anything else.
- This is **not a sandbox**: a plug-in still reaches files and the modules the program exports. Verifying
  it keeps memory safe; it does not make its author trusted.

## 7. Order

1. **A**: small, and independent of the VM.
2. **B**: the verifier and the hashes first, then `import_module`. Useful for a host's scripts at once.
3. **C** (threads change the per-thread state).
4. **D**: not planned.

A, B and C come in 0.4 (decided, 2026-12-24), together with tests that run on the VM and call the
program's release build ([SPEC.md](../../SPEC.md), section 10): the record of what the VM may call is the same as C's.

## 8. Decided

1. A C library at run time is spelled as cffi's `set_source(name, None)` and `ffi.dlopen` (0.4).
2. Dropping a `lib` without `dlclose` leaves the library open: a listed difference from cffi (checked
   with cffi 2.1.1).
3. A plug-in is found by `sys.path`, which starts empty, and `importlib.import_module`.
4. An image from outside the program is always verified, the types of its instructions included; there
   is no option to skip it. The verifier comes before `import_module`.
5. `snakehead.ffi` is refused in loaded images unless the host allows it.

## 9. What building it settled

**A**, as built. What the text above left open, or says otherwise (**[Proposed]**, each the smallest safe reading):

1. **The web and boards refuse `ffi.dlopen` when compiling**, with an error that says so, where section 2 has
   an `OSError` when the program runs. A program for both writes its optional library in a module that
   the web build does not import.
2. **A library's hint** is `Annotated[Any, ffi.dlopen]`: cffi has no public name for its type, and this one can be evaluated
   by CPython and means nothing to a type checker, as `Annotated[ffi.CData, ...]`. Section 2's example needs it: a
   variable that is first a library and then `None` is an error without a hint, as any object's, so the pattern is a function that returns
   `Annotated[Any, ffi.dlopen] | None`.
3. **`lib.NAME` is a pointer cdata**, as in cffi, made at the first read and kept by the library, so
   `lib.f is lib.f`. One wrapper serves all functions of one C type. That makes any
   pointer of such a type callable; others stay an error.
4. **`ffi.dlopen` takes no flags yet.** Without them cffi passes `RTLD_NOW` alone, and so does this.
5. **`ffi.error` is read in an `except` clause alone**; raising it, or `isinstance` with it, is an error.
6. The effects take what a lookup raises for an `Exception`, not for an `ffi.error`: a
   function that catches `ffi.error` around one is not proven `@noraise`.

**B**, as built (**[Proposed]** too):

1. **Only a program that runs on the VM loads modules** (`--kind=bytecode`, `--kind=bundle`, `snakehead vm --run`): a program compiled
   to C++ has no VM in it, and the two keep objects differently. There `importlib.import_module` and `sys.path` are errors when
   compiling. Section 1's "with the VM linked in" waits for one that shares the runtime's objects. The VM that loads is built with
   `runtime/vm/build.py --loading`, for a program that imports `importlib.import_module` and no other: others' VMs have neither the
   import nor the check in them. That is the build option of section 6 so far; `loading=` and a host's list of refused modules are not built.
2. **A loaded module is dynamic code compiled alone** (`snakehead vm --module`; `Syntax.Loaded`): its hints are taken off, as
   the program's types are not known there, and CPython reads none at a call. Its imports of anything but itself and a few standard modules run
   when it does, by name, in section 3's order. So there is **no hash of an interface**: what it finds of the program is looked up by name, and
   converted at the call.
3. **Standard modules in it are its own copies**, compiled into the image: those whose code the check follows, 18 of them. The
   others are an error of `vm --module`. Files, sockets and processes are therefore the program's to give.
4. **What the program exports** is what `build(register=[...])` names. The image says which modules the program has, so an import of
   another is an `ImportError` with that reason, and not a search on `sys.path`.
5. **The hash of the layouts** is one of the instructions' names, beside the image's version: an image holds no offset
   and no layout of the runtime's, which the VM works out from the fields' types when it links.
6. **The check** (`runtime/vm/verify.cpp`) reads the bytes itself, before the loader, and runs each function over abstract values, a state of
   its registers where jumps and handlers go. It accepts what it has a rule for, and names the rest: a native without a signature in its table, a
   protocol, an enum of typed code. Registers hold no type but a variable's, so `vm --module` writes some more into the
   code: the type of a new list or dict (in a `NOP` after it), and a test for `None` where a field or a variable is read
   that the module sets later. It refuses what takes too long to check (4 million register states, 400 million steps).
7. **Names cannot meet**: all an image defines begins with its module's name, so a loaded module never replaces a function
   of the program's or of another's.
8. **A module that raises while it is imported** is forgotten, as in CPython, and its code runs again at the next import; the image stays loaded.
   No image is unloaded: the VM's tables of functions and classes only grow, where section 3 has an image collected.
9. **The module's object** is an `Any` whose type is `module`. Its variables can be set from outside; its functions
   and classes cannot, as its own code calls them directly. There is no `sys.modules`.
10. **A name read before the module that is running has bound it** is an `AttributeError`, as in CPython, by the line that binds it: an import
    cycle between two loaded modules behaves the same.
