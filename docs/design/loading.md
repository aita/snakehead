# Loading libraries while a program runs

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided, A and B for 0.4, C for 0.5** (2026-12-26). A is built ([docs/ffi.md](../ffi.md)), and B, for programs that
run on the register VM and for those compiled to C++, which hold it ([vm-in-programs.md](vm-in-programs.md)) ([docs/usage.md](../usage.md), "Modules loaded while a program runs"); section 9 says what building them settled, and section 11 how a loaded class derives from the program's. C is built for Linux, and with it the form of D that the owner has approved (section 4).

What a program may load after it has started, how it says so in Python, and what is checked: a C library
chosen at run time, a module as bytecode, and a compiled module in a development build.

## 1. Four things are called loading

| | What is loaded | By whom | Where it works |
|---|---|---|---|
| A | a C library, its functions known from a cdef | any program | Windows, Linux, macOS, Android |
| B | a Python module as VM bytecode (an image) | a program with the VM linked in | everywhere, the web and iOS included |
| C | a module Snakehead compiled, while it is being developed | a program that loads modules, on the VM or compiled in any profile | Linux; Windows not yet |
| D | a module Snakehead compiled, shipped apart from the program | the same, where both are made by one version and one toolchain | as C; see section 5 |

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
it finds `name.py`; under Snakehead `name.shbc`, made by `snakehead build --lib --vm` from that file. The value is a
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

**Built for 0.5, on Linux** (2026-12-31). Decided: the executable keeps the runtime, the modules are shared libraries built by the same
toolchain, checked by a key. What the building settled is **[Proposed]**:

```bash
snakehead build app.py                  # snakehead.toml: modules = ["api"] in [exports]
snakehead build --lib plugins/greet.py  # plugins/libgreet.so, with the program's options
```

The names are the owner's (2026-12-31; `docs/design/libraries.md`): `--lib` and the system's own name for the file. A program that loads modules
takes compiled ones without a word in its project file (the owner, 2026-12-31). **Nothing can check what such a module does**, as an image is checked: `native = false` in `[load]` refuses them, for a program that loads what others
wrote. `native = true` in `[load]` makes a build where they are not supported an error, which else loads bytecode alone; and `run` of a release then builds a VM that takes them, in the user's cache, as `bin/shvm` does not.

1. **It is the same module as B's.** What `build --lib --vm` makes an image of, dynamic code compiled alone (`Syntax.Loaded`), goes to the C++ back end. So it finds the
   program by name, takes and gives the same values, and may be loaded as `greet.shbc` or as `libgreet.so`; a directory that has both gives the library. (`greet.so` would be CPython's
   own module, which it takes before `greet.py`. `libgreet.so` is that for a module `libgreet`: `build --lib` makes none beside a `libgreet.py`, and none over a library that is not Snakehead's.
   It is opened by its whole path, as the system may have a library of the name.)
2. **How it hands itself over**: as the program's own modules are handed to those that it loads. The library has the module of `Driver.Exports` in it, whose call of
   `importlib._provide` gives the names and a function for their values. The VM's side needed nothing new for that, so there is no second record of what a
   module exports, and no thunk of its own: a call of `greet.register` is one of a function value of compiled dynamic code.
3. **What the two share.** The library has nothing of the runtime's sources. It is linked with its symbols open, and the program with `-rdynamic`, so that they are the program's: functions, descriptors,
   and the state of a thread (`context`, the heap, the flag of the safe points), which generated code reads as a thread-local of the executable, without a call (`SNAKEHEAD_NATIVE_MODULE`,
   `-ftls-model=initial-exec`). Inline functions and templates of the runtime's headers are weak in both: the first one loaded serves all, so a type of the runtime's has one address, which is what says a type.
   The names of generated code (`snk::...`, and the runtime's templates over its types) are local to the library, by its version script: it may have its own copy of `functools`,
   compiled for other uses than the program's.
4. **The key** (`Driver.Loadable.key`) is a text in both, a line for each thing that the two have to agree on: the module's name, this Snakehead's version and executable, the C++ compiler and its version, `int`,
   the collector, threads, the options that the project and `SNAKEHEAD_CLANG_FLAGS` add, and the contents of the runtime. **The profile is no such thing** (measured with clang's record layouts: the same in dev, release and the VM, but for two
   fields that the VM's `Context` has at its end), so one library serves all three. A library with debug checks needs a program with them. The instruction sets that the compiler was let use (`cpu`) are lines too, each asked of the processor.
   The library's text is read in the file **before** `dlopen`, which would run its constructors, and so are its ELF header (another machine's file) and its size (a file cut short, which would end the program with a signal). What is
   said then names every line that differs, with both values. It is no protection against a file that lies: compiled code is not verified as an image is, and can do anything.
   **Not judged**: whether what the module imports of the program has the types it had (it is dynamic code: a call finds that out, with a `TypeError`), the version of the C++ library that is loaded, and instruction sets of processors other than x86-64.
5. **One that does not go with the program is passed over** for `greet.shbc` beside it, or in a later directory (the owner, 2026-12-31; `docs/design/libraries.md`, 5.4): after an update of Snakehead, or on another processor, the
   program goes on. So for a file without a key, a C library that has the name by chance. `SNAKEHEAD_LOAD_LOG=1` says which and why on stderr; without bytecode it is the text of the `ImportError`. One that goes with the program but cannot be opened, or is cut
   short, is an `ImportError` all the same: it is damaged. Both forms hold a digest of their sources, and two in one directory that differ in it are an `ImportError`.
6. **On the register VM** (the owner, 2026-12-31: native code and bytecode are to be equals) the library is opened by the same code. `shvm` for a program that loads is then built with the border of
   [vm-in-programs.md](vm-in-programs.md) in it, which is told that the program is on its own side: its values go over as a loaded module's do in a compiled program, with one difference. A dict that typed code of the
   program holds (`dict[str, int]`, also a `dict[str, Any]`) stays the VM's, and the library has it by reference (`held_kind` in `runtime/vm/border.inc`, a `TableKind` of [typed-tables.md](typed-tables.md)); one that the library
   made becomes such a dict where typed code takes it. A module that the VM's program loads as bytecode is called at the VM's own speed; a call into a library costs the crossing (below).
7. **Nothing is closed.** A module that was changed is loaded by the next run of the program. The file is replaced by renaming, so a program that runs keeps the one it has.
8. **What the library's objects do**: the standard modules that a compiled module imports are the VM's (section 9), so its values cross the border of [vm-in-programs.md](vm-in-programs.md) where an image's do
   not. What that border does not take is met more often: usage.md lists it. One case was a fault of the border's own: a list of compiled dynamic code given to a typed function of the library's.

**Measured** (2026-12-31, clang 18, 4 cores of a cloud machine, one program; the better of two runs): `bench/vm_jit/dyn.py` as a module of a release program, compiled against the VM with its JIT: `arith` 4.8 and 7.5 ms, `dfib` 1.2 and 1.1,
`dobjects` 3.6 and 7.3, `dlist` 16.9 and 27.7; CPython 3.14: 45, 5, 38 and 49. The module is built in 1.7 s, the program in 44 s (release, the runtime compiled before); in the dev profile
the two are close, 2.4 and 1.2 s. `-rdynamic` makes the program 10% larger
(34.8 to 38.2 MB, with debug information).

On the VM, against the one that loads bytecode alone: its size is 15.1 MB for 13.4, its start 2.96 ms for 2.83, and `bench/vm_jit` takes 0.97 of the time with the JIT and 0.96 without on average (raising an exception of the program's own: `own` 6.2 ms for 5.7, `cleanup` 10.9 for 10.5). An iteration of a loop in the module is 3.6 ns for 7.5.

**A call by the module's name** (`m.f(i)` in a loop, `m` an `Any`; `bench/loading/calls.py`, ns an iteration with the loop, on another machine; CPython 43 to 44, `g(i)` with `g = m.f` 41):

| program | module | before | now | `g(i)`, before | now |
|---|---|---|---|---|---|
| on the VM | library | 97 | 32 | 54 | 24 |
| on the VM | bytecode | 116 | 18 | 8 | 8 |
| compiled, release | library | 48 | 10 | 7 | 7 |
| compiled, release | bytecode | 193 | 29 to 37 | 103 | 26 to 34 |

CPython's loop alone is 28 of its 43, compiled code's 0.5 and the VM's 1.6: of the call by itself CPython's 15 is still less than the 30 of a library on the VM and of bytecode in a compiled program.

What it was made of, and what became of it:

- **The name was looked up at each call**, by its text among the module's (18 ns on the VM, 30 to 50 in a compiled program, where each time a new function object was made). The function is now kept
  by the module and the place of the name in the code (`Callee`, `runtime/vm/dynamic.inc`; `border::Hooks::callee` for compiled code). No function of a module can be replaced (section 9, 10), so it holds until the
  module's code runs again.
- **The arguments went through a list on the heap**, and on the VM the callee ran in a dispatch loop of its own (80 ns). The caller's loop pushes the frame now, and for a library `call_compiled` calls the function's own code.
- **Into the VM from compiled code** the call entered as from a host, with a `setjmp`, and asked at each call how the function takes its arguments (70 ns). Under the program's own `main`, where a fatal error ends the process, it
  needs no entry; the function object says how it is called (`VmFunction::how`). What remains is the registers' and the recursion's bookkeeping, and the way in and out of the dispatch loop.

**With keywords** (`m.f(i, b=1)`) the binding by name remains: 76 ns on the VM for bytecode, 140 for a library, 170 and 100 in a compiled program, CPython 52. Not done yet.

**Not there yet**, each with an error that says so:

- a class that derives from one of the program's, the standard library's or another loaded module's. Section 11 makes such a class out of one of the VM's;
  it needs a form for C++'s. Nor does a loaded module derive from a class of a compiled one. Such modules are loaded as bytecode, beside compiled ones;
- Windows (per-thread state is read through the TEB there, decided 2026-12-20, with the dynamic C runtime for both), macOS, `static-cxx = true`, and the VM of `build --vm --standalone`, which has its own C++ library in it: such a program loads bytecode;
- replacing a module while the program runs;
- hints: a loaded module's are not read (section 9), so its code is dynamic code's, compiled. Keeping those that name only built-in types would make it typed code.

## 5. D: what the new core changes for shipped native modules

**Approved by the owner** (2026-12-31), and what section 4 gives in the release profile: a module that works only with a program made by the same version of Snakehead and the same toolchain, which
the key checks. It has to be built again for each release of the program.

A module for programs of **other** versions or toolchains is not built. The
reason: the module and the runtime meet in C++. When the core is mini-C++ with a C ABI and can be
translated to C, a module generated **as C** meets it in C: the object header, the context's first
fields, and a versioned table of the core's functions. Then any C compiler would do.

It would still freeze those layouts for good, and generic containers would cross only by their
representation. So that stays undone; the condition for reopening it is a program that needs native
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
4. **D**: with C, for one version and one toolchain (section 5).

A and B come in 0.4 (decided, 2026-12-24) and C in 0.5 (moved, 2026-12-26), together with tests that run on the VM and call the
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

1. **A library's hint** is `Annotated[Any, ffi.dlopen]`: cffi has no public name for its type, and this one can be evaluated
   by CPython and means nothing to a type checker, as `Annotated[ffi.CData, ...]`. Section 2's example needs it: a
   variable that is first a library and then `None` is an error without a hint, as any object's, so the pattern is a function that returns
   `Annotated[Any, ffi.dlopen] | None`.
2. **`lib.NAME` is a pointer cdata**, as in cffi, made at the first read and kept by the library, so
   `lib.f is lib.f`. One wrapper serves all functions of one C type. That makes any
   pointer of such a type callable; others stay an error.
3. **`ffi.dlopen` takes no flags yet.** Without them cffi passes `RTLD_NOW` alone, and so does this.
4. **`ffi.error` is read in an `except` clause alone**; raising it, or `isinstance` with it, is an error.
5. The effects take what a lookup raises for an `Exception`, not for an `ffi.error`: a
   function that catches `ffi.error` around one is not proven `@noraise`.

**B**, as built (**[Proposed]** too):

1. **A program that runs on the VM loads modules** (`--vm`, `--vm --standalone`, `snakehead run`), and so does one compiled
   to C++, which links the VM in ([vm-in-programs.md](vm-in-programs.md), section 3; section 10 below is what was planned). The VM that loads is built with
   `runtime/vm/build.py --loading`, for a program that imports `importlib.import_module` and no other: others' VMs have neither the
   import nor the check in them. That is the build option of section 6 so far; `loading=` is not built.
2. **A loaded module is dynamic code compiled alone** (`snakehead build --lib --vm`; `Syntax.Loaded`): its hints are taken off, as
   the program's types are not known there, and CPython reads none at a call. Its imports of anything but itself and a few standard modules run
   when it does, by name, in section 3's order. So there is **no hash of an interface**: what it finds of the program is looked up by name, and
   converted at the call.
3. **The standard library is the program's to give** (`compiler/ocaml/src/semantic/given_std.ml`). An image from outside cannot be trusted with the natives that open
   files or read C's memory, and the check cannot follow them. So:
   - A few modules are the image's own copies, checked with it: those whose names the compiler knows (`typing`, `dataclasses`, `enum`, `contextmanager`) and small ones
     that dynamic code has a form of its own of (`Syntax.Loaded.compiled`).
   - A module that the program imports itself it shares, by a function of dynamic code that gives the value of each public name, as its own modules' are
     given. A few go together (`Given_std.kin`), as one's objects are the other's: `tomllib` gives `datetime`'s.
   - The others are in one image, the same for every program, which each carries: in its own image on the VM, in the executable where it is compiled to C++
     (`runtime/vm/standard.cpp`). It is loaded, unchecked, when a module first imports one of them. The compiler makes it once for each version of itself and of `stdlib/`,
     and keeps it in the user's cache (`Driver.Standard`; `SNAKEHEAD_STANDARD_IMAGE` names one that is there already).
   - What no value of dynamic code stands for has a form of its own there: overloaded functions (`open`, `subprocess.run`) and generic ones, in `stdlib/_given_*.py`.
   - `refuse` in `[load]` names modules that no loaded one may import.
   Two copies of a class can meet: the program's `io` and the image's. A path of the other copy goes as its text; anything else is a `TypeError`.
4. **What the program exports** is what `modules` in `[exports]` names. The image says which modules the program has, so an import of
   another is an `ImportError` with that reason, and not a search on `sys.path`.
5. **The hash of the layouts** is one of the instructions' names, beside the image's version: an image holds no offset
   and no layout of the runtime's, which the VM works out from the fields' types when it links.
6. **The check** (`runtime/vm/verify.cpp`) reads the bytes itself, before the loader, and runs each function over abstract values, a state of
   its registers where jumps and handlers go. It accepts what it has a rule for, and names the rest: a native without a signature in its table, a
   protocol, an enum of typed code. Registers hold no type but a variable's, so `build --lib --vm` writes some more into the
   code: the type of a new list or dict (in a `NOP` after it), and a test for `None` where a field or a variable is read
   that the module sets later. Of code that nothing reaches, which never runs but which
   the JIT reads, it checks the jumps and the indexes into the image's tables. It refuses what takes too long to check (4 million register states, 400 million steps).
   Where its code takes a generator out of an `Any` (a method with `*args` that is a generator does), one whose values have a type of the
   program's is a `TypeError` when it runs, as the check takes the values for `Any`s.
7. **Names cannot meet**: all an image defines begins with its module's name, so a loaded module never replaces a function
   of the program's or of another's.
8. **A module that raises while it is imported** is forgotten, as in CPython, and its code runs again at the next import; the image stays loaded.
   No image is unloaded: the VM's tables of functions and classes only grow, where section 3 has an image collected.
9. **A variable of the program's** is set by a function that the compiler writes into its module (`compiler/ocaml/src/driver/settable.ml`), so that all that is worked out
   of the program counts with other values. On the VM the store is made by the variable's place, and the function is there for that alone.
10. **The module's object** is an `Any` whose type is `module`. Its variables can be set from outside; its functions
   and classes cannot, as its own code calls them directly. There is no `sys.modules`.
11. **A name read before the module that is running has bound it** is an `AttributeError`, as in CPython, by the line that binds it: an import
    cycle between two loaded modules behaves the same.

## 10. What a program compiled to C++ would need to load modules

**Built** (2026-12-25): [vm-in-programs.md](vm-in-programs.md) says how. This section is the plan from before, kept for its reasons; one thread, no class
derived from the program's (section 11 has that now), and way (a) of item 3 are what was built.

The verifier (`runtime/vm/verify.cpp`), the checks of the image's head and the search on `sys.path` assume nothing that only a
VM program has: the verifier includes no header of the runtime's and is told what the program exports by names. They
serve both. What is missing is on the VM's side of the border:

1. **The collector.** The VM is built for the mini collector: one heap, one thread, no safe points of other threads.
   A compiled program has the threaded one (`gc.cpp`). The VM needs from it:
   - its register file as a root of each thread (`trace_register_file`), precise by the functions' register types, and conservative for
     temporaries, which `gc.hpp`'s root tracers allow;
   - write barriers wherever it stores a reference in an object, a list's or a dict's words, and at a new object's fields;
   - a poll at a loop's back jump and at a call, and `threading::Blocked` around a native that waits;
   - `mark_raw`, for words whose kind is not recorded, on the threaded collector: that has to pin and to find an object from any word.
2. **State of a thread.** Registers, frames and the pending exception are the VM's static data. They become one object
   for each thread that runs loaded code, and the inline caches in the code must bear being written by two threads. The tables of functions and
   classes grow under the import lock, and are published after linking.
3. **The layouts.** The runtime's own objects (`str`, `int`, `bytes`, exceptions, `Any`) are the same in both. These are not:
   - *A list or a dict*: the VM has one `ListObject` over 8-byte words, C++ one for each element type (`list[int]`
     over ints, `list[Any]` over 16-byte `Any`s).
   - *An object of a class*: the VM's `VObj` has words by its image's field table, C++ a struct.
   - *A function value*: an index of the VM's table and captures, against a C++ closure.
   - *`Any` itself*: a word in the VM, 16 bytes in C++.

   Two ways. **(a) A border:** each side keeps its own and an object of the other is an opaque reference with a descriptor, whose
   attributes, items and calls go through the runtime's dynamic operations (`dyn::`). A loaded module is dynamic code, so all it does with the program's objects is such an
   operation already, and no layout is shared. **(b) One layout:** the VM takes the C++ program's. Every typed instruction
   on a list, a dict or a field changes, and with them the JIT and the images of programs that run on the VM. (a) is what is
   decided; one form of `Any` for both is a question of speed, for later.
4. **What crosses the border**, with (a):
   - *Program to module*: reading a variable of the module, calling its function, making its object, all on an `Any`. The
     module's functions and classes need descriptors that `dyn::` calls, with a trampoline that runs the VM's loop on
     the caller's stack.
   - *Module to program*: what `modules` in `[exports]` names. `register_cpp.ml` makes the tables of functions and classes by name already, for a host; the VM
     takes them as its natives.
   - *A subclass in a module of a class of the program*: a C++ object whose virtual functions call the VM. The glue for
     host classes does this at build time (`hostsub:`), for subclasses known then. Here a class that may be derived from has to
     export an adapter. It can wait: an `ImportError` that says so until then.
   - *Lists and dicts* go by reference, never copied: `list.append` in the module must be seen by the program. The VM's dynamic code therefore needs its list and dict
     operations to take a foreign one, through `dyn::`.
   - *An exception* passes in both directions as the runtime's object. The VM returns with it pending, as compiled code does, and the entries of its traceback
     are the runtime's.
   - *A callback in another thread*, and a deep recursion through both: the stack limit is one, the C++ stack's.
5. **The build.** The VM is compiled for the program's own flags and collector, and linked only where the program names `importlib.import_module`,
   so another program gets no larger. `mark_raw` and the JIT are left out at first.

**Estimate**, with (a). Sizes are lines changed or new, and guesses, not measurements:

| Step | Lines | Risk |
|---|---|---|
| The VM on the threaded collector, one thread: roots, barriers, polls, `mark_raw` | 1,500–2,500 of `vm.cpp` and `dynamic.inc` | high: a missed barrier is a rare crash; needs the stress modes from the start |
| State of a thread, caches, publishing | 500–1,000 | high |
| Objects of the VM in `dyn::`, and foreign ones in the VM's dynamic code | 1,500–2,500 | middle: many small operations, each compared with CPython |
| The exports as the VM's natives; the build; errors | 500–800, some of it in the compiler | low |
| Tests: `tests/loading` run in a compiled program too, with collections forced and threads | 500 | low |
| Subclasses of the program's classes | 500–1,000 | middle; can come later |

That is 4,500 to 7,300 lines without the last row, the size of B as built or twice it. The program that loads grows by the VM's code (`vm.cpp` and `verify.cpp` are 1.2 MB of machine code on x86-64 today, the JIT apart);
others not at all. The first step comes first and alone:
the VM's tests on the threaded collector, with no C++ program yet.

## 11. Classes that derive from the program's

**Built for 0.5** (**[Proposed]**). Compiled code takes for granted that it knows each class below its own: which methods are virtual, what a method may raise, what a
class attribute is. A class that comes later would make all of that false. So the class is there before:

1. **For each class that a loaded module may derive from, the compiler writes one below it** (`compiler/ocaml/src/driver/adapters.ml`), the *adapter*, in dynamic code with
   hints. Its methods ask whether the object's class has a method of its own (`_snakehead_derive.over`), call that, and else the program's. The hints convert what goes
   in and out. To the rest of the compiler it is a class like any other, so nothing that it works out is wrong. The program is loaded twice for it, as it is for
   what it exports; what the compiler does not take of an adapter is left out of it, with the reason, which the class statement then gives
   (`SNAKEHEAD_SHOW_ADAPTERS=1` prints those, `=all` the text). The adapters of a module are imported when a class first derives from one.
2. **The class statement** of the loaded module is compiled as a class that derives from nothing (`Syntax.Loaded.derived`): its methods take any object, and `super().m(...)` is a
   call that finds `m` above. So the check of section 9 needs to know nothing of the program's class.
3. **The class that Python code sees is made when the statement runs** (`runtime/vm/derived.inc`), below the adapter, with the members of the compiled one. An object of it is the
   adapter's but for its type: on the VM an object of the VM's, in C++ the adapter's struct, with its virtual functions. Dynamic code finds its members first, as those of any class.
4. **Before the program's `__init__` has run** its fields have no value, which typed code would read. The object is of another type until then, one that is below nothing: it
   takes attributes, and typed code refuses it. An `__init__` that ends without that call, or that catches what the call raised, is a `TypeError`.
5. **Class attributes** are read through a hidden method (`Check.const_getter`), and the adapter's asks the class.
6. **A default value** is given by compiled code at the call, so one that differs in the loaded class would never be used: it is refused, as typed code's own is across modules.
7. **The standard library's**: those of the image have their adapters in it, and those of a module that the program shares are made with the program's. They are a list
   (`Exports.derived_from`) and the exceptions, as each makes the calls of its methods virtual, and the image longer to compile.

8. **`@dataclass`** on such a class: the fields that come first are the program's, which are not known where the module is compiled. So the methods that `dataclass()` writes are calls of
   `stdlib/_snakehead_data.py`, which asks the fields as it runs: its `__init__` gives the program's own what is its, and sets the rest. An image of a loaded module says the fields of its
   other dataclasses too (and none of reflection's other facts), for `fields()`, `asdict()` and the like on either side. The `==` and the `repr()` of the program's dataclasses are in their
   adapters, so that typed code asks the class below.

9. **Static and class methods** run on an object, in typed code too: that of the call, or one that no `__init__` ran on where they are called on the class. So the adapter's are
   class methods, whose `cls` is the loaded module's class, and `cls(...)` in one of the program's makes an object of it (`Decl.add_makers`).
10. **A property's setter** is a hidden method, which the adapter has as any other. A class with the property and no setter has none, as in CPython.

11. **A class of another loaded module, and several bases.** A loaded module's own class is compiled for its own objects, whose fields and methods the compiler knows; that is four times as
    fast as the form of section 2 above. So a class that derives from nothing of the program's is compiled twice (`Syntax.Loaded.twin_of`): as itself, and as a derived class is, without its class
    attributes, for those that derive from it in another image or have it beside another base. What the second form cannot have leaves the class without one, and `build --lib --vm` compiles again
    without it where an error is found in it. When a class statement runs, its bases are put in one line, as CPython's `__mro__` (`merged` in `derived.inc`): the loaded modules' classes, and
    then one of the program's or the library's, or `_snakehead_plain.Plain`. A class that another line has already gets a new one that stands for it.
    An object of the class below is **none** of the first form's to compiled code, which would read its fields where they are not. `isinstance()`, `issubclass()` and `except` ask
    further (`dyn::stands_for`), and a loaded module asks them as it runs.

The cost to a program that loads modules: a call of a method of an exported class is virtual. An object of the program's own classes never asks.

## 12. What a module gives to typed parameters

**Built for 0.5** (**[Proposed]**).

- **`Iterable[T]` and `Sequence[T]`** are no types of the compiled code: such a function is compiled for a list, for a tuple and for an iterator (`Syntax.Read_params`), and typed calls choose
  one. A call from dynamic code chooses as it runs (`read_variant` in `runtime/src/dynamic.cpp`, `variant_for` in `runtime/vm/dynamic.inc`); another iterable than those is made a
  list of, which the function only reads. The adapters of section 11 are written with the same hints, so a loaded class overrides all three.
- **`Iterator[T]`**: an iterator over what the module gave that converts each value when it is asked for: `AnySteps` in `dynamic.hpp`; on the VM a generator that the compiler writes for
  each such T of the exported modules (`Exports.steps`). A generator of the program's that comes back is itself. On the VM a parameter's type in the image says T (tag 23): a
  generator says what it yields, and typed code reads its values unchecked.
- **Dicts** are shared: [typed-tables.md](typed-tables.md).
- **`Callable[[...], R]`**: typed code calls one with raw values, so a function of a module's cannot be given to it as it is. In C++ `Dyn_conv.to_text` writes the conversion. On the VM the
  type says the signature (tag 25), and a function that has another, or that is dynamic code's, is given as one that the compiler writes for that signature (`Exports.steps`, `_snk_typed0`):
  it calls the module's and converts. The module's own function comes back where one crosses again, and tracebacks do not show the one between.
- **A generic function** is exported as its instance for `Any`. One that compares values of its type parameter has none: what `==` of two `Any`s runs is not in what the compiler
  worked out of its body.

## 13. What a module puts into the program's containers

**[Decided]** by the owner (2026-12-30): types stay strict by default, and an option of the compiler makes the border behave as CPython's. Built for 0.5: the containers. The option's name is
**[Proposed]**; arguments, variables, attributes and results belong to it too and are not built.

- **By default** nothing becomes an `Any` silently. A container keeps the types of its hint, or without one those that the program puts in, and another value is a `TypeError`.
- **`--open-exports[=NAME,...]`**, `open` in `[exports]`: the containers of the registered modules (`Syntax.Open_containers`: at a module's top, in a class's body, and what methods give `self`)
  hold anything. Such a module is dynamic code, in which the inference already takes a name that a loaded module reaches as an `Any`, and local variables keep their types; the hints of its containers
  are read as `Any`, and its others are checked. A typed module that does not compile so, because it uses an element without narrowing it, is dynamic code too (`Driver.Exports.with_users`).
- **`--ignore-hints`** ([trust-hints.md](trust-hints.md), 7) is another question: it takes away every hint of a module, for programs whose hints are wrong.
- A program without the option is loaded and compiled as if it were not there; with it, one that loads nothing or registers nothing is an error.

## 14. Lists that both sides hold

**Decided** by the owner (2026-12-31): in dynamic code (the coming mode `python`) a list that the program and a loaded module both hold is changed by either, with no `TypeError`, as in CPython. Typed modules
(the mode `snakehead`) stay as they are: a list is converted at their border, and a change that would not reach the other side is a `TypeError`.

A `list[int]` and a list of dynamic code have different layouts ([dynamic-speed.md](dynamic-speed.md), 4), so what a `dict[int, list[str]]` of the program's was given by a module was a copy. The compiler makes no typed list
where a module may have it too, and leaves all others as they are:

1. **A hint of dynamic code that says the items of a list counts as none where a loaded module may get at the list** (`Dropped_hints.without_lists`), wherever in the hint the list is, by a type alias too. Where lists come from and go to is
   followed through the program (`Dropped_hints.shown`): names, fields, parameters, results, what containers hold. A hint goes only where the list may be one that came out of an `Any` or is in something that became one; a dict that stays in
   its function keeps its type and its speed. `check --report=types` names each hint that goes. In a `Callable` the list's part alone becomes an `Any`, as a function without a type is harder to make into a value.
2. **What a loaded module can get at takes any list** (`Front.lists_handed_out`): the fields, without a hint, of the objects that are made into an `Any` anywhere, or are held by such, the parameters of their methods, and the
   variables and functions of the modules that `register=` names. The inference saw only the program's own stores there, so `b.xs = xs` of a module's was a conversion.
3. **The hint is back** (`Dropped_hints.given_to_typed`) for a name whose list typed code is given and keeps or changes (`Stack(xs)`): with its hint it is one `list[int]` for that code, for dynamic code and, by reference, for the module.
   So it is for the names of a statement that does not compile without it, before every name of the program is an `Any`; and a program that compiles with its hints alone is compiled with all of them.
4. **The hint that went still says what to expect** (`Typed_loops`). A list that is made where such a name or field gets it (`self.items: list[int] = []`) is stored by reference as one of ints, floats, bools or strs, if its items are just
   that (`typed_list_of`). It is one object, which both sides have. Loops over it are written twice, as those over numbers are: with its items' type, where the list is such a one, and as they were.
5. **A value that the hint does not say is no error** (`loosen`): `self.items.append("x")`, by either side, makes the list one of Anys, in place, for all that have it, and so does typed code that takes it as a list of another type. An `int`
   into a `list[float]` stays an `int`. Once typed code holds the list by its type, it stays typed: such a value is a `TypeError`.
6. **On the VM** a typed function of `list[Any]` (`random.shuffle(xs)`) takes a list that a compiled module has too as it is. It was given a copy.

Single operations (`self.items[i]`, `self.items[i] = x`, `append`, `pop`, `len`, a step of a loop) ask one thing more than where the types say what the list is: its kind, as it is now.

- **On the VM** such a list (`LooseList`, vm.cpp) has its items itself, where a typed list has them, so that the way to an item is as long as in a typed list. A loop that is written for its items gets a list of theirs with the block exchanged
  (`ref_list`), and the next operation of dynamic code takes the block back (`ref_own`); once typed code may have the list any time, it stays there. `LGETV` and `LSETV` with a type in their word (image version 37) read and store an item of an
  `Any` by an int of typed code, with no `Any` made of the index and the item; they are made in a program whose list hints went, for an `int` or a `float`. The JIT has all of it in stencils. And a method that returns `None`, a str or an object
  is called from dynamic code with no conversion of its result.
- **Compiled**, a `FieldList` says at the place what its items are (`plain`), and quick functions ([quick-functions.md](quick-functions.md)) store an item, append one and take the last: a change waits to the end as a store of a field does, and no list is read after it.

`tests/loading/shares_app.py` has the forms, on the VM and compiled, with modules of both kinds.

**What it costs**: microseconds for 1,000 items in a program with hints on all its lists, before the change of 1 to 6 and after (`bench/loading/lists.py`, the median of many runs in turn):

| | VM with its JIT | | compiled, release | |
|---|---:|---:|---:|---:|
| a loop over a parameter; by index | 7.5 | 7.4 | 2.7 | 2.7 |
| `append` | 2.5 | 2.5 | 1.6 | 1.6 |
| the items of a field changed; a `list[list[float]]` read | 4.0; 2.2 | 3.6; 2.2 | 1.1; 0.5 | 1.1; 0.5 |
| the items of a field of an object that the module was given | 3.7 | 3.7 | 0.9 | 0.9 |
| `d.setdefault(k, []).append(x)` of a local `dict[int, list[str]]` | 153 | 154 | 12.9 | 12.6 |

Loops and local lists are as they were. A single operation in a method (`def put(self, i, x): self.items[i] = x`) on a list that the module may have costs up to 0.8 ns more, the question what the list is now, which the program's types
answered before (`bench/loading/ops.py`, 1,000 operations; `append` and `pop` 1,000 of each):

| | VM with its JIT | | compiled, release | |
|---|---:|---:|---:|---:|
| `return self.items[i]` | 5.2 | 5.7 | 0.9 | 0.9 |
| `self.items[i] = x` | 4.9 | 5.5 | 0.6 | 1.3 |
| `self.items.append(x)` and `self.items.pop()` | 13.5 | 14.1 | 2.1 | 3.2 |
| `len(self.items)` | 4.8 | 5.2 | 0.4 | 0.4 |
| `for x in o.items: o.bump()`; over a list of objects, `x.bump()` | 5.8; 5.7 | 6.4; 6.5 | 1.1; 1.1 | 1.5; 1.9 |
| a loop over strs; a dot product of two fields | 3.1; 3.3 | 3.4; 2.5 | 0.9; 1.0 | 0.8; 0.8 |

(Two runs of one program differ by a quarter, with the processor's clock.)
Calls are as they were (section 4): `m.f(i)` 32 and 32 ns for a library on the VM, 18 and 18 for bytecode, compiled 10 and 10, and 37 and 38.

**What remains**: a `TypeError` where a list that dynamic code holds without a hint is given to a typed module that keeps it, and is changed after (`t = [1]`, `s = Stack(t)`, `t.append(2)`), as in a program that loads nothing; the same
of a list that a loaded module puts into a container that typed code holds too (the hint of 3 is there then); and errors of the compiler, not of the run: a generic function, or an object of a generic class with a field of type `T`, made into an `Any`.
