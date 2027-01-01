# Calling C

`snakehead.ffi` calls the functions of a C library. One source runs under CPython, with
[cffi](https://cffi.readthedocs.io/), and compiled. The register VM does not have it: build with `run` or
`build`. Under CPython you need cffi installed.

## A first call

Three files in one directory. `m_build.py` declares what is called, as for cffi:

<!-- from: examples/ffi/m_build.py -->
```python
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    double cbrt(double x);
    double frexp(double x, int *exponent);
""")
ffibuilder.set_source("_m", "#include <math.h>", libraries=["m"])

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
```

`snakehead.toml` names that file and says where the library is (here Linux's maths library):

<!-- from: examples/ffi/snakehead.toml -->
```toml
[ffi]
build-files = ["m_build.py"]

[ffi.libraries]
m = { linux = "libm.so.6" }
```

`main.py` is the program:

<!-- from: examples/ffi/main.py -->
```python
from _m import ffi, lib


def main() -> None:
    print(lib.cbrt(27.0))
    exponent = ffi.new("int *")
    print(lib.frexp(40.0, exponent), exponent[0])


if __name__ == "__main__":
    main()
```

```bash
snakehead run --native main.py # compiled: the VM calls no C library
python m_build.py              # for CPython: build cffi's module once ...
python main.py                 # ... then run
```

<!-- from: examples/ffi.out -->
```
3.0000000000000004
0.625 6
```

## What it is

C functions of a library, called from compiled code and from CPython with one file: functions of
scalar types, and cdata, the C values a program holds, structs, constants and callbacks
("cdata" and "Callbacks" below). `snakehead.ffi` is a static subset of **cffi's API mode**
(and of its ABI mode, for a library chosen while the program runs: `ffi.dlopen`, below) under its own name: a build file, which CPython runs with the real cffi and the compiler
only reads, declares the C functions (`cdef`) and the C code that reaches them (`set_source`,
the real header included); the program imports the module it generates. Under CPython that
module is cffi's extension module; compiled, a C function is a pointer and a direct call.
`snakehead.ffi` is the feature's name: there is no module of that name.

```python
# tiny_build.py: CPython runs it with the real cffi, the compiler reads it
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int tiny_add(int a, int b);
""")
ffibuilder.set_source("_tiny", '#include "tiny.h"', libraries=["tiny"], include_dirs=["."])

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
```

```python
# the program: the same file under CPython and compiled
from _tiny import ffi, lib

print(lib.tiny_add(1, 2))
```

## Reference

- **The project file names the build files**, as setuptools' `cffi_modules=` does
  (`"x_build.py:ffibuilder"` is read too), and the libraries their `libraries=` give by key:

  ```toml
  [ffi]
  build-files = ["tiny_build.py"]

  [ffi.libraries]
  # a name the system's loader finds
  m = { linux = "libm.so.6" }

  [ffi.libraries.tiny]
  windows = "../../build/ffi/tiny.dll"
  linux = "../../build/ffi/libtiny.so"
  web = "../../build/ffi/wasm/libtiny.a"
  ```

  A key is the name `set_source(libraries=[...])` gives, which is also the name CPython's
  linker reads (`tiny.lib`, `libtiny.so`), so one build file serves both. `[ffi.libraries]` takes a
  positional entry for every desktop system and `windows=`, `linux=`, `macos=` for one; `web=`
  is the static library a WebAssembly build links (only `web=` is read there). A key the
  project does not have for the target is a compile error at `libraries=` in the build file.
- **The build file is read, never run** (`Ffi.read_build_file`): `from cffi import FFI`,
  `ffibuilder = FFI()`, `ffibuilder.cdef("""...""")` (one or more, each a literal string),
  `ffibuilder.set_source("module", "C source", libraries=[...], include_dirs=[...],
  library_dirs=[...])` with literals, and the main guard (CPython's: it builds the extension;
  not read). Anything else is a compile error. `include_dirs` are read against the build
  file's directory; under CPython cffi reads them against the directory it is run from, so a
  build file is run from its own directory (`python tiny_build.py`, as cffi's documentation
  does). `library_dirs` are CPython's linker's; the compiler finds a library by its key. For
  a shared library outside the system's folders CPython also needs to be told where it is when
  the program runs (else `LD_LIBRARY_PATH`): `runtime_library_dirs=["/opt/tiny/lib"]`, or
  `extra_link_args=["-Wl,-rpath,/opt/tiny/lib"]` (`$ORIGIN` for the extension's own folder).
  Both are accepted and not read here, where `[ffi.libraries]` says where the library is; any
  other `extra_link_args` is an error. A
  `cdef(open(...).read())` file, `sources=`, `define_macros=` and the other options of
  `set_source` are errors that say they come later.
- **The cdef**: cffi's grammar without a C compiler or a
  preprocessor. It reads function declarations and typedefs of scalar types, `char`, pointers,
  arrays, pointers to functions and opaque structs (`typedef struct box box;`, `typedef ...
  box;`, and `FILE`, which cffi knows); comments are dropped. An array parameter is a pointer,
  as in C. Integer constants are `#define NAME value` (a number, as cffi reads it), `#define NAME
  ...`, `static const int NAME;` and the enumerators of an `enum` (named, anonymous, or a
  typedef's; `NAME = ...` and a last `...` leave values to the header). A constant of another number
  type or a pointer is `static const double NAME;` or `static char *const NAME;`, its value the header's. A `struct` or a `union`
  gives its members, of any type read here but a flexible array, a bit field or an anonymous
  struct; `...;` as its last line leaves the others to the header. `extern "Python"` (and
  `"Python+C"`), alone or with a block, declares the functions of the program that C calls.
  Everything else is an error that says what brings it: global variables,
  variadic functions, `wchar_t`, `long double`, `ssize_t` (not standard C:
  Windows has none; use `ptrdiff_t`), storage classes, and `f()` (write `f(void)`). Errors are
  reported at their line in the build file.
- **The types** and the Python values they take and give, as cffi converts:

  | C types | parameter | result |
  |---|---|---|
  | `signed char`, `unsigned char`, `short`, `int`, `long`, `long long` (each also `unsigned`), `int8_t` ... `uint64_t`, `intptr_t`, `uintptr_t`, `size_t`, `ptrdiff_t`, `intmax_t`, `uintmax_t`, and typedefs of them | `int`; one that does not fit the C type is cffi's OverflowError with cffi's message (`integer 300 does not fit '8-bit unsigned int'`, `can't convert negative number to unsigned`) | `int` |
  | `float`, `double` | `float` (an int is a compile error, as everywhere in the subset: write `16.0`) | `float` (`float`'s rounded to float32 first) |
  | `_Bool`, `bool` | `bool` | `bool` |
  | `void` (result) | | the call is a statement |
  | an `enum` | `int`, checked against the type C gives it (an int when a value is negative; else an unsigned int, but an int for MSVC's target), its name in the message | `int` |
  | `char` | `bytes` of length 1; another length is cffi's TypeError | `bytes` of length 1 |
  | `char *`, `signed char *`, `unsigned char *`, `void *` | a `bytes` (C sees its own bytes and the NUL after them, for the call), or a cdata | a cdata |
  | a `struct` or a `union` by value | a struct cdata, or a `{"name": v}` or `[v, ...]` written there | a cdata that owns its copy |
  | other pointers | a cdata of the same type, an array of its items, or a `void *` | a cdata |

- **Typing** (SPEC.md 3.1): the compiler types each call from the cdef, so a
  wrong argument or a result used as the wrong type is a compile error. mypy sees cffi's
  module as untyped: there is no generator of typed stubs (`.pyi`) for
  the modules cffi generates yet. The tests' stubs are written by hand (`tests/ffi/stubs/`).
- **A function nothing defines is a weak symbol** (looked up: no library has it and the C
  translation unit's slot has nothing either): calling it raises `AttributeError` ("cffi library '_mod' has no function 'f': its
  libraries do not define it") at the line of the call, reported as a host function reports a
  fault (`snakehead_host_fault`). With cffi, CPython's extension does not link (or import), and
  a linked build does not link either: a documented difference. A program that never calls the function runs.
- **A library that does not load** stops the program before `main` with
  `fatal: snakehead.ffi: the library 'key' (path) could not be loaded: ...` and exit status 1
  (under CPython the extension module does not import); no fault can be raised before the
  program's first frame.
- **An unsigned 64-bit result** above 2**63 - 1 is that
  int, made after the call (`snakehead::ffi::int_result`), as CPython gives it; with
  an int of a fixed size (`int = 64`) one that does not fit is an OverflowError at the call.
- **cdata** : a
  pointer or an array of C's, or a number `ffi.cast` made.
  - *What a program writes*, with cffi's meaning, messages and `repr()`: `ffi.new("T *", init)`,
    `ffi.new("T[n]", init)`, `ffi.new("T[]", n or init)` (an initializer is a value, a list or a
    tuple, a `bytes` for the char types), `ffi.NULL`, `ffi.string(p[, maxlen])`,
    `ffi.cast("T", x)`, `ffi.addressof(x, "member", i...)`, `ffi.offsetof("T", "member")`,
    `ffi.from_buffer("T[]", b)` of a bytes, a bytearray or an `array.array` (its own bytes, not copied; those of a
    bytes are not to be written) and `ffi.release(p)`, `ffi.unpack(p, n)` (a list; a bytes of `char`s; past the end of an array too, unchecked as in cffi), `ffi.new_handle(x)` and `ffi.from_handle(p)`,
    `ffi.memmove(to, from, n)`, `ffi.sizeof("T")` and of a cdata, `ffi.buffer(p[, size])` with `[i]`,
    `[a:b]` (both also assigned), `len()` and `bytes()`; `p[i]`, `p[i] = v` and `p[i] op= v`;
    `p[a:b]`, an array in the same memory, and `p[a:b] = v` from a list, an array cdata of the same items or
    the bytes of a bytes or a bytearray (cffi asks for both bounds);
    `p.name` of a struct or a pointer to one, read and written the same way;
    `p[i].name` of an array of structs reads and writes the member in place, and so does `o = p[i]`,
    then `o.name` (`for o in ps` too), where the function only uses `o`'s members: no cdata is made
    (`Semantic.Cdata_views`: the local holds the address and the cdata it came from, which keeps the
    memory alive), so a loop that fills a C buffer costs what one over a `float *` does, and `@noalloc`
    code may do it. Passed on, returned, stored, printed or shared with a closure, `o` is a cdata;
    `p + n`, `p - n`, `p - q`; `==`, `!=` and the order comparisons, of the addresses; a pointer
    as a condition (not null); `len(a)`, `for x in a` and `list(a)` of an array; `int()` and
    `float()` of a cast number.
  - *Initializers*: a struct takes a dict of its members or a list of them in order, an array a
    list, nested as deep as the type is, in `ffi.new`, in an assignment (`r.lo = {"x": 1}`,
    `ps[0] = q[0]` copies) and as an argument. A dict, and a list of structs or of arrays, is
    written where it is used: its keys are the members' names, checked when compiling. The
    values are evaluated first, then stored in order.
  - *Structs' layout* is the C compiler's: the C translation unit gives an array of the size and
    the members' offsets (`snakehead_ffi_layout_...`), which the generated C++, knowing no
    struct, reads members with. A struct passed or returned by value goes through a function of
    that unit (`snakehead_ffi_by_value_...`).
  - *Typing*: cffi decides from a cdata's C type when the program runs; the compiler knows the C
    type when compiling, so the C types are literal strings, and what cffi's TypeErrors say (a
    pointer of another type, `None` for a pointer, an opaque struct made) are compile errors,
    in its words. Each C type has a class record of the compiler's own, as a host class does, so a
    cdata goes where any object goes: a local, a field, a list, a parameter, a result.
  - *Hints*: `Annotated[ffi.CData, "int *"]` (`Annotated` from `typing`), wherever a type goes; a
    `TypeAlias` names one (`Point: TypeAlias = Annotated[ffi.CData, "tiny_point *"]`). cffi's class of
    a cdata, `ffi.CData`, does not say the C type, so the first extra does, a literal string
    in the cdef's names, as `ffi.new` takes it; `ffi.CData` alone is an error that says so. A
    number's (`"int"`) is what `ffi.cast` gives. CPython does not look at the string, and
    mypy sees an `Any`: only the compiler checks it. Type inference writes this form
    (importing `Annotated` where it is missing).
    - A hint takes what cffi takes for the C type: an array where a pointer to its items is
      declared (or `"int[]"`, an array of any length), and a `void *` (`ffi.NULL`) as another pointer
      or the other way round. Nothing is converted, as in CPython: the object keeps its own C
      type, so its `repr()`, `ffi.sizeof` and the check of an index are the same as there. What the
      code may do with it goes by the hint: `len(p)` of an `"int *"` is an error. One difference:
      a `void *` that is not null, declared an `"int *"`, becomes one, as `ffi.cast` makes it; under
      CPython it stays a `void *`, and `p[0]` is a TypeError.
    - Inside a container the C types must be the same. Two cdata in one union, or as
      constraints of one type parameter, are errors (`isinstance` cannot tell them apart), and
      so is a cdata as `Any`; an `ffi.buffer` has no hint yet.
  - *When it runs*, cffi's exceptions, which `except` catches: an index out of an array or
    other than 0 of what `ffi.new("T *")` gave (IndexError), a null pointer read, written or
    given to `ffi.string` (RuntimeError; also a member read or written through one, where
    CPython's cffi crashes), an initializer that does not fit (OverflowError,
    TypeError, IndexError). Any other pointer is C's: unchecked, as under cffi.
  - *Lifetimes*. A cdata is a heap object of the collector's (`snakehead::ffi::CData`); the memory
    `ffi.new` makes is C's, owned by an object of its own (`CMemory`) whose finalizer frees it.
    Every cdata made from an owner (`p + 1`, `ffi.cast`, `ffi.buffer`) keeps it alive, where
    CPython's `p + 1` does not, so the block lives at least as long as under CPython. A pointer
    stored into C memory keeps nothing alive, as in cffi: a variable must hold the owner. A
    local does until its function returns, as CPython's do: in a program that imports a generated
    module every local that may hold a reference has a slot in the shadow stack, whatever the
    liveness says (`Shadow.frame`). C's memory does not count in the collector's pace, so
    `ffi.new` asks for a mark (`snakehead::gc::request_mark`) once as much was made since the last
    collection as was live after it (4 MiB at least).
  - *A destructor*. `ffi.gc(p, lib.f)` gives a cdata of its own over the pointer or array `p`; the C
    function `f`, which takes one pointer (what it returns is dropped), is called on it once: by `ffi.release(q)` or at the end of `with q:`, or
    after the cdata was let go of. `ffi.gc(q, None)` takes it away. What `p` was made from (`ffi.new`'s
    memory) lives until `f` returned. `size=` counts in the collector's pace as `ffi.new`'s memory does.
    A program that needs the end at a certain place uses `with` or `ffi.release`; for the rest:
    - *When*. CPython calls it at the last reference, Snakehead after a collection found the cdata
      unreachable: never inside the collection. The finalizer puts the destructor on a list of its
      thread's (`snakehead::Cleanup`), so `f` may wait, and no pause contains it. The list is run, the
      last made of one collection first: at the safe point that took the collector's step; under a host, in
      `collect_step()`, `collect_within()`, `collect()` and `close_dropped_generators()`; at the end of a thread.
      In a program with `extern "Python"` functions any C function may call the program, whose code a
      safe point does not run: there the list is run before the next call of a C function, which the
      compiler takes to run the program's code anyway, or at the end.
    - *At the program's end* those left are called, after the generators are closed, the last made first, whether or not
      something still reaches the cdata: what was made with the help of another object goes before it. (CPython calls
      them mostly in the order the module's names were bound, and a `def_extern` function no more: it prints that there is none.) None
      after a fatal error. `snakehead::close_suspended_generators()` does it for a host.
    - *On which thread*. The one whose heap held the cdata; of one that threads share, the one that
      sweeps it; of what a thread left when it ended, any. A library that wants an object ended by the thread that made
      it needs `with` or `ffi.release` there.
    - *An exception* of a function of the program's that the destructor calls is printed, as any
      callback's, and goes no further.
    - *Not collected*: a cdata that what it was made from reaches (`self.p = ffi.gc(ffi.new_handle(self),
      lib.f)`), as that lives until the destructor was called: at the program's end.
    - *Not supported*: a function of the program's as the destructor; `ffi.gc` in a job.
  - *Threads*. While one thread is in a C function the others run, and collect, as under cffi, which lets go of the
    GIL: the call is a wait (`threading::Blocked`), and what it was given lives until it returns. So a C function
    may be called by several threads at once: whether it can be is the library's to say. A function C calls
    runs beside the other threads. While that one is itself in a C function, the heap the threads
    share is not collected.
  - *A lent bytearray or array*. While a cdata of `ffi.from_buffer(..., b)` (or one made from it) lives, what
    would resize `b` raises CPython's BufferError. CPython ends that when the last reference goes,
    Snakehead when the collector finds none, which is later: a program that resizes `b` afterwards
    calls `ffi.release(p)`. A released cdata's items raise IndexError, and what was made from it
    (`p[i]`, `p + n`, `p[a:b]`, an `ffi.buffer`) RuntimeError wherever the program reads or writes through it
    (cffi reads the memory still), or gives it to a C function.
    A list of a fixed width (`list[u32]`) initializes an array of that C type in one copy.
  - *Handles*. `ffi.new_handle(x)` takes what an `Any` holds (an object of a script class, a list[Any],
    a str...) and gives a `void *` that keeps it alive; `ffi.from_handle(p)` gives it back as an `Any`,
    which the program narrows (`state: object = ffi.from_handle(p)`, then `isinstance`). As with cffi, the
    cdata has to be kept as long as C has the address. What keeps x alive is the cdata's owner, a
    heap object that refers to it as any field does; the runtime knows the handles alive by their address
    (a hash set of their complements, which the mini collector takes for no references, and which `ffi.new_handle`, `ffi.from_handle` and the handle's finalizer each look in under one
    lock of the process's):
    of any other (one collected, a pointer that never was one) `from_handle` raises a RuntimeError, where
    cffi ends the process, unless a later handle has come to be at a collected one's address: it gives that
    one's object. A handle's `repr()` shows a class's own `__repr__` only where the program may
    hold its objects in an exception's `args`, and else `<__main__.C object at 0x...>`.
  - *A `bytes` argument* passes the address of the bytes object's own bytes (a literal's, of a
    constant of the program, which a pointer C gives back may point into for good, as under
    CPython). The collector does
    not move objects, so nothing else is needed; the mini collector, which does, pins what a cdata
    with an owner points into. **Another moving collector** would need: the bytes
    pinned (or copied outside the heap) while the call runs, and for as long as a cdata made from
    it lives (`ffi.string(lib.f(b"..."))` reads through a pointer C derived from it, as long as
    the caller's bytes live); CData, CMemory and Buffer themselves may move, since `data` points
    outside the heap and `owner` is traced as an edge; the finalizer of a moved CMemory needs
    only its fields.
  - *Differences from CPython*: a list is not taken where a pointer argument is (cffi makes a
    temporary array: write `ffi.new("int[]", xs)`); `ffi.typeof`,
    `ffi.from_buffer` of anything but a bytes, a bytearray or an `array.array` and a function pointer called from Python (but one
    of the type of a function of an `ffi.dlopen` module's) are errors that say so.
    C that writes through a literal's `char *` changes what the program passes for that literal
    from then on, as under CPython, but not the literal elsewhere (`print(b"hello")`).
- **A library chosen while the program runs** (`ffi.dlopen`), cffi's out-of-line ABI mode: for one that may
  not be there, a path the user gives, or one library picked among several. The build file has no C source,
  so it names no library, and its module has `ffi` alone:

  ```python
  ffibuilder.cdef("int tiny_add(int a, int b);")
  ffibuilder.set_source("_tiny", None)
  ```

  ```python
  from typing import Annotated, Any, TypeAlias

  from _tiny import ffi

  Tiny: TypeAlias = Annotated[Any, ffi.dlopen]


  def opened(path: str | None) -> Tiny | None:
      try:
          return ffi.dlopen(path)
      except OSError:
          return None


  lib = opened("plugins/libtiny.so")
  if lib is not None:
      print(lib.tiny_add(1, 2))
      ffi.dlclose(lib)
  ```

  - *The types are the cdef's*, known when compiling: a call is checked as one of `lib` above is. What
    is lost is the check against the header: a cdef that is wrong is not found, and a call through it
    does what C does. What a cdef leaves to the header (`...` in a struct, a constant without its value)
    and `extern "Python"` are errors in such a build file.
  - *An enum* is the integer type cffi gives it, `unsigned int`, or `int` when a value is negative, on every system.
    One whose values need more than 32 bits gives its constants, and is an error as a type, with a header too: write the
    integer type (`int64_t`), as compilers differ about its size.
  - *`ffi.dlopen(path)`* gives an object, which can be stored, passed and compared with `is`. Its
    hint is `Annotated[Any, ffi.dlopen]`, of the module's own `ffi`; type inference writes it. `None`, or no
    argument, is what the process holds already (an `OSError` on Windows, as cffi's). One that
    does not load is an `OSError` with cffi's message. A path with a separator is opened as it is; a bare name goes to
    the system's loader, on Windows in the safe directories alone. Windows takes a path with a separator only when it is
    absolute, as with cffi: `"plugins/libtiny.so"` above is for Linux and macOS, and
    `os.path.abspath("plugins/tiny.dll")` finds the one of the current directory. The flags (`ffi.RTLD_GLOBAL`)
    are not supported.
  - *A function is looked up when `lib.NAME` is first read*, before the arguments of its call are
    evaluated; one the library does not have raises `ffi.error`, which `except ffi.error` catches. `lib.NAME` is a
    cdata, a pointer to the function: `f = lib.tiny_add` can be called, given to `ffi.gc` or passed to C.
  - *`ffi.dlclose(lib)`* closes the library; a function read or called afterwards raises `ffi.error`, one
    kept in a variable too (cffi calls into what is no longer there). A library that is only let go of stays open until the process ends,
    where cffi closes it: a pointer into it may still be alive.
  - *Where*: Windows, Linux and macOS. On the web, on iOS and on a board `ffi.dlopen` raises `OSError` (`None` too),
    so a program with an optional library goes on without it there.
- **Callbacks** (`extern "Python"`). `@ffi.def_extern()` on a function of a module's top makes it
  the C function of its name (or of `name=`); `lib.NAME` is a pointer to that C function, which
  C takes where a pointer to a function goes, and `set_source`'s code calls it by name.
  - *Hints*: the cdef types the parameters and the result. A number's hint may be written, and is
    compared with the cdef; a cdata's is `Annotated[ffi.CData, "..."]`, compared too, or `Any`,
    or left out.
  - *An exception* the function leaves is printed, as cffi prints it, and C is given `error=` (a
    literal; 0 without one), also when the result does not fit its C type. A function nothing
    defines prints cffi's message and gives 0. `onerror=` is not supported.
  - *The collector* takes no step on a thread while C's frames are on its stack, since they may hold
    references it does not see: a program that spends its life inside one C call (a C library's
    event loop) frees nothing until it returns.
  - A callback comes on the thread that called C; one from another thread of C's is not
    supported.
- **Rejected, each with what is missing**: in a program `import
  ctypes` and `from ctypes import ...` (`Stdmods`: they point here; `ctypes` itself waits for
  the register VM), `from cffi import ...` and `import cffi` (a build file's), `from snakehead.ffi import ...` and `from snakehead import
  ffi`, `import _mod`, names other than `ffi` and `lib`, an import inside a function, a C
  function called with keywords or `*args` or the wrong number of arguments, used as a value,
  or not in the cdef, `lib` as a value, what "cdata" above lists, and a key `snakehead.toml` lacks; in
  a build file and a cdef, what the two lists above give.
- **Planned** (order): global variables,
  `ffi.errno`, calls of a
  function pointer; a cdef file;
  `sources=` and the other `set_source` options; the binding generator and its typed stubs.
  the VM refuses a program that calls a C function or makes a cdata ([design/ffi.md](design/ffi.md)), and an image that a program
  loads will not have them unless the host allows it (design/loading.md, section 8).
- **PyPy**: the tests' programs were run once with PyPy 7.3.15 (Python 3.9) and its cffi: the build
  files, the values and the order of evaluation agree. Several errors have other words there
  (`does not fit 'int8_t'` for `'8-bit int'`), and PyPy lets a bytearray that `ffi.from_buffer` lends
  be resized, where CPython and Snakehead raise BufferError: a program that must run there too
  does not rely on the error. CPython is the reference.
