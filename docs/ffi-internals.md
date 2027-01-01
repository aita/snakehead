# How snakehead.ffi is built

For Snakehead's developers. What a program sees of `snakehead.ffi` is in [Calling C](ffi.md).

- **The checker** (`Front.load` calls `Ffi.scan`; `Check.import_cffi`): a generated module is
  imported at a module's top level as `from _mod import ffi, lib` (aliases are fine). `lib` is a
  module whose attributes are the cdef's functions, each a host function of the importing
  module (its signature written as a stub would write it, `Ffi.signature_text`), so a call is
  checked and counted as a host call is (`snakehead::host_call`; the C function allocates
  nothing and raises nothing of its own). A call takes its arguments by position, as cffi's
  (cffi rejects keywords too). `lib.NAME` of a constant is the value the cdef gives, known when
  compiling (the C translation unit checks it against the header), or for `...` the header's,
  read from the C translation unit when the program runs. `ffi`'s attributes are the operations of cdata (below).
- **The C translation unit** (`Ffi.c_unit`, compiled by `snakehead build` as C11 with
  `set_source`'s and the project's include directories, keyed by its text and the headers it
  read): `set_source`'s C code, which includes the real header, then a `_Static_assert` per
  typedef of the cdef that the header gives it the same type (`_Generic((tiny_flags)0,
  uint32_t: 1, default: 0)`) and per function that the header declares it as the cdef does
  (`_Generic` on its address, which is not evaluated: no reference to the symbol; `const` on
  what a pointer points to may be left out or added, as cffi's own C lets it), per struct member
  that its type is the header's (with the same freedom of `const`), and per struct without `...;` that its size and offsets are
  those of a struct of the cdef's members alone, so a cdef
  that drifts from the library does not build, and the error names the line of the build file
  (`tiny_build.py:7: the cdef declares typedef uint64_t tiny_flags, which the header declares
  otherwise`); and a pointer per function, the slot, `int (*const
  snakehead_ffi__tiny_tiny_add)(int, int) = &tiny_add;` (looked up: the fallback below). It is the only unit that sees the
  library's header, so the generated C++ never sees `<windows.h>`.
- **How a function is reached**:
  - *looked up* (desktop, `set_source` with `libraries=`): each library is opened and each
    function looked up once, when the program starts. A library given as a file is copied next
    to the executable by `snakehead build` (when it changed; two files of one name are an
    error) and opened there by its absolute path, made from the executable's own
    (`GetModuleFileNameW`, `/proc/self/exe`); no path of the build machine is in the program
     (the library is a build input on desktop too). Any other entry is a name
    the system's loader finds; on Windows only in the safe directories
    (`LOAD_LIBRARY_SEARCH_DEFAULT_DIRS`: the executable's, System32 and those added with
    `AddDllDirectory`), never the current directory or `PATH`. A function is looked up in the
    libraries in order. On Linux a library's own dependencies next to the executable are not
    found (no `$ORIGIN`): a follow-up.
  - *linked* (a WebAssembly build, which links the `web=` static libraries, or `set_source`
    without `libraries=`: the C runtime and the C code of `set_source`): the C translation
    unit's pointer.
- **Every function of the cdef that cffi can call is callable, on every system**
  (a program behaves as under cffi). A looked-up function no
  library has is called through the C translation unit's slot, the address of what that unit
  and the linked program define under its name: a function of `set_source`'s code (a `static`
  one too), an inline function of the header, a static archive of the project's
  (`libraries` in `[host]`), the C runtime (`abs`: `GetProcAddress` searches
  only the named DLL, where Linux's `dlsym` also searches the library's dependencies; the slot
  makes the two agree). The slot never makes the program link the library: on ELF and Mach-O it
  is a weak reference (`__attribute__((weakref("f")))`, null when nothing defines `f`); on
  Windows the linker's `/alternatename:f=...` (and `__imp_f`, for a header that declares the
  function `__declspec(dllimport)`) gives it a stand-in when nothing defines `f`, which raises
  the AttributeError below. A weak reference alone never pulls a member of a static archive
  (GNU ld, lld), so on ELF the link names with `-Wl,-u,f` each looked-up function that a static
  archive among the project's libraries defines (`Toolchain.link ~undefined`, read from the
  archive's symbol table: `-u` of a symbol nothing defines is a link error with lld), which
  pulls the member (a library given by name, `-lq` or `q`, is not read: a follow-up);
  `/alternatename` pulls it from a `.lib` already. One stand-in per function name in
  a program (the linker takes one `/alternatename` per symbol), defined by the first looked-up
  module that declares it, whose name its message carries. x64 only (x86 decorates C names).
- **A function the header defines as a macro** (zlib's `deflateInit`) is called by its name, as cffi's
  C does: the C translation unit has a function of its own that calls it (`macro_c`), and the
  library is not asked for the name. For what the macro calls, and for `set_source`'s own code that
  calls the library, the link is given each library with `--as-needed` (`Toolchain.link_command`): a
  program that has no such call depends on none of them, as before. A program that has one is linked
  with the library, so the system's loader finds it before the program starts: a file copied next to
  the executable by the library's own name (its `SONAME`, which has to be the file's), and a name where
  the C compiler found it. ELF only: elsewhere a macro is not callable in a looked-up module (its C
  does not compile), and `set_source`'s code that calls the library does not link; on Windows (a
  follow-up) the call reaches the stand-in, which reports the AttributeError but returns 0, so the C
  code goes on with 0 until the wrapper returns and the fault is raised. A linked module (WebAssembly,
  or no `libraries=`) calls macros everywhere. A failed check of the C translation unit is
  reported as the C compiler's failure (`clang++ failed`), after its errors, which name the
  build file's line (a follow-up: say so in the build's own words).
- **The C++** (`compiler/ocaml/src/lower/ffi_cpp.ml`), in the importing module's namespace before its
  functions, per generated module it imports: for looked-up functions a `void* const
  ffi_lib_<mod>_<i>_` per library (`snakehead::ffi::open(name, key, beside)`) and a `void* const
  ffi_sym_<mod>_<f>_` per function (`snakehead::ffi::symbol`, `either` over several libraries);
  an `extern "C"` declaration of each slot of the C unit; and a wrapper
  `ffi_fn_<mod>_<f>_`, a plain `noexcept` function that host_call calls, which checks each int
  argument (`snakehead::ffi::fits<T>`), calls through the pointer (looked up: the library's,
  else the slot) and converts the result
  (`snakehead::ffi::result`: a `std::int64_t` for an int, as a host function returns one, or
  with big integers a `std::uint64_t` for an unsigned 64-bit one). The
  variables and declarations are what the implementation unit (the header form: the source)
  holds (`Cppgen.Split.is_ffi_definition`; an inline variable of a module interface is not
  emitted by MSVC unless the interface uses it), initialized in order, before `main`. The
  wrappers are declared in the interface (header) and defined beside them. The loader is the
  runtime's `runtime/src/ffi.cpp` (`LoadLibraryExW` and `GetProcAddress`, or `dlopen` and
  `dlsym`), declared in `runtime/include/snakehead/ffi.hpp`.
- **A library chosen while the program runs**, how it is built:

  - *How*: a `snakehead::ffi::Library` holds the system's handle and a cdata for each function read. The
    generated C++ has the table of the cdef's functions and one wrapper for each type of function,
    which takes the function first and tests that its library is open. The C translation unit has the
    cdef's structs alone, for their layout and for calls that pass one by value.
- **Callbacks**, how it is built:

  - *How*: the C translation unit defines the C function, which calls the program's through a
    pointer that the generated C++ sets before `main` (`ffi_python_..._`): under cffi C may call
    it once the module ran the `def`. It runs as script code a host entered
    (`snakehead::ffi::callback`, `enter`), so an exception never crosses C's frames, and a
    program that imports a module with callbacks is analysed as one that a call of any C function,
    of its other generated modules too (they may be given the pointer), may re-enter (`Effects`). A fatal error there goes on outward after the C function returned
    (`called_back`).
- **Tests**: `tests/ffi_test.py` builds `tests/ffi/tiny.c` as a shared library (and, for
  `--target=wasm`, a static one), builds CPython's modules with the real cffi when it is installed
  (otherwise it compares with `tests/ffi/expected.json`, which `--update-expected` writes from
  CPython's cffi), and checks with each toolchain, in both forms: `crt.py` (the C runtime's
  `abs`, `labs`, `llabs`, `sqrt`, `pow`, `floor`, `sqrtf`, linked) and `tiny.py` (every type
  above, looked up) print the same as CPython; `tiny.py` still runs after it is moved with its
  library; `args.py` (ten arguments that do and do not fit) gives CPython's error line at
  CPython's line; `helper.py` (a looked-up module's `static` function of `set_source` and the
  C runtime's `abs`) prints the same as CPython; `macros.py` (macros, and C code that calls the library) too; `pointers.py` and `pointer_errors.py` (cdata,
  and what it raises), `constants.py`, `structs.py`, `hints.py` (a cdata's hint in
  every place) and `callbacks.py` (with what its exceptions print) too, all but
  the errors and the constants again with a collection at every safe point and freed
  memory poisoned; `untyped/untyped.py` (functions without hints) prints the same, and inference
  writes the hints of `untyped/annotated.py`; `missing.py` (a weak symbol; on the web, a link
  error) and `overflow.py`; `drift.py` (a typedef, a function's result, a constant and structs
  that the header declares otherwise) does not build, and the errors name the lines; `archive/archive.py` (a
  looked-up function only a static archive of the project defines) is linked from it.
  `compiler/ocaml/tests/cdef` (dune test) the cdef grammar and the build files, `tests/rejects/ffi/` the
  programs' errors, `tests/mypy_test.py` the programs under mypy --strict against
  `tests/ffi/stubs/`.
