# The Snakehead compiler (OCaml)

The compiler of the specification (`SPEC.md`): a typed subset of Python to a header and a source per Python module (or, with `--modules`, one
C++20 module per module), against the runtime in `runtime/`. Experimental, like the rest of
this directory.

## Building and running

Needs OCaml 5.1 or later, dune and Menhir (opam), and clang++, MSVC, Emscripten or (Linux, the
header form) g++ 13 or later for `build`.

```
dune build                                          # _build/default/compiler/bin/main.exe is `snakehead`
snakehead check app.py                        # parse, check (every restriction; no lowering), compare the tree with CPython's ast
snakehead cpp app.py -o out                   # app.hpp, app.cpp, app_main.cpp, app.snkmap
snakehead cpp app.py -o out --modules         # the module form: app.cppm, app.impl.cpp, ...
snakehead build app.py --cc msvc              # build/msvc-dev/app.exe (clang++ by default)
snakehead build app.py --release              # build/clang-18-release/app.exe: optimised (below)
snakehead stubgen tests/hosts/reentry/host.snkstub         # host.pyi from host.cppm
snakehead build tests/hosts/reentry/reentry.py              # as tests/hosts/reentry/snakehead.build says
snakehead stubgen --check --project tests/hosts/counter/snakehead.build
snakehead run tests/corpus/paths.py --cc wasm                 # Emscripten (after emsdk_env.sh), run by node
node build/wasm-dev/paths.js 2>&1 | snakehead symbolize build/wasm-dev/paths.js   # the same report, run elsewhere
snakehead run tests/modules/zoo/zoo.py                  # a program of several modules: a .hpp and a .cpp each
snakehead run tests/modules/zoo/zoo.py --modules        # ... or a .cppm and a .impl.cpp each
snakehead run tests/modules/arcade/arcade               # a whole package, as `python -m arcade` runs it
snakehead run tests/modules/zoo/zoo.py --no-modules     # the header form explicitly (the default; below)
snakehead run app.py --cc gcc                 # g++ on PATH (Linux): always the header form
```

`--cc gcc` builds with g++ on PATH (`--cc gcc=PATH` another, as GCC 14 in
`~/bc314/gcc14` here) into `build/gcc-<major>-linux-dev/`. GCC builds only the header form:
`--cc gcc` chooses it (Snakehead's module build passes Clang's and MSVC's
module flags, and GCC 13 crashed on the runtime module). Its flags are clang's (`-std=c++20
-ffp-contract=off -fno-exceptions -fno-rtti` and the profile's `-O0` or `-O2`, without
link-time optimisation); with debug information it adds
`-fno-tree-tail-merge -fno-crossjumping`, GCC's tail merging, which as clang's would merge the
fault calls of several lines into one call and report them all at one line (clang's
`-mllvm -enable-tail-merge=false`). The runtime checks that a fault is located by are
`SNAKEHEAD_INLINE` (always inline): GCC inlines less than clang on its own, and a check left out of
line has only the runtime's own lines (`list.pop()` was one). Faults are reported through
llvm-symbolizer, or addr2line, as with clang on Linux. `snakehead stubgen` still needs clang.
MinGW-w64 GCC on Windows builds too (the fault report's inline-frame walk is MSVC's DbgHelp
API; GCC links dbghelp and uses `SymGetLineFromAddr64`). Its fault reports have no C++ line,
though: DbgHelp reads PDB, not GCC's DWARF, so the Python frames are missing, and some libm
results differ from CPython's (`std_math`). The supported GCC target is Linux (the CI job).

`--cc wasm` builds with em++ (WebAssembly's own setjmp/longjmp) into
`build/wasm-<profile>/<program>.js` and `.wasm`, which node runs (`-O0` or `-O2`, without
link-time optimisation). WebAssembly has no return address, so
the runtime reports a fault's generated function and wasm offset; `snakehead run` turns the
offset into the C++ line with Emscripten's `emsymbolizer` and that into the Python line with
the source map, so the report reads as on the native toolchains (SPEC.md 4.4); it rewrites
the program's stderr line by line as it passes, so a long-running program's report is not held
back. A report printed where `snakehead run` did not run the program (node directly, a browser, a
host embedding it) goes through `snakehead symbolize PROG.js [REPORT]` (stdin by default), which
reads the `.wasm` and `.snkmap` beside the `.js`. Without `emsymbolizer` beside em++, or without a
source map, a line is left as the runtime wrote it. Under
node the runtime writes its output with `fs.writeSync`: Emscripten's own stdout would end a
line at a NUL byte.

### Build profiles

`snakehead build` and `snakehead run` build one of two profiles (decision under
"Build speed (planned)", step S1). **`dev`**, the default, is the build to edit and test with;
**`release`** (`--release`, or `build(release=True)` in snakehead.build, which `--dev` overrides) is
the optimised build, the one to ship and to time:

| toolchain | dev | release |
|---|---|---|
| clang (Linux) | `-O0`; linked by ld.lld (`-fuse-ld=lld`) when found | `-O2 -flto=thin`, linked by lld with ThinLTO (`-O2`, a ThinLTO cache beside the executable) |
| clang (Windows) | `-O0`; linked by link.exe, incremental (`-Wl,/INCREMENTAL`) | as on Linux, with lld-link |
| clang, no lld | `-O0`; the platform's linker, with a note (not on Windows, where dev does not use lld) | `-O2` without link-time optimisation, with a note |
| MSVC | `/Od /Ob1`; `link.exe /INCREMENTAL` | `/O2 /GL`; `link.exe /LTCG` |
| GCC | `-O0`; lld when found | `-O2`; lld when found (no link-time optimisation) |
| Emscripten | `-O0` | `-O2`, and `-O2` in the link (wasm-opt; no link-time optimisation) |

- **A Windows executable reserves 8 MiB of stack** in both profiles and with every toolchain
  (`/STACK:8388608`; `-Wl,/STACK:8388608` with clang; `-Wl,--stack,8388608` with MinGW's GCC),
  Linux's default, instead of the linkers' 1 MiB: 4.3's depth limit of 1000 activations
  needs more than 1 KiB each in an MSVC dev build through a runtime call such as
  `sorted(key=f)`. The reserve is address space; pages are committed as the stack grows. A thread
  created with a stack size of 0 (`std::thread`, `CreateThread(..., 0, ...)`) takes the same
  8 MiB reserve, from the executable's header. The link options are part of the executable's cache key, so one
  linked without them is linked again.
- Debug information is a separate choice, `--no-debug`, in both profiles: `-g -DSNAKEHEAD_DEBUG`
  (and on Windows `-gcodeview`) by default, as before.
- **The runtime's fault checks stay inlined at `-O0`**: they are `SNAKEHEAD_INLINE`, which clang
  honours without optimisation; MSVC's `/Od` alone ignores `__forceinline`, so dev adds `/Ob1`
  (without it every fault was reported at a line of `list.hpp`, not the program's).
- **Known difference (MSVC, one corpus program in the release profile; clang has none). Accepted**
  until P1:
  - release, `/GL /LTCG`: `tests/cases/formatting.py`'s fault (`f"{n:{code}}"` with an unknown
    format code) is reported at a line of MSVC's `__msvc_string_view.hpp`, not the program's
    line 55. Link-time code generation inlines across the runtime's units, so the return
    address the report starts from lies in library code.
  - It is right with `0.2`'s `/O2`. It is not fixed here: the runtime's fault paths are being
    changed by other work, and P1 (frames from constants the compiler writes) takes away
    the dependence on return addresses.
- **MSVC's dev build must not inline generated code** . `/Od` writes no inline-frame
  records (`/Zo` does not change it), so code that `/Ob1` inlined is reported at the line of
  its call. Until B4 a generator's methods were defined in its class, so implicitly
  inline, and `/Ob1` inlined `finally_1` into `next()`: `tests/cases/generator_close_raises.py`'s
  `raise Oops()` in the generator's `finally` (line 21) was reported at its `try:` (line 16),
  in both forms. A dev build now defines member functions outside their classes in both forms
  (B4, B4b: `split_members`), and `/Ob1` inlines none of them. A generic class's stayed inside
  it until, and so did a generic generator's `finally_1`, reported at its `try:` the same
  way; they are now defined after the class, beside it (`template <class T> R C<T>::f(...)`, in
  the header or the interface, which an importer instantiates), wherever a class that is not a
  template is split. The MSVC corpus checks both lines (`generator_close_raises.py`,
  `generator_generic_close_raises.py`). Putting generated bodies back in their classes in
  MSVC's dev profile would bring the difference back; inline and constexpr functions, and
  member templates (a generic method), still stay in their classes.
- **Windows clang's dev link is link.exe** (after B1's measurement): lld-link
  writing a PDB took 0.57 s for a program's five objects, link.exe 0.23 s and 0.12 s incremental,
  so lld-link made a dev edit slower than before. lld-link links Windows release builds, for
  ThinLTO.
- **lld is found** as the compiler driver finds it for `-fuse-ld=lld`: beside the compiler (an
  LLVM install has its own; beside its real path too, as `/usr/bin/clang++` is a link into
  `/usr/lib/llvm-N/bin`), then on PATH; `ld.lld` on Linux, `lld-link` with clang on Windows.
  Without it the build links with the platform's linker (GNU ld, or `link.exe` through clang on
  Windows) and prints one line, `note: ld.lld not found: linking with the platform's linker`
  (in release with clang: `, without link-time optimisation`, as those linkers do not read LLVM
  bitcode). The note is printed at each link, not when nothing is linked.
- **ThinLTO generates the code in the link**, so the options that keep a fault's line apart from
  another's go to lld as well: with debug information, `-enable-tail-merge=false`
  (`-Wl,-mllvm,...`, or `/mllvm:` for lld-link; clang's driver does not pass `-mllvm` on to
  lld-link). `tests/corpus_test.py --release` checks the fault lines of every program in the
  release profile, as the plain run checks them in dev, until a traceback's frames come from
  constants the compiler writes (P1). The ThinLTO cache (`thinlto-cache/` beside the
  executable) keeps a link after a body edit from generating the runtime's code again.
- **Each profile builds in its own directory**, `<toolchain>-dev` or `<toolchain>-release` under
  `-o` (`build/clang-18-dev`, `build/msvc-release`), with its own runtime objects and cache, so
  switching profiles throws neither cache away. The profile, its optimisation flags, whether the
  build uses link-time optimisation and the lld found are also among the options every object's key and
  `<program>.inputs` hold ("The build cache"). The runtime's objects are keyed by the same
  flags (`<object>.key` beside each, with the runtime's newest file): a runtime built as LLVM
  bitcode is not linked by GNU ld once lld is gone, nor one built without `SNAKEHEAD_DEBUG` with a
  program built with it. `--explain` prints their compiles as `compile (runtime) NAME`.
- Run times are measured on `release`: `tools/xm1_native/native.py` passes `--release` (with
  `--no-debug`), as do the build commands of `tools/bench_drafts`.

Only what is reachable from the roots (`main`, or for a module a host drives its public names)
is checked and compiled. `tests/hosts/reentry` is a script against a
host module (a script class deriving from `host::Node`, a host call that re-enters script code,
a hand-written driver as `main`); `tests/hosts/counter` is a program against a host header.

## Programs of several modules

A program is its first module, the file given (or a package directory's `__main__.py`, which
CPython runs as `python -m package`: the package's `__init__.py` runs first, as that command
imports the package before it runs `__main__.py`, without binding a name), and the modules it imports from beside it, found as
CPython finds them with the first module's directory first on `sys.path` (a package's
`__init__.py` before a module of the same name; a directory without one is a namespace
package). `import m`, `import pkg.m`, `import pkg.m as m`, `from m import x`, `from pkg import
m` (a submodule) and relative imports inside a package (`from .board import Board`, `from .
import SIZE`) work; a name may be re-exported (`from geometry.vec import Vec` in
`geometry/__init__.py`). The standard modules Snakehead knows and the host APIs of snakehead.build come
first. Through them a program uses another module's functions, classes (and subclasses them),
constants, Enums, exceptions, generators and generic functions, as in one module.

- **The search path**: the program's directory first, then the directories `build(paths=[...])`
  in snakehead.build names (relative to it), then those of `SNAKEHEADPATH` (separated as PYTHONPATH's
  are), the first that has the module winning. A module from another directory is named in
  tracebacks and the source map by its path from the program's directory (`../shared/m.py`);
  `tests/modules/shelf` finds `tests/modules/shared/measures.py` so, and CPython on PYTHONPATH.
- **`from m import *`** binds what m's `__all__` lists, or else every name of m that does not
  start with `_`: its definitions and what its own imports bind (also `from typing import
  Final` there, repeated in the importing module). A name the star import binds that the module
  also defines is rejected ("rename one"), since which wins would depend on the order. Only at a
  module's top, as Python.
- **Imports inside a function** bind their names in that function only, from the import on: a
  use before it is rejected (CPython's UnboundLocalError), and so is the import inside an `if`,
  loop, `try` or `with` (whether it ran would decide what the name is) or in a class body. The
  module is loaded and compiled as any other (it has no import-time effects to delay), the
  standard modules (math, time, ...) too. An import of random or sys, the checker's own modules,
  inside a function becomes one at the module's top under a name of the function's own; `import
  random as r` works at the top too.
- **`if TYPE_CHECKING:`** (`from typing import TYPE_CHECKING`): CPython does not run the
  block (`TYPE_CHECKING` is `False` at run time, which the checker writes as the literal where
  it is read), so the program does not emit it. Its imports bind their names for the checker —
  a class another module defines may be named in annotations there while the import would make
  a run-time cycle — and an import of one of the program's modules there is not a run-time
  import: it leaves no marker and no read check in the module's initialisation, and the cycle
  machinery (`Front.load`) does not take it for one. The block may hold imports only yet (other
  statements are rejected). `tests/modules/typechecking` covers a type-only import in a cycle.
  A name only such a block imports (nothing else at the module's level binds it,
  `W.type_only_names`) is never bound when CPython runs the module, so a read of it that runs
  is CPython's `NameError`. Snakehead warns of each such read (`always-raises`) and makes it
  raise that `NameError`, with CPython's text, where it runs (
  SPEC.md 8.1 item 25; it was a compile error). `W.runtime_reads` finds them in `Front.load`:
  every load of the name in an expression (a call, `isinstance`, a base class, a decorator, a
  default value, an old-style alias's value), but not an annotation of any kind (3.14
  evaluates annotations lazily; a string annotation is a constant), a type parameter's bound,
  nor where a function, lambda, comprehension or class body binds the name itself (its
  parameters, assignments, `:=` targets, imports, classes; an `except ... as` name inside its
  clause, as the clause's end deletes it). After the checker's last run,
  `Front.type_only_guards` gives the warnings and finds each read's HIR expression by its place
  (the innermost there, so `math.sqrt` is one read): `Guards.guard_block` takes it into a
  temporary after an unconditional raise (`Guards.Never`), so what runs before it in the
  statement still runs. A read with no expression of its own (folded away, or a class's base,
  a decorator, a default or an alias's value, which the def or class statement evaluates)
  raises before the innermost statement holding its line, or, at the module's level, before
  the first statement after it. `tests/cases/type_checking_annotations.py` covers the allowed
  uses, `tests/cases/type_checking_reads.py` and `tests/warnings/type_checking_reads.py` the
  reads, `tests/expect/raise/type_checking_{base,alias,default}.py` the module-level ones.
- **Shadowing** (SPEC.md 3.4). The search path is the program's
  directory, the user's paths (`paths=`, `SNAKEHEADPATH`), then `stdlib/` (`Front.search_dirs`).
  A module beside the program shadows the standard module of the same name, as CPython's
  `sys.path[0]` does: `random.py` next to the entry is the program's `random`, and `typing.py`
  shadows the typing names, each with a `cpython-may-diff` warning that carries CPython 3.13's
  "consider renaming" hint (`Front.shadow_warnings`; `tests/warnings/shadow_std`). The standard
  modules CPython has built in or frozen and Snakehead provides (`sys`, `math`, `time`,
  `itertools`, `abc`: `Front.unshadowable`) are not shadowed: its import machinery finds them
  before `sys.path`, so a `math.py` or `sys.py` beside the program never stands for `import math`
  or `import sys`, from the program or from a standard module, and is ignored without an error
  (`tests/modules/shadow_math`, `tests/modules/shadow`). The imports of a standard module are
  resolved among the standard modules only (`Front.std_importer`, set by `load` for each unit),
  so a `typing.py` beside the program does not break `string`'s `from typing import Final`.
  `snakehead` stays the runtime's: it is the support package a program takes its decorators and
  types from.
- **`__name__`** is a str constant of each module: `"__main__"` in the first module (a
  package's `__main__.py` too, as `python -m package` runs it), the dotted name in the others
  (`"geometry.vec"`). `m.__name__` of an imported module (`import pkg.m as m`, `from . import
  m`) is that module's. The loader writes both as the literal; the main guard keeps its
  `__name__` as written. Compile-time differences: assigning `__name__` at a module's top
  (`__name__ = "x"`, `__name__: str = "x"`, also as a `for` or `with` target) is rejected,
  in the run module too, since the constant would no longer be the module's; `from m import
  __name__` is rejected (module m has no name `__name__`; write `m.__name__`), and so is a
  built-in module's (`math.__name__`). A package's `__init__.py` may import its own
  submodules (`from . import board`): the package naming itself is no cycle. Another module
  importing itself is a cycle of one (below). The program's first module imported by its
  name (`import prog` in prog.py, or in a module prog.py imports) is rejected: CPython would
  run it a second time, as the module `prog` besides `__main__` (D7 of the plan,
  provisional). A submodule may
  import a sibling while its package's `__init__.py` is still loading it (`from . import
  b` or `import pkg.b` in pkg/a.py, which pkg/__init__.py imports), as CPython does: the
  loader loads pkg.b and needs nothing else of the package; reaching the package's own
  names from there is still a cycle. `import pkg.a` from elsewhere runs pkg/__init__.py
  first, as CPython does, so the same holds there. Binding `__name__` by an import (`import
  h as __name__`, `from h import f as __name__`), a `def` or a `class` is rejected the same
  way as assigning it.
- **Scopes as Python's.** A parameter, local, comprehension or lambda variable named like an
  imported module hides the module in its scope (`def f(tools: list[int])` after `import
  tools`): the loader follows Python's rule that a name assigned anywhere in a function is its
  local. A module itself as a value (`print(m)`, `x = m`, `f(m)`) is rejected: its type,
  `types.ModuleType`, says nothing of its names, so the subset cannot type it; use `m.name` or
  `import pkg.m as m`.

- **One C++ module per Python module** (SPEC.md 7.3): `geometry/vec.py` becomes
  `geometry.vec.cppm`, `export module geometry.vec;` with its names in `export namespace
  snk::geometry::vec` (under the program's root namespace `snk`, since a namespace at global
  scope would meet the C library's names), and its implementation unit
  `geometry.vec.impl.cpp` (`module geometry.vec;`), which holds the bodies ("The build cache"). A
  module imports the C++ modules of the Python modules it imports and of any
  other module whose names its C++ writes, and names them fully qualified
  (`::snk::geometry::vec::Vec`), since a local or a namespace may share the name. Parts are made
  identifiers without C++'s reserved double underscores: a package's `__main__` is `snk_u_main`.
  `snakehead build` compiles each module's interface after the ones it imports, its
  implementation unit after its own interface, then `<program>_main.cpp`, and
  links them; `snakehead cpp` writes them all and one source map with a `file` section each. The
  executable is named after the first module, or after the package.
- **No reserved identifiers.** The generated C++ uses no identifier
  C++ reserves ([lex.name]: one holding `__` anywhere, one beginning with `_` and a capital, and
  at global scope one beginning with `_`; the compilers' own macros it tests, `__GNUC__`,
  `__clang__`, are not its identifiers). Nor do the runtime's headers. The corpus test builds
  every clang program with `-Wreserved-identifier -Werror=reserved-identifier`
  (`tests/corpus_test.py`, `RESERVED_FLAGS`), and the golden test fails on such an identifier in
  a golden file (`tests/golden_test.py`, `reserved_identifiers`). The scheme, all in
  `Semantic.Names`: the C++ names that begin with `snk_` are the compiler's (`snk_h_`, its own
  names; `snk_u_`, escaped Python names) and the runtime's (`snk_ret_`, `snk_fn_`, `snk_onward_` of
  `snakehead/check.hpp`'s frame macros), and every Python name beginning with `snk_` is escaped,
  so none of them meets a program's name. `Names.spell` writes a name without `__` and without a
  leading underscore, one to one: an underscore after a letter or digit stays, any other is `Zu`,
  and a `Z` is `ZZ` (`__init__` -> `ZuZuinit_Zu`).
- **Names the compiler makes.** The locals the checker makes itself (`Context.Hidden`: a
  comprehension's list, a match statement's subject, the arguments of `"...".format(...)`, ...)
  are named with a leading `$`, which no Python name holds, so its scopes never mix them with a
  program's; in C++ they are `snk_h_` and the rest spelled by `Names.spell` (`snk_h_comp_12_8`),
  which no Python name becomes (one beginning with `snk_` is escaped). A comprehension's own
  variable `j` is `snk_h_v_j_12_8` in C++, its `_` `snk_h_v_ZuZu12_8`. So a program may name its
  variables anything, `_comp_12_8`, `snk_h_comp_12_8` and `__snk_comp_12_8` too
  (tests/cases/hidden_names.py). A fresh local the lowering numbers (`Lctx.fresh`: `x_seq_1`,
  `value_1`) is made from a stem without a run of underscores, a trailing one or a leading one
  before a capital (`Lctx.fresh_stem`), numbered against every name of the function.
- **Program names in C++.** Each Python name has its own C++ name (`Names.cpp`). Most
  keep their spelling, `_x` and `x_` too; a keyword takes a trailing underscore (`type` ->
  `type_`); a name with one leading underscore and a capital moves it to the end (`_OFFSET` ->
  `OFFSET_`). A name those forms could meet, and a name C++ reserves, is escaped to `snk_u_` and
  the name spelled by `Names.spell` (`Names.escape`): one with two or more leading underscores
  (`__x` -> `snk_u_ZuZux`, `__init__`), with `__` inside (`a__b` -> `snk_u_a_Zub`) or at the end
  (`x__`, `_x__`); two or more underscores alone (`__`; `_` stays); one ending in one underscore
  whose stem is a keyword a Python name can spell or begins with a capital (`type_`, `OFFSET_`);
  one with a leading underscore and a capital that ends in an underscore or whose stem is a
  keyword (`_X_`, `_NULL`); one spelled as a member a class struct gets for a dunder method or a
  generated one (`repr_`, `init_`, `eq_`, `Names.member_stems`); and one beginning with
  `snk_`. The members every class struct has (`gc_type`, `trace_fields`, `descriptor`) are
  treated as keywords (tests/cases/name_spellings.py). What a program sees keeps the Python
  names: repr, tracebacks, error messages, `.snki`, the source map's Python side; the source
  map's C++ side has the C++ names. A name the compiler composes from C++ names and words (a
  generator method's struct from its class and its name, an Enum's descriptor `Color_type_`, a
  class's `Shape_hooks_` and tables, a protocol's `P_area_`) is joined by `Names.join`: an
  underscore between them, and a run of underscores where they meet keeps its first and spells
  the others `Zu` (`Account_Zucontextmanager_transaction` for `Account._contextmanager_transaction`,
  `Shape_Zuhooks_` for a class `_Shape`, whose C++ name is `Shape_`), so it holds no `__` either.
  A name the compiler composes from a class's name (an Enum's `Suit_str_`) is composed from
  its C++ name, so it is not escaped again. Code names a module function fully qualified, in
  its own module too (`::snk::pk::m2::name(r)`, `Cnames.func_cpp`): unqualified, a call also looks
  in the namespaces of its arguments' classes, where another module's function of the same
  name could match as well. Declarations and definitions stay unqualified.
- **Module variables** (SPEC.md 3.4):
  - **What a module can hold.** Any name its top assigns that is not a constant (a constant is `NAME: Final = ...` of literals and constants) is a module variable, of any type: tables (`NAMES: list[str] = [...]`, `LOOKUP = {...}`), objects (`HERO = Player("hero")`), the results of calls.
    - A `Final` whose value names a module variable is a variable too (`Y: Final = X + 1` with `X: int = 3`; `Ast_walk.module_var_names`), and so is one naming another module's variable (`from m import X`, `m.X`: the loader's `unit_.foreign`, the checker's from its bindings).
    - A variable holding a function (`F: Callable[[], int] = lambda: 1`) is called as `F()`.
    - An annotation types it. Without one, its first assignment does, and a body checked before the initialisation would need the annotation.
    - `X: Final = v` is X inferred from v, and `X: Final[T] = v` is `X: T = v`.
    - Its contents can change (`REGISTRY.append(p)`), and so can its binding: at the top, and in a function that declares it `global`.
    - A bare `x: int` is rejected: it binds nothing.
  - **Who reads it.** Functions and methods of the module, and other modules through `m.x` and `from m import x`.
  - **The initialisation.** Each module with variables, or importing a module that has an initialisation, gets one: the function `$init` (C++ `snk_h_init`), checked as the body of a function whose locals are the module variables (`Check.module_init`).
    - It runs the module's top once, under a static flag: its imports of the program's modules (the loader leaves a marker, `$import("m")`, where each was), its assignments and its other statements, in source order.
    - A top that raised runs again at the next import, as in CPython, which does not keep a module whose top raised: the flag is cleared when it raises.
    - Importing `a.b.c` runs the `__init__.py` of `a`, then of `a.b`, before `a.b.c` (`Front.parent_packages`), as CPython does; a package whose `__init__.py` is still running (it imports its own submodule) is not run again.
    - So the order is CPython's: an imported module's top runs before the next statement of the module importing it, and a diamond of imports runs one top once.
    - An import inside a function runs the module's initialisation where it is, at the first call that reaches it. The generated main runs `snk_h_start`: the first module's initialisation, then the main guard's function.
    - When statements of the initialisation follow the main guard, the guard's call runs where the guard is, inside the initialisation, as in CPython: the statements after it run after the call.
    - A module without variables gets nothing, and its C++ does not change.
  - **Its C++.** The variables are `inline T name{};` at namespace scope (also in the header form's header), private ones in the module's exported part too (MSVC does not define an inline variable of a module interface that is not exported; no other module may name it, `Restrictions`): after the classes, whose types they may hold, before the out-of-line methods, the generators and the functions.
    - A list, dict, set or frozenset (alone or in a tuple) starts null (`snakehead::list<T>::of_object(nullptr)`) and is allocated by its assignment in the initialisation: nothing is allocated during static initialisation, where it would be on the heap unrooted until the initialisation registers the tracer. A union holding None (`list[int] | None`) starts as None, another union as its first member's value (`Decls.var_decl`).
    - Every read and assignment names a variable fully qualified (`::snk::m::name`), in its own module too: in a method, a member of the class with the same name (a field, a method) would hide the unqualified name.
    - The top is the function `snk_h_top`. `snk_h_init` checks the flag, registers the tracer once, calls it, and clears the flag if it raised.
    - A method that reads one is defined out of line (`Module_order`).
    - Those holding references are roots of the collector: the module's `snk_h_trace`, which its initialisation registers (`snakehead::add_root_tracer`). An assignment shades the value (the write barrier), and a value stored into one escapes (`Escape`).
  - **Read before it is defined.** Where CPython's top would raise NameError, compiling rejects the program (`Check.check_init_order`). The statements checked are the initialisation's, then the main guard's call where it runs after them (what `main()` calls runs before the definitions after the guard). The code each statement runs is followed, and the reader is named:
    - the calls, a method's overrides in the subclasses, a constructor's `__init__` and a dataclass's `__post_init__` (its own or a base's);
    - the dunder methods an operation calls implicitly, only those it calls: `__hash__` and `__eq__` of a dict's or a set's keys (a literal's keys, `d[k]`, `d[k] = v`, `del d[k]`, `in`, `hash()`, `frozenset()`), `__eq__` and `__ne__` for `==` and `in` of a list, the order methods for `<` and the others and for `sorted()`, `min()` and `max()` (of the key's results when there is a key), the text methods for `str()`, `repr()`, `print()`, f-strings and `format()`, `__len__` and `__bool__` for `len()` and truth; all of them for the runtime's other operations on containers of objects. A value put in a dict or a list calls nothing;
    - a function value where it is called, not where it is made: at each call of a value (a call, or `map()`, `filter()`, a key function, a host function given it), every function whose value the top has made so far (a lambda, a nested def, a module function named as a value) whose type matches the call's. So a table of functions may read variables assigned after the table, as long as it is called after them.
  - These are rejected:
    - a read of a variable of the module that the top assigns only later (a read in the initialisation itself is rejected as a local's is);
    - a use of a name the top binds by a `def`, a `class`, a constant (`X: Final = ...`) or an import, of the program's modules or of the standard library's, before the statement that binds it: a call, a class in `isinstance()`, an Enum's member, `m.x`, `from m import x`, `math.sqrt`, a decorator. The loader records each use with its scope (`Ast_walk.top_uses`: it knows which names a local hides; a function's own import binds a local). Annotations are not uses: CPython evaluates them lazily, and a local variable's never. This follows CPython 3.14 (PEP 649); CPython 3.12 evaluates a top-level def's or class's annotations where the statement runs, so an unquoted forward reference there raises NameError under 3.12 but is accepted;
    - such a use in what a definition runs where it is, not when it is called (`Check.check_def_time`): a def's decorators and defaults (a top-level def's are a scope of their own, `Ast_walk.def_time`), a class's bases, decorators and body (its fields' defaults, its methods' defaults; the class's own name is not bound there yet), a constant's value;
    - a read of another module's variable before the import that runs that module's top: at the top, an import above (or one a module imported above runs); inside a function, also the function's own import.
    - a name the top both imports and assigns (`from lib import X`, then `X = 2`): "imported and assigned at the module's top", as in a function. The two modules' variables would be one.
  - Rejected conservatively, though CPython runs them: a call of a generator function at the top whose body reads a later variable (making a generator runs none of its body; the check follows the body where the generator is made, not where it is iterated).
  - **Statements at the top.** Besides assignments to names, the top may hold expression statements (`print(...)`, calls), `if`, `for`, `while`, `try`, `with`, `match`, `assert`, `raise`, and assignments to other targets (`a, b = ...`, `x += 1`, `t[i] = v`).
    - The names they bind are module variables, readable from other modules too: a `for` loop's target, a `with`'s `as`, a tuple or chained assignment's names (`A = B = []`, both bound to one list; `Front.statement_defs`). A name an `except ... as e` binds stays the initialisation's own: CPython deletes it after the handler.
    - The first module's main guard: one that only calls a function (`if __name__ == "__main__": main()`) is the start's call, as before, unless statements of the initialisation follow it: then the call runs where the guard is. One with any other body runs where it is, inside the initialisation (`Ast_walk.main_block`). Another module's main guard does not run.
    - A `with` whose target is a module variable stores the guard's parameter into it first, so the variable keeps the value after the block, as in CPython.
    - What stays rejected at the top: `del`, a bare `x: int` and `global` ("this statement at module level is not supported"), and an import inside an `if`, loop, `try` or `with` (a standard module is always there, so `try: import m except ImportError` has nothing to catch).
    - **A variable the top assigns only on some paths** (in one branch of an `if`, in a loop's body or as its target, in a `try`), then read by a function: a run-time difference resolved as CPython's. Where the top may leave it unassigned when a function reads it (a call at the top after the statement, the main guard's call, or any later call where the top's end does not assign it on every path: `Check.check_init_order`, following Defassign's paths), the variable has a flag, a bool module variable the top sets where it assigns it, and each read from a function tests it (`snakehead::module_var`): not set, CPython's `NameError: name 'S' is not defined` as a fault at the read, or `AttributeError: module 'm' has no attribute 'S'` for another module's (CPython raises ImportError at `from m import S` instead; here the fault is at the read). A variable every path assigns before any call can read it has no flag and costs nothing. A read in the top itself is still checked when compiling ("S may be used before it is assigned"; a compile-time difference: CPython raises NameError there only on the path that runs).
  - **`global`** (SPEC.md 3.4). `global x` in a function, a method, a generator or a nested function makes `x` the module's variable there: read and assigned where it is (`Check.make_scope`).
    - `x` must be a variable of the function's own module, given a value at the module's top, which types it. A name the top does not assign, a `Final` constant, and a function, class or import are rejected when compiling (`tests/rejects/global_*.py`); CPython would create the global, but it would have no declared type.
    - A call may now rebind a module variable, so a read of one that some function rebinds is not stable against a call: the lowering evaluates it into a temporary where a later call could change it (`Hir.rebound_vars`, `Cpp_shape.stable`), keeping Python's order.
    - **`from m import x` copies.** When some function of `m` rebinds `x`, `from m import x` at the top makes `x` a variable of the importing module, assigned `m.x` where the import is (`Front.rebound`): later rebindings in `m` are not seen, as in CPython. Otherwise the import names `m`'s variable itself, which is the same while nothing rebinds it after `m`'s initialisation. Inside a function, `from m import x` of such a variable is rejected (a compile-time difference: CPython copies the value it has when the import runs; read `m.x`, or import it at the top; `tests/rejects/modules/import_rebound_in_function.py`).
    - CPython's compile-time SyntaxErrors are compile-time errors here too, with its text: a use or an assignment of `x` written before `global x` in the same function ("name 'x' is used prior to global declaration", "name 'x' is assigned to before global declaration", `tests/rejects/global_after_use.py`, `global_after_assign.py`), and a parameter declared global ("name 'x' is parameter and global").
    - The order check counts what the functions a statement of the top calls assign through `global`: a variable such a call assigns is assigned from that statement on, on some paths, so a later read from a function is checked at run time (its flag, which the function sets too; `tests/cases/global_set_by_call.py`). A read in the top itself before the top's own assignment is rejected, saying that such a call is not followed (`tests/rejects/global_set_early.py`; CPython reads the function's value there).
    - A method that reads or assigns a module variable is defined out of line (`Module_order`).
  - `tests/modules/tables` covers these: a diamond, reads during another module's initialisation, a module imported only inside a function, a value class, `Final` tables, a private variable. `tests/modules/initorder` covers a class whose members have the variables' names, a top that raised imported again, a `Final` of a variable and of another module's, a variable holding a function, tables of functions called after the variables they read, keys and a sort whose `__eq__` reads a later variable, a union starting as None, a frozenset, a local annotation naming a later class, and statements after the main guard. `tests/modules/toplevel` covers the statements: loops, tuple and augmented assignments, `if`, `try`/`finally`, `with` and `except` in another module, a main guard with more than a call, and a package's `__init__.py` run before its submodule. `tests/rejects/module_var_*.py`, `module_def_later.py`, `module_class_later.py`, `module_class_isinstance.py`, `module_enum_later.py`, `module_guard_def_later.py`, `module_statement.py`, `module_default_later_const.py`, `module_default_enum_later.py`, `module_decorator_later.py`, `module_class_own_default.py`, `module_stdlib_later.py` and `tests/rejects/modules/var_before_import.py`, `default_before_import.py`, `field_before_import.py`, `final_before_import.py`, `import_assign_top.py`, `import_assign_top_later.py`, `use_before_import.py`, `use_through_import.py`, `assign_other_module.py`, `aug_other_module.py` and `del_other_module.py` cover the rejects.
- **Import cycles** (PR 4a checks them, 4b compiles them; the maintainer decided
  that they are accepted in CPython's order, SPEC.md 3.4). The loader accepts an import of a
  module still being loaded (CPython finds it partly initialised in `sys.modules`). A name
  of such a module that does not resolve yet (a re-export its top binds after the import that
  closed the cycle) is left out (`Front.Defer`), and every module so left is loaded again once
  the first module is, until nothing is left (`Front.settle`); a pass that resolves nothing
  more is the last, where such a name is an error ("cannot import name x from m" when the
  cycle's modules import it from each other). The cycles are the strongly connected
  components of the imports, at the top and inside functions (`Front.cycles`). A module alone
  is checked as before; a cycle's modules are checked together once its last module is loaded,
  phase by phase (`Check.check_cycle`, `Check.module_phases`): Enums and class names, then
  bases, aliases and constants, then members, then the class checks, then the module
  variables, then signatures, then every member's initialisation, then every member's fields
  (from the `__init__`s), then the bodies, then the per-module checks.
  Each member's checker state is saved between its phases. Before each phase a member sees
  the names the others have declared since; one used before its member declares it (an
  unannotated variable typed by a member checked later, in the order of initialisation) asks
  for an annotation (`Context.cycle_not_ready`, D9 of the plan). A
  member's variables are declared before the members' signatures (a phase of their own,
  `p3c`), so that a parameter's or a method's default may read another member's annotated
  variable: the read is guarded where the def runs, as any read while that member is
  initialising (4c below, `tests/cycles/paramdefault`). A default reading its *own* module's
  variable is still rejected (`Decl.in_def_time`, as in a module alone). Every member of
  a cycle gets an initialisation function, even an empty one, which the others' imports run.
  Another member's initialisation may need a class's fields before that class's own module
  reaches its fields phase: `Check.ensure_fields` checks the `__init__` in the class's own
  module and file, and its method closures are appended by that module's own bodies
  phase (`Context.foreign_method_closures`). `snakehead check` accepts cycles.
  - **One C++ unit per cycle** (4b, `Cycle_unit`, `Build.generate`). A cycle's members share
    one interface unit, `<first member>.cycle_` (`.cppm`, or `.hpp` in the header form; D4 of
    the plan, decided; a module of that name is rejected as a collision). Each member keeps
    its own implementation unit (`module <first>.cycle_;`, or its `.cpp` including the merged
    header), and gets a forwarding module (`export module m; export import <first>.cycle_;`)
    or header, so importers still write `import m;`. The merged interface interleaves the
    members' declarations atom by atom (a class, a function, a constant...): every class is
    declared first, then an atom comes after the atoms of the cycle's other namespaces its
    text names (a pointer to a class needs only the declaration). When no order exists (two
    values that need each other's full type), the cycle is rejected, suggesting to move one
    into a module outside it (`Cycle_unit.Order`). The unit stands in the program's order at
    its last member, so modules imported by any member come first.
  - **Reads of a partly initialised module are checked at run time** (PR 4c,
    `Front.cycle_guards`, `Guards`). The analysis follows the tops in CPython's order (a
    module started by an import runs until its own import of a running module), and finds
    each read of a member's name the reader cannot know is bound: in the top, at a
    `from m import x`, through a function the top calls (followed through calls, methods of
    the cycle's classes, constructors, callbacks whose type may match), at a `def`/`class`
    statement (defaults, decorators, bases), and through a function-level import. The code
    a statement runs is followed into every module, also those outside the cycle, by a
    breadth-first walk over what runs what, so each node is visited once and the phase stays
    linear (`tests/cycles/*`, `Syntax.Timing` phase "cycle guards"). Each such read gets a
    guard before it:
    - Each member whose names are read so gets a progress mark (D5, provisional): a module
      variable that its top sets to the line of each top-level statement before it runs, and
      to `INT_MAX` when the top finishes; a raise keeps the value. A name bound by the top
      statement at line L is bound when the mark is past L. A name bound only inside a compound
      statement uses its flag (`Check.set_flags ~want`) instead, and so does one some
      function assigns through `global x`: its flag is set at every store, at the top and in
      the module's functions (`tests/cycles/globalset`).
    - A guard raises CPython 3.14's error, catchable (D2 (b), decided): `NameError` for a
      bare name of the running module, `AttributeError` for `m.x`, `ImportError` for
      `from m import x`. The texts are CPython's two forms: the shadowing hint ("consider
      renaming '<path>' if it has the same name as a library you intended to import") for an
      undotted module in the program's first directory, and "partially initialized module ...
      (most likely due to a circular import)" otherwise. The path is the one tracebacks give,
      relative to the project (D3). A read the order shows always fails
      still raises at run time, and is also warned of (D1, below).
    - **D1's warning** (`always-raises`, Warnings below), where the read is certain to fail on
      the path the tops take, never on a maybe. `cycle_guards` notes it while it follows the
      tops from the first module (not a cycle entered from a function, nor a dynamic cycle),
      and only while every top-level statement run so far, in any module, is inert: no call
      but the built-in `print`, no compound statement, decorators only `dataclass`,
      `staticmethod` and the like (so the import statements at the tops are all that decides
      the order, and no object of the program's classes exists for an operator to run code
      of). The read is a statement's own at its module's top: `from m import x` as the
      statement itself, or `m.x` evaluated before anything in the statement may call or branch
      (not in a conditional expression's branches, after `and`/`or`, in a comprehension past
      its first iterable). `m` is running at a statement, and `x` is bound at its top only
      later (`bound_line`), by no statement up to the running one (in their blocks either),
      by no function (`global x`), and is no submodule; and `m` has no `__getattr__` of its own
      (PEP 562: a module-level `__getattr__` or `__dir__` is rejected, `tests/rejects/module_getattr.py`).
      The first such read ends what is sure:
      the top stops there. The text names the module, the name and the line binding it
      (`tests/warnings/init_import`, `init_attr`; `init_maybe` gives none).
    - A read whose type can be copied is evaluated into a temporary after its guards
      (`Comp`); otherwise, and for a call or a value struct, the guards stand before the
      statement holding the read (an approximation of the order of evaluation within that
      statement). A function-level `from m import x` is guarded after the import's marker
      (or before the statement when the marker is elided, as for a module already imported).
    - A cycle where code that runs during initialisation holds a function-level import that
      may start a member (one some statement running code has seen not started) is dynamic:
      the order is not known when compiling, so every read of a member's name from that code
      is guarded (`tests/cycles/dynamic`). An import of a member already started everywhere
      changes nothing.
    - While only one member is still initialising, a read of its variable from another
      module's code (`m.x`, CPython's AttributeError) is guarded too
      (`tests/cycles/solo`); `Check.check_init_order` leaves it to the guard in a cycle, and
      keeps rejecting the module's own functions' reads (CPython's NameError) as without a
      cycle. Whether the reader's own name for the module (`import m`, `from m import x` at
      its top) is bound yet is not checked: a read before that import statement finishes is
      CPython's NameError, here the read module's check (SPEC.md 3.4, "Modules").
      Which records a read, by the states of the other members where a statement runs code
      (running, finished, not started), is tabled at `check_stmt`.
    - Still rejected when compiling (`Build.check_cycle_reads`): `from m import *` of a member
      that is still initialising (`tests/cycles/star`).
  - **`from m import x` inside a cycle copies** a module variable (D6):
    when `m` is still loading where the import is, the importer gets its own variable,
    assigned `m.x` at the import (`Front.cycle_variable`, copy path); a later
    rebinding in `m` is not seen, as in CPython (`tests/cycles/copied`). A def, class or
    constant stays an alias. Inside a function, the import copies too, into a local assigned
    after the import's marker (`Front.fn_copies`, `tests/cycles/fncopy`).
  - Initialisation follows CPython: each member's `snk_h_init` sets its flag and then runs
    its top, and an import inside it runs the imported member's, as between modules outside
    a cycle.

  `tests/cycles` (cycles_test.py: check, cpp or the expected rejection, CPython's output),
  the cycle programs of corpus_test (two and three modules, a package and its `__init__.py`,
  classes, a function-level import, re-exports, a self-import, inference, run-time error
  locations in both members), goldens for `plain` and `cyclepkg` (both forms for `plain`),
  cache_test's cycle steps and `tests/rejects/modules/reexport_loop.py`, `cycle_var_type.py`,
  `cycle_a.py` and `self_import.py` cover them. A package whose `__init__.py` defines a name that is also one
  of its submodules is rejected (one C++ namespace would hold both).
- **What is compiled.** The loader rewrites `m.x` into a name the checker sees bound to `x` of
  module `m`, then follows the names the roots use across modules: only what the program
  reaches is checked and compiled, as for one module. Another module's main guard does not run.
  The modules are checked with the imported ones first, so a module sees the signatures of the
  ones it imports.
- **Effects over the whole program.** The raises, faults, allocation and escape summaries are
  computed for all modules at once (`Passes.analyse`, in its stated order), since a subclass in
  an importing module can override a method of the imported one (the method becomes virtual
  in its own module, and a call of it may raise or fault as the override does). `snakehead check
  --effects` and `--escapes` print each
  module's lines under its file.
- **Private names stay private.** Names starting with `_` (or not in `__all__`) are not exported
  from their C++ module, so another module that uses one is rejected: `from m import _x` where
  it is used, or a module whose C++ would name another's private definition
  (`Restrictions.private_names`): a value of another module's private class (a public function
  returning one: any expression, local, parameter or field of that type), a call of its
  private function, its private constant (a default argument filled in), a private Enum's
  member.
- **Errors and tracebacks** name the module's file. An uncaught exception of a class from
  another module prints as CPython prints it, `inventory.StockError`.
- `tests/modules/`: `zoo` (a first module beside a package and a module), `arcade` (a whole
  package with relative imports), `shelf` (star imports, imports inside functions, names
  hiding modules, a module on snakehead.build's paths) and `names` (`__name__` and
  `m.__name__`, a submodule of `names.kin` importing its sibling while the package loads); `tests/hosts/counter/report.py` is two
  modules against one host API, whose stub they share; `tests/rejects/modules/` the rejects
  (`self_import.py` and `assign_name_imported.py` among them, with
  `tests/rejects/module_assign_name.py`).

## Standard modules

Which parts of CPython's standard library Snakehead supports is decided. A
supported module is Snakehead source shipped with the compiler in `stdlib/` (`Stdmods`):

- **Found as the program's own modules are.** `stdlib/` is the last directory of the search
  path (after the program's directory, snakehead.build's `paths=` and `SNAKEHEADPATH`), found upward
  from the executable (or the current directory) as the runtime is, or given by
  `SNAKEHEAD_STDLIB`. A module of the program named like a standard module comes first, as it does
  for CPython (its script directory is first on `sys.path`). Its C++ is generated and compiled
  with the program's, only what the program reaches; the build cache keys it as any module's
  (its file is among the inputs, its directory among the search path's).
- **Typed for mypy --strict** (`tests/mypy_test.py` checks `stdlib/` as a package of its own:
  mypy refuses a top-level `abc`), and the same signatures as CPython's or narrower, never
  `Any`. They raise CPython's C code's exceptions and messages as any module may (Raising a
  built-in fault, below). A standard module may write one thing user code may not yet
  (`Stdmods.in_std_module`): `Iterable[T]` parameters, which are iterators: a call passes a
  list's, a tuple's or a str's iterator, as CPython's C code calls `iter()` on what it is given.
  A call of a standard module's function also passes an int (or a bool) where it takes a
  float, and a bool where it takes an int, converted (`math.sqrt(2)`, `math.floor(True)`,
  `math.nextafter(1, 2, steps=True)`), as CPython's C code converts it, and without a warning:
  CPython converts there too, so nothing differs. A user function's float parameter takes an
  int too since (mypy's promotion), but with a cpython-diff warning (CPython keeps the int,
  which prints as `2`, not `2.0`; `tests/warnings/std_float.py`). A list literal for an
  `Iterable[T]` parameter of ints or floats has each item converted as above
  (`math.fsum([1, 2.5])`, `math.fsum([True, 2])`, `math.dist([1, 2], [4, 6])`), a list of ints
  or bools (`math.fsum(ints)`) is passed as a copy of its items as floats, and a fixed tuple (a
  literal or a local: `math.dist((0.0, 1.0), p)`) as a list of its items, each converted. Still
  compile-time errors, where CPython iterates: a set or a frozenset for an `Iterable` parameter
  (`math.fsum({1.0, 2.0})`: a set's order is CPython's hash order, which compiled code does not
  reproduce), a dict, and a generator expression. Known gap: a standard function
  called through a value (`f = math.sqrt; f(2)`) converts its int with the warning a user
  function's gets, as the value no longer says where the function is from.
  **Overloads are tried in order** (as mypy does) and an int is accepted where a float is, so
  an overloaded standard function (`floor`, `ceil`, `trunc`, `log`) declares its
  int overload before the float one (`stdlib/math.py` says so where the first is): the other
  way round every int would take the float one.
- **Functions of the runtime's** (`Stdmods.externs`). A standard module declares a function
  whose body is C++ of the runtime's with `@cpp` (`from snakehead import cpp`, the decorator of
  host stubs) and a body of `...` (mypy's `empty-body` is disabled in such a module):

  ```python
  @cpp("snakehead::math::erf", raises=False, pure=True)
  def erf(x: float, /) -> float: ...
  ```

  Its signature is checked as any function's; a call of it is the C++ function's call itself,
  with the arguments in parameter order (a `Builtin Runtime` with the facts the decorator gives:
  `raises`, default True: whether it may raise; `pure`, default False, otherwise its calls keep their order among
  themselves, as the clocks' do), and the function as a value is a function whose body is that
  call. It is neither generic, a generator nor async, and takes no `*args`. A runtime function
  that can fault is inline (`SNAKEHEAD_INLINE`, in `runtime/include/snakehead/modules.hpp`), so
  the fault is reported at the caller's line as for a built-in; the others are in
  `runtime/src/math.cpp` and `modules.cpp`. Only a standard module may write `@cpp` on a
  function; user code meets C++ through host APIs.
- **`@contextmanager`** (C7, `Syntax.Ctxmgr`) is rewritten right after the module is
  parsed, before its imports are resolved: the decorated function (found by the module's own
  `from contextlib import contextmanager` or `import contextlib`) becomes its generator
  `_contextmanager_f` (with a number after it where the module spells that name already), with
  the same parameters and no defaults, annotated `Generator[Y, None, None]` for `Iterator[Y]`
  or `Generator[Y]`, placed first and at the decorator's place (the generator of a nested
  function is a closure the wrapper calls; warnings are keyed by place), and a function `f` of
  the same parameters that returns `_GeneratorContextManager[Y](_contextmanager_f(...))` (a
  method: `self._contextmanager_f(...)`), the class imported under a hidden name (`$...`) and
  `Generator` under its own. A `Generator[Y, S, R]` whose S or R is not None is a compile-time
  error naming it (typeshed takes any `Iterator[T]`; CPython sends None and drops the return
  value, but the class takes a `Generator[T, None, None]` until None can be a class's type
  argument). `Iterator[None]` gives
  `_GeneratorContextManagerNone`, a copy of the class for None (None as a type argument is not
  supported yet), and `nullcontext()` with no argument is `_NullContext()` for the same reason.
  stdlib/contextlib.py's `__exit__` is CPython's: the body's exception is thrown into the
  generator (`throw()`) and what comes back is compared by identity. Those classes are in its
  `__all__`, which CPython's does not list, since only names in `__all__` are exported from a
  C++ module. `contextmanager` used otherwise than as a decorator, on an async def, with other
  decorators, on a function without a yield (CPython fails when it is entered) or without its
  result annotated (inference would need the yield type before the rewrite) is a compile-time
  error. The generator is never dropped unfinished once entered (its `__exit__` finishes or
  closes it), so the warning of 8.1 item 1 is not given for it (the rewrite records it,
  `Ctxmgr.is_generated`). An exception class used as a
  value (`suppress(KeyError)`) is its type object, a `type[BaseException]`, and `issubclass()`
  of such values compares them at run time (`snakehead::is_subtype`).
- **Module constants** may be `float("inf")`, `float("-inf")`, `float("nan")` (`math.inf`,
  `math.nan`), in any module (`INF: Final = float("inf")`).
- **A module's namespace** is its dotted C++ module name under the program's root namespace
  `snk` (`Hir.namespace_of`: `::snk::geometry::vec::Vec`), so that a namespace at global
  scope cannot meet the C library's names (`dup2` in `<unistd.h>`, a macro such as `errno`).
  `snk` holds no `__` (C++ reserves those names) and is not the runtime's `snakehead` (a module
  named `str` would be `snakehead::str`, the runtime's class). The standard module `time`
  (`::snk::time`) and a module of the program named `time_.py` (`::snk::time_`) are two
  namespaces. The C++ module and its files keep the module's Python name (`dup2.cppm`,
  `export module dup2;`), but for `main.py`, the C++ module is `snk_u_main` (the entry point's
  file), and for `snakehead_impl.py`, `snk_u_snakehead_impl` (the runtime's implementation unit
  is built to `snakehead_impl.o`, and the module's object was the same file before); their
  namespaces are `snk::snk_u_main` and `snk::snk_u_snakehead_impl` (`Names.escape`, which
  reserves nothing since; before, the module name was `__snk_u_main`). clang keeps
  `-Wno-reserved-module-identifier` for a module named `std` and digits (`std2.py`), which clang
  reserves for the standard library's modules and Snakehead does not rename.
- **A fault inside a standard module** is reported at its line in `stdlib/` (CPython's heapq,
  bisect, itertools and functools are C, so its traceback names the caller's line instead);
  the exception type is CPython's (`tests/expect/stdlib`). The maintainer accepted this as a
  documented difference (decision 5).
- **Licence notices**. The default is Snakehead's own code that
  follows CPython's documented behaviour; CPython's code may be taken where it fits the subset.
  A module that takes or closely adapts it says so at the end of its docstring: the CPython file
  and version, the copyright lines of that file, "Copyright (c) 2001 Python Software Foundation;
  All Rights Reserved", the licence by its repository path (`snakehead/stdlib/LICENSE-CPYTHON`,
  CPython's whole LICENSE) and a short list of the changes. The docstring travels into the
  generated C++, so the notice does too (hence a path, not "beside this file"). The runtime
  does the same in comments (`runtime/LICENSE-CPYTHON`, and `runtime/LICENSE-UNICODE` for the
  Unicode tables, which `tools/unicode_tables.py` writes with the notice); code CPython itself
  carries under another licence (MT19937, csiphash, unicodeobject.c's Secret Labs notice) keeps
  that notice verbatim. The canonical texts are in the repository's `licenses/`;
  `tests/licenses` checks the copies. Today: bisect, functools (reduce), heapq, itertools,
  math and textwrap, and in the runtime math's C++ (`src/math.cpp`, `modules.hpp`).
- **THIRD-PARTY-NOTICES.txt** . A program contains the runtime and the standard modules
  it imports, so it carries their notices: `snakehead build` writes `THIRD-PARTY-NOTICES.txt`
  beside every executable (and beside a WebAssembly build's `.js`), on every build. It is the
  runtime's `runtime/THIRD-PARTY-NOTICES.txt` followed by the project file's `notices(...)`
  files (a host's own, such as the engine's). `from snakehead import third_party_notices`
  gives a program the same text for a credits screen (compiled: the runtime's part, then what
  each host added with `snakehead::add_third_party_notices`; under CPython: the runtime's part,
  the copy in the `snakehead` package). The files and `runtime/src/notices.cpp` are generated
  by the repository's `tools/notices.py` from one manifest, `licenses/notices.toml`, which
  names every adapted piece with its source and changes; `tests/licenses/test_notices.py`
  checks that they are current and that every file bearing a notice is listed. Whoever ships
  a program keeps the file with it (the licences ask for the notices in binary
  distributions).
- **The modules** (`tests/cases/std_*.py` against CPython):
  - `math`: all of CPython 3.14's `math` but `prod` and `sumprod`. The float functions are
    libm's through the runtime (`snakehead::math`; : libm differences are accepted
    environment differences; `gamma` and `lgamma` differ from CPython by an ulp on every
    platform, since CPython computes them itself: SPEC.md 8.1 item 11), with mathmodule.c's errors and 3.14's messages: a ValueError for
    a domain error (`expected a nonnegative input, got -1.0`, `math domain error`), an
    OverflowError for a result too large (`math range error`); the special values as CPython
    handles them itself (`pow`, `fmod`, `ldexp`, `frexp`, `modf`, `gamma` and `lgamma` at
    their poles). `floor`, `ceil` and `trunc` of an int give the int itself (overloads), of a
    float an int (CPython's errors for an infinity and a nan; past 64 bits an OverflowError, as
    any conversion to int). `hypot` and `dist` are CPython's `vector_norm`, `fsum` its exact sum (Shewchuk's
    partials and its round-half-even correction), `isclose`, `degrees` and `radians` CPython's
    formulas; `factorial`, `gcd`, `lcm`, `isqrt`, `comb` and `perm` are written in the module
    with CPython's argument checks, their results past 64 bits CPython's wrapped modulo 2**64
    (`comb` by Legendre's formula, no division of a wrapped product; `lcm` exact for two
    arguments; SPEC.md 8.1 items 11 and 20; Integers below). `fma` is 3.13's (`tests/cases/std_math_fma.py`, `# python: >= 3.13`).
    Narrower: `dist` and `fsum` take lists, tuples (fixed or `tuple[float, ...]`) or iterators
    of floats; `floor`, `ceil`, `trunc` and `log` (overloaded: `log(x)` and `log(x, base)`)
    cannot be used as values yet (a compile-time error, as for any overloaded function). A fault
    of a function written in the module (`fsum`, `factorial`, `floor` of a float) is reported at
    its line in `stdlib/`, as for heapq; so is a fault of an `@cpp` function used as a value
    (`f = math.sqrt; f(-1.0)`), at its `def` line in `stdlib/math.py`, where called directly
    it is reported at the caller's line. `log`, `log2` and `log10` of a number not above zero
    name it as of a float (`expected a positive input, got 0.0`), also for an int, where
    CPython's text of an int has no value (`math.log(0)`: the int is converted at the call).
  - `time`: `perf_counter`, `perf_counter_ns`, `monotonic`, `monotonic_ns` (one monotonic
    clock, C++'s steady_clock, as CPython's on Linux), `time`, `time_ns` (the system clock) and
    `sleep` (blocking, with CPython's errors: a ValueError for a nan or negative length, an
    OverflowError for one whose nanoseconds pass 64 bits, about 292 years, infinities included;
    CPython's texts, the same on Linux and Windows: `timestamp out of range for platform time_t`
    for a float, `timestamp too large to convert to C PyTime_t` for an int, which is checked as
    one, not through a float: `sleep` is one `@cpp` function taking `int | float`, so a fault
    is reported at the caller's line). **For when WebAssembly builds of programs land** (
    not implemented): `time.sleep` in a web build is to be a
    compile-time error with a neutral message (naming no host), not a wait that a host provides.
  - `traceback` (E3, SPEC.md 4.2): `format_exception`, `format_exc`, `print_exception`,
    `print_exc`, `format_tb` and `extract_tb`, with `FrameSummary` (`filename`, `lineno`, `name`,
    `line`), written in the module after CPython 3.14's `StackSummary.format` and
    `TracebackException` (the chain from the first cause or context, `_seen`, the notes a line
    each, `[Previous line repeated N more times]`). The entries are the exception's
    `__traceback__`; a frame's name, file and source line come from the runtime (`@cpp`:
    `traceback_name`, `traceback_filename`, `traceback_source`), as a script cannot read
    `tb_frame`, and `str(e)` is `exception_report_str` (the class's own `__str__`,
    `<exception str() failed>` when it raises). The text is CPython's less SPEC.md 8.1 item 4 (no
    caret lines, the paths the build names, one line of a statement over several), with a
    `cpython-may-diff` warning once per module at the first call (`tests/warnings/traceback_text`).
    Narrower than typeshed: `format_exception(exc, /, *, limit, chain)` and `print_exception`
    take the exception (or None) alone, not `(type, value, tb)`; no `file=` (they write to
    stderr; `print_exc`'s `chain` is keyword-only so that a positional `file` is not taken for
    it); `extract_tb` gives a `list[FrameSummary]`; `sys.tracebacklimit` is not read; a
    `FrameSummary` a script makes without a line has `""` (no linecache; None without a
    lineno), a given line is its first line stripped, as CPython's `line`; two compare equal by
    filename, lineno and name (CPython's `__eq__`, the locals always None) and are unhashable.
    Each part left out is a compile-time error "... is not supported by Snakehead yet (SPEC.md
    4.2)": the module's other names (`print_stack`, `StackSummary`, ...; `Front.no_name`),
    `file=`, the `(type, value, tb)` form, `StackSummary.format` on `extract_tb`'s list,
    `end_lineno`, `colno`, `end_colno` and `locals`, unpacking or indexing a `FrameSummary`, and
    comparing one with a tuple (Snakehead's `__eq__` takes its own class). Tests:
    `tests/cases/std_traceback.py`, `tests/rejects/traceback_*.py`,
    `tests/reports/rep_traceback_module.py`, `rep_tb_reread.py` and `rep_tb_shared.py` (dev and
    release; print_exc's stderr compared by the report normaliser).
  - `heapq`: `heappush`, `heappop`, `heapify`, `heapreplace`, `heappushpop`, `nsmallest`,
    `nlargest` (of any iterable, without `key=`), `merge` (without `key=`; CPython's heap of
    `[value, order, ...]` entries, so equal values keep their iterables' order), and 3.14's
    `heappush_max`, `heappop_max`, `heapify_max`, `heapreplace_max`, `heappushpop_max`
    (`tests/cases/std_heapq_max.py`, which `corpus_test.py` skips under an older CPython: its
    first line `# python: >= 3.14`), CPython's sift algorithms. `nsmallest` and `nlargest` take
    CPython's paths: `min()` (`max()`) for `n == 1`, `sorted()` for `n` at least the length,
    else CPython's heap of `(element, order)` entries (indices on `merge`'s sifts), compared by
    value as SPEC.md 4.3 row 8 decides: the elements unless they are equal (`==`), then the
    orders; the entries are sorted at the end through float ranks (an entry whose element is
    not equal to itself, a nan, keyed by a nan), which makes the comparisons CPython's
    `result.sort()` makes, with the same outcomes. Known gaps, with a nan: on the heap path
    CPython takes the same nan object in two entries as equal (identity first) and compiled code
    takes it as unequal, so a nan that is one object several times in the input (one `nan`
    variable appended twice) may come out elsewhere; distinct nan objects come out as CPython
    puts them (SPEC.md 8.1 item 13, row 8); an
    iterable with no `len()` (a generator) takes `sorted()` where `n` is at least its length,
    where CPython takes the heap path, so with a nan the order may differ; `merge` compares its entries'
    values with `==` and then their order, where CPython compares `[value, order, ...]` lists,
    which take the same nan object as equal (identity first) and a different nan as unequal,
    so a nan that is one object in several inputs may come out in another order (compiled
    code has no identity of floats).
  - `bisect`: `bisect_left`, `bisect_right`, `bisect`, `insort_left`, `insort_right`,
    `insort` (lists, without `key=`).
  - `itertools`: `count` (ints), `cycle`, `repeat`, `chain`, `islice`, `accumulate`,
    `pairwise`, `batched`, `takewhile`, `dropwhile`, `filterfalse`, `compress`, `tee`,
    `product`, `permutations`, `combinations`, `combinations_with_replacement`, with CPython's
    argument checks when the function is called. The combinatoric ones give `tuple[T, ...]`.
    `groupby` (of `snakehead.Ordered` elements, a key giving their type; a group ends when
    groupby advances, CPython's id check), `zip_longest` (two iterables of one type) and
    `starmap` (a function of two arguments, over pairs): narrower than CPython's, which
    `### What names, and where it stands` lists. A call of one written where all its elements
    are taken at once (`list(itertools.islice(xs, 2))`, `sorted(permutations(xs))`) takes them as
    a call through a variable does: a function giving an iterator is an iterator argument
    (`Check.iterator_arg`; `tests/cases/std_itertools_inline.py`).
    `groupby` compares keys as CPython does, the same object first and then `==`: a key is
    the same object as the group's only while no element was read since the group began, so
    a nan key ends its group as in CPython. Known gap: a list holding one nan object several
    times in a row is one group in CPython (identity) and one group per element compiled; the
    same holds when the key function returns one shared nan object (`key=lambda x: nan`).
  - `functools`: `reduce` (`initial` by position or, as in CPython 3.14, by keyword).
  - `reduce` and `islice` count their optional arguments with `*args` (no value
    of the argument type stands for "not given"). typeshed gives them overloads, so mypy
    rejects a call of the wrong arity; `Check.std_counted_args` rejects it too when the call
    writes every argument out, with CPython's TypeError text. With a `*` argument the count is
    known only when the call runs, and the function raises CPython's TypeError (mypy accepts
    such a call). `tests/cases/std_counted_args.py`, `tests/rejects/reduce_arity*.py`,
    `islice_arity_*.py`.
  - `operator`: `lt`, `le`, `eq`, `ne`, `ge`, `gt`, `add`, `sub`, `mul`, `truediv`, `floordiv`,
    `mod`, `neg`, `pos`, `abs`, `and_`, `or_`, `xor`, `invert`, `lshift`, `rshift`, `index`,
    typed for the values snakehead's operators take; `contains`, `countOf`, `indexOf` (CPython's
    ValueError), and `getitem`, `setitem` and `delitem` of lists. Known gap: `contains`,
    `countOf` and `indexOf` compare
    with `==` alone, where CPython also matches the object itself, which only a nan shows
    (`operator.contains([x], x)` of a nan `x` is True in CPython and False compiled).
  - `abc`: `ABC` and `@abstractmethod` (the compiler knows the decorator). Instantiating a
    class that leaves an abstract method unimplemented is CPython's TypeError at compile time,
    with its message (the names sorted); as mypy, whether or not the class derives from ABC.
    An abstract method's body may only say that it is abstract (`...`, `pass`, a docstring,
    `raise NotImplementedError`); compiled, it is a NotImplementedError fault.
  - `string`: the constants, `capwords` and `Template` (the default pattern; Standard modules).
  - `statistics`: `median_low`, `median_high`, `mode`, `multimode`, `fmean` and
    `StatisticsError` (a `stdlib/` module; Standard modules).
  - `textwrap`: `dedent` and `indent`, CPython 3.14's code.
- **Unsupported modules** : importing `os`, `io`, `pathlib`, `subprocess`, `socket`,
  `shutil`, `tempfile`, `signal`, `asyncio`, `threading`, `multiprocessing` or `concurrent`
  but `concurrent.futures` (at the top or inside a function), or calling `open()`, is an error
  that says what to use instead: what Snakehead offers (`concurrent.futures.InterpreterPoolExecutor`
  (Jobs), `async def` and `await` of a host API's
  awaitables), or a host API, a stub named in snakehead.build, for files, storage and the
  network. It names no host: Snakehead depends on none. The loader and the checker know nothing of these modules; the driver replaces their
  error at such an import with that one (`Stdmods.explain`). A module of the program named like
  one of them is an error too (CPython imports its own os and io before the program runs).

What the modules needed of the language, generally available now:

- `snakehead.Ordered`, a type parameter bound (`def smallest[T: Ordered](xs: list[T]) -> T`): the
  types `sorted()` orders (int, float, str, bool, fixed-width numbers, tuples of int, float,
  str and bool), compared with `< <= > >= == !=` (C++'s operators, which order them as CPython
  does); `sorted()`, `sort()`, `min()`, `max()` and sort keys take such a parameter. Under
  CPython and mypy it is a Protocol with `__lt__`, `__le__`, `__gt__`, `__ge__`.
- A generic call reads its type parameters' bounds in the callee's module (a bound the caller
  does not import was an unknown type).
- `X | None` parameters of generic functions may default to None (typed at each call); `T |
  None` of a type parameter is a union; `Callable[...] | None` is a null `snakehead::fn`, and a
  lambda or a generic function may go where one is expected.
- A generic parameter that is a union with None (`T | None`, `list[T] | None`, `C[T] | None`)
  binds its type parameter from the argument's member that is not None; a None argument binds
  nothing, and an argument that is itself a union with None binds its other members (`int |
  str | None` gives T = `int | str`). A type parameter bound to a union, an optional or
  an object makes `T | None` one flat union, as Python's is (`int | str | None`, `Node | None`);
  the C++ template's parameter is `std::variant<T, std::monostate>`, so the call passes the
  argument nested (`snakehead::nest_union`) and takes a `T | None` result back flat
  (`snakehead::flat_union`). This is done for a parameter or result that is `T | None` itself,
  of a generic function (not a method). Elsewhere, with T bound to a union, an optional or an
  object, `T | None` is a compile-time error at the call (`Check.none_of_flat_unions`;
  CPython runs it): nested in another type (`tuple[T | None, int]`, `list[T | None]`,
  `Callable[[T | None], int]`), and anywhere in a generic method's parameters or result
  (`tests/rejects/generic_none_union_nested.py`, `generic_method_none_union.py`,
  `generic_method_none_object.py`).
- A lambda whose parameter types are still open, and a generic function given as a value, are
  checked after a generic call's other arguments, which may fix them
  (`takewhile(lambda x: x < 5, xs)`, `reduce(operator.add, xs)`); evaluation order is
  unchanged.
- str module constants (`NAME: Final = "..."`, literals and str constants joined by `+`): read
  as the literal where they are used, so they need no C++ object.

### What names, and where it stands

Each function names under "Already partly supported", Tier 1 and Tier 2 was compiled as a
small program of its own (`snakehead run`, clang, dev profile) and its output compared with CPython
3.14's; every probe program passes mypy --strict (on `0.2` with the heapq, itertools,
operator, string and textwrap additions above). **works**: the same output as CPython; **narrower**: works
for the types given; **stdlib**: can be written in `stdlib/` as the language is; **compiler**:
waits on the compiler (what for, in brackets). The probes used ordinary values: none gave other
output than CPython's, but that does not make every row exact. The known gaps above give other
output or fault where CPython does not: heapq's `merge` with a nan that is one object in several
inputs, `nsmallest` and `nlargest` with a nan that is one object several times on CPython's heap path, `groupby` of one nan object repeated,
operator's `contains`, `countOf` and `indexOf` with a nan (all from CPython's identity checks,
which compiled floats have no twin of), and `dataclasses.replace()`, `asdict()` and `astuple()`
beyond the supported part (Dataclasses, below), which are rejected at compile time. Catching an exception a standard function raises is not possible yet (a fault),
so the exceptions are compared by `tests/expect/stdlib`.

`sys.maxsize`, `operator.setitem`/`delitem` of lists, traceback's
`format_exception_only`/`format_list`/`print_tb`/`print_list`, `closing` keeping its argument's
type (a type parameter bounded by a Protocol), and a `stdlib/statistics.py` with `median_low`,
`median_high`, `mode`, `multimode`, `fmean` and `StatisticsError` are in. The statistics
functions that wait for generic overloads, ints past 64 bits or the arguments' types (`mean`,
`variance`, `median`, `quantiles`) are the table's compiler column; mode and multimode take the
values a dict keys on, not every hashable value. A type parameter's bound is now walked by
reachability (`W.names_in_stmt`), so a class named only as a bound is declared; before, an
imported module's generic function or class with such a bound was "unknown type" unless its
module was the root.

| Module | Works | Narrower | Missing: compiler (what for) | Missing: stdlib |
|---|---|---|---|---|
| `typing`, `dataclasses`, `enum`, `collections.abc` | the language-support parts (their own sections), `Flag` | `replace`, `asdict`, `astuple` (of a variable, of a class without subclasses; `asdict` of fields of one type, `astuple` of no lists, dicts or other objects: Dataclasses, beyond the supported part) | `types.SimpleNamespace` (no class for it) | |
| `math` | every function and constant but `prod` and `sumprod` (a `stdlib/` module, libm through `@cpp`) | `dist`, `fsum` (floats); `factorial`, `comb`, `perm`, `gcd`, `lcm` (64-bit results) | `prod`, `sumprod` (an int or a float result by the arguments' types: generic overloads); `floor`, `ceil`, `trunc`, `log` as values (an overloaded function as a value) | |
| `random` | `seed(int)`, `random()` (CPython's MT19937, seeding and conversion: bit-identical) | | `getrandbits`, `randint`, `randrange`, `choice`, `choices`, `shuffle`, `sample`, `uniform`, `triangular`, `gauss`, `normalvariate`, `lognormvariate`, `expovariate`, `vonmisesvariate`, `gammavariate`, `betavariate`, `paretovariate`, `weibullvariate`, `binomialvariate`, `getstate`/`setstate`, `Random`, `seed(str)` (the checker's module still: it moves to `stdlib/` as `math` did, its Mersenne Twister core through `@cpp`; `getrandbits` past 64 bits and `seed()` of a str or a large int need ints past 64 bits) | |
| `time` | `perf_counter`, `perf_counter_ns`, `monotonic`, `monotonic_ns`, `time`, `time_ns`, `sleep` | | | |
| `sys` | `argv`, `maxsize`, `print(file=sys.stderr)`, `print(file=sys.stdout)` | `maxsize` is `2**63 - 1` (an int is 64 bits) | `exit` as a value (a statement is supported: it raises SystemExit), `float_info` (the checker's module still; `float_info` needs a struct) | |
| `collections` | | | `deque`, `defaultdict`, `Counter`, `OrderedDict` (the loader takes `collections` as the compiler's own for `collections.abc`; dunder methods of user classes: `__len__`, `__iter__`, `__getitem__`, `__contains__`) | |
| `heapq` | `heappush`, `heappop`, `heapify`, `heapreplace`, `heappushpop`, `nsmallest`, `nlargest`, `merge`, the max-heap functions | | `key=` of `nsmallest`, `nlargest`, `merge` (generic overloads) | |
| `bisect` | `bisect_left`, `bisect_right`, `bisect`, `insort_left`, `insort_right`, `insort` | lists of `snakehead.Ordered` | `key=` (generic overloads); tuples and other sequences (a `Sequence[T]` parameter) | |
| `itertools` | `count`, `cycle`, `repeat`, `chain`, `islice`, `accumulate`, `pairwise`, `batched`, `takewhile`, `dropwhile`, `filterfalse`, `compress`, `tee` (indexed: unpacking `tuple[Iterator[T], ...]` waits on the compiler), `permutations`, `combinations`, `combinations_with_replacement`, `product` (one element type) | `groupby` (key of the elements' type), `zip_longest` (two iterables of one type), `starmap` (a function of two arguments) | `chain.from_iterable` (an attribute of a function), `starmap` and `zip_longest` of other arities (variadic types), `product` of several element types, `groupby` with a key of another type (generic overloads), `filterfalse(None, ...)` (truth of a type parameter), `count` of floats | |
| `functools` | `reduce` | | `reduce` with an initial value of another type (generic overloads), `partial` (ParamSpec), `cache`, `lru_cache`, `wraps` (function decorators), `total_ordering` (class decorators), `cmp_to_key` (a sort key that is an object with `__lt__`) | |
| `abc` | `ABC`, `abstractmethod` | | abstract properties (method decorators), `ABCMeta`, `register()` | |
| `operator` | the operator functions above | `contains`, `countOf`, `indexOf`, `getitem`, `setitem`, `delitem` (lists) | `itemgetter`, `attrgetter`, `methodcaller` (types from argument values), `pow` (an int to a negative int is a float: a result type of its own), `not_`, `truth` (truth of a type parameter), `is_`, `is_not` (identity), `concat` and the functions of other sequences (overloads), the in-place forms | |
| `string` | the constants, `capwords`, `Template` (the default pattern) | `Template`'s pattern is fixed (it is `@final`, so a subclass overriding `delimiter`, `idpattern`, `braceidpattern`, `flags` or `pattern` is a compile-time error) and its mapping a positional `dict[str, str]` (no `**kws`) | | |
| `contextlib` | `contextmanager` (a decorator the compiler knows, below), `suppress`, `nullcontext`, `closing` (C7) | `closing` takes a `_SupportsClose` (a Protocol whose `close()` returns None, where typeshed's returns object) and keeps its argument's type; a list of exception classes (`[KeyError, ValueError]`) has no type (mypy: `list[type[Exception]]`); `with m as x` where `__enter__` gives None (`suppress`, `nullcontext()`, `Iterator[None]`); a @contextmanager function without its result annotated | `nullcontext[None]` as a type (None as a type argument); `AbstractContextManager`, `ContextDecorator` (function decorators); the decorator's ParamSpec | `ExitStack`, the async forms, `redirect_stdout`, `redirect_stderr`, `chdir`; `suppress` of an ExceptionGroup's members |
| `traceback` | `format_exception`, `format_exc`, `format_exception_only`, `format_tb`, `format_list`, `print_exception`, `print_exc`, `print_tb`, `print_list`, `extract_tb`, `FrameSummary` (E3) | the forms taking the exception alone; no `file=` (stderr), `chain` of `print_exc` keyword-only; `format_exception_only` takes an exception, not its class; `format_list` and `print_list` take `extract_tb`'s list; `extract_tb` gives a `list[FrameSummary]` | `StackSummary` (a list subclass), unpacking or indexing a `FrameSummary` | `print_last` (it reads `sys.last_exc`), the stack functions, `clear_frames`, `TracebackException` |
| `copy` | | | `copy` (a function of every container type: overloads), `deepcopy` (reflection) | |
| `textwrap` | `dedent`, `indent` | | `wrap`, `fill`, `shorten` (CPython splits words with `re`, tier 3) | |
| `statistics` | `median_low`, `median_high`, `mode`, `multimode`, `fmean`, `StatisticsError` (a `stdlib/` module) | `mode` and `multimode` take the values a dict keys on (ints, floats, strs, bools), not every hashable value; `fmean` has no weights | `mean`, `variance`, `stdev`, `pvariance`, `pstdev` (CPython's exact sums of fractions: ints past 64 bits), `median` (an int or a float result: overloads), `quantiles` (a type by the arguments) | |
| `json` | | | `loads`, `dumps` (values as `Any`) | |

## The build cache

`snakehead build` compiles again only what an edit concerns (SPEC.md 7.2, 7.6). Beside each
module's `.cppm` in the build directory it writes the module's **interface summary**,
`<module>.snki` (`snakehead cpp` too, for a program of several modules; tests/golden holds them):

```
snakehead-interface 1
module animals (animals.py)
imports
class Animal: heap
  field name: str
  def __init__(name: str) -> None: noalloc; escapes name
  def speak() -> str: virtual; may allocate; overridden in farm.Dog
def count_legs(xs: list[Animal]) -> int: noalloc
cpp-interface 44234468420188e9d9ad0631289eec43
```

- The facts are what the checker and the whole-program analyses left: signatures, effects,
  which parameters escape, class layouts and which methods are virtual and overridden where.
  They are not part of an object's key (below): they are the record of a module's interface
  that the per-module front end (S6b) builds on.
- **Two units a module** (S2 of "Build speed"): `m.cppm`, the **interface unit** (`export module
  m;`), holds the declarations: classes with their member functions declared, Enums, constants,
  inline and constexpr functions, templates (generic functions and classes, whose member
  functions are defined after their class, beside it, since an importer instantiates them:
  an explicit specialisation of a generic class's member function, a constrained
  generic class's combination, is declared there and defined in the implementation unit:),
  and the declaration of every other function. `m.impl.cpp`, the **implementation unit**
  (`module m;`, with the interface's headers and imports), holds the bodies: every other member
  function, defined out of line (`Vec Vec::scaled(double k) const`), the namespace-scope
  functions and the heap classes' `gc_type`s and `descriptor`s. `Cppgen.Split.split_module`
  makes the two from the module's C++; no importer reads the implementation unit. The source map
  has a `file` section for each, and a fault in a body is reported at its line in `m.impl.cpp`.
- `cpp-interface` is a digest of the interface unit with its comments blanked (they carry Python
  lines, not code; a blanked comment keeps its line, so the code keeps its lines). It holds
  every line an importer compiles and no body only the implementation unit compiles, so the
  caveat that MSVC compiles copies of a class's member functions into importers (checked: a
  stale importer ran the old body) is covered by construction: they are not in the interface.
- **The key** of an object is its unit's digest with the C++ interfaces (above) of every module
  it imports, directly or not; an implementation unit's has its own module's too. An object is
  a function of its own text and the BMIs it reads, so the summaries' facts are not in the key:
  every build generates every module's C++ again from the whole program, so a fact that changes
  an importer's code changes that importer's text, and a fact that does not change it does not
  change its object either. The key also holds the toolchain and its options (the profile among
  them, "Build profiles"), the runtime objects (the stamp of their compile) and the host's C++
  (sources, the headers beside them, a hand-written main); the entry point's holds the first
  module's interface and those it imports. It is kept in `<object>.key`, removed before the
  compile and written (renamed into place) after the compiler succeeded, so an object is never
  taken for one its key does not describe; the executable is linked again when an object
  changed. Host sources are keyed the same way. A build holds its directory's lock
  (`snakehead.lock`), so two builds into one directory run one after the other ("Build speed",
  S3). The interface unit's object is `m.o`, the implementation unit's `m-impl.o` (a module's
  name has no `-`, so no module's object has that name).
- **Whole-program effects stay right**: every build checks the whole program and regenerates
  every module's C++ (in memory; a file is written only when its text changed), so an override
  in an importing module that makes a base method virtual, or a callee that may now raise,
  changes the C++ of the modules concerned, and so their keys and those of what imports a
  changed interface.
- **No change**: `<program>.inputs` records the files the build read (modules, project, stubs,
  host sources), the listings of the directories modules are found in (a new file may shadow a
  module) and the options; when all are as recorded and the executable is there, the build
  skips the front end too.
- `snakehead build --explain` prints each file compiled and the link. `tests/cache_test.py` builds
  a copy of `tests/cache/farm`, edits it step by step and checks exactly which files each build
  compiles, and that the program still prints what CPython prints:

| edit | compiled again |
|---|---|
| none | nothing (no front end either) |
| a function's body, even adding lines (`util.scale`) | `util.impl.cpp` |
| a function's body in the first module | `farm.impl.cpp` |
| a method's body (`Animal.speak`) | `animals.impl.cpp` |
| a subclass in the first module overriding `Animal.speak` | `animals`, `chorus`, `farm` (each both units), `farm_main.cpp` |
| `util.scale` may now raise | `util`, `farm` (each both units), `farm_main.cpp` (`chorus` does not import util) |
| `util.scale` written without hints, inferred as written | `util` (both units: the interface's comment shows the Python signature) |
| `util.py` moved to a `SNAKEHEADPATH` directory | `util` (both units: the file is named in the comment at the top) |
| the first `--release` build | everything (its own directory, `<toolchain>-release`) |
| none, then back to dev | nothing (each profile keeps its cache) |
| a function's body, built in dev and then in release | `util.impl.cpp` in each |

An import cycle (4b) is one interface unit with an implementation unit per member, so its
keys are per unit: the cycle unit's key holds its text and the closure of its imports, and each
member's implementation unit keys on the cycle unit. A body edit in one member
compiles that member's `.impl.cpp`; an edit of any member's interface compiles the cycle unit,
every member's implementation unit and the importers (the price of one unit per cycle). A build
removes the files a previous build of the program wrote and this one does not (a cycle unit
once the cycle is broken), from the list in `<program>.generated`. cache_test checks these on
`tests/cache/cycle`.

The header form compiles the same modules, each as its one source (`util.cpp` for `util.cppm`
and `util.impl.cpp`; "The header form").

### Timings (`--timings`)

`snakehead build --timings` (and `run`) says where a build's time goes (step 0 of its
plan; a permanent tool, not a test). `Syntax.Timing` records wall-clock seconds where each stage
runs, and `Driver.Timings` reports them at the end of the build:

- **On stderr**, a table: `inputs` (whether anything changed: the previous build's inputs read
  and hashed), `parse` (every module parsed and its imports resolved), `infer` (type
  inference, with the checker runs it makes), `check`, `analyses`, `lower` and `emit` (each
  module's files; with the number of modules and the slowest), `digests` (below), `program`
  (the whole program's part: main, the source map, the interface summaries), `write` (the
  generated files), `plan` (the keys: what is up to date, the jobs), `compile` (the jobs, in
  parallel: their count, their total and the longest), `link`, `record` (the inputs of the next
  build), `other` (the rest: the runtime found, the lock, the notices; the rows add up to the
  total), and the total from the build's start. stdout is unchanged (`--explain`'s lines, the
  executable).
- **In `<program>.timings.json`** beside the executable (`"version": 1`, written whole or not
  at all, and removed when a timed build begins, so a failed build leaves none): the
  `program`'s name, whether the build found it `unchanged`, the `total` seconds, the build's
  `context` (toolchain, compiler, profile, debug, lto, form: `modules` or `headers`), the same
  stages, the seconds of `lower` and `emit` per module, each compile job (its `--explain`
  line, `(object)` for clang's second step of a module interface, its start after the build's
  start, its seconds, its exit status), and **each function's digest**: per module, every
  namespace-scope and member function by its qualified C++ name with a digest of its C++ text,
  comment lines dropped (`Cppgen.Emit.function_digests`; the `// file.py:N` lines go, so
  re-wrapping a Python statement changes no digest of a function whose code holds no Python
  line, although it moves the lines of what follows; see the next point). Two builds' files
  say which functions an edit changed: the per-function grain that B6's cache keeps (
  step 1). `tests/cache_test.py` checks that a method's body edit changes that function's
  digest alone, and that a line moved above a module's functions changes no digest at all.
- **The digest is independent of where the function is (B6, part 1).** Lowering
  puts Python lines and columns into the generated code, not only into comments: every
  function's `fn_` (its def line) and each test's line since C1 part 4, closure and lambda
  structs (`lambda_closure_76_15`), comprehension temporaries (`snk_h_comp_72_13`), and the
  line constants the assert, enum lookup and overflow helpers take (`lexpr.ml`, `lctx.ml`).
  The digests now drop the positions:
  - a Python line the code carries only for an error is a `Cpp.Line` (or a test's line, or the
    `fn_`'s) and `Cppgen.Emit.src_lines` prints it as 0 for a digest;
  - a closure's struct is named by an ordinal within the module (`Cnames.closure_struct`,
    `lambda_closure_0`) instead of its line and column, so the generated C++ is stable too;
  - the locals the compiler makes (`snk_h_...`) are named by their first appearance in the
    function's code (`Cppgen.Emit.canonical_hidden`), not by their line;
  - a class template's member gets one key whether defined in the class (`Tagged::trace_fields`)
    or outside it (`Tagged<T>::init_`).

  Measured: one blank line above `tests/cases/closures.py` changed 16 functions' digests and
  renamed 30 closure entries (46 of its 50 entries) before; now 0. (COMPILER.md's earlier note
  said 39, from a smaller closure set.) A copy of
  `tests/cache/digests` (a closure, a comprehension, a for/else and a generic class) also
  changes no digest when a line is added above it, and `cache_test` checks both.
- **The facts a lowering reads are recorded (B6, part 3).** Lowering is not a
  function of a module's own checked HIR: it also reads whole-program facts — whether a callee
  may raise and what, whether it counts its depth or its entry is a safe point, whether a loop
  polls, whether a class's fields may be read before they are set, whether a heap object's frame
  escapes — that live in other modules and in global tables. `Semantic.Facts` records, per
  function, method and class, each such fact its lowering read, with the fact's
  value. The record is the second half of a lower+emit cache's key (the first is the module's
  own digest).
  - **What is recorded:** `Effects`' `recursive`, `counts`, `polls-at-entry`, `polls`,
    `generated-recursive`, `raises`, `fails` and `value-raises`, the global raise tables it
    reads through a value's type (`fn-raises`, `generator-raises`, `job-raises`), `Unset`'s
    `init`, `fields`, `complete`, `chain`, `order-root`, `order-cap`, `order-index`,
    `layout-index`, `above-root-order` and `class-attribute-only`, and `Escape`'s
    `escape-frame`. The notes are calls inside those accessors, so a fact read by a path nobody
    enumerated is still recorded if it goes through one of them.
  - **The owners and ids are names, not positions.** A function's owner is its module and
    C++ name, a method's `meth_key`, a class's qualified name, a closure's ordinal within the
    module (part 1's `Cnames.closure_struct`); a fact's id is likewise stable, so moving a
    line changes no record. A fact's value is the lowering's own rendering, with exception
    lists sorted, so two records compare as text.
  - **Observable with `--timings`:** the JSON's `facts` holds, per module and owner, the size of
    the record and a digest of it (sorted, so independent of read order). Recording is off in
    an ordinary build (a flag test per accessor); a `--timings` build pays for the notes and the
    digest. `tests/cache_test.py` checks that a line added above `tests/cache/farm`'s functions
    changes no record, and that an edit making `util.scale` raise changes `util.scale`'s record
    and its caller `farm.main`'s, and no unrelated method's.
- **What B6 has still to build.** The disk cache itself — rechecking only the modules an edit
  concerns, and skipping a module's lowering and emission when its HIR and the facts its
  lowering read are unchanged — is not built, and a lowering cache is not enabled on the record
  above. Three things remain, and the first two are the design to settle:
  1. **A resolver.** The cache entry stores the record; on the next build each recorded value
     must be re-derived from the freshly checked program *without lowering* (find the entity by
     its stable id and call the same accessor; recompute the global-table digests). Every
     recorded kind needs such a lookup; `value-raises` is the exception (it is implied by
     `fn-raises`, recorded beside it, since a type is not reconstructible from its name).
  2. **Coverage.** Some facts lowering reads are not yet recorded: `Cpp_shape`'s
     `is_rebound`/`stable` (a module variable another body rebinds), constants'
     values, `Effects.runtime_text`, and reflection's type facts. They must be recorded (or
     proved irrelevant) before any key is trusted.
  3. **The format and relinking.** OCaml's `Marshal` of each module's emitted files and record
     under `<build dir>/<toolchain>-<profile>/front/`, keyed by the executable's digest, the
     module's source digest, the generation options and the record; a file that does not read
     back is a miss; an import cycle's modules and the root (whose lowering makes `main`) are
     not cached. The conservative fallback is to lower whenever anything is in doubt. This is
     the design decision the PR asks to confirm. See point 2.
- A build that finds nothing changed reports `inputs`, `other` and the total, and overwrites
  the JSON with empty `functions` (compare files from two builds that did generate).
- Off, a stage is a call of its function. On, the functions' digests emit each function a
  second time (the `digests` row shows the cost). Measured on buildbench's 400-module programs
  (WSL2, clang 21, dev, 2 jobs, 8 alternating runs each): `digests` is 0.02 to 0.04 s, and the
  median build with `--timings` was within the run-to-run noise of the median without it
  (-0.6 to -7.6 %, both edits, wide and chain).

## The header form (the default)

`snakehead cpp`, `build` and `run` build the header form by default; `--modules` chooses the C++20
module form instead, and snakehead.build `build(modules=True)` makes that a project's default
 (SPEC.md 7.3).
Each Python module becomes an ordinary header and source. `Cppgen.Split` makes the two files
from the module's C++ tree:

- **`m.hpp`** (`#pragma once`): the standard headers, `snakehead/snakehead.hpp`, the host headers and
  the headers of the program's modules it imports or names, then `namespace m` with the
  classes (their member functions declared, as in the module form's interface unit; a
  generic class's are defined after it, in the header:), Enums, constants as `inline
  constexpr` variables, inline functions, templates (generic functions and classes, and their
  descriptors), and a declaration of every other function with its comment and its default
  arguments.
- **`m.cpp`**: the headers of the module's whole import closure, each after the ones it
  includes, then `#include "m.hpp"`, then what must be defined once: the bodies of the
  namespace-scope functions that are not inline, constexpr or templates (their defaults left
  out), the member functions of the classes that are not templates (out of line, as in the
  module form's implementation unit: "The build cache"), and the heap classes' `gc_type`s and
  `descriptor`s.
- **A release build without link-time optimisation** (GCC, Emscripten, clang without lld:
  `Toolchain.lto` false) keeps the member functions inside their classes, in the header,
  implicitly inline, as before B4b: there no link inlines a method into another module, and
  release must not get slower at run time. Such a build compiles a module's includers
  again for a method edit, which matters in dev, not in release.
- **The includes do not nest with the chain of imports.** A header includes the headers of the
  modules it imports, so a chain of modules nested its includes as deep as the chain, and clang
  stops at 200 (`#include nested too deeply`, with no flag to raise it): the 400-module chain of
  `tools/buildbench.py` did not build. Each source includes the headers of its import closure
  first, in dependency order, so when a header's own includes come, `#pragma once` finds them
  included already: the generated headers are opened one level below the source, whatever the
  length of the chain (`tests/header_depth_test.py`, a chain of 250, measures it and asserts
  that depth; with `--cc` it builds the chain). The same test checks, with `--cc`, that each
  generated header compiles on its own (`-fsyntax-only`, first in an otherwise empty source),
  since a source includes the whole closure first and would not notice a header that lacks one
  of its own includes. `--layout gcc` checks the layout above (members in the header in a
  release build without link-time optimisation, out of line otherwise).
- **Hand-written code is not flattened.** A hand-written main or host source that includes the
  root module's header (`tests/hosts/regions/regions_run.cpp`) gets the nesting of the chain
  again: clang's include depth of 200 applies to it. Such a source includes the headers of the
  closure first, in dependency order, as a generated one does, if its program has a chain that
  long.
- **The order** inside a header is the module's own (`module_order`): a function's definition
  is replaced by its declaration where it stood, so what an inline function or a class sees is
  unchanged. Headers include each other without a cycle, since modules that import each other
  in a cycle are rejected anyway.
- **Linkage:** the generated code has no entity with internal linkage (no `static` at namespace
  scope, no unnamed namespace), so nothing local to a translation unit lands in a header; a
  private name (`_x`) is in the header too, but its module's namespace keeps it from others'
  names.
- **The entry point** `<program>_main.cpp` includes the first module's header, after the
  headers of its import closure, as a source does. A module named
  `<program>_main` would share its file and is rejected in this form.
- **The runtime** is included as headers and built from `runtime/src/*.cpp` as ordinary
  translation units (`snakehead_rt_*.o`, once per toolchain), so each of its objects is defined
  once. Every translation unit is compiled with `SNAKEHEAD_NO_MODULES` defined and the build
  directory on the include path, so a hand-written main can include the generated header
  (`tests/hosts/regions/regions_run.cpp` builds either way).
- **Hosts:** a host API given as a header (`__cpp_header__`) works as with modules. One given as
  a C++ module (`__cpp_module__`, or a module interface in `sources(...)`) is rejected: "the
  host API host that reentry.py imports is a C++ module: a build without C++ modules
  (the default, build(modules=False), or --cc gcc) needs its host API as a header
  (__cpp_header__)".
  Mixing an imported host module with the runtime included as headers would give two
  `snakehead`s, one attached to the module and one not.
- **The source map** has a `file` section for each `.hpp` and each `.cpp`: a fault in an inline
  function or a template is reported at its line in the header (`(generated C++:
  arcade.board.hpp, line 38)`), one in a function body or a member function at its line in the
  source. An import cycle's merged header (or interface unit) holds several modules' code, so
  it has one section per member, each with that member's lines; the runtime looks for the
  nearest record in every section of the file (`report.cpp`, `nearest_record`).
- **Continuation lines in the source map:** a statement's records give its first line; an
  operation that can fault in its own frame on a later line of the statement (a subscript, a
  field read, a division or power that may fault, a built-in that faults: `Lexpr.lexpr_k`) is
  a `Cpp.Lined` operand, which the emitter starts on a C++ line of its own with a record of its
  line, so the fault is reported at the line CPython gives. That reads the operand's own
  line from the debug information: DWARF does (Linux, WebAssembly); CodeView (Windows: MSVC,
  and clang there) gives the statement's first line. This is an accepted run-time difference
  from CPython on Windows: `tests/corpus_test.py` records it as the known line of
  `fault_continuation_line`.
- **The build cache:** a module's object is keyed by its header and source and the headers
  (comments blanked) of the modules it includes, directly or not; a summary's C++ interface is
  then the header too. It holds every line an includer compiles and no body only the source
  compiles. The same edits recompile the same modules' sources (`tests/cache_test.py
  --no-modules`): a method's body, as a function's, its module's source alone (since B4b; until
  then the member functions were in the header, inline, and such an edit compiled every module
  including it). The generated headers' directory is on the
  include path but not part of the host key.

The header form costs build time: every translation unit parses the runtime's headers, which
the module form reads once as a BMI. Measured (seconds, the median of three; the
runtime already built; zoo's edits are in `geometry/vec.py`, which the other modules import:
`dot`'s body, then `Vec.scaled`'s, a member function, then in the header; spells' are `main`'s
body, then `Mage.combo`'s; before B4 and B4b, so the method rows compiled every importer):

| program | toolchain | form | clean build | function body edit | method body edit |
|---|---|---|---|---|---|
| zoo | clang 18 (Windows) | modules | 2.63 | 0.36 | 1.65 |
| zoo | clang 18 (Windows) | headers | 4.35 | 0.78 | 3.67 |
| zoo | MSVC | modules | 3.52 | 0.22 | 0.87 |
| zoo | MSVC | headers | 6.01 | 0.68 | 3.12 |
| zoo | clang 18 (WSL) | modules | 1.81 | 0.20 | 1.13 |
| zoo | clang 18 (WSL) | headers | 3.58 | 0.56 | 3.04 |

## The host API and the project file

Script code meets the host (the engine, or a mock of it) only through the host's API. The rules
are the specification's (SPEC.md 5.2, the host boundary); this section is how they are
implemented and tested.

- **C++ to Python: stub files.** The host's API is described to Snakehead, and to mypy, by an
  ordinary Python stub (`host.pyi`): functions and classes with Python types, `@cpp("host::emit")`
  for the C++ name and `@reenters` for a host call that can re-enter script code; the module
  says where the C++ comes from with `__cpp_header__` or `__cpp_module__`. Plain values are
  Python's `int`, `float`, `bool`, `str`; values whose width the C++ fixes are `snakehead.i32`,
  `snakehead.u8`, `snakehead.f32`... (SPEC.md 3.3).
- **Strings at the boundary** are UTF-8 with an explicit length: `str_view {data, size}` across a
  C boundary, `std::string_view` in C++ host code built with the program; never a bare
  `const char*`. Generated code passes `s.view()` (a literal as itself, or as
  `std::string_view(text, size)` when it holds a NUL), and builds the result of a host function
  returning `std::string_view` with `snakehead::str(view)`, which copies it: no `std::string` in
  between. A string passed to the host is valid for the call only and is not kept (no
  collection runs inside it, and Python strings are immutable); the byte after its view is the
  str's NUL, for C APIs (SPEC.md 5.2 B8; `tree::c_length` in tests/hosts/tree).
- **`X | None` of a value type at the boundary**: a parameter or result `int | None`,
  `float | None`, `bool | None`, `str | None` (and a fixed-width type's, once unions take them)
  is `std::optional<X>` in the host's C++ signature, X in its host form (`std::int64_t`,
  `double`, `bool`, `std::string_view`), and stubgen writes `std::optional<X>` as `X | None`, a
  `std::nullopt` default as `= None`. Generated code keeps its own union form
  (`std::variant<X, std::monostate>`, "Unions" below) and converts at the call:
  `snakehead::host_optional(v)` for an argument (a str's view valid for the call),
  `snakehead::host_unoptional<V>(r)` for a result (a str copied). An object's `T | None` stays a
  pointer that may be null on both sides; a `std::optional` of anything else is refused by
  stubgen. A virtual method's arguments pass as they are, so its signature takes no
  `std::optional` yet. `scaled`, `half` and `greet` in tests/hosts/attrs.
- **Lists and function values cross as themselves** (SPEC.md 9.5 S5): a parameter or result
  `snakehead::list<T>` is `list[T]` in the stub and `snakehead::fn<R(A...)>` is `Callable[[A...], R]`,
  where T, R and the A are spelled as generated code spells them (`snakehead::Int`, `double`,
  `snakehead::str`, `std::int32_t`, a host class pointer...), since nothing converts inside a
  container. A function passed to the host becomes a `snakehead::fn` before the host call (making
  it allocates). The host keeps a list or a function only through a `snakehead::Handle`, a root
  tracer or a traced field (below), and calls a function it kept later inside a host entry
  (`tree::on_link` and `tree::dispatch` in tests/hosts/tree). A host function that makes a list,
  or grows one, is `@allocates` (B7). After any host call a container may have changed
  (B9): the compiler assumes it already, since a loop's `len()` stays inline only when its body
  calls nothing that could append, and `for x in xs` rereads the length each step
  (`forest.shrinking` faults as CPython raises when the host shortens the list).
- **Dicts and sets cross as themselves** (SPEC.md 5.2 B13–B16): `snakehead::dict<K, V>` is
  `dict[K, V]` in the stub and `snakehead::set<T>` is `set[T]`, K, V and T spelled as inside a list,
  plus `std::pair<A, B>` (and `std::tuple` of other lengths) as `tuple[A, B]`. Stubgen checks
  that a key or element is hashable in the language (an int, a float, a str, a bool, a
  fixed-width number, a tuple of them): a host class pointer as a key, a list as an element, a
  `snakehead::frozenset`, and the standard library's containers leave the function out, with the
  type to take instead in the stub's closing comment. It reads type aliases of the API's own
  namespaces through (`using Counts = snakehead::dict<snakehead::str, snakehead::Int>;`), since clang prints
  a type as it was written. The handle is the script's own table, a heap object of the
  collector, so the host sees what script code changed and the other way round; a host that
  makes a table or adds a key is `@allocates`. Host code uses the operations that cannot fault
  (`dict::find`, a pointer or null, was added for it; `get` and `pop` with a default, `set`,
  `add`, `discard`, iteration) and reports a fault of its own with `snakehead_host_fault`; it checks
  a float key for nan itself. `tests/hosts/tables` (its script `ledger.py`) runs both ways under
  the collector's test mode: dicts and sets made by the host and changed by the script, made by
  the script and changed by the host (`bump`, `Shelf.take`), a dict the host keeps in a Handle
  while the script changes it across collections, tuple, float and `i32` keys, a dict of lists,
  a loop over a dict the host grows (`RuntimeError`, as CPython raises), and a host's KeyError
  and nan ValueError.
- **Host classes' methods** (SPEC.md 5.2 B17–B19) are called as host functions are. A
  non-virtual one goes through `snakehead::host_call` with a function that calls the method on its
  first argument, `[](const auto& o, auto... a) { return o->put(a...); }`, then the receiver and
  the arguments (so they are evaluated before the call is counted, and a member field or a
  script subclass's pointer works as the receiver); `@allocates` (stubgen:
  `functions={"ns::Class::method": function(allocates=True)}`) chooses
  `host_call_allocating`; a str argument passes as `s.view()` and a str result is copied with
  `snakehead::str(...)`, as for functions. (Not a pointer to the member: clang 18 crashes on a
  pointer to a member of a class of another module when it generates code from the importing
  module's precompiled interface.) A virtual one goes through `snakehead::host_method_virtual`,
  which neither counts nor checks allocations (a script override may run, and may fault or
  allocate) but raises a fault the host's implementation reported; its arguments pass as they
  are, so stubgen leaves out a virtual method whose types are not generated code's spelling.
  Stubgen also leaves out a static method, one that is not `noexcept` (non-virtual) and one
  marked `@reenters`; the stub reader rejects `@reenters` on a method of a hand-written stub.
  (A host method never re-enters script code, B19: what an engine call causes a script to be
  told, such as the engine's `on_killed` after `kill()`, the engine queues and delivers from its
  frame loop, at script depth 0.)
  `@noalloc` reports a call of an `@allocates` method, or of a non-virtual one returning `str`.
  `tests/hosts/tables` has a method reporting a ValueError, the host's own virtual `audit`
  reporting one, a script override of it called through the host type, str both ways, and a
  method changing a script dict in place; `tests/expect/allocating_method` a method that
  allocates without `@allocates`.
- **Host classes' fields, constructors and variables** (G2, for an engine API whose names
  are the Python package's; tested by `tests/hosts/attrs` against its CPython twin, with its
  stub checked by `stubgen --check`, by `tests/rejects/host/host_field_reference.py`, and in a
  whole game by tests/test_ship.py). A stub class may
  declare fields, `x: float`: a script reads and writes the C++ public member of that name
  (`self->x`) with no call, so a field holds a value the collector need not see (an int, a float,
  a bool, a fixed-width number, a tuple of them, spelled as generated code spells it:
  `snakehead::Int`, `double`, `std::pair<snakehead::Int, snakehead::Int>`); the stub reader rejects any
  other. A stub class's `__init__` is its C++ constructor: `Sprite(img, 1.0, 2.0)` is
  `snakehead::make<Sprite>(img, 1.0, 2.0)`; a script subclass with an `__init__` of its own is made
  with the host class's default constructor (two-phase construction) and its
  `super().__init__(args)` calls the host's method `init(args)` on self (as a host method call,
  B17), also from a grandchild through a script class without an `__init__` (the host class's
  constructor parameters must then all have defaults, which the checker says when they do not);
  a script subclass without one takes the host class's constructors over (`using
  Sprite::Sprite;`), and passes them on to its own subclasses. A module variable of the stub, `keyboard: Annotated[Keyboard,
  cpp("ns::keyboard")]`, is the C++ variable itself wherever a script names it. Stubgen writes
  all three with `attributes=True` in the `.snkstub`: the public fields of those types, the
  constructor with the most parameters (noexcept, with a method `init` of the same parameters)
  as `__init__`, the API namespace's variables holding a pointer to one of its classes, and
  parameters' default values (numbers, bools, `nullptr` as None, which makes the type `T |
  None`, and a plain string literal for a `std::string_view`, as a str), of methods as of
  functions. Without it the stub is as before.
- **Host classes' properties and nullable results** (G4, for the Python API's
  `node.children`, `node.parent`, `node.find(name)`, and with setters `node.x`, `node.scale`,
  `node.z_index`). A method named in the `.snkstub` with
  `function(property=True)` is written `@property` in the stub: a script reads it as an
  attribute, `n.parent`, which calls the method on the object (a host method call, B17;
  `allocates=True` as for any method). It takes no arguments, returns a value and is not
  virtual (stubgen leaves out one that does not, the stub reader rejects one in a hand-written
  stub); calling it (`n.parent()`) and assigning it are compile-time errors
  (`tests/rejects/host/host_property_*.py`), as are writes through one without a setter.
  **A setter** is `function(property=True, setter="set_x")`: `set_x` is a method of the same
  class that takes one value of the property's type and returns nothing (`noexcept`, not
  virtual, not static; stubgen stops with an error otherwise). The stub has it under the
  property, `@x.setter` with `@cpp("ns::Class::set_x")` (and `@allocates` when
  `function(allocates=True)` names the setter), which mypy reads as a property's setter; it is
  not a method of the stub (`p.set_x(v)` is rejected). `obj.x = v` is a call of the setter on
  the object, a host method call (B17): counted, checked for allocations, and a value the host
  refuses is the exception it reports, at the line of the assignment (the engine's `z_index`
  out of range: `ValueError`, `tests/expect/setters/setter_value.py`). `obj.x op= v` is
  `obj.x = obj.x op v` (int, float, bool and str properties). The object and the value are each
  evaluated once, in CPython's order: for `obj.x = v`, v then obj (a v that runs code goes into
  a hidden local first when obj is not a name: `Check.assign_field`); for `obj.x op= v`, obj
  (into a hidden local when it is not a name), the getter, v, then the setter. A value's type is
  checked as an argument's is (an int where a float is expected is converted, with its warning). In a script subclass's
  `__init__`, `self.x = v` sets the host's property, as CPython does, and declares no field
  (`self.x: float = v` is rejected: it would hide the property); a property of `self` is read
  and written there as an inherited field is, once `super().__init__()` ran (`Decl.init_shape`),
  and neither lets `self` be seen (`Unset.sees_self`): the host's accessors run no script
  code. `del obj.x` is rejected. Tested by `tests/hosts/attrs` (`Point.zoom`, `level`, `title`:
  on a name, on `self`, through a field and through a call's result, with the order printed),
  `tests/rejects/host/host_setter_*.py`, and in whole games by
  tests/test_hooks_props.py. `function(optional=True)` writes the
  result, a pointer to a class of the API, as `T | None`: the host returns null for None. A
  property read is not narrowed (each read calls the method again, so `if n.parent is not None:
  n.parent.x` is rejected): read it into a local first. A script subclass's field may not hide
  a host property or method (`self.parent = ...` in `__init__`; CPython would set the host's
  attribute or raise AttributeError). `function(no_override="why")` writes
  `@not_overridable("why")`: a script class overriding that (non-virtual) method is rejected
  with the reason (for a hook the host does not call yet).
  stubgen stops with an error when one of these options does not fit the method. All are
  tested by `tests/rejects/host/host_property_*.py`, `host_method_shadowed.py`,
  `host_no_override.py`. Both
  are tested by `tests/hosts/attrs` (`Point.area`, `Labeled.label`) and in whole games by
  tests/test_api.py.
- **Host entries.** The host runs script code under `snakehead::guarded_call` or
  `snakehead::guarded_loop`, which report "faulted" for a fault and also for a user exception
  the script code left uncaught; `snakehead::fault_name()` then gives the fault's kind or the
  exception's type. Nothing stays pending for later script code: recovery from a fault
  clears a pending exception, as SPEC.md says (4.3), and an uncaught one is
  taken at the entry (tests/hosts/entries).
- **The host API names only the host's own types** (handles, host classes deriving from
  `snakehead::Object`), never the script's: the script module imports the host, so the host cannot
  import the script (C++ modules have no cycles, and a header cannot declare an entity of a
  named module). Script classes may derive from host classes, whose virtual functions they
  override; the host calls them through the base class. **Such an override may raise** (SPEC.md
  5.2 B5, H1): its exception is pending when it returns into the host's C++, which
  returns at once and hands it on (a call from script code through `host_method_virtual` tests
  after it, as after any call; a host entry gives the host the object), unless the stub claims
  the method `@noraise` (stubgen: `function(noraise=True)` under `ns::Class::method`, or
  `[[clang::annotate("snakehead::noraise")]]`, and carried to a C++ override in a derived host
  class): then the host's implementation raises nothing, a call of it needs no test for the
  host's own exception (it goes through `snakehead::host_noraise`, which makes one the fatal error
  "a host broke its contract", `tests/expect/noraise_host`), and every script override, through
  any script or host classes between, is checked as an override of a claimed script method is
  (`Effects.claims_and_rules`; `tests/rejects/host/override_host_raises.py`,
  `override_host_noraise_call.py`; a host function claimed `@noraise` in a stub is rejected,
  `host_noraise_function.py`). The effects count what a host function or method may raise
  as `Exception` and the host's own classes under `BaseException` (its stubs').
- **Host code never faults by `longjmp`** (SPEC.md 5.2 B4, B6, B7). **A host function raises any
  exception class** through the C API in `snakehead/host.h` (which needs no module import):
  `snakehead_host_fault("PermissionError", text, size)` names a built-in class (any of
  CPython's hierarchy the runtime has; another name is a RuntimeError) with its message, and
  `snakehead_host_raise(e)` (`snakehead::host_raise(e)` from C++) gives an object of any class,
  the host's own (declared in its stub), a built-in one made with
  `snakehead::exception_of<snakehead::KeyError>(text, size)`, or the one a host entry's
  `Outcome` holds. It returns normally; when it returns, the exception becomes pending in the
  caller (`snakehead::raise_from_host`), whose test after the call adds its line to the
  traceback (`counter::share` in tests/hosts/counter, `gate::check` in tests/hosts/boundary). An
  object the host gives goes on as it is: what script code left uncaught under a host entry,
  handed on by a host function that ran it, keeps its traceback and chain, and the calling
  frames add theirs (`gate::run_hook`; a `@reenters` function that returns true after handing
  the exception on lets it go on from the calling frame, `snakehead::reentry_failed`, and one
  that hands nothing on lets the fault it reported go on as before). A host entry keeps an
  exception a host function raised and the caller has not taken yet aside while it runs
  (`detail::save_host`), and what host code raised inside it that no script code took (the
  host's own implementation of a virtual, called by the host) is the entry's outcome
  (`detail::host_left`). An object raised before keeps its own `__context__` when it is handed
  on. Host functions callable
  from script code are `noexcept`: generated code has no exceptions, and stubgen leaves out a
  function that is not. A host function that allocates on the script heap is marked
  `@allocates` (stubgen: `function(allocates=True)`, or
  `[[clang::annotate("snakehead::allocates")]]`); one that does so without it stops the program
  when it returns ("fatal: a host function allocated on the script heap",
  `tests/expect/allocating`), unless it raised: the exception object it made is on the path
  that raises (SPEC.md 4.5).
- **Script-heap fields in host classes** (SPEC.md 5.2 B3, decision D2, as Unreal declares
  `UPROPERTY` fields). A host class refers into the script heap only through fields of two
  reference types: `snakehead::member<T>` (one reference) and `snakehead::member_vec<T>` (a vector of
  them, its elements in a block on the script heap), where T is a class of the same API. Every
  store through them shades what it stores (the write barrier; `member`'s copy assignment
  too), and growing a `member_vec` allocates, so a host function that adds to one is
  `@allocates`. The class declares `void trace_fields(snakehead::Tracer& t) const;` (like
  Unreal's `GENERATED_BODY()`) and builds its collector type with `snakehead::heap_type<T>()`,
  which takes the trace function when the class has one, and its descriptor with
  `snakehead::describe<T, Ancestors...>("Name", "module")` (its runtime type information:
  "Runtime type information");
  **stubgen defines `trace_fields`** from the fields it reads in clang's AST: the base host
  class's part first (`snakehead::trace_base<Base>`), then each traced field. It writes the
  definitions into the file the `.snkstub` names with `trace_output=`, checked in beside the
  stub and compared by `stubgen --check` like it; the build compiles it after the host's
  module interfaces, as a module implementation unit (`module tree;`) or, for a header, as a
  source that includes it. A script class deriving from a host class traces the host part
  through `snakehead::trace_base` (a no-op when the host class has no `trace_fields`). Stubgen
  leaves out a class with any other script-heap field (a `snakehead::list`, `dict`, `set`, `str`,
  `fn` or `Handle`, a raw pointer to a heap class, a `member` of a class of another API), one
  that defines `trace_fields` itself, and one with traced fields that does not declare it;
  the reason is in the stub's closing comment (`tree::Cache`, `tree::Loose`, `tasks::Holder`).
  With `descriptors=True` in the `.snkstub`, **stubgen also defines each class's `gc_type` and
  `descriptor`** in that file (step 1a): `snakehead::heap_type<T>()` (`heap_type<T,
  &T::finalize>()` when the class has a `finalize`) and `snakehead::describe<T, Ancestors...>("Name",
  "module")`, with the stub's Python name and module and the class's ancestors among the API's
  classes, root first; `describe` gives the kind (`Class`), the `host` flag and the `Object`
  part's offset. The class declares both statics and the host defines neither; one that does
  not declare them is left out. A class the stub leaves out is not script-visible: it may keep a
  hand-written descriptor, or a plain `snakehead::gc::Type` with no extension pointer. The member table
  waits for the C7 API description (steps 1b and 1c), which is not written yet.
  tests/hosts/tree uses it for `TreeNode`.
  tests/hosts/tree holds script objects through a host tree's links alone while the script
  re-links them under the collector's test mode; with the barrier in `member_vec::push_back`
  removed, the test mode's check stops the program.
- **Host calls are counted.** Generated code calls a host function (or a host class's
  non-virtual method, above) through
  `snakehead::host_call(host::f, args)`, which counts the host functions under way; each recovery
  record keeps the count it was pushed at. If a fault would unwind past a host function (one
  that calls script code without being marked `@reenters`, or host code that faulted), the
  runtime stops the program with "fatal: a fault crossed a host function" and the fault's
  report, in release builds too (SPEC.md 5.2 I3; `tests/expect/crossing`). Host entries
  also count the script depth (`snakehead::script_depth()`, 0 at an idle point).
- **No `__del__`** (SPEC.md 5.2 A6): a class defining it is rejected.
- **`snakehead stubgen`** generates the stub from a header or a module interface unit, read by
  `clang++ -Xclang -ast-dump=json`, as a `.snkstub` file directs (one Python module per file;
  several may share a directory):

  ```python
  # host.snkstub
  stubgen(
      module_interface="host.cppm",     # or header="host.hpp" with namespace="host"
      output="host.pyi",
      trace_output="host_trace.cpp",    # the generated trace functions (when a class has traced fields)
      descriptors=True,                 # and the classes' gc_type and descriptor, into trace_output
      module="host",
      exclude=["host::detail::*"],
      functions={"host::emit": function(reenters=True),
                 "host::Node::parent": function(property=True, optional=True),
                 "host::Node::x": function(property=True, setter="set_x")},
  )
  ```

  `function(...)` takes `reenters`, `allocates`, `name` (the Python name of a function),
  `property`, `setter`, `optional` and `no_override` (above).
- **Python to C++: names.** A module's public names are exported from its C++ module; names
  starting with `_` are not (dunder names such as `__init__` are protocol, not private).
  `__all__`, where present, decides instead. Members starting with `_` stay ordinary C++
  members (other classes of the module may use them) but are not offered to the host.
- **The project file `snakehead.build`**, found upward from the source, says how a program is
  built; it and the `.snkstub` files are Python syntax with literals and a few known calls only,
  never executed:

  ```python
  build(main="reentry_run.cpp")          # or build(entry="game::main")
  sources("host.cppm")
  stubgen_files("host.snkstub")
  notices("THIRD-PARTY-NOTICES.txt")   # the host's notices, appended to the program's
  cffi_modules("tiny_build.py")        # snakehead.ffi's cffi build files (below)
  ffi_library("tiny", windows="tiny.dll", linux="libtiny.so")   # the library their libraries=["tiny"] names
  ```

  `build(...)` also takes the C++ options of a host that is more than a few sources (all lists
  of strings; paths are relative to the project file):

  ```python
  build(main="core_run.cpp",
        include_dirs=["../../.."],           # -I (/I): where the host's headers are included from
        defines=["ENGINE_CORE_GC", "LEVEL=2"],   # -D (/D): NAME or NAME=VALUE
        libraries=["../../build/engine_core.a"]) # linked after the objects (MSVC, clang, gcc, em++)
  ```

  `build(runner="ns::run_program")` makes an engine own main (SPEC.md 9.3 rule 2): the generated
  main returns `ns::run_program(entry, argc, argv, program)` instead of `snakehead::run_main(entry,
  argc, argv)`; the function comes from a host module the first module imports. `program` is
  `nullptr`, or with `source_path=True` (a development build) the first module's source file
  (absolute, forward slashes), where the engine finds the game's files as CPython finds them next
  to the script: a build without it keeps no path of the build machine in the executable. The
  engine runs the entry (with `snakehead::run_main`), then its frame loop at script depth 0, where the
  collector may run (engine.cppm; tests/hosts/attrs is a small runner, and
  the engine's project_options/project_options_test.py checks the generated main and that runner= with main=, and
  source_path= without runner=, are rejected).

  They apply to the program's own translation units (its modules, the host's sources and the
  hand-written main), not to the runtime, which is built once per toolchain and reused. A change
  of `include_dirs` or `defines` compiles those again, of `libraries` (or of a library's file)
  links again; the headers a unit read, found by the compiler's dependency output (`-MMD`,
  MSVC's `/sourceDependencies`), are tracked one by one, so an edit of a header in a
  subdirectory of an include directory compiles the units that include it.

  A `libraries` entry with a directory part (`/` or `\`) is a file, relative to the project
  file (a bare file name is not: write `./libfoo.a`); any other entry (`ws2_32.lib`, `-lm`) is a
  name for the linker and is passed as written (with clang on Windows, write a system library as
  `-luser32`: clang's driver takes `user32.lib` for a file). A library file is for one toolchain, and Snakehead
  does not build it: a project that builds with several is generated for each, as
  the engine's `project_options/project_options_test.py` does.

  **`snakehead stubgen` with explicit `.snkstub` files reads no project**: `snakehead stubgen
  host.snkstub` takes the files' own `stubgen(...)` calls and none of a `snakehead.build`'s
  `include_dirs`, so a header the C++ includes by a path relative to a directory such as the
  checkout's root is not found. Such a host is generated with `snakehead stubgen --project FILE`,
  or with no file named, from the `snakehead.build` found upward (its `stubgen_files(...)` and
  `build(include_dirs=...)`).

  Linking the engine's C++ core is the use this was made for: configure CMake with
  `-DENGINE_CORE_ONLY=ON` (no SDL3), build the target `engine_core` (`libengine_core.a`, or
  `engine_core.lib`; with MSVC or clang on Windows also `-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded`,
  the static runtime Snakehead's toolchains link), and write `include_dirs=` the checkout's root,
  `defines=["ENGINE_CORE_GC"]` and `libraries=` that file. `snakehead_gc` is not listed: the collector is
  in Snakehead's runtime. The host's own code must define `engine::core::fault()` and `engine::core::idle()`
  (object.hpp), which the library leaves undefined; the engine's
  `project_options/core_run.cpp` is a small one. The
  library is a release build, without `SNAKEHEAD_GC_DEBUG` (Snakehead's debug builds define it with
  `SNAKEHEAD_DEBUG`) and, with MSVC, without `/D_HAS_EXCEPTIONS=0`; neither changes what the
  headers declare.

## snakehead.ffi

C functions of a library, called from compiled code and from CPython with one file: tier 1,
step 1 (decisions D1 to D6; the issue keeps the design and the
measurements). Since D6, `snakehead.ffi` is a static subset of **cffi's API mode**
under its own name (D4): a build file, which CPython runs with the real cffi and the compiler
only reads, declares the C functions (`cdef`) and the C code that reaches them (`set_source`,
the real header included); the program imports the module it generates. Under CPython that
module is cffi's extension module; compiled, a C function is a pointer and a direct call.
`snakehead.ffi` is the feature's name: there is no module of that name (D6, open point 9).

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

- **The project file names the build files**, as setuptools' `cffi_modules=` does
  (`"x_build.py:ffibuilder"` is read too), and the libraries their `libraries=` give by key:

  ```python
  cffi_modules("tiny_build.py")
  ffi_library("tiny", windows="../../build/ffi/tiny.dll", linux="../../build/ffi/libtiny.so",
              web="../../build/ffi/wasm/libtiny.a")
  ffi_library("m", linux="libm.so.6")   # a name the system's loader finds
  ```

  A key is the name `set_source(libraries=[...])` gives, which is also the name CPython's
  linker reads (`tiny.lib`, `libtiny.so`), so one build file serves both. `ffi_library` takes a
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
  does). `library_dirs` are CPython's linker's; the compiler finds a library by its key. A
  `cdef(open(...).read())` file, `sources=`, `define_macros=` and the other options of
  `set_source` are errors that say they come later.
- **The cdef** (`compiler/lib/semantic/cdef.ml`): cffi's grammar without a C compiler or a
  preprocessor. Step 1 reads function declarations of scalar types and typedefs of scalar
  types (comments are dropped). Everything else is an error that says what brings it: pointers,
  structs, unions, enums, arrays, globals, `#define` and the `...` forms (step 2, as cdata and
  from the header), function pointers and `extern "Python"` (callbacks, step 2), variadic
  functions (open point 7), `char` (a bytes of length 1 in cffi; `bytes` is in the language,
  `char` and `char *` come with step 2), `wchar_t`, `long double`, `ssize_t` (not standard C: Windows has
  none; use `ptrdiff_t`), storage classes, and `f()` (write `f(void)`). Errors are reported at
  their line in the build file.
- **The types** and the Python values they take and give, as cffi converts:

  | C types | parameter | result |
  |---|---|---|
  | `signed char`, `unsigned char`, `short`, `int`, `long`, `long long` (each also `unsigned`), `int8_t` ... `uint64_t`, `intptr_t`, `uintptr_t`, `size_t`, `ptrdiff_t`, `intmax_t`, `uintmax_t`, and typedefs of them | `int`; one that does not fit the C type is cffi's OverflowError with cffi's message (`integer 300 does not fit '8-bit unsigned int'`, `can't convert negative number to unsigned`) | `int` |
  | `float`, `double` | `float` (an int is a compile error, as everywhere in the subset: write `16.0`) | `float` (`float`'s rounded to float32 first) |
  | `_Bool`, `bool` | `bool` | `bool` |
  | `void` (result) | | the call is a statement |

- **Typing** (SPEC.md 3.1): the compiler types each call from the cdef, so a
  wrong argument or a result used as the wrong type is a compile error. mypy sees cffi's
  module as untyped; the binding generator (step 4) will write typed stubs (`.pyi`) for
  the modules cffi generates. The tests' stubs are written by hand (`tests/ffi/typing/`).
- **The checker** (`Front.load` calls `Ffi.scan`; `Check.import_cffi`): a generated module is
  imported at a module's top level as `from _mod import ffi, lib` (aliases are fine). `lib` is a
  module whose attributes are the cdef's functions, each a host function of the importing
  module (its signature written as a stub would write it, `Ffi.signature_text`), so a call is
  checked and counted as a host call is (`snakehead::host_call`; the C function allocates
  nothing and raises nothing of its own). A call takes its arguments by position, as cffi's
  (cffi rejects keywords too). `ffi` is imported for the program's sake (step 2's cdata); any
  use of it is an error in step 1.
- **The C translation unit** (`Ffi.c_unit`, compiled by `snakehead build` as C11 with
  `set_source`'s and the project's include directories, keyed by its text and the headers it
  read): `set_source`'s C code, which includes the real header, then a `_Static_assert` per
  typedef of the cdef that the header gives it the same type (`_Generic((tiny_flags)0,
  uint32_t: 1, default: 0)`) and per function that the header declares it as the cdef does
  (`_Generic` on its address, which is not evaluated: no reference to the symbol), so a cdef
  that drifts from the library does not build, and the error names the line of the build file
  (`tiny_build.py:7: the cdef declares typedef uint64_t tiny_flags, which the header declares
  otherwise`); and a pointer per function, the slot, `int (*const
  snakehead_ffi__tiny_tiny_add)(int, int) = &tiny_add;` (looked up: the fallback below). It is the only unit that sees the
  library's header, so the generated C++ never sees `<windows.h>` (open point 10).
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
- **Every function of the cdef that cffi can call is callable, on every system** (central
  session, from D6: a program behaves as under cffi). A looked-up function no
  library has is called through the C translation unit's slot, the address of what that unit
  and the linked program define under its name: a function of `set_source`'s code (a `static`
  one too), an inline function of the header, a static archive of the project's
  (`build(libraries=)`), the C runtime (`abs`: `GetProcAddress` searches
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
  `set_source`'s code calling a library function is not supported in a looked-up module: the
  library is not linked. On Linux that does not link; on Windows (a follow-up) the call reaches
  the stand-in, which reports the AttributeError but returns 0, so the C code goes on with 0
  until the wrapper returns and the fault is raised. A failed check of the C translation unit is
  reported as the C compiler's failure (`clang++ failed`), after its errors, which name the
  build file's line (a follow-up: say so in the build's own words).
- **The C++** (`compiler/lib/lower/ffi_cpp.ml`), in the importing module's namespace before its
  functions, per generated module it imports: for looked-up functions a `void* const
  ffi_lib_<mod>_<i>_` per library (`snakehead::ffi::open(name, key, beside)`) and a `void* const
  ffi_sym_<mod>_<f>_` per function (`snakehead::ffi::symbol`, `either` over several libraries);
  an `extern "C"` declaration of each slot of the C unit; and a wrapper
  `ffi_fn_<mod>_<f>_`, a plain `noexcept` function that host_call calls, which checks each int
  argument (`snakehead::ffi::fits<T>`), calls through the pointer (looked up: the library's,
  else the slot) and converts the result
  (`snakehead::ffi::result`: a `std::int64_t` for an int, as a host function returns one). The
  variables and declarations are what the implementation unit (the header form: the source)
  holds (`Cppgen.Split.is_ffi_definition`; an inline variable of a module interface is not
  emitted by MSVC unless the interface uses it), initialized in order, before `main`. The
  wrappers are declared in the interface (header) and defined beside them. The loader is the
  runtime's `runtime/src/ffi.cpp` (`LoadLibraryExW` and `GetProcAddress`, or `dlopen` and
  `dlsym`), declared in `runtime/include/snakehead/ffi.hpp`.
- **A function nothing defines is a weak symbol** (looked up: no library has it and the C
  translation unit's slot has nothing either): calling it raises `AttributeError` ("cffi library '_mod' has no function 'f': its
  libraries do not define it") at the line of the call, reported as a host function reports a
  fault (`snakehead_host_fault`). With cffi, CPython's extension does not link (or import), and
  a linked build does not link either: a documented difference, which run-time guards (step 2
  and later) will rely on. A program that never calls the function runs.
- **A library that does not load** stops the program before `main` with
  `fatal: snakehead.ffi: the library 'key' (path) could not be loaded: ...` and exit status 1
  (under CPython the extension module does not import); no fault can be raised before the
  program's first frame.
- **Other differences from CPython**: an unsigned 64-bit result above 2**63 - 1 is an
  OverflowError at the call (CPython gives the int; ints past 64 bits wait); an int
  argument's OverflowError is a fault, which compiled code cannot catch (CPython can).
- **Rejected, each with what is missing**: in a program (`tests/rejects/ffi/`), `import
  ctypes` and `from ctypes import ...` (`Stdmods`: they point here; `ctypes` itself waits for
  the register VM), `from cffi import ...` and `import cffi` (a build file's; ABI mode,
  `ffi.dlopen`, is not supported), `from snakehead.ffi import ...` and `from snakehead import
  ffi`, `import _mod`, names other than `ffi` and `lib`, an import inside a function, a C
  function called with keywords or `*args` or the wrong number of arguments, used as a value,
  or not in the cdef, `lib` as a value, any use of `ffi`, and a key `snakehead.build` lacks; in
  a build file and a cdef (`tests/cdef`, a dune test), what the two lists above give.
- **Planned** (order): step 2, structs, unions, enums and pointers as cdata, `ffi.new`,
  `cast`, `string`, `buffer` and `from_buffer`, the `...` forms filled from the header, how a
  library opened by path or a function looked up after a context exists is spelled (open point
  1), `extern "Python"` callbacks; `bytes` (for `char` and `char *`); a cdef file; `sources=` and
  the other `set_source` options; the binding generator and its typed stubs (step 4); the
  sandboxed VM rejecting `snakehead.ffi` (open point 4).
- **Tests**: `tests/ffi_test.py` builds `tests/ffi/tiny.c` as a shared library (and, for
  `--cc wasm`, a static one), builds CPython's modules with the real cffi when it is installed
  (otherwise it compares with `tests/ffi/expected.json`, which `--update-expected` writes from
  CPython's cffi), and checks with each toolchain, in both forms: `crt.py` (the C runtime's
  `abs`, `labs`, `llabs`, `sqrt`, `pow`, `floor`, `sqrtf`, linked) and `tiny.py` (every type
  above, looked up) print the same as CPython; `tiny.py` still runs after it is moved with its
  library; `args.py` (ten arguments that do and do not fit) gives CPython's error line at
  CPython's line; `helper.py` (a looked-up module's `static` function of `set_source` and the
  C runtime's `abs`) prints the same as CPython; `missing.py` (a weak symbol; on the web, a link
  error) and `overflow.py`; `drift.py` (a typedef and a function's result that the header
  declares otherwise) does not build, and the errors name both lines; `archive/archive.py` (a
  looked-up function only a static archive of the project defines) is linked from it.
  `tests/cdef` (dune test) the cdef grammar and the build files, `tests/rejects/ffi/` the
  programs' errors, `tests/mypy_test.py` the programs under mypy --strict against
  `tests/ffi/typing/`.

## The collector

A non-moving, incremental mark-and-sweep collector (SPEC.md 5; finalizers, SPEC.md 5.2 A3 and A4). It runs only when the
host calls `snakehead::collect_step()` (or `snakehead::collect()`, a whole collection) at script depth
0: an idle point, where no compiled frame is live, so the C++ stack is never scanned.

The collector is Snakehead's `snakehead::gc`, in the runtime's tree (it was a directory of its
own, `gc/`, until): `runtime/include/snakehead/gc/gc.hpp`, `ref.hpp` and `shared.hpp`,
and `runtime/src/gc/gc.cpp` (with `space.inc` and `shared.inc`; namespace `snakehead::gc`, plain
C++20 on the standard library, including nothing else of the runtime; the driver compiles `gc.cpp`
beside the runtime, and a host that does not take the runtime builds it alone). Its contract (no
stack scanning, idle points, roots) is the comment at the top of `gc.hpp`; its own tests are
`runtime/tests/gc` (`python runtime/tests/gc/build.py`), its benchmarks `runtime/bench/gc`. It follows the engine core's rules (no exceptions, every function `noexcept`): what
fails returns a `snakehead::gc::Status`, which the runtime turns into its own error. The runtime's parts:

- `snakehead::Object` derives from `snakehead::gc::Object` (the header: the type; a class of Snakehead's, so that
  generated code finds the runtime's functions by argument-dependent lookup), `snakehead::Tracer` is `snakehead::gc::Tracer`,
  `snakehead::member<T>` is `snakehead::gc::Ref<T>`, and `snakehead::GcType` is `snakehead::gc::Type` (size, trace,
  finalize, rescan, id: what the collector reads, and the extension pointer it never reads).
- **The collector's type and the descriptor are two objects**:
every heap class
  has `static const snakehead::GcType gc_type`, which an object's header points to, and `static const
  snakehead::Descriptor descriptor`, Snakehead's runtime type information (the names, the module, the
  type id, the depth and display, the reserved members table). `snakehead::Descriptor` does not derive
  from `snakehead::gc::Type`: it sits behind the type's extension pointer (`gc_type.extension ==
  &descriptor`), and points back (`descriptor.type == &gc_type`). `snakehead::descriptor_of(o)` reads
  `o->type->extension`; no downcast. A type whose extension pointer is null is one script code
  cannot see (an engine type no binding exposes): debug builds stop the program when
  `descriptor_of` meets one, or a descriptor that names another type than the object's.
  `make<T>` writes `&T::gc_type` into the cell. Snakehead leaves the `GcType`'s own `id` at 0: the type
  id is the descriptor's.
- A finalizer stays on the collector's type: a host class names its `finalize` (which takes a
  `snakehead::Object*`) as `snakehead::heap_type<T, &T::finalize>()`, and the type's `finalize` is the
  trampoline `snakehead::finalize_with<&T::finalize>`. A script class deriving from a host class
  takes its base's (`gc_type{..., Base::gc_type.finalize, ...}`).
- `snakehead::allocate` and `make<T>` call `snakehead::gc::allocate` and `snakehead::gc::adopt` (an
  out-of-memory status is the fatal error "out of memory" (SPEC.md 4.3, M1); a finalizer's allocation, a header out of place
  and a mark test mode found incomplete stop the program, as before); `Handle<T>` is a
  `snakehead::gc::Root`; the pending exception is a root tracer of the runtime's.
- Script depth is the collector's unrooted frames (`snakehead::gc::unrooted_frames()`): host entries
  count them, and a fault's unwind puts the count back.
- The debug checks of the collector's inline code (`SNAKEHEAD_GC_DEBUG`) are on with `SNAKEHEAD_DEBUG`.

- A mark starts once as much was allocated as is live (at least 1 MiB) and advances a part
  per step, paced by what was allocated since the last one. Meanwhile the script runs between
  steps: a reference stored into the heap is shaded (Dijkstra's insertion barrier: generated
  stores write `snakehead::shaded(x)`, `member<T>` fields and the containers' own stores shade
  inside), and new objects start grey. At the mark's end the roots and the generators still
  alive (their fields change without the barrier) are traced again and the finalizers run;
  what was made during the mark waits for the next one.
- The sweep is lazy: large objects at once, then the pages a few per step (about one per 4 KiB
  allocated since the last step, at least 16). A cell taken from a page the sweep has not
  reached is marked, so that page's sweep keeps it; pages made meanwhile count as swept. With
  2,000,000 live objects (9,000 pages) the longest step went from 28 ms to 0.3-0.4 ms.
- Dropped generators (SPEC.md 5.2 A8, G1): a generator that closes has a keep test in its
  `gc_type` (`snakehead::keep_suspended<G>`: suspended, not before its start, finished or
  running). At a mark's finish, after the rescans, the collector takes one reachability snapshot
  (its rescan record is every generator, in the order they were made) and then hands over, in
  turn, each unreached one the test answers true for and no earlier one reaches, marked grey
  (`snakehead::gc::take_kept()`: a root until taken). What a handed-over one reaches is traced
  within the finish's budget (what is left of the step's, or a slice's in `collect_until`) before
  the next is considered, so a finish hands over every one whose graph fits (one a finish
  kept the mark open a step per dropped generator, 10k frames for a scene unload with 10k of
  them); the rest is traced by the collector's steps, not the finish's pause (a dropped
  generator over an unloaded scene does not grow the pause by the scene's size), and the next
  finish goes on. A step runs at most one pass over the roots and the rescans. One that another
  dropped generator holds waits for a later mark, after its holder was closed. When the candidates are used up a
  final pass traces the roots and the rescans again (they change without the barrier while the
  mark is open) and ends the mark. The runtime
  then closes them, the last made first, each under a host entry
  (`snakehead::close_dropped_generators()`, which `collect_step()` and `collect()` call after the
  collector returns; a host that calls `snakehead::gc::collect_until` itself calls it). After a
  close the generator is finished and the next mark frees it. At a stand-alone program's end
  `run_main` calls `snakehead::close_suspended_generators()` (after the report of an uncaught
  exception, and on SystemExit; not after a fatal error, which exits at once): when any generator
  is suspended in a cleanup (`snakehead::gc::next_keeper()`), whole collections close the dropped
  ones until one finds none, then the ones still reached are closed in the order they were made,
  at most twice as many closes as there were suspended generators then; a fatal error in a close
  makes the status 1. An operation's error in a close's cleanup lands in the close's host entry,
  which reports it as ignored, as close_generator reports a raise (`generator_dropped_fault.py`).
  `tests/cases/generator_dropped*.py` check it against CPython; `tests/hosts/regions` drops two
  generators (closed after a whole collection, and by the step that finishes a mark while its
  sweep is under way) whose finally clauses save payloads only they held; `tests/hosts/churn`
  drops one per step, holding a host Resource, and counts closes and finalizers.
- Test mode (`snakehead::gc_test_mode(true)`): one object marked per step, and each mark checked
  against a stop-the-world mark before the sweep. `tests/hosts/churn` runs in it while its
  script moves references between long-lived objects, `tests/hosts/tree` while its script
  re-links host nodes (traced host fields), and `tests/hosts/regions` while generators are
  suspended inside try, finally and with regions.

- Pages of one cell size, aligned to their size, start with bitmaps: allocated cells, cells the
  mark reached, and cells whose object keeps its `Object` part after a vtable pointer
  (`make<T>` notes it). The sweep frees unreached cells into their class's free list, which
  the inline allocation takes first. Large objects (over 256 bytes) come from malloc.
- An object has its type before its constructor runs (SPEC.md 5.2 A1): cells come zeroed
  (large objects from calloc), `make<T>` writes the type (`&T::gc_type`) into the cell and records the
  object before placement-new, and `Object`'s constructor takes the type from the
  collector (`snakehead::gc::constructing()`) rather than clearing it. A constructor that faults part-way
  leaves a typed object with zero in its unset fields; `tests/hosts/churn` makes such objects
  while a mark is under way and checks they are traced and finalized.
- No member may rely on that zeroing, nor on the zeroing value-initialisation (`T()`) itself
  requires: storage before a constructor runs is not the object's value in C++, and GCC
  (`-flifetime-dse`) takes it as indeterminate once a constructor starts. GCC 15 dropped both
  for a frame object (`snakehead::stack`) whose class has no user-provided constructor of its own
  but a base with one (a class giving a class default), and read a default bit no class had set.
  On the heap the cell has escaped into `adopt()` (which may call out-of-line code)
  before placement new, so the compiler keeps its zeroing today, not by C++'s rules. So every
  member the program or the collector reads zeroes itself with its own initializer (`{}`): a
  class's set and default bits (`fields_set_`), the order of first assignments (`FieldOrder`),
  and every field of a script class (a pointer to a builtin object included, which
  `trace_fields` reads even where an `__init__` that raised left it unset).
  `corpus_test.py --poison-frames` (SNAKEHEAD_POISON_FRAMES) builds frame objects
  default-initialised in storage of ones, so that clang and GCC show such a read.
- Every heap type's `gc_type` has a trace function: generated classes, closures, value
  structs and generators get a `trace_fields` that passes each field to `snakehead::trace`
  (handles mark the object they point to; numbers and enums nothing). A finalizer frees what an
  object owns outside the heap (only host classes need one).
- Roots: a `snakehead::Handle<T>` in the host's own memory, root tracers
  (`snakehead::add_root_tracer`), `sys.argv`, and a pending exception. A host program that collects
  starts through `snakehead::run_host` (script depth 0), not `run_main`.
- `tests/hosts/churn`: 300 steps of garbage with some kept, a collection after each; the report
  must match CPython's and the live objects stay bounded.
- The runtime's objects keep their storage in the heap: list, dict and set hold their elements
  in blocks that are heap objects of their own (`detail::HeapVec`; growing allocates the new
  block first, so a failed allocation leaves the container as it was), and a str is one
  immutable heap object, its UTF-8 bytes and a NUL after the header. The collector counts it
  all for pacing, and none of them needs a finalizer: only host classes may have one.
- Finalizers (host classes only: their `gc_type`'s `finalize`). An object whose type has one
  is recorded when made; after a mark, at depth 0 and before the sweep, the unreached ones are
  finalized once and dropped from the record, so the sweep never visits a dead object's type.
  A script class deriving from a host class inherits its finalizer. A
  finalizer may only free what its object owns outside the heap: in debug builds
  (`SNAKEHEAD_DEBUG`, defined with debug information) allocating, faulting, making a Handle or
  running script code there stops the program (`tests/expect/finalizer`). `tests/hosts/churn`
  counts the releases of its host's `pool::Resource` and of a script subclass.

### Threads and jobs (SPEC.md 5.3)

SPEC.md 5.3 specifies two models side by side: threads on one shared heap,
with no GIL-like lock and data races as in Go (T1, T2), and jobs on private heaps that behave
like sub-interpreters (J1 to J3). **What is built is the second only.** Every heap is used by one
thread at a time: the main thread's default heap, or a job's `Heap` (Jobs, below). `threading`
is rejected (`compiler/lib/semantic/stdmods.ml`), and nothing below exists yet. What the shared heap will
ask of the compiler and the runtime, for the design:

- **Synchronisation points for the analyses** (SPEC.md 5.3 T3, proposed). The compiler may
  assume a race-free program, so between two synchronisation points no other thread changes an
  object this thread uses. A call that may synchronise (a `threading` primitive, a host call not
  known to do none, and under CPython every call into Python) is treated as a call that may
  re-enter script code is today: `body_keeps_lengths` (Lists, below) already refuses any call
  but pure builtins in a loop's body, so the counter bounds it proves need nothing new. Any other
  fact kept across a call (a length alias, a narrowing) is kept no further than a
  synchronisation point, for objects other threads may reach.
- **Proofs about objects that have not escaped stand across those calls.** An object made in
  the frame that escape analysis (SPEC.md 5.1) shows has not escaped is reachable by no other
  thread, so a range proof about a list the function made and still owns alone survives a
  synchronisation point. This needs the escape result for lists, which v1 of 5.1 does not
  compute (user classes only): designed with the shared heap.
- **The collector on the shared heap** is open (SPEC.md 5.3 T5). Under (a), the global idle
  point, nothing changes in generated code. Under (b) with a shadow stack, every function that
  holds a heap reference across a safe point pushes it into a per-thread frame record: a
  codegen decision, with its cost measured against the conservative stack scan, which needs
  nothing from generated code but cannot work on WebAssembly.
- **Per-thread allocation buffers and a release queue** (SPEC.md 5.3 T4, T6). Allocation from a
  buffer the thread owns takes no lock; a handle released on another thread goes on a lock-free
  queue with many producers, drained where the collector runs. Both are the collector's
  (`runtime/include/snakehead/gc/gc.hpp` lists them as not built).
- **Several collectors** (SPEC.md 5.3 C1, decided): the shared heap's, the job heaps' (today's
  collector) and the bare-metal one, behind a common API where that helps. Which API and
  how much code they share are open (C2, C3).

## Objects in their function's frame (escape analysis)

The rules are SPEC.md 5.1. The pass is `compiler/lib/semantic/escape.ml`; it runs after the effects pass
and before the @noalloc classification, which uses its result. Generated code declares the
storage first in the body, `snakehead::stack<Hit> hit_obj;`, and builds it in place,
`Hit* h = hit_obj.make(...)` where it would write `snakehead::make<Hit>(...)`; locals stay pointers.
A local that escapes takes every value assigned to it along.

- `snakehead check --escapes FILE` prints every site with its placement and the reason; a `@noalloc`
  rejection names the escaping use ("allocates a Vec object (it escapes: returned at line 14)").
- `SNAKEHEAD_CLANG_FLAGS="-fsanitize=address"` builds with AddressSanitizer; every case and corpus
  program runs clean with `detect_stack_use_after_return=1` (Linux clang).

## Effects and the claims `@noalloc` and `@noraise`

`snakehead check --effects FILE` prints, for each function and method, what the two claims of
SPEC.md 4.5 would find: `noraise`, or the exception classes it may raise (the errors of its
operations among them, since C1; `RecursionError` left out), and `noalloc`, or
`may allocate:` with the first site that does (`f: may raise KeyError; noalloc`). The golden
tests keep this report for every case (`tests/golden/*.effects`).

`@noalloc` code (C5; it replaced `@realtime`, which meant the same since C1) does not
allocate, so it never triggers collector work (SPEC.md 5), and calls no host function marked
`@reenters` (the script code it runs may allocate). What a path that raises allocates does not
count: neither an operation that can raise nor a `raise` (its exception and arguments) breaks
the claim. An `int` operation not proven to fit does not break it yet: that part comes with the
integers' integration (C9). These count as allocating:

- list, dict and set literals and comprehensions; f-strings, `%` formatting and
  `str.format()`; `str()`, `repr()`, `chr()`; str concatenation, repetition, indexing and
  slicing; str methods returning a str, a list or a tuple; list slices; set `| & -`;
- `list.append`, `d[k] = v`, `dict.setdefault`, `set.add`, `sorted()`, `sort(key=...)` (the
  keys), assigning to a list slice;
- constructing an object other than a value dataclass, unless it lives in its function's frame
  (below), and calling a generator (its frame); a dataclass's `default_factory` (where a call
  leaves the argument out, and in the constructor for a field outside `__init__`, even of an
  object in the frame).

`any()` and `all()` of a generator expression do not allocate (a loop); `sum`, `min`, `max`
and the others of a generator expression build its list first. `min`, `max` and `sorted` with
`key=` say they call a function value.

`print` and the dict views do not count, and neither do other host calls: those are the host's
own C++. A host function marked `@allocates` in its stub does count (it allocates on the script
heap), and so does one returning a `str`, which is copied into a new `snakehead::str`.

`from snakehead import noalloc, noraise` and `@noalloc` / `@noraise` on a function or method
claim it (either, or both, in any order). The build fails at the first site that breaks a claim,
naming the call path down to the cause (`total is claimed @noraise (line 9), but this calls
lookup, which may raise KeyError (line 6)`). Every override of a claimed method, and theirs, must
keep the claim, because a call can dispatch to them. A generator cannot be claimed `@noalloc`; a
`@noraise` generator claims it of its body.

`@noraise` reads the raise sets (`Effects.raises_and_fails`): no class but `RecursionError` may
leave the function. `RecursionError` is not covered (decision 4, option (a), the
recommended reading, pending the owner): every call of the program's code can raise it (C1 part
4), as the interrupt checks are not covered either. The site search (`Effects.block_raise_site`)
walks the body in source order with the classes still uncaught: a `try` takes out of its body's
search the classes its handlers catch; a call names its callee and searches the callee's body for
the classes the call lets through. Int arithmetic wraps (SPEC.md 3.3) and raises nothing; a
conversion to int past 64 bits (`int(1e300)`) is a fault no except clause catches until C9, not
covered. What the raise sets prove cannot raise, and so what `@noraise` accepts without a `try`:

- arithmetic: `+ - *` of ints and floats, unary minus, comparisons, `/ // %` by a non-zero
  constant, a shift by a non-negative constant, `int ** n` with a constant `n >= 0`, a constant
  expression (folded), `(x << n) & mask` with a constant non-negative `n`;
- field reads the definite-assignment pass proves set; a local narrowed by a test (`n =
  p.name; if n is not None: len(n)`);
- calls of functions and methods whose raise sets are empty (but for `RecursionError`), and of
  the built-ins whose facts say they cannot fail (`len`, `abs` and `max` of floats, ...);
- a loop over a list; `in` on a dict or set keyed by a type that cannot be a float (a nan key is
  a `ValueError`).

Not proven, so under `@noraise` they need a `try`: any index (`xs[i]` is an `IndexError` even
under `for i in range(len(xs))`: the bounds proof of `--checks` lives in the lowering, which runs
after the claims), a dict lookup after `k in d`, a field narrowed by a test (read through a check,
`TypeError`, SPEC.md 4.3 row 10: read it into a local), a division by a variable, any call of a host function or method
(the host may report an error), resuming a generator, and a call of a function value whose type's
values may raise.

A loop over a dict may fault when its body writes a dict or calls user code: a dict that gains
or loses a key during the loop faults, as CPython raises RuntimeError.

The whole-program analyses (the raise sets and fault flags, the recursive functions, the
escaping parameters, the unsafe sites, the side-effect levels) run on
`compiler/lib/semantic/callgraph.ml`, which keeps them linear in the program (task B2 of "Build speed"):

- The edges are collected once per function: what its body calls, or what its effects read
  of other functions. A method call is a node of its own, a virtual call, whose edges go to
  the method and its overrides, so a base method with many overrides called from as many
  functions costs their sum, not their product.
- The recursive functions are those on a cycle: one pass of Tarjan's strongly connected
  components (without recursion, so a deep call chain does not grow the stack). The graph has
  every call the runtime can make: a virtual call goes to every override, directly or
  not; a `with` calls `__enter__` and `__exit__`; what the runtime prints, formats, compares
  or hashes calls the classes' `__str__`, `__repr__`, `__format__`, `__eq__` and `__hash__` (a
  default `__str__` its `__repr__`, a default `__format__` its `__str__`). A callee that is not
  one function is a synthetic node (`Callgraph.S`): a call of a function value, or one passed
  to a built-in (a key function, map()'s), goes to the node of its type, whose edges go to
  every function value of a matching type; next() or send() of a generator known only by its
  type goes to every generator; a host function that re-enters script code goes to every
  override of a host class's method and every function value passed to the host. A loop or
  `yield from` over an iterator known only by its type goes to the functions of map() and
  filter() iterators, but not to the generators, as CPython 3.14 does not count a generator
  resumed that way (100,000 nested ones run). CPython 3.12 does count it (RecursionError at
  5,000 nested, SIGSEGV at 100,000): the depth is a listed difference (SPEC.md 8.1 item 3). A
  known gap: generators nested 1,000,000 deep through `for` loops crash Snakehead with SIGSEGV (a
  native-stack question, not the call graph).
- The fixed points evaluate again only the functions whose inputs changed (their callees'
  results, or the program's shared sets of what generators and function values raise), in
  the order rounds over every function would. They therefore find exactly what those rounds
  found, in the same order: a raise set keeps the order its exceptions were found in, which
  the error checks after a call and the diagnostics follow.
- The components, in callee-first order (`Callgraph.sccs`), are for a fact that is a union
  over the callees, such as what a call may resize (P4): final for a component once the
  ones it calls are. The side-effect levels (`Levels.compute`) are such a fact: their fixed
  point evaluates the bodies in that order, again only where a level they read rose,
  so a call chain takes one pass whatever order its functions are written in.

## Enums

`class State(Enum):` (from `enum import Enum, auto`) with members `NAME = value`. The values are
int literals, str literals or `auto()` (the previous int plus one, starting at 1). Supported:

- `State.IDLE`, and `s.name` and `s.value`;
- `==`, `!=`, `is` and `is not` between members of one Enum;
- `for s in State`, in definition order, and `len(State)`;
- `State(value)`: a value no member has is a ValueError fault, as CPython raises;
- `State["NAME"]`: a literal name is checked when compiling; another str is looked up when the
  program runs, and a name no member has is a KeyError fault, as CPython raises;
- methods taking `self` first (not generators). A method becomes the function
  `State_name(State self, ...)`, emitted after the module's other definitions, so it may use
  any of them. `@staticmethod` and `@classmethod` ones are functions without the member, called
  `State.make(...)` (or through a member); in a class method `cls` is the Enum (`cls.IDLE`,
  `cls(1)`, `for s in cls`, `len(cls)`). A `@property` is read as `s.label`. `__str__` and
  `__repr__` of one's own (`def __str__(self) -> str`) are what `print`, `str()`, f-strings,
  `repr()` and containers show (the functions `State_str_`, `State_repr_`); other dunder
  methods are rejected.
- aliases: a name with an earlier member's value is that member (`State.OFF is State.IDLE`),
  not counted by `len()` or iterated, and found by `State["OFF"]`.
- members as dict keys and set elements;
- members as fields, including in frozen value dataclasses, and as parameter defaults and
  `Final` constants;
- `print`, `str()`, `repr()` and f-strings, with CPython's text (`State.IDLE`, `<State.IDLE: 1>`).

`class Level(IntEnum):` and `class Color(StrEnum):` (int values, and str values) work the same
way, and their members are also their values where an int or a str is expected: as arguments,
in arithmetic, unary `-`, `+` and `~`, and comparisons (`Level.HIGH + 1`, `Level.LOW < Level.HIGH`,
`Color.RED == "red"`),
for the value's methods (`Color.RED.upper()`), for `len()`, `int()`, `abs()` and the like, and
with format specs. `str()`, `print` and f-strings show the value, as CPython 3.11 and later do;
`repr()` shows `<Level.MID: 2>`. In a StrEnum `auto()` is the member's name in lower case.

`class Perm(Flag):` and `class Mode(IntFlag):`: `auto()` is the next power of two, and a member
may combine earlier ones (`RW = R | W`). Values combine with `|`, `&`, `^` and `~` into values of
the Flag that need not be members; `a in b` tests the bits, a value is false when it has none
(`if flags:`, `bool()`); `for p in Perm` and `len(Perm)` go over the members of one bit, and
`for p in value` over the value's members of one bit in definition order (`enum_value_members_`),
as CPython 3.11 and later iterate it; `len(value)` counts its bits (`enum_bit_count_`; an
IntFlag's bits no member has too, as CPython counts them). A value's
`.name` (a `str | None`, as typeshed has it) is a member's name, or its members' joined by `|` in
bit order (`R|X`), None for 0; `str()` and `repr()` show what CPython 3.12 does (`Perm.R|X`,
`<Perm.R|X: 5>`, `Perm(0)`). `Perm(v)` faults with ValueError for bits no member has. An IntFlag's
values are ints too, as an IntEnum's, `| & ^` with an int give the IntFlag (keeping bits no member
has: `<Mode.A|4: 5>`), `~` flips the bits up to its highest, and `str()` shows the int. Members
are value patterns of a `match` (`case Color.RED | Color.GREEN:`), and a match over every member
needs no `case _` (see match statements).

An Enum becomes a C++ `enum class` of its members, emitted before everything else in the module.
Next to it come:

- the helpers generated code calls: `enum_members_`, `enum_name_`, `enum_value_`, `enum_index_`,
  `enum_missing_`, `enum_name_index_` and `enum_missing_name_`. They take the enum type, so
  `State{}` picks the overload.
- the functions the runtime finds by argument-dependent lookup: `to_text`, `repr_text`,
  `hash_key` and `key_equal`.

`State(value)` and `State[name]` check at the call site, so a fault is reported at that Python
line. A Flag's enum class has the flags themselves as its values (`enum class Perm :
std::int64_t { R = 1, W = 2, X = 4, RW = 3 }`), with `operator|`, `&`, `^`, `enum_invert_`,
`enum_contains_` and `enum_flag_name_` beside it (names through the runtime's
`snakehead::flag_name`).

## Parameters and calls

A call's arguments are bound to the parameters by the checker (`Check.bind_args`): by position,
then by keyword, then defaults; the HIR call carries every parameter's value, in parameter
order, with the order Python evaluates them in.

- `*args: T` collects the positional arguments past the parameters taken by position as a
  `tuple[T, ...]`, homogeneous: in C++ one parameter `snakehead::tuple_of<T>`, a `snakehead::list<T>`
  no code changes, so the list's functions read it. A call builds it in place
  (`snakehead::tuple_of<snakehead::Int>{1, 2}`, `snakehead::tuple_of<snakehead::Int>()` for none).
- A `tuple[T, ...]` (written, or a `*args`) is read as a list is: an index (`tuple index out of
  range`), a slice (a `tuple[T, ...]` again), `in`, `len()`, a loop or comprehension, a
  condition, `count()` and `index()`, `list()`, `sorted()`, `sum()`, `min()`, `max()`; printed
  as CPython prints a tuple (`()`, `(1,)`, `(1, 2)`). `t + u`, `t * n` and `n * t` make a new
  `tuple[T, ...]` (`t += u` and `t *= n` store a new one: another name for the old tuple keeps
  it), and `==`, `!=`, `<`, `<=`, `>`, `>=` compare item by item as a list's do (above); the
  other operand may be a fixed tuple of `T`s of any length, converted, as mypy types it
  (`tests/cases/tuple_of_ops.py`). It cannot be changed (no store, no method that writes,
  rejected), unpacked into names (its length is known only when the program runs), or be a dict
  key yet. A written tuple of `T`s, `(1, 2)`, converts where a `tuple[int, ...]` is expected.
- `f(*xs)`: a list, a `tuple[T, ...]` or a tuple of `T`s spreads into `*args`
  (`snakehead::tuple_of<T>::of(1, snakehead::spread(xs))`), its elements of exactly the item type.
  `*t` of a `tuple[T, ...]` alone is `t` itself, as in CPython (a tuple is never changed); a
  literal spread out, `f(*(1, 2))`, is its items given one by one. A tuple variable of known
  length also fills parameters taken by position (`point(*xy)` is
  `point(std::get<0>(xy), std::get<1>(xy))`); a list there is rejected (its length is known only
  when the program runs), as is a tuple that is not a variable.
- Parameters after `*` or `*args` are keyword-only, those before `/` positional-only, with
  CPython's errors at compile time (a missing keyword-only argument, a positional-only one
  passed by keyword, too many positional arguments). C++ default arguments are written only
  where every later parameter has one too.
- Functions, methods (an override keeps its base's kinds and keyword-only names; its default
  values are its own, SPEC.md 3.4), constructors, generators and generator methods, nested functions and generic functions take
  them (a generic call infers its type parameters from the items of `*args` too; a spread
  there goes only to `*args`). A function with `*args` or keyword-only parameters is not a
  value yet (a `Callable[[...], R]` takes every parameter by position): call it, or wrap it in
  a lambda. A lambda takes plain parameters only. Host functions take plain parameters (C++
  has no `*args`): a stub's function with others is left out with why.
- `**kwargs` and `f(**d)` are out (SPEC.md 3.4).
- An override's defaults: a call that leaves an argument out takes the
  default of the receiver's class. Where the methods of an override family (the top method and
  every override below it, in one module) disagree on a default, another value or none, each
  method gets a trampoline `snk_h_dflt_<name>(mask, params...)` (a hidden name), virtual as the method is
  (`Decl.add_default_trampolines`): it fills the parameters the mask names with its own class's
  defaults, raises CPython's `TypeError` for those it has none for (positional ones reported
  first, as `missing_arguments` in Python/ceval.c does), and calls its method. A call through a
  method that leaves out a parameter whose default an override below gives otherwise calls the
  trampoline with that mask (`Check.object_method_call`); any other call is the method's own, so
  a family that agrees costs nothing. The trampoline's frame is hidden from tracebacks (a library
  frame, `Decls.with_frame ~hidden`): CPython's `TypeError` comes from the call's frame. An
  override in another module than the family's top that changes a default is rejected (that
  module's calls were checked without the trampoline), as are unannotated methods and host
  virtuals with other defaults (`tests/cases/override_defaults.py`,
  `tests/cases/override_default_dropped.py`).

## Closures

Nested `def`s and `lambda`s, and module functions used as values (SPEC.md 3.4: read-only
closures). Their type is `Callable[[A, B], R]` (from `collections.abc` or `typing`): parameters,
results, locals, fields and list elements may hold one, and calling it calls the function.

- A closure reads the outer variables it uses. One assigned once in its function (a parameter,
  or one assignment outside loops) is copied when the closure is made: that is the value
  CPython reads when it runs.
- A variable a closure assigns (`nonlocal`), or one its function assigns again after the
  closure is made, is shared: it lives in a heap cell (`snakehead::Cell<T>`) made when the function
  starts (one per call, as CPython's cell), which the function and its closures both read and
  write, so a closure sees the variable as it is when it runs. A loop variable, a with or
  except target and an unpacking target take their value through a hidden local
  (`for (std::int64_t i_value = 0; ...) { i->value = i_value; ... }`), so every closure made in
  the loop reads the one cell, as CPython's do (`[lambda: i for ...]`-style lists see the last
  value). A parameter that is shared is passed as `<name>_arg` and put in its cell when the
  function starts. The `nonlocal` names the nested functions declare are found in a pre-pass
  over the body before it is checked, so a read written before the nested `def` in source
  order is through the cell too (and a narrowed read there is checked). An except
  clause's `as` name is one of the function's bindings for that pre-pass too, so a nested
  function's `nonlocal` of it makes it a cell from the handler's start. A variable of a
  generator cannot be shared yet. `nonlocal` is part of the subset (SPEC.md 3.4).
- A nested function may call itself: its name is declared before its body and shared (its cell
  is set once the function is made).
- A nested function may have default values. CPython evaluates them once, when the `def` runs:
  a constant is written at each call; any other default goes into a hidden local
  (`g_m_default`) assigned just before the closure is made, and a call by the function's name
  that leaves the argument out passes that local (a closure making the call captures it). A
  call by its name takes keywords in any order; the arguments are evaluated as written, then
  passed by parameter.
- A lambda takes its parameter types from where it goes: an annotated variable, a parameter, a
  result.
- Closures in `__init__` (the class's struct then follows the closure's) and in methods of frozen
  value dataclasses (a closure keeps a copy of the object; its struct follows the class, whose
  methods are defined after it).
- `obj.method` as a value: the object read then, the method called through its pointer (so a
  subclass's override runs, as in Python): `snakehead::bind_method`, a frozen value dataclass by copy.
- What a call of a function value may raise flows through its type: each function type the
  program makes values of (closures, functions, generic functions and bound methods of that
  type) has the user exceptions those values may raise, a fixed point with the other effects,
  and a call of a value of type `t` may raise what any value of `t` may (the type is all the
  call knows); a type parameter matches any type. The call is checked after, as any raising call.
  Faulting is allowed. Making a function value counts as allocating for `@noalloc`, and calling
  one breaks `@noalloc`, since it may do anything.

A closure becomes a C++ struct of the captured values whose `operator()` is the body, emitted
before the function it is in. A `Callable` is a `snakehead::fn`: one pointer to a heap object
holding the closure's struct or the function's address, with no destructor, so a fault may
skip a local holding one; making one allocates. In a method a closure may read
`self` (and assign its fields): it captures the object as the field `self_`. The class and the
closure need each other there, so the struct comes before the class with `operator()` declared,
and its body after the class.

## Generics

Generic functions, methods and classes in PEP 695's syntax, `def first[T](xs: list[T]) -> T`,
`class Box[T]:` (SPEC.md 3.2: generics as templates). In a generic function a type parameter's
values can be stored, passed, returned and put in lists, dicts, sets, tuples and `Callable`s;
nothing else is assumed of them, so operators, printing and comparisons on an unbounded one
are rejected.

- Each call infers the type parameters from the arguments, in source order (keywords too). A
  lambda argument takes its parameter types from the arguments before it:
  `map_list(xs, lambda x: x * 2)`; one whose parameter types only later arguments give is
  checked after them (`takewhile(lambda x: x < 5, xs)`), as is a generic function given as a
  value. Parameters whose type has no type parameter may have default values, and an `X | None`
  one may default to None.
- Every type parameter must appear in a parameter's type, so that a call can infer it.
- A type parameter used as a dict key or set element must be hashable where it is called.
- Bounds and constraints: with `T: Shape` (a class, or `int`, `float`, `str`, `bool`) a value of
  `T` is used as the bound (its methods and fields, an int's operators), and a call must bind
  `T` to a subclass of the bound (to exactly `int` for `T: int`: a bool would be a C++ bool where
  the body computes with ints). With `T: (int, str)` a call must bind one of them, and two values
  of `T` take `+`, `-`, `*` (when each type keeps its type under the operator), comparisons
  (when each type is ordered) and printing. Where the constraints are `int` and `float`, two
  values of `T` also take `/` (a float: `snakehead::param_truediv`, an overload for each), `//` and
  `%` (a `T`, with CPython's floor semantics for each type), and one takes unary `-`.
- A function whose type parameters are all constrained and whose body does not check with them
  left as they are (an operator with a constant, `x * 2` on `T: (int, float)`; a built-in or
  method of each type) is checked once per combination of its constraints, as mypy checks it
   (D4): each combination is a function of those concrete types
  (`Hir.func.mono`), written as an explicit specialisation of the declared function template
  (`template <> inline snakehead::Int double_<snakehead::Int>(snakehead::Int x)`), so that calls and
  references name their type arguments as for any generic function. The passes after the
  checker see the instances' bodies in turn. A body that checks with the type parameters as they
  are stays one template. A method of a non-generic class works the same way: its
  combinations are explicit specialisations of the member template
  (`template <> inline snakehead::Int Calc::twice<snakehead::Int>(snakehead::Int x)`,
  `Hir.meth.mmono`). A generator or an async def works the same way when all its type
  parameters are constrained: each combination is an explicit specialisation of the
  generator's class template (`template <> struct doubles<snakehead::Int>`, with its own
  `gc_type` and `descriptor`), and calls are as for any generic generator
  (`snakehead::make<doubles<snakehead::Int>>`); a generator method of a non-generic class is
  the generator function the checker makes of it (Decl.generator_method_functions). A closure
  inside such a function or method (a lambda, or a nested def) is checked per
  combination too, and each combination's closure struct has its own name
  (`tests/cases/generic_constrained_closure.py`, `tests/cases/generic_constrained_generator.py`).
  An unannotated lambda whose type the constrained parameter changes needs a hint
  (`f: Callable[[T], T] = lambda ...`): inference cannot write one signature for both
  combinations (`tests/rejects/constrained_mono_closure_hint.py`).
- A generic class whose own type parameters are all constrained works the same way: a
  method or constructor that needs an operator of a class parameter with a constant
  (`self.x = x * 2`) is checked once per combination of the class's constraints, each
  combination an explicit specialisation of the member template with the class's type
  arguments (`template <> inline snakehead::Int Box<snakehead::Int>::twice()`; in the module
  form declared in the interface and defined once, without `inline`, in the implementation unit,
  as a method of a class that is not a template: MSVC emits no definition of such a
  specialisation defined inline in a module interface, and the link failed); the class
  template's fields, written in its type parameters, give each instantiation its own field
  layout and its own `gc_type` and `descriptor`, so `type(Box(3))` is
  `Box<snakehead::Int>`'s descriptor and `type(Box(1.5))` `Box<double>`'s: two combinations
  are different classes to `type()` and `is` (CPython's generic class is one class at run
  time; recorded). The class's fields are found with the type parameters
  as they are (an operator of a constrained one with a constant keeps it there), and a body
  that needs no such operator stays one template. A method that calls a specialised one
  instantiates it for the combination's types
  (`tests/cases/generic_class_constrained.py`).
- With only some type parameters constrained the function is written as overloads, one
  per combination of the constrained ones, with the unconstrained ones still template
  parameters (`template <class U> snakehead::Int snk_h_twice_mono(snakehead::Int x, U y)`);
  the function template forwards to the overload the constrained types pick
  (`template <class T, class U> T twice(T x, U y) { return snk_h_twice_mono(x, y); }`), so
  calls and function values still name all the type arguments. A body that checks with the
  type parameters as they are stays one template
  (`tests/cases/generic_partial_constrained.py`).
- The shapes that leave template parameters in a combination, where C++ has no partial
  specialisation of a function or member template; calls stay as they are (no extra type
  arguments) in each:
  - A method's own constrained type parameters on a generic class none of whose parameters is
    constrained (`class Holder[A]` with `def twice[U: (int, float)]`), or a method with only
    some of its own constrained (on such a class or a non-generic one): each combination is an
    overload of a hidden member, the constrained types concrete and the rest still template
    parameters, declared in the class and defined after it
    (`template <class A> inline snakehead::Int Holder<A>::snk_h_twice_mono(snakehead::Int x)`);
    the method is a member template defined in the class that forwards to it
    (`template <class U> U twice(U x) { return snk_h_twice_mono(x); }`).
  - A plain generic method on a class whose type parameters are all constrained
    (`class Box[T: (int, float)]` with `def bump[U]`): each combination of the class's is an
    overload of a hidden member template, told apart by a first argument that names the
    class's type arguments
    (`template <class T> template <class U> inline snakehead::Int Box<T>::snk_h_bump_mono(snakehead::type_args<snakehead::Int>, U u)`),
    and the method, defined in the struct, passes its class's
    (`template <class U> T bump(U u) { return snk_h_bump_mono(snakehead::type_args<T>{}, u); }`).
    It was an explicit specialisation of the member template for that class
    (`template <> template <class U> inline snakehead::Int Box<snakehead::Int>::bump(U u)`),
    which MSVC (19.43) does not instantiate when it is defined in a module interface, for an
    importer or for the module's own implementation unit: the module form did not link (
    clang and the header form did).
    A method with only some of its own parameters constrained on such a class is not supported
    yet (it would need both).
  - A generator or async def with only some type parameters constrained: each combination is a
    partial specialisation of the generator's class template
    (`template <class U> struct doubles<snakehead::Int, U>`), with its `gc_type` and
    `descriptor` templates of the kept parameters; calls are as for any generic generator
    (`snakehead::make<doubles<snakehead::Int, snakehead::str>>`).

  A generic class with only some of its own parameters constrained stays one template
  (`tests/cases/generic_constrained_shapes.py`).
- A generic function as a value where a function type is expected
  (`f: Callable[[list[int]], int] = first`): its type arguments from that type.
- Closures in a generic function: their structs are templates of its type parameters; in one
  checked once per constraint, each combination's is an ordinary struct of that combination's
  types.
- Generic methods (`def tag[T](self, x: T)`): C++ member templates, which cannot be virtual, so
  one cannot be overridden.
- Generic classes: the type parameters are in scope in the fields and methods; an instance is
  written `Box[int]` or inferred from the constructor's arguments (`Box(3)`; or the type
  expected, `b: Box[float] = Box(1.5)`), and its fields and methods are the class's in its type
  arguments. A generic dataclass prints as CPython does, and `==` compares its fields (its
  template's `eq_`, a field of a type parameter through `snakehead::py_eq`). A class's type
  parameters may have bounds and constraints, as a function's: its methods use a value of `T` as
  the bound, and `Box[X]` (written, or inferred from the constructor) must meet them. A frozen
  generic dataclass is a heap object, as is any frozen dataclass that cannot be a value struct
  (reference fields, a base class): the checker rejects assignments to its fields. A closure
  in a method of a generic class, or in a generic method, is a struct template whose
  `operator()` is defined after the class (`template <class T> T same_closure<T>::operator()()`).
  Not yet: deriving from a generic class (`class IntBox(Box[int])`).

A generic function becomes a C++ function template; a call names its type arguments
(`first<snakehead::Int>(xs)`), since deduction would take an int literal as `int`. A generic class
becomes a class template, `template <class T> struct Box : snakehead::Object`, its descriptor a
templated static member, and an instance `Box<snakehead::Int>*`; a field of a type parameter is a
plain `T`, stored through `snakehead::shaded` (the write barrier) like the other fields.

## Unions

`A | B | ...` in annotations (SPEC.md 3.2). `T | None` of an object type stays a pointer
that may be null; any other union, `int | str`, `int | None`, `list[int] | None`, becomes a
`std::variant` of its members in a canonical order (by name, None last), so `int | str` and
`str | int` are one type.

At a host function's boundary `X | None` of a value type is `std::optional<X>` in the host's C++
instead, converted at the call ("The host API and the project file").

`Optional[T]` and `Union[A, B]` (from typing) are other spellings of `T | None` and `A | B`.

- A value of a member's type (or of a subclass of a member) is stored as that member; a union
  of some of the members converts to a larger one.
- `isinstance(x, T)` with a member `T`, and `x is None` / `x is not None`, test which member it
  holds. For a local they narrow it, as mypy does: in an `if` and its `else`, in a `while`, after
  `and`, after `or` (where the earlier operands were false: `x is None or x.n > 0`), and after
  an `if` whose body returns, raises, breaks or continues. Narrowed to one
  member, the local reads as that member; narrowed to several, it is still the union, and later
  tests narrow further.
- A field (of self or of a local) narrows as a local does, `if self.next is not None:
  self.next.name`; so does a field path through more objects, `if self.mid.leaf is not None:
  self.mid.leaf.v`, `isinstance(m.body.shape, Circle)` (item 3). An assignment to a field
  of any name on the path (of any object: `m.leaf = None` may be `self.mid.leaf`, `self.mid =
  m` changes what `self.mid.leaf` is), or to the local it starts from, ends it. A call in
  between may change the field without Python's typing seeing it, so each read of a narrowed
  field checks it again (the whole path read again), as SPEC.md 4.3 rows 10 and 11 decide: None
  by then is CPython's AttributeError where an attribute or a method of it is read
  (`snakehead::not_none_attr`; `not_none_store` with CPython's text for a store), and a TypeError
  where it is only passed on or stored (`snakehead::not_none`: `field 'n' of 'C': expected T, got
  NoneType`); another member is a TypeError (`snakehead::narrowed_member`: `field 'n' of 'C':
  expected int, got str`). The HIR's `NotNone` carries the use (`Hir.none_use`), which
  `Check.attribute_read` sets where an attribute is read; the lowering writes the field's name,
  its class and the members' names (CPython's `__name__`) into the call, and the runtime picks
  the member held (an object's own class), the text built by one cold function
  (`detail::narrowed_type_fault`) at the caller's line.
- An assignment to a field narrows it to the value's type, as mypy does: after `self.kids = []`
  (a `list[Node] | None` field) or `if self.kids is None: self.kids = []`, `self.kids.append(k)`
  is accepted, each read checked again as above. The narrowing ends where a test's would: at an
  assignment to a field of that name, of the local, or in a loop over its back edge. Where paths
  meet (after an `if`, a `try`), what every path that runs on ends with holds on; an `except`
  handler and a `finally` start with only what the `try` body cannot have undone.
- A value narrowed already may be tested again (`a.next = b`, then `if a.next is not None`).
- An assignment to a field reads its value under what holds before it, so `self.head =
  self.head.next` after `if self.head is not None` is accepted. An augmented assignment to a
  narrowed field, `self.count += 1` after `if self.count is None: self.count = 0`, is
  `self.count = self.count + 1` (the object is a local or self, read once either way), which
  narrows the field to the result's member; a list narrowed from a union is rejected, since
  `+=` extends it in place.
- `==` and `!=` on a union before narrowing, for the unions that may be dict keys (int, str,
  bool, None and plain Enum members): the other operand converts to the union, and the
  variants compare the member first, then its value, as CPython finds values of those types
  equal (`k == 0 or k == "zero"`). A union with members whose values compare equal across
  types (int and float) is rejected.
- A local narrowed to some of its members converts to the union of those where it is expected
  (`snakehead::union_cast`): `x: int | str | None`, after `if x is not None:`, passed as an
  `int | str`. A field so narrowed is checked again there: another member by then is a TypeError
  (`field 'v' of 'Box': expected int | str, got NoneType`).
- `isinstance(x, (A, B))` tests each type and narrows to those members.
- `print`, `str()`, `repr()` and f-strings show the member it holds, as CPython does; so do
  containers of unions (`[1, 'two']`).
- Unions of ints, strs, bools, plain Enum members and None are dict keys and set elements.
  Members whose values compare equal across types (an int and a float, an IntEnum member and an
  int) are rejected: the runtime compares the member first.
- A conditional expression whose branches have different types is a union where one is
  expected: `n - 1 if n > 0 else None`.
- Members isinstance could not tell apart are rejected: a class and its subclass, `int` and
  `bool`, two list types.

## Type aliases

A module-level `Name: TypeAlias = T` (from typing), or an unannotated `Name = T` whose value
reads as a type by its spelling, names the type `T` in annotations, as mypy reads it
(`Decl.type_alias`): a subscript of a typing form (`Vec = tuple[float, float]`,
`Mode = Literal["a", "b"]`, `MaybeShip = Optional[Ship]`) or of a generic class of the module, a
union of such types, None and names of the builtin types and of the module's classes and
aliases, or one such name alone (`Target = Ship`). Anything else is a module variable; to make
an alias of a class another module defines, annotate it with `TypeAlias`. An alias is not a
value: `Target()` is a compile-time error (call the class itself). Another module imports one
as any name (`from shapes import Vec`). The statement `type Name = T` (Python 3.12) is not
parsed yet.

## match statements

`match` (PEP 634) is checked as the if statements it is, so it narrows as mypy narrows and the
C++ is an `if` chain. `match` and `case` stay ordinary names elsewhere (soft keywords: the lexer
makes them keywords only where they head a match statement or a case clause); the parser takes
the whole grammar (tests/parser/cases/match_syntax.py and CPython's own test_patma.py give the
same tree as CPython's `ast`).

- The subject is evaluated once: a local not bound by any pattern is used as it is (and is what
  the cases narrow), anything else goes into a hidden local (`snk_h_subject_12_4`). `match a, b:`
  evaluates each element once and matches the sequence patterns element by element; a tuple
  subject is taken apart once where a case matches its elements.
- Patterns, each as its test: a literal (`==`, with `isinstance` first on a union: `case 0` of an
  `int | str` is `isinstance(v, int) and v == 0`, and an int literal matches a float member as
  CPython's `==` does); None, True and False (`is`: True and False only of a bool); a capture and
  the wildcard; a value (`Color.RED`, `module.CONST`); a class pattern (`isinstance` where the
  subject's type does not decide it, then its fields: positional sub-patterns through a
  dataclass's `__match_args__`, its fields with its bases' first, or a NamedTuple's, its fields,
  and keyword ones by field name;
  `int(x)`, `str()`, `Color(c)` and the other built-in types match the subject itself); a sequence
  pattern over a list (`len(xs) == n`, or `>= n - 1` with `*rest`, which is a slice) or a tuple
  (its length is its type's: another length never matches and is rejected); a mapping pattern
  over a dict (`k in d` for each key, then `d[k]`; `**rest` is a dict comprehension of the other
  items, in order); `|` alternatives (names bound in them take the value of the first alternative
  that matched); `as`.
- A case whose tests need a part of the subject as a local (a nested class pattern, an element
  tested further) takes it into a hidden one first, named after it (`_start_92_18`).
- Captures are bound once every test passed, and before the guard runs (CPython binds them
  first: a name stays bound where the guard then fails). Cases made of tests alone are an
  `if`/`else if` chain; a case that binds names and has a guard, or takes parts out before
  testing them, sets a flag (`_matched_12_4`) that the cases after it test (`if (!_matched)`).
  Where no case before has matched, the subject is narrowed by what the cases before took in
  full. Definite assignment follows the flag through the paths, so a match whose every case
  returns needs nothing after it (the C++ gets `snakehead::unreachable()` there).
- A match whose last case covers what the cases before left of the subject's type (the members
  of an Enum or a union, True and False) makes that case the chain's `else`, as mypy's
  exhaustiveness check finds it: no `case _` is needed.
- Rejected, each with its own message: an irrefutable pattern before other cases, a name bound
  twice, alternatives binding different names, an alternative that takes parts out (a nested
  class, sequence or mapping pattern under `|`), a pattern that can never match the subject's
  type (a sequence pattern of a str or of a tuple of another length, True of an int, a value of
  another type), positional sub-patterns of a class with no `__match_args__` (only dataclasses
  and NamedTuples have one here), more of them than it has, an unknown field, two starred names, a built-in
  type other than those `isinstance` narrows an `Any` to (`tuple()` of an `Any`).
- A class pattern of a subclass where the subject's type is its base class (`case Circle():` of
  a `Shape`) is the descriptor's subtype test of "Runtime type information", as `isinstance`;
  of an `Any` (`tests/cases/match_classes.py`), each class pattern tests the box's tag as
  `isinstance` does and narrows the subject the same way: `int()` (a bool matches it too, as in
  CPython, but reading one as an int is a TypeError fault, see Any), `float()`, `bool()`,
  `str()`, `list()` (a `list[Any]`), `dict()` (a `dict[str, Any]`) and a class; `None`, `True`
  and `False` test it by identity. Value patterns of an `Any` (`case 0:`) are rejected as `==`
  on it is: narrow it first.

## Any

`Any` only where it is written (SPEC.md 3.2): `x: Any`, `list[Any]`, `dict[str, Any]`,
`-> Any`, a field or a parameter of type `Any`. `Any | None` is `Any` (a box holds None too);
a union of `Any` with other types is rejected.

- **The box.** An `Any` is a `snakehead::Any` (`runtime/include/snakehead/any.hpp`), a value of 16
  bytes: a tag and a payload. The tag is a `snakehead::Descriptor`, the type identity the collector
  and `isinstance` already use: null for None, `snakehead::int_type`, `float_type` or `bool_type`
  for a number (the descriptors `type(x)` gives for one, which no object has), or the heap
  object's own: `StrObject`'s for a str, `ListObject<Any>`'s for a `list[Any]`,
  `DictObject<str, Any>`'s for a `dict[str, Any]`, the class's for an object (a subclass's where
  it is one): the boxed value's own descriptor. The payload is the int64, the double, the bool
  or the object pointer. The box has
  a `trace_fields`, so a field, a container element or a cell of type `Any` is traced like any
  other value; the write barrier shades it as it shades a pointer.
- **Storing** a value where an `Any` is expected boxes it (`snakehead::box`): None, a bool, an int,
  a float, a str, a `list[Any]`, a `dict[str, Any]`, an object of a script class (not generic,
  not a value struct), `T | None` of one, a union of those (the member it holds), a value of a
  Literal type of ints, strs or bools (as its type's value). A dataclass, a heap NamedTuple and
  an exception are objects of their class. Other types are rejected, since `isinstance` could
  not give them back: a `list[int]` (isinstance narrows to `list[Any]`; build the list as a
  `list[Any]`), a tuple, a set, an Enum member, a function, a generator, a type object, an
  instance of a generic class, a host class's object, a value struct (a frozen dataclass or a
  NamedTuple whose fields are all values: a C++ value with no header; its type's descriptor
  exists, and a box of one, a heap copy tagged with it, is step 2), a Protocol value (an
  erased `P_of<T>` wrapper, whose descriptor is not the object's class) and a TypedDict (a dict
  in CPython, where `isinstance(x, dict)` holds, but an object of its own type here). A list or dict
  literal where an `Any` is expected is a `list[Any]` or `dict[str, Any]`. Boxing allocates
  nothing: the box is a value, so `@noalloc` code may box, and an object in its function's frame
  stays there unless the box escapes (the escape analysis follows the object through it).
- **Narrowing.** `isinstance(x, T)` of an `Any` tests the tag (`snakehead::any_is_int` ...: of a
  built-in type, the tag's `kind`, so `isinstance(x, list)` holds for a box of any list, as in
  CPython; `any_is_object<C>` is the descriptor subtype test of "Runtime type information",
  through the tag's display of ancestors, so a subclass's object narrows to its base) and
  narrows a local,
  or a field of a local or self, to `T` where it holds, as for a union: `int`, `float`, `bool`,
  `str`, `list` (to `list[Any]`), `dict` (to `dict[str, Any]`) or a class. A Protocol or a
  TypedDict as `T` is rejected, as for any value, and an `Any` where one is expected is
  rejected too (narrow it to a class first). Where the test fails the value stays an `Any`. A
  narrowed `Any` reads as its `T` (`snakehead::unbox_int` ...), the tag itself checked again (a
  `list[Any]` only, by `ListObject<Any>`'s descriptor): a field may
  have changed since its test (a TypeError, as for unions: `field 'v' of 'Box': expected int,
  got str`, SPEC.md 4.3 row 10), and `isinstance(True, int)`
  holds, as in CPython, but a bool read as an int would print as 1 where CPython prints True,
  so it is a TypeError fault (`tests/expect/any`); test `isinstance(x, bool)` first.
  `isinstance(x, (A, B))` of an `Any` tests without narrowing.
- **Using** an `Any` that is not narrowed is an error saying to narrow it: arithmetic,
  attributes, methods, indexing, calls, iteration, unpacking, truth, `print`, `str()`, f-strings,
  `==` and `<`, `in`, builtins such as `len()`, `type()`, `hasattr()`, `getattr()` and
  `setattr()`; and passing it where a concrete type is expected
  (an argument, a return, an annotated variable, a field): `Any` never flows into a typed place
  unchecked. mypy accepts all of these; Snakehead is stricter here by design, as if the value were an
  `object`. Allowed without narrowing: storing it (in a variable, a field, a `list[Any]`, a
  `dict[str, Any]`), passing it where an `Any` is expected, returning it as `Any`, `x is None`,
  and `x is obj` with an object (whether the box holds that very object; `is` between two `Any`
  values is rejected, since CPython's answer for ints and strs depends on its caches).
- Containers of `Any`: a `list[Any]` appends, indexes, pops, iterates and slices as any list,
  and a `dict[str, Any]` as any dict; what compares elements (`in`, `index()`, `count()`,
  `remove()`, `sort()`, `==`) or prints them is rejected until they are narrowed. A
  `list[int]` is not a `list[Any]` (mypy accepts it there): the elements of a `list[Any]` are
  boxes.
- **Overloads.** An implementation may return `Any` under overloads that give an `int`, a
  `float`, a `bool`, a `str`, a `list[Any]`, a `dict[str, Any]`, a class or `Any`: a call reads
  the box as the overload's type (`snakehead::unbox_int` ...), its tag checked, so an implementation
  returning another type than its overload says is a TypeError, as for a union result (with
  row 10's text here, `expected int, got str`).
  An overload giving another type (a tuple, `None`...) under an `Any` result is rejected.
  An `Any` argument picks no overload until it is narrowed: it fits no concrete parameter.

## mypy --strict

Every program Snakehead accepts passes `mypy --strict` (SPEC.md 3.1; `tests/mypy_test.py` checks
every test program). What strict mypy rejects for implicit `Any`, Snakehead rejects too:

- unannotated functions and parameters are no longer rejected: inference fills their hints
  (Inference, below), and what it cannot decide is rejected (`tests/rejects/infer_*.py`,
  `missing_annotation.py`: a function a host may call);
- bare generic types, `list`, `dict`, `set`, `tuple`, `Callable`, `Iterator`, `Generator`,
  `Coroutine` and a generic class without arguments (`strict_bare_*.py`);
- decorators other than the typed ones Snakehead knows (`strict_untyped_decorator.py`);
- names from modules without types: only the program's own modules, the standard modules Snakehead
  types and host API stubs can be imported (`strict_untyped_import.py`, `bad_import.py`).

Two gaps were closed with it:

- `# type: ignore` and type comments are rejected: mypy reports an ignore it does not need
  (`warn_unused_ignores`) and checks a type comment Snakehead never reads (`strict_type_ignore.py`,
  `strict_type_comment.py`);
- no implicit re-export (`no_implicit_reexport`): a name a module imports is another module's
  only when imported as itself (`from m import x as x`, `import m as m`), by `from m import *`,
  or listed in `__all__` (`tests/rejects/modules/implicit_reexport*.py`).

One more after runtime type information: Snakehead types `getattr(x, "a")` by the attribute, where
mypy's `getattr` gives `Any`, so returning it (or arithmetic, an attribute, an index or a method
call on it) from a function whose result is not `Any` is rejected, as `warn_return_any` does
(`strict_return_getattr.py`); assign it to an annotated variable first.

## Inference

Code written without hints is compiled as if the hints were written (SPEC.md 3.5,
revision 2). `Infer` runs the checker in an *inference run* (`Implicit.active`), then writes
the hints it found into the syntax tree, and the checker checks that tree as usual.

- **Implicit templates.** In an inference run an unannotated parameter is a placeholder type and
  an unannotated function is a template: each call checks its body once for the call's
  argument types (`Check.template_instance`, memoised on `function(types)`), with a placeholder
  result that its returns bind (`Types.expect_placeholder`: `T | None` and a nominal base join;
  int and float do not). Methods (with their override family), constructors (an implicit
  `__init__` declares the fields), `super().__init__`, function values (a placeholder type per
  function, a lambda or a nested `def`, each call an instance) and generators (their yields)
  go the same way. The roots are the templates whose parameters are all written (`main`).
  A call is typed by its instance's own result, narrower than the signature that joins every
  call's (`to_base(Sub())` is a `Sub` where `to_base(None)` makes the result `Sub | None`), so
  an inference run does not reject `x is None` of a value that is never None: the final check,
  on the written hints, does.
- **Runs start over.** What a run cannot settle at once it records in `Implicit` and starts
  again: a recursive call before any return is known (`Implicit.Pending`: the statement is left
  out, and the next run uses the returns that did not wait), a partial type settled by its first
  use (`x = None`, `xs = []`, `{}`, `set()`, a parameter whose default is None, an empty container
  passed where another call gives the type). While a partial type is unsettled, a statement
  that fails is left out (and its blocks still checked); the first such error is reported if
  the run ends without settling it.
- **Hints.** Each function's distinct instances become its forms, tried in order where the final
  check rejects one inside the function: the join; bare type parameters where the body never
  inspects the values (`Infer.parametric`); a union where the body narrows the parameter
  (`isinstance`); constraints, which the checker checks once per constraint (Generics). A
  function parameter's `Callable` is written in the others' type parameters. Positions share a
  type parameter only where the body links them (`Infer.linked`).
- **Aliases in hints** . A type with brackets or `|` (`tuple[float, float]`,
  `list[...]`, `Ship | None`, `Box[int]`) that one of the module's type aliases stands for
  exactly is written as the alias, at every level (`list[Vec]`), the first such alias in
  source order (`Infer.aliases_in`, `Infer.spelled_compound`). Only the aliases the program
  reaches are declared, so an alias that only a stripped hint used is not written. A type
  named by one word (`int`, a class, an Enum) is written as that word even where an alias
  stands for it (`Score: TypeAlias = int`, `Target = Ship`): that alias would otherwise rename
  every hint of that type in the module.
- **Before the run**, hints that need no inference are filled: `__eq__(self, other: object) -> bool`,
  `__str__ -> str`, `__init__ -> None`, and an override's parameters and result from the written
  (or host stub) method it overrides.
- **Not compiled:** an unannotated function never called (a warning, D7). An error instead for
  one in a module without a main guard, which a host may call (R1).
- `snakehead check --show-inferred` prints each filled signature and hint; `--emit-annotated` prints
  the source with them written in as text (a test aid);
  `--write-record FILE` writes the record of them and `--record FILE` reads it (D6: a recorded
  hint unchanged in the source is inferred again). `tests/infer_test.py` checks the programs of
  `tests/infer` (written without hints): the `--show-inferred` lines, mypy `--strict` over the
  annotated source, the same C++ for P and annotated(P) (comments and place-named temporaries
  aside), the record and the warning; `corpus_test.py` runs them against CPython.
- A program that leaves no hint out has no inference run: it is checked exactly as before.
- **`snakehead annotate FILE...`** (`compiler/lib/driver/annotate.ml`) writes the hints: for each def whose
  header gets one it prints the filled header with the formatter (`Pyfmt.def_header`, the
  defaults and written hints quoted from the source) in place of the header's lines, and each
  assignment that gets one with `Pyfmt.simple_stmt`; a comment inside such a header (which the
  printer would move) makes it insert the hints as text instead. The imports the hints need go
  after the docstring and the `__future__` imports; where a parameter's, a result's or a type
  parameter bound's hint names a class of the module's top before that class statement ends
  (`Infer.needs_future`), `from __future__ import annotations` goes right after the docstring,
  and the name stays unquoted (CPython before 3.14 evaluates a def's annotations with it); no
  other line changes. It then writes
  `snakehead.hints` (the record, beside the project file, else beside the program: the entries of
  the program's modules made anew, keyed `file::qualname(param)` / `->` / `[]` / `::target`
  from the record's directory). A second annotate changes nothing: the recorded hints are taken
  out before the run, inferred again and printed the same. `tests/annotate_test.py`: the round
  trip on `tests/infer` (mypy `--strict`, the same C++, a second annotate, only hint lines
  changed), `--check` and `--diff`, and the record (a new call re-infers an unedited recorded
  hint; an edited hint is fixed).
- **The build cache.** A module without hints is keyed on the signatures inferred for it, which
  its callers decide: they are in its C++ and its interface summary, so a call with a new type
  recompiles it and its importers, and an edit that infers the same signature recompiles it
  alone (`tests/cache_test.py`). `snakehead.hints` is one of the build's inputs.
- **Instances reused across runs**. A run is a
  deterministic function of the records, so run n+1 does what run n did until it first reads a
  record run n wrote (it diverges there). Each instance records the records it read (the
  `Implicit.find_*` accessors; with those of the instances checked or reused inside it) and what
  it left for the code after it: the instances it made, the functions it called, the fields it
  declared, the classes it finished, and the checker's counters (`Check.record_instance`). Run
  n+1 replays such an instance instead of checking its body (`Check.reuse_instance`), unless it
  read a record run n wrote or the run has diverged; its types are carried over by name, as each
  run declares the classes again. An instance that changed anything else (a generic class's
  instance, a closure, a function value, a class's flags: `Implicit.touch`, `Check.reuse_mark`)
  is not recorded. A run that reused anything and ends, or stops at an error, runs once more
  reusing nothing: the hints and the errors come from a run that checked every instance.
  `SNAKEHEAD_INFER_RESTART=1` checks the whole program in every run (the mode before), and
  `tests/reuse_test.py` compares the two over `tests/infer` (with annotate and the record), the
  hint-stripped corpus and `tests/cases`, and generated programs.
- **Cost** (`SNAKEHEAD_INFER_STATS=1` prints the runs and the instances reused). A
  program with R records still takes about R runs; what a run no longer does is check the
  instances before its divergence point again. Each run still declares the program again and
  checks the path down to that point (`main`'s body, for one). On a generated program of 80
  groups (3370 lines; 321 runs: a partial list field, a None field, a partial local and a
  recursion per group) inference takes 0.74 s against 1.93 s with restarts and 0.08 s for the
  annotated program checked with its hints fixed (40 groups: 0.17 s against 0.38 s; 20 groups:
  0.06 s against 0.11 s). The hint-free versions of `tests/corpus/aobench.py` and
  `tests/corpus/paths.py` take 1 or 2 runs, as long as their annotated originals.

## Structural types

Protocols, NamedTuples, TypedDicts, Literal types and overloads (SPEC.md 3.2).
Each type-checks as mypy does (`tests/mypy_test.py`) and gives CPython's results
(`tests/cases/protocols.py`, `named_tuples.py`, `typed_dicts.py`, `literals.py`,
`overloads.py`). The class kinds are `Hir.ckind`; their C++ is `lower/structural.ml` and
`lower/protocol_cpp.ml`.

### Protocols

`class Shape(Protocol)` declares attributes (`name: str`) and methods (bodies `...`). A class
conforms by its members alone, with no inheritance: every attribute is one of its fields of
the same type (invariant, as mypy has it), every method one of its methods with the same
parameter types and the same result (or a subclass of a class result). Conformance is checked
at each use (`Types.conform_error`), and an error names what differs (`its method area is ()
-> int, where Shape's is () -> float`).

Two C++ shapes, by where the value is:

- **A parameter of a module function** makes the function a template: `def describe(s:
  Shape)` is declared as if it were `def describe[Shape_s: Shape](s: Shape_s)` (`Decl.
  protocol_params`), and the C++ is `template <Shape_protocol Shape_s> snakehead::str
  describe(Shape_s s)`. A call instantiates it with the argument's class (`describe<Square*>`):
  `s->area()` calls `Square::area` directly, with no allocation and no virtual call, which the
  C++ compiler can inline. The concept `Shape_protocol` (`requires(T x, double a1) {
  x->area(); x->scale(a1); x->name; }`) documents the members and gives a readable C++ error
  if the checker and the C++ ever disagree. Cost: one instance per class the function is
  called with (code size), as for any generic function.
- **A stored value** (a local or a field declared as the Protocol, a list element, a return
  value, a method's parameter, a parameter with a default, a generator's) is type-erased: the
  Protocol is an abstract struct `Shape : snakehead::Object` with a pure virtual function per
  method and a reference per attribute; `Shape_of<T> final : Shape` holds the object (`T
  obj`, traced) and forwards each function (`double area() override { return obj->area();
  }`), its attribute references bound to the object's own fields in its constructor, so a
  read or an assignment through the Protocol reads or writes the object's field. Converting
  to the Protocol is `snakehead::make<Shape_of<Square*>>(sq)` (`Types.erase`), an ordinary
  constructor call to the analyses: an allocation (the effects report and `@noalloc` see
  it), and an allocation site the escape analysis may put in the frame when the wrapper does
  not leave its function (the object it holds is taken as escaping, conservatively). Cost:
  one small heap object per conversion (8 bytes of vtable, 8 per attribute, 8 for the object)
  and a virtual call per method call.

A template's parameter stored as the Protocol is wrapped too (`Shape_of<Shape_s>`); an erased
value passed to a template instantiates it with `Shape*`. A Protocol whose members another
has conforms to it (an erased value converts by wrapping again). Every class a conformance
check accepts becomes an implementation of the Protocol's methods (`moverrides`), so a call
through the Protocol may raise what any of them raises, may fault where one may, may
allocate where one may, and its arguments escape where one keeps them; an implementation
may raise what the Protocol method does not declare (a Protocol declares nothing).

Not yet: generic Protocols (`class SupportsLess[T](Protocol)`), Protocol dunder methods,
methods with defaults, properties; a value struct (a frozen dataclass or NamedTuple of
values) or a host class as a conformer; explicit inheritance from a Protocol. `isinstance(x,
P)` and `@runtime_checkable` are rejected: conformance is static. A closed-world runtime check
(the classes that conform to P, which `conform_error` decides, as a membership on
`snakehead::Descriptor`) is the hook the RTTI work can fill.

### NamedTuple

`class Point(NamedTuple)` is a frozen dataclass (`cls.dataclass`, `frozen`): a value struct
when every field is a value, an immutable heap object otherwise. It adds a tuple's behaviour:

- `p[0]`, `p[-1]` by a constant index read the field; `a, b = p` and `for a, b in points`
  unpack it through `as_tuple_(p)`, a free function next to it giving a `std::pair` or
  `std::tuple`; `len(p)` is its number of fields.
- `==` is the dataclass `eq_`; `<`, `<=`, `>`, `>=` are the methods `lt_`, `le_`, `gt_`,
  `ge_` (generated only where used): the first field that differs decides, as in tuple
  comparison. For fields of ints, floats, strs and bools: a float compares by value (SPEC.md 4.3
  row 8; CPython takes the same nan object as equal to itself first).
- It is a dict key and a set element when its fields are ints, strs, bools or Enums:
  `hash_key` and `key_equal` of its `as_tuple_`.
- Its repr is the dataclass's, `Point(x=1, y=2)`, which is CPython's; `p._replace(y=3)` makes
  a new one of `p`'s other fields.
- Of the @dataclass options it keeps the defaults (`eq`, `repr`), never `order` or the
  generated `__hash__` (`dorder`, `dhash` false): its tuple order and tuple hash above stand
  in for them, also where it is a field of an ordered or hashed dataclass. A field takes a
  plain default only (no `field()`, `InitVar`, `KW_ONLY` or `ClassVar`), and
  `dataclasses.replace()` and the other module functions reject it, as CPython does.

A NamedTuple where a plain tuple is expected is rejected although mypy allows it: CPython
keeps the object a NamedTuple, which prints as one, where a compiled `std::pair` would print
as `(1, 2)`. Not yet: `_asdict`, `_make`, `_fields`, iteration, slicing, sorting a list of
them, inheritance.

### TypedDict

`class Movie(TypedDict)` with `total=False`, `Required[T]` and `NotRequired[T]` is a heap
object (a dict is shared: `alias = m; alias["k"] = v` changes `m`), its keys fields, plus
`snakehead::KeyOrder<N> keys_`: the keys it has, in the order they were added, which is what
CPython's dict keeps and prints.

- It is made from a dict literal where a `Movie` is expected (`m: Movie = {"title": "x"}`, an
  argument, a return value, a `==` operand) or from keyword arguments, every required key
  given: `snakehead::make<Movie>(snakehead::KeyOrder<2>{0}, title, snakehead::Int{})`, the keys in the
  order the literal evaluates them, a missing key's field empty.
- `d["k"]` of a required key is the field; of a key that is not required it is
  `snakehead::key_check(d, 1, "'year'")->year`, a KeyError fault where the key is missing (at the
  caller's line). `d["k"] = v` adds a missing key last (`snakehead::key_add`); `"k" in d`,
  `d.get("k")`, `d.get("k", default)`, `len(d)` and `del d["k"]` (a key that is not required)
  as CPython's. Keys are str literals: each has its own type.
- Printing shows the dict, `{'title': 'x', 'year': 1}`, in the order of its keys; `==`
  compares as dicts (the same keys, equal values).

Not yet: other dict methods (`keys()`, `items()`, `update()`...), iteration, a TypedDict where
a `dict` or `Mapping` is expected (mypy rejects the first), the functional syntax,
inheritance.

### Literal

`Literal["a", "b"]`, `Literal[1, 2]`, `Literal[True]`, `Literal[Color.RED]` (one type each)
are storage types, as fixed-width types are (`TLiteral`): C++ holds the underlying type, and a
value of a Literal type reads as it (`Widen`). A constant, or a value of a Literal type of some
of the values, fits; `Literal['a'] | Literal['b']` is one Literal; `Mode = Literal[...]` is a
type alias.

A local of a Literal type, or of an Enum type (an Enum is the Literal of its members, as mypy
reads it), narrows by `x == v`, `x is Member`, `x in (a, b)` (a tuple of constants, which
compiles as `x == a or x == b`) and, where it does not hold, `x not in (a, b)`. `assert_never(x)`
accepts a value with nothing left and is an AssertionError fault if it ever runs; the
definite-return check takes it as the end of the path. `match` is not in the subset yet.

A field (or a field path, `self.cfg.mode`) of a Literal or Enum type narrows by `==`, `!=`
and `in` a tuple of constants (with its `else`), as a local does (item 3); `not in`
narrows only in its `else`, as for a local. Nothing reads such a field again: it is held as
its value, so the narrowing holds only while no code of the program's may have run between the
test and the read, as the maintainer decided for the item ("no assignment or call between the test
and the use"). Two rules give that (`Narrow`):

- **Between units.** A unit is a simple statement, or the head of a compound one (an `if`'s
  or `while`'s test, a `with`'s manager, a `for`'s iterable, a `match`'s subject). Once a
  unit is checked, its whole HIR is searched (through `Hir.children`, whatever wraps a node)
  for what may run code of the program's: a call of a function, a method or a function value;
  a built-in that writes shared state (`xs.append(n)`) or is given an object (`print(obj)` runs
  `__str__`, `d[k]` runs `__hash__`); an operator, comparison, truth test, index or f-string
  on an object; a comprehension; a `yield`, `await`, `raise`, `super().__init__`. If it holds
  any, `Narrow.code_ran` counts one. Every statement kind is named too (`stmt_own_code`):
  `v += h` with a written `__add__` has no operator node, but its statement counts. A
  narrowing remembers the count when it is made, and a read finds it only while the count is
  still that. In a test `a and b`, a narrowing from `a` does not hold past a later operand that
  may run code.
- **Along paths.** The count only goes up along a path of execution, and where paths meet it
  is the largest of theirs. A compound statement's blocks are met after its head; an `if`'s
  else branch starts from the count before its body; after the `if`, the count is the
  branch's that runs on (the larger, if both do). That is sound because an exit is an edge to
  its targets, not a dead end: each enclosing `try` (and `with`, whose `__exit__` may swallow an
  exception) keeps the largest count that reached its handlers and its `finally`, each enclosing
  loop the largest that reached its exit and its next pass (`Narrow.frames`). A `raise`, and
  any code that may raise (whatever counts), reaches every enclosing `try`'s handlers and
  `finally`; a `return` every `finally`; a `break` or `continue` the `finally` clauses up to its
  loop, then the loop. A handler starts from the largest of the `try` body's start, its end and
  what reached the handlers; a `finally` from everything that reaches it; the code after a `try`
  from the paths that fall out of it (after a `finally`, from the `finally`'s end, which is
  checked once for every way in). A `with` counts once before its body (`__enter__`), joins
  what left the body, and counts once after it (`__exit__`). A loop's body, and a `while`'s
  test, start from "anything may have run" (a count above any before), and after the loop the
  count joins its exits and next passes.
- **Within the read's own unit.** The checker does not take a unit in the order it runs (a
  binary operator's right operand first, an assignment's target before its value), so a read is
  narrowed only if nothing in its unit's source may run code, except an operation the read is
  an operand of whose own code runs after its operands: a call of a function or method, an
  operator, an index, one comparison, a display, a formatted value, a built-in whose other
  arguments are plain values (`print(label(t.mode))`). This looks at the source, so the order
  the checker takes it in does not matter. Plain values are those whose operations run no code
  of the program's: ints, floats, bools, strs, Literals, Enum members, containers of them, and
  what a built-in makes of them (`len(xs)`, `str(n)`).

So `print("text")` and `n = len(xs)` (a list of ints) end nothing. A loop ends these
narrowings: its body starts without those from outside it (a call in one pass runs before the
next pass's reads), and none from before the loop holds after it, even if the loop runs no
code. An assignment to a field of that name ends them as for any field.

Why nothing else can run code between the test and the read: code runs only where the HIR
has a node for it (the expression constructors `runs_code` names, one by one) or where a
statement runs it by itself (the statement constructors `stmt_own_code` names: `__enter__`
and `__exit__`, a generator resumed by a `for`, an augmented assignment's operator, a raise,
a yield); `__del__` is not supported, and a finalizer runs only host code. Between units the
count sees every such node, and carries it along every path, exits included, to wherever
execution may continue; within a unit the source rule refuses every node that may run before
the read.

Not yet: a Literal in a union with other types (`Literal["a"] | None`), `Literal[None]`,
mixed types, a `match` on a field (its subject is a hidden local, which narrows; the field does
not), a read after an `if`/`elif` chain whose branches that leave narrow it to one value (a
local's narrowing does not get there either).

### Overloads

`@overload` defs before an implementation (`Context.overloads`, by the implementation's key).
Each overload's parameters are the implementation's by name, of types it accepts (an overload's
`...` default means the implementation's default), and its result is the implementation's or
part of it. A call checks its arguments once, then takes the first overload that accepts them,
as mypy does, which gives the call's type. The call is the implementation's: the arguments are
converted to its parameters (`int` to `int | str`), and the result from its type to the
overload's: `snakehead::overload_member<0>(double_(...))` for a member of its union,
`snakehead::overload_not_none(find(...))` for an object that may be None, `snakehead::overload_cast` for a
smaller union, each given the function's name and the types' names. An implementation returning
another member than its overload says is a TypeError, which CPython would not notice (SPEC.md 4.3
row 12): `pick() returned str, but the overload chosen for this call gives int`.

Not yet: overloaded methods, generic overloads, an overloaded function as a value, an argument
that needs the type expected to be checked (a lambda, an empty literal).

## Operators, assert and comprehensions

- `for ... else` and `while ... else`: the else block runs when the loop ends without a break
  of its own. A loop with no such break is followed by the block; otherwise a hidden flag
  (`Context.Hidden.broke`) is set before each break (not those of a nested loop, but those of a
  nested loop's else block) and tested after the loop. Definite assignment does not follow the
  flag: a variable the loop assigns before its break, read after an else block that returns, is
  "may be used before it is assigned".

- `**`: `int ** n` for a constant `n` (an int for `n >= 0`, a float for a negative one, as
  CPython gives); any power with a float operand. `int ** n` for an `n` known only when the
  program runs is an int, and a negative `n` there is a ValueError fault: CPython gives a float,
  which an int expression cannot hold (SPEC.md 3.1; `0 ** -n` is CPython's own
  ZeroDivisionError). Write `float(a) ** n` for a float. A negative float to a fractional power is a
  nan, with no error (CPython gives a complex number; SPEC.md 4.3 row 5, which the warning
  `cpython-may-diff` points out; `math.pow` and `math.sqrt` keep CPython's ValueError); 0.0 to a negative power a
  ZeroDivisionError; a result beyond double an OverflowError.
- `& | ^ ~ << >>` on ints, and their augmented forms. A negative shift count is a ValueError
  (CPython's); `<<` keeps the low 64 bits (`x << 64` is 0), `>>` by 63 or more leaves the sign.
- **Int arithmetic wraps modulo 2**64** (SPEC.md 3.3, 8.1 item 20), as
  `i64`'s does: `+ - *`, unary minus, `abs()`, `<<`, `**`, `sum()`, `round(n, -k)`, and `//`,
  `%`, `divmod()` with the most negative int `// -1` itself and `% -1` 0. Nothing raises
  OverflowError but the conversions (`int()` of a large float, `round()` of a large float);
  `int()` of a str beyond 64 bits is a catchable ValueError. A wrapped value can pass an index check where CPython's would fail (`xs[i * 4]` with
  `i = 2**62 + 1` reads `xs[4]`; CPython raises IndexError). `snakehead::Int` computes `+ - *` on 64 unsigned bits, so no signed C++ overflow
  (undefined behaviour) is evaluated, and the raise sets and `fails` flags list none of it. A
  `range()` loop whose step is not 1 or -1 steps with `snakehead::range_step`, which gives the
  stop where the step would reach or pass it, so a counter near the limit ends the loop instead
  of wrapping (`i += step` only where the stop is a constant far from the limit, or a length and
  the step is negative or below 2**62). `reversed(range(a, z, k))` counts its loop down by the
  number of values (`snakehead::range_count`, on 64 unsigned bits) instead of comparing with
  `a - k`, which would wrap at either end of the span.
  **Constant int expressions fold** (`Types.fold_int`): int literals, `Final` int constants,
  and `+ - * // % ** & | ^ ~ << >>` and unary minus of those (`0xFFFFFFFF`, `M32 - 1`,
  `(1 << 32) - 1`, `2 ** 10`), wrapped as at run time; a negative shift count or exponent
  is not folded (ValueError at run time; a float for a constant negative exponent). Where a
  constant expression's wrapped value is not CPython's, the outermost operation gets a
  cpython-diff warning (`Types.warn_wrapped`: `1 << 64`, `2**64`, `3 * 2**62`; not
  `2**63 - 1`, which wraps on the way and is exact at the end; tests/warnings/int_wraps.py),
  and the C++ is the wrapped value as a literal (`Types.const_exact`), never a C++ expression
  that overflows. An int module constant (`X: Final = ...`, a `constexpr std::int64_t`) must
  fold.
  **`(x << n) & mask`** (or `mask & (x << n)`) with a `mask` that folds to a constant that
  is not negative (`0xFFFFFFFF`, `M32`, `(1 << 32) - 1`), the shift itself not a constant, is
  one operation, `snakehead::lshift_masked`, with no overflow check: the mask's bits are among the
  low 63, which are the same whether or not `x << n` fits 64 bits, so the result is CPython's
  for every `x` (`(x << 13) & 0xFFFFFFFF`, how Python code keeps a shift to 32 bits, never
  faults and is a 32-bit shift in the generated code). A negative count is still a ValueError.
  With a mask that is negative or not a constant the shift wraps as any other (the same value
  for a mask that is not negative: the fused form only saves the 64-bit shift).
  `a % b` on ints takes the unsigned remainder where neither operand is negative (no sign to
  put right), and Python's signed one otherwise.
- `%` and `//` on floats, with CPython's signs (`-7.5 % 2.0` is `0.5`).
- `abs()` of an int or a float; `abs()` of the most negative int wraps to itself.
- `int(s)` and `float(s)` of a str take Python's syntax (surrounding whitespace, a sign,
  underscores between digits); another str is a ValueError fault with CPython's message, and an
  int beyond 64 bits a catchable ValueError ("int() result does not fit in 64 bits ..."
  SPEC.md 8.1 item 20; `tests/expect/raise/int_str_too_big.py`). `int(s, base)` takes CPython's bases 2 to 36, and 0 with
  a `0x`/`0o`/`0b` prefix (a prefix of another base is a digit only where that base has it, as
  in CPython): another base is CPython's ValueError at run time, catchable; a constant one is
  also warned of when compiling (`always-raises`, owner, as for a constant zero
  divisor or negative shift count; `tests/cases/int_base.py`, `tests/cases/constant_raises.py`,
  `tests/warnings/int_base_range.py`).
- **A constant that always raises** (`W.always_raises`: a division or modulo by a zero int or
  float, or a shift by a negative int, of literals, signs, `+ - *` and the module's `Final`
  constants of them). A `Final` of one is no constant but a variable the module's
  initialisation computes, so it raises there, as in CPython (it was the misleading "does not
  fold to a 64-bit int"), and so is a `Final` that names it. A def's default value of one is
  evaluated once, where the def runs, as CPython evaluates defaults: `Check.def_time_raises`
  puts it into the module's initialisation as a statement at the def (a top-level def's, or a
  top-level class's methods'), where it raises, so no call follows; before, the program ran
  on and each call that left the argument out raised. A nested def's default already ran where
  the def does. Other defaults are constants, which read the same however often. Known gap: a
  method's default raises in a frame named `<module>`, where CPython names the class body's
  frame by the class. A method's default that reads a name its class body binds (a field, a
  method) is rejected (`Decl.module_shape`, "not supported yet"): CPython reads the class's
  value there, where Snakehead reads module names only (review;
  `tests/rejects/default_class_name.py`). `tests/expect/raise/final_divide_zero.py`,
  `final_shift_negative.py`, `default_divide_zero.py`.
- `assert cond` and `assert cond, "message"`: a failed assert is an AssertionError fault; the
  message, a str, is made only then.
- **Raising a built-in fault** (decision 2): `raise ValueError("bad")` in any module, and
  likewise `IndexError`, `KeyError`, `ZeroDivisionError`, `OverflowError`, `RuntimeError`,
  `TypeError` and `NotImplementedError` (`Stdmods.fault_kinds`), as a bare name, with no argument
  or with one `str`. It is the runtime call `snakehead::raise_fault<K>(message)`, a fault: it stops
  the program with CPython's type and message at the line of the `raise`, running the cleanups
  on the way out. A `KeyError`'s message is its argument's repr, and an empty message prints the
  type alone, as CPython's traceback does (`tests/expect/raise`). It cannot be caught, by the
  rules every fault has: `except ValueError` (or any of these names) is rejected by
  `Check.check_try` (`Builtins.fault_types`), and `except Exception` / `BaseException` around a
  body that can fault, this call included, directly or in a function it calls, by
  `Effects.reject_broad_handlers`. A handler of a user exception class is allowed around it, as
  it would not catch the fault under CPython either. Creating one of these exceptions outside
  a `raise`, other arguments, and the other built-in exceptions (`raise LookupError(...)`) stay
  rejected (`tests/rejects/raise_fault_*.py`, `builtin_exception_raised.py`).
- An empty list, dict or set (`[]`, `{}`, `set()`, `dict()`) takes its type from where it goes,
  as mypy does: an annotated variable, a parameter, a field, a declared return type, or the other
  branch of a conditional expression (`ys = [n] if n else []`). `x or []` is rejected: `and` and
  `or` outside a condition give a bool only (write `x if x is not None else []`). `any()`,
  `all()`, `len()` and `sum()` of an empty literal without a type give CPython's answer
  (`False`, `True`, `0`, `0`).
- A comparison chain `a < b < c`: each operand evaluated once, a later one only if the
  comparisons before it hold. Where a later operand needs statements before it (a raising
  call, a comprehension) or a middle one is read twice and is not stable (`a < f() < g() < c`),
  the chain is a bool set step by step, each step under an `if` on the one before.
- `[elt for x in xs if c]`, `{elt for ...}` and `{k: v for ...}`, with several `for`s, tuple
  targets and conditions, anywhere an expression may appear. It becomes loops adding to a
  hidden list, set or dict (a dict's key before its value, as CPython evaluates them); its
  variables are its own, as in Python 3. As the whole value of an assignment or a return the
  loops come before the statement; elsewhere the HIR holds it as a `Comp` (its statements and
  the hidden local), lowered where it is among the statement's other operands, so Python's
  order of evaluation and short-circuiting (`and`, `or`, `if`-`else`, a `while` condition) hold.
- A generator expression as the one argument of `sum`, `min`, `max`, `sorted`, `list`, `set` and
  `str.join`, which take all its elements before doing anything else, is the list (set)
  comprehension it amounts to. `any()` and `all()` (of a generator expression, a list or any
  iterable) are a loop that stops at the first true (false) element, as CPython stops taking
  elements; with several `for`s the outer loops stop too. `min()` and `max()` of a generator
  expression with `key=` are rejected: CPython calls the key between the elements.

The runtime functions for these (`ipow`, `lshift`, `rshift`, `mod` and `floordiv` on doubles,
`fpow`, `assertion_text`) are in `runtime/` (core.hpp, str.hpp).

## Lists

Besides `append`, `xs[i]` and `len`: `pop()`, `pop(i)`, `insert(i, x)` (the index clamped),
`extend(ys)`, `remove(x)` and `index(x)` (ValueError when absent), `count(x)`, `clear()`,
`reverse()`, `copy()`, `sort()` and `sort(reverse=True)` (CPython's sort, below); `xs + ys`, `xs * n`,
and `xs += ys` and `xs *= n`, which change the list itself (other names for it see the
change), as in Python; `del xs[i]`; `list(xs)`; `sorted(xs)`, `min(xs)`, `max(xs)`, `min(a, b,
...)` and `max(a, b, ...)` of one type (CPython returns the argument itself, so int and float
are not mixed). Without `key=`, `sort()`, `sorted()`, `min()` and `max()` of a list order what a
key may give (below), the missing key being the identity: a list of tuples of ints, floats,
strs and bools sorts in CPython's order. `remove`, `index` and `count` on dataclass elements are rejected, as `in` is
(CPython compares their fields).

- **Order**: `<`, `<=`, `>` and `>=` of two lists of one type (chains of them too), as
  CPython's `list_richcompare` orders them: the first position whose items are not equal
  (`py_eq`) decides, by the operator on those items; when one list is a prefix of the other,
  the lengths do (`snakehead::list`'s operators, `runtime/include/snakehead/dict.hpp`). The items
  are what a key may give, or lists of those (below), so a list of lists sorts, and `min()` and
  `max()` take lists (`max([a, b])`, `max(a, b)`). A float item is one of the
  container-comparison warnings (a nan compares by value; "Warnings").
  `tests/cases/list_order.py`.

- Slices: `xs[a:b]`, and with a step `xs[a:b:c]`, `xs[::-1]` (bounds and step as CPython's
  `PySlice_AdjustIndices` takes them; an omitted bound is `nullptr` in the C++, a zero step a
  ValueError); `xs[a:b] = ys` (any length) and `xs[a:b:c] = ys` (as many values as positions,
  CPython's ValueError otherwise; `ys` may be `xs`); `del xs[a:b]` and `del xs[a:b:c]`.
- `key=None` is no key, for `sort()`, `sorted()`, `min()` and `max()`.
- **CPython's sort** (`runtime/include/snakehead/listsort.hpp`, a port of CPython 3.14.0's
  `listsort` in Objects/listobject.c, used under the PSF License Agreement, with the rest of CPython's LICENSE:
  `snakehead/runtime/LICENSE-CPYTHON`): Timsort with
  the powersort merge policy, its runs (a descending one reversed, its equal stretches first),
  binary insertion up to minrun, and the merges with galloping and `min_gallop`. It makes
  CPython's comparisons, the same number, in the same order, with the same operands (the
  runtime test `tests/runtime/listsort_counts.cpp` counts them against CPython's), so a float
  list with a nan, or nan keys, sort in CPython's order: `sort()`, `sorted()`, `key=` and
  `reverse=True`, which reverses the list, sorts it and reverses it again, as CPython does
  (equal elements keep their order). `min()` and `max()` walk the elements as CPython's
  `min_max` does (the first kept, replaced only by one that compares less, or greater), so a
  nan is the result only where it comes first. A tuple holding a nan, as an element or a key,
  compares by value (below). This settles SPEC.md 4.3 row 9 (the nan sort).
- `sort(key=f, reverse=...)` and `sorted(xs, key=f, reverse=...)`: the keys computed first, once
  each and in order, while the list is empty (CPython empties it during a sort: a key that looks
  at it sees no elements, one that adds to it is a ValueError), then CPython's sort by them. `f` is
  a lambda, a function, a function value, or `len`, `abs`, `str`, `int`, `float`, `ord`, `repr`
  or `str.lower` and the like (the compiler writes the lambda); a closure is passed as its
  struct, so it is not allocated. Keys are ints, floats, strs, bools, or tuples of them; a nan
  float key sorts in CPython's order (above). A tuple holding a nan, as an element or a key, for
  `min()` and `max()` too, compares by value with no error (SPEC.md 4.3 row 8, V1): under
  C++20, `std::pair` and `std::tuple` compare through `<=>`, which stops at the first item that
  is not equal, an unordered nan included, so their `<` and `==` compare by value (`(nan, 1) <
  (nan, 2)` is False, as CPython answers for two nan objects; `tests/runtime/nan_by_value.cpp`).
  Only CPython's identity shortcut (the same nan object equal to itself) is left out, which is
  8.1 item 13.
- `min(xs, key=f)`, `max(xs, key=f)`, `min(a, b, key=f)`, `default=` (of the elements' type, or
  `None` for objects): the key of each element once, in order; elements of any type.
- `sum(xs)` and `sum(xs, start)` of ints and of floats. Floats are added as CPython 3.12 and
  later add them: the start plus the first element, then Neumaier's compensated sum, its
  compensation added at the end when it is finite. `sum()` of floats needs a float start
  (`sum(xs, 0.0)`): without one it is a compile error (SPEC.md 4.3 row 6, option (b)), since of
  an empty list CPython gives back the int start, which a float result cannot hold.

A list of bools keeps its elements in a struct of one bool: `std::vector<bool>` packs them into
bits that no `bool&` can refer to.

**Range proofs** (R1, R2, `Analysis.prove_indices`). `xs[e]` on a local list (or str)
compiles to `xs.unchecked(e)`, without the bounds check and the negative wrap, where `e >= 0`
and `e <= len(xs) - 1` are proven wherever it runs; every other index keeps its check, and its
IndexError. A field path (`self.items[i]`) always keeps its check, even where the same proof
would hold of a local: another thread may resize a field's list between the proof and the read
(the shared heap has data races). A field path still names a length in the bounds (`len(self.items)`,
a length alias `n = len(self.items)`, R2), just never an unchecked index. Known of an int
expression are a lower bound and upper bounds `len(xs) - c`: for constants, `len(xs)`, a length
alias, a `range()` counter, and any of them plus or minus a constant. A counter (one only its
`range()` loops assign, `Hir.var.raw`) of step 1 is at least its start's lower bound and at most
its stop minus one; of step -1, at most its start and above its stop; `reversed(range(a, b))` (a
start of `RangeLast (a, b, 1)`) is at most `b - 1`. So `range(len(xs) - 1)` proves `xs[i + 1]`,
`range(1, len(xs))` proves `xs[i - 1]`, and in n-body's `n = len(bodies)`,
`for i in range(n)`, `for j in range(i + 1, n)` both indexes are proven. A counter's upper
bounds hold only where its loop's body keeps every length (`body_keeps_lengths`: no call but
pure builtins and pure methods of value classes, no call of a function value, no augmented
assignment to a list through any name, field or element (`ys *= 0`), no print, format, comparison
or truth test of a value that may run the program's code (an item's `__repr__`), no `try`,
`with`, iterator loop, `yield` or `await`; an append to the list a comprehension builds is
allowed) and does not assign the list. A length alias `n = len(xs)` holds from its assignment
on, in its block and the blocks inside, up to a statement that may change a length or assigns
`xs`; `n` must be assigned once in the function and not be shared with a closure. Proven counter
arithmetic (`i + c`) keeps the checked `snakehead::Int` arithmetic: R4 is dropped (the
measurement asked for does not justify turning defined wrapping into signed-overflow
assumptions). `snakehead check --checks FILE` lists each list index that keeps its check, with
why (`tests/checks`).

## str

`str()` and `repr()` take what `print` shows, lists, dicts and tuples included, and `None`
(`print(None)` too).

Besides the first slice's methods: `upper`, `lower`, `capitalize`, `title`, `swapcase`,
`casefold`, and `isdigit`, `isdecimal`, `isnumeric`, `isalpha`, `isalnum`, `isupper`,
`islower`, `istitle`, `isprintable`, `isidentifier`, `isspace`, `isascii`, on any text with
CPython's results: full case mappings with the special casings (`'ß'.upper() == 'SS'`,
`'İ'.lower()`, `'ﬃ'.upper()`), the final sigma rule wherever CPython lowers a character
(`lower`, `capitalize`, `title`, `swapcase`), title-case digraphs (`'ǆ'.title() == 'ǅ'`).
`repr()` escapes what `isprintable()` rejects. `zfill`, `center`, `ljust`, `rjust` (a fill of
one character), `rfind`, `index`, `rindex`. `for ch in s` walks the code points.

`find`, `rfind`, `index`, `rindex`, `count`, `startswith` and `endswith` within `s[start:end]`
(positions in code points, adjusted as CPython adjusts them), `startswith` and `endswith` of a
tuple of strs, `expandtabs`, `removeprefix`, `removesuffix`, `partition` and `rpartition` (an
empty separator is a ValueError), `replace` with a count, `split` and `rsplit` with `maxsplit`
(and `sep=None`: whitespace, the rest's trailing whitespace kept), `splitlines` (CPython's line
boundaries; `keepends`). Keyword arguments of `split`, `rsplit`, `splitlines`, `expandtabs` and
`replace` are taken. Slices with a step (`s[::-1]`) are in code points.

`fmt % args` with a literal `fmt`: each conversion (`d i u x X o e E f F g G s r c`, flags
`- + space # 0`, a width and a precision) becomes the f-string field it amounts to, over a tuple
written out, a tuple value (evaluated once, its items read in order) or one value; a wrong count
or type is CPython's TypeError, an error here. `%(name)s` conversions take a `dict[str, ...]`
(evaluated once; a missing key is a KeyError fault); mixing them with positional ones is
rejected. A `*` width or precision takes an int argument before the value (`"%*.*f" % (w, p,
x)`): the arguments are then evaluated first, in order, and the spec is made when the program
runs (`snakehead::percent_spec`: a negative width left-aligns, a negative precision is 0, as in
CPython). `%a` and `%c` of a str are rejected. `"...".format(args)` with a literal template:
numbered, automatic and named fields, `!r` and `!s`, specs with fields of their own, and lookups
in a field, `{0.x}`, `{p[1]}`, `{d[key]}`, `{0[1].name}` (an index of digits is an int, of a
list, a tuple, a str or a `dict[int, ...]`; another a str key of a `dict[str, ...]`, as CPython
reads it); the arguments are evaluated first, once each, in order (hidden locals where they
could have effects), as CPython evaluates them before formatting. `"...".format_map(d)` of a
`dict[str, ...]`: the template's named fields are `d`'s items (positional ones are CPython's
ValueError, an error here).

`str.maketrans(x, y)` gives a `dict[int, int]`, `str.maketrans(x, y, z)` a `dict[int, int |
None]`, `str.maketrans(d)` of a `dict[str, V]` or `dict[int, V]` a `dict[int, V]`;
`s.translate(table)` takes a `dict[int, V]` with `V` an int, a str, or a union of int, str and
None (`snakehead::str_translate`: an int beyond `range(0x110000)` is CPython's ValueError, a fault).
Unequal lengths and a str key of more than one character are CPython's ValueErrors (an error
here when both are literals).

The Unicode tables are `runtime/src/unicode_data.cpp` (and `.hpp`), generated by
`python tools/unicode_tables.py` (`--check` to compare) with CPython 3.14, so they match its
Unicode 16.0.0: every property and mapping is CPython's own answer for the character
(Case_Ignorable from where `lower()` puts a final sigma), never read from Unicode data files.
308 distinct records behind a three-level index up to U+E01EF, about 35 KiB in all.
`tests/cases/unicode.py` compares the methods with CPython over words in many scripts and over
whole blocks of code points (those Unicode 15 and 16 agree on, so CPython 3.12 in WSL gives
the same output); a run over all 1,114,112 code points matched CPython 3.14 when the tables
were made.

f-string format specs follow Python's mini-language, `[[fill]align][sign][z][#][0][width]
[,|_][.precision][type]`, for ints (`b c d o x X n` and the float types), floats (`e E f F g G n
%` and none), strs and bools (as ints, as `bool.__format__` does with a spec): `z` (a negative
float that rounds to zero loses its sign), `#` for floats (a point always; `g` keeps its
trailing zeros), and zero padding with a separator (the zeros grouped too, as CPython groups
them). The compiler checks a written spec as CPython would and rejects it with CPython's reason;
the runtime's `format_int`, `format_float`, `format_str` and `format_bool` write it. A spec with
fields of its own (`f"{x:{w}.{p}f}"`) is made when the program runs, after the value, and
checked then (`snakehead::check_spec`: CPython's ValueError and message).

## bytes and bytearray

`bytes` and `bytearray` follow CPython 3.14's behaviour and messages. A `bytes` is an
immutable heap object laid out as a str is (`snakehead::BytesObject`: its length, then its bytes
and a NUL, so a later `char *` of snakehead.ffi can point into it; the empty one is a null
handle). A `bytearray` is a growable buffer held by reference (`snakehead::ByteArrayObject`, a
`HeapVec<std::uint8_t>` as a list's typed array holds its elements). Both are in
`runtime/include/snakehead/bytes.hpp` and `runtime/src/bytes.cpp`; the checker's part is
`compiler/lib/semantic/bytes_check.ml`.

- **Literals**: `b"..."` with every escape the parser takes.
- **Constructors**: `bytes()`, `bytes(n)` (zeros; a negative `n` is CPython's ValueError, a
  fault), `bytes(xs)` of a `list[int]`, a tuple display or a `range()` (a byte outside
  `range(256)` is a ValueError fault), `bytes(b)` of a bytes or a bytearray, `bytes(s, encoding)`
  and `bytes(s, encoding=..., errors="strict")`; `bytearray(...)` alike. `bytes.fromhex(s)` and
  `bytearray.fromhex(s)` (CPython's whitespace rules and messages).
- **Operations**: `len`, indexing (an `int`; IndexError fault), slicing with or without a step
  (the same type), `for x in b` (ints), `in` of an int or of a bytes-like part, `==`, `!=`, `<`,
  `<=`, `>`, `>=` and chains (bytes and bytearray compare with each other, byte by byte), `+` (the
  left operand's type), `*` by an int on either side, truth, `hash` of a bytes (CPython's
  SipHash13 of the bytes, so `hash(b"abc")` equals CPython's under `PYTHONHASHSEED=0`; a bytearray
  is unhashable, an error), `repr`, `str` and `print` (`b'...'`, `bytearray(b'...')`, quotes
  chosen as CPython chooses them), `!r` and `{}` in f-strings, `list(b)`.
- **bytearray changes**: item assignment (`store()`: an int outside `range(256)` is the ValueError
  `byte must be in range(0, 256)`, the index CPython's IndexError), `ba[i] += n` (read as an int,
  written back through the same check: a byte does not wrap), slice assignment with or without a
  step (an extended slice of another length is CPython's ValueError), `del ba[i]`, `del ba[a:b:c]`,
  `append`, `extend` (a bytes, a bytearray or a list of ints), `pop`, `insert` (clamped, as
  CPython clamps it), `remove`, `clear`, `reverse`, `copy`, `+=` and `*=` in place. On a `bytes`
  each of these is an error (CPython's TypeError or AttributeError); `b += x` and `b *= n` of a
  bytes make a new one, as in CPython.
- **Methods** of both: `decode`, `hex`, `find`, `index`, `count`, `startswith`, `endswith` (each
  with `start` and `end`, positions adjusted as CPython adjusts them; a part may be an int),
  `split` (whitespace, or a separator; `maxsplit`), `join` of a `list[bytes]` or
  `list[bytearray]`, `replace` (a count; an empty `old`), `strip`, `lstrip` and `rstrip` (with
  bytes to strip or none), `upper` and `lower` (ASCII only, as CPython). `str.encode`.
- **Sizes**: `bytes(n)`, `bytearray(n)`, `b * n`, `ba * n` and `ba *= n` follow SPEC.md 4.3's
  memory rule (`check_request`, "Memory" under "Exceptions"): `b * n` past 2**63 - 1 bytes is
  CPython's `OverflowError: repeated bytes are too long`, `bytes(n)` within 33 bytes of it
  `OverflowError: byte string is too large`; above 2**60 bytes a `MemoryError`.
- **Codecs**: utf-8, ascii and latin-1, by any of CPython's spellings and aliases, looked up as
  CPython's codec registry looks them up: lower case, `encodings.normalize_encoding`, then
  `encodings.aliases` (the name, then with each `.` a `_`), then the codecs' module names
  (`Bytes_check.codec_of_name`, and `codec_named` in `runtime/src/bytes.cpp` for a name given
  when the program runs). A non-ASCII character in a name counts as a letter, which is dropped
  (CPython takes a non-ASCII character that is not a letter or a digit as punctuation).
- **The codec's name and `errors`**: any str, in `str.encode`,
  `bytes.decode`, `bytearray.decode`, `bytes(s, encoding, errors)` and `bytearray(...)`.
  - A literal name the runtime has, with `errors` "strict" or none, is resolved when compiling:
    the codec's own encoder or decoder is called, with no lookup when it runs.
  - A computed name or errors is looked up when the program runs (`snakehead::encode_named`, `decode_named`), as CPython does: a
    NUL in the name or the errors is its ValueError (`embedded null character`); an unknown
    name its LookupError (`unknown encoding: NAME`); the error handler is looked up only when
    the codec meets an error, and an unsupported one is then the LookupError of an unknown
    handler (`unknown error handler name 'NAME'`), in place of the codec's error. Each is
    catchable.
  - The handlers "strict" (the default), "ignore", "replace" and "backslashreplace" are applied,
    for a literal `errors` too (which is compiled to the named path): "ignore" drops
    the bytes or characters of the error range; "replace" writes one U+FFFD for a decode error,
    and one `?` per character for an encode error; "backslashreplace" writes the `\xNN` of each
    byte of a decode error, or each character's code point of an encode error (`\xNN`,
    `\uNNNN` or `\UNNNNNNNN`). A run of code points is one encode error, as in CPython's message.
  - A literal name the runtime does not have is an error, as is one holding a NUL (
    on the review): CPython may have that codec (utf-16), and telling its names
    apart would need their list in the compiler (`tests/rejects/bytes_unknown_encoding.py`).
  - A literal `errors` naming a handler the runtime does not have is an error. A computed
    `errors` gets a `cpython-may-diff` warning (Warnings below):
    `tests/warnings/codec_errors.py`.
  - Differences from CPython: CPython's other codecs (utf-16, cp1252, ...) are unknown here, so
    a computed name of one raises LookupError (`unknown encoding`) where CPython encodes, and
    its non-text codecs (rot13, base64) give CPython's other LookupError text; a computed
    `errors` naming one of CPython's other handlers ("surrogateescape", "xmlcharrefreplace", ...)
    raises LookupError where the codec meets an error, where CPython applies it
    (`tests/expect/bytes/error_handler_unsupported.py`).
- **Decoding and encoding errors**: decoding errors are CPython's UnicodeDecodeError (`'utf-8'
  codec can't decode byte 0xff in position 1: invalid start byte`, the range of bytes for a
  truncated sequence), encoding errors its UnicodeEncodeError (`characters in position a-b` for a
  run). Both are catchable, as the other built-in errors are (their args are the message alone,
  not CPython's five items yet). Their own attributes are CPython's: `encoding`, `object` (the
  bytes decoded, the str encoded: the whole of it), `start`, `end` (in bytes, in code points) and
  `reason`, which the codec stages with the message and the fault puts into the object
  (`detail::stage_unicode_error`, `UnicodeError`'s fields; print()'s strict stdout too).
  `UnicodeEncodeError(encoding, object, start, end, reason)` made by the script takes them from
  its five arguments; one made otherwise has none, and reading one raises TypeError
  (`tests/cases/unicode_error_attributes.py`). They are read, not assigned.
- **Typing**: `bytes` and `bytearray` in annotations, lists, dict values and dict keys (bytes;
  hashed and compared by content).

**Left out** (each an error that says so):
- `memoryview` and the buffer protocol (a later step, with snakehead.ffi's `ffi.buffer` and
  `from_buffer`, step 2, so that a bytearray's storage can be lent without a copy);
- error handlers other than `"strict"`, codecs other than the three (above);
- `bytes` or `bytearray` in a union, a tuple key, `sorted`/`min`/`max` of bytes values,
  `isinstance` of them, a job's argument (`submit()`: not sendable yet; a bytes constant may be
  read by a job, as a str one);
- `startswith`/`endswith` of a tuple, `hex(sep)`, `int(b)` of a bytes, `%` formatting of bytes,
  and the other methods (`rfind`, `rindex`, `partition`, `rsplit`, `splitlines`, `center`,
  `isdigit` and the other tests, `translate`, `maketrans`, `title`, `zfill`, ...);
- a bytes or a bytearray where a `list[int]` is expected (they are taken where an argument is
  a bytes-like object; `list(b)` converts).

**Later**: snakehead.ffi's `char` and `char *` map to `bytes` (a pointer into the
object's NUL-terminated data, for an argument) and a bytearray for writable buffers.

## Tuples

A pair is a `std::pair`, a longer tuple a `std::tuple`. `t[k]` with a constant `k` (negative
from the end) is the item, of its own type (`std::get<k>(t)`); an index known only when the
program runs needs items of one type (`snakehead::tuple_index`: an IndexError fault past either
end).

**Unpacking** (`a, b = t`, `[a, b] = t`) takes a tuple (or a NamedTuple) of as many items. Its
targets may be fields, items and nested tuples as well as names (`self.x, self.y = x, y`,
`xs[i], xs[j] = xs[j], xs[i]`, `a, (b, c) = v`, `for i, (a, b) in ...`, in comprehensions too):
the checker unpacks the value into hidden locals (`Context.Hidden.unpacked`) and then assigns
each target from left to right, its own operands (an object, an index) evaluated when it is
assigned, which is CPython's order. In `__init__` a field assigned so is declared as by
`self.x = v`. **Chained assignment** (`a = b = v`) evaluates `v` once into a hidden local
(`Hidden.chained`; a constant is assigned as itself) and assigns the targets from left to
right; an empty container there (`a = b = []`) is rejected, since its type would come from
neither target. Starred targets (`first, *rest = xs`) are not supported yet. At a module's top both are rejected for now: a module variable is assigned one name at a time there (`tests/rejects/module_chained.py`).

`tuple(x)` makes a tuple of a list's items as they are then (`snakehead::to_tuple`, which
copies them: a later change to the list does not reach it), and of a tuple itself (the same
value, as CPython gives it); `tuple()` is `()`. `x in t` of a fixed tuple of one item type
compares `x` with each item by `==` (`snakehead::py_contains`); a tuple of several item types
is rejected, and a u64 is not looked up there yet. The order comparisons `<`, `<=`, `>`, `>=`
of two tuples of one type compare the items in turn (`std::pair`'s and `std::tuple`'s
lexicographic order) when the items are ints, floats, strs, bools or such tuples; a float item
is one of the container-comparison warnings (a nan; "Warnings"). Concatenation `t + u` of two
fixed tuples is their items joined in order, of any item types (`snakehead::tuple_concat`: a
`std::tuple_cat`, a two-item result made a `std::pair` as a fixed two-item tuple is).
`len(t)` and `bool(t)` of a fixed tuple are constants (its length is its type's), where `t` is a
name, a field or a literal of such reads (`len((1, 2))`, `bool(())`; another expression is
rejected for now, since its evaluation would be left out; `tests/cases/tuple_len_truth.py`).
`tests/cases/tuple_values.py` and `tuple_concat.py` cover these, `tests/rejects/tuple_*.py` the
rejects.

## Dicts and sets

Keys and elements are ints, floats, strs, bools, Enum members, fixed-width numbers, or tuples of
them (nested too), objects with a `__hash__` of their own and frozen dataclasses (Classes), and
some unions (Unions).
A dict keeps insertion order and a set is walked only through `sorted()`, so the hash needs only
to agree with equality: `-0.0` and `0.0` are one key, as in CPython. A nan key or element (alone
or in a tuple) is a ValueError fault: CPython finds one only as the same float object, which
compiled code cannot tell. The check is inlined in each dict and set method that takes a key,
so the fault is reported at the Python line.

A dict's methods are `d[k]`, `d[k] = v`, `del d[k]`, `k in d`, `len(d)`, `d.get(k, default)`,
`d.pop(k)`/`d.pop(k, default)`, `d.setdefault(k, v)`, `d.clear()`, iteration over its keys and
`d.items()` in a `for`. Also `d.get(k)`, None when the key is absent (`snakehead::dict::
get_or_none`: the value type's null pointer where it is an object, else a `T | None` union in a
std::variant, so only a value type that `Types.union_ty` admits — a union value type needs a
default), `d.update(other)` (another dict's entries copied in, in its order) and `d.copy()` (a
new dict). A set's are `s.add`, `s.remove`, `s.discard`, `s.clear`, `s | s2`, `s & s2`, `s - s2`
and `sorted(s)`. A list, a set, a frozenset or a `tuple[T, ...]` makes a set (`set(xs)`, a copy
for a set; `snakehead::set_of`), `set()` and `dict()` are empty where their type is annotated,
and `dict(d)` copies a dict. A dict display may unpack another dict (`{**d, "k": v}`): each
unpacked dict is copied where it stands and its entries merged in source order, a later key
winning, as CPython's display does (`snakehead::dict_merged`; `tests/cases/dict_unpack.py`).

**Dict views**. `d.keys()`, `d.values()` and `d.items()` outside a
`for` are values of their own types, typeshed's `dict_keys[K, V]`, `dict_values[K, V]` and
`dict_items[K, V]` (`Hir.TDictView`), as ty and mypy type them: C++ values
`snakehead::dict_keys<K, V>`... (`dict::keys_view()`...) holding the dict's heap object, so they are
live, as CPython's: a key added after the call is in the view. `len()`, truth, iteration (a `for`
over a view value uses the dict's iterator, which faults with CPython's `RuntimeError`,
"dictionary changed size during iteration", when the dict's size changed meanwhile, and "keys
changed" only for an entry found after as many as it had at the start, as CPython's dictiter),
`in`
(a keys view is the dict's lookup; a values or items view searches its elements, a value
compared by `==`), `print`/`str`/`repr`/f-strings (`dict_keys(['a'])`, as CPython's repr), and
`==` as CPython compares them: a keys or items view as a set, with a view of its kind, a `set` or a
`frozenset` (`snakehead::view_eq`), a values view by identity (each call makes a new view with a
serial of its own, so `d.values() == d.values()` is `False` and `vs == vs` is `True`). A keys or
items view takes `&`, `|`, `-` and `^` with a view of the same elements, a set or a frozenset,
giving a new `set` (both operands made sets first; `set ^ set` is supported for it). What takes
all the elements at once (`list()`, `tuple()`, `sorted()`, `set()`, `frozenset()`, `sum()`,
`min()`/`max()`, `str.join()`) takes the view's list (`dict_keys::list()`, one allocation:
`list(d.keys())` makes the one list CPython makes). The lazy consumers, `iter()`, `zip()`, `map()`,
`filter()` and `enumerate()` outside a `for`, take the dict's own iterator
(`snakehead::iter_view`), and `reversed()` walks the entries from the last
(`snakehead::reversed_view`), both live with CPython's `RuntimeError` when the dict changes size
between two steps (`for x in enumerate(d.items())` and the other `for` forms loop over the dict
itself, no iterator made). Indexing a view, `append()` and the other list methods are compile-time errors with
mypy's messages; `isdisjoint()`, `.mapping`, `is` between views and `==` with other types (a list:
CPython's `False`) are not supported by Snakehead yet. A view has no name in `typing` (typeshed's
classes are private), so a hint cannot name one: `snakehead annotate` leaves such a variable or
field unwritten (`KeysView[K]` and the other abstract types are not supported yet). `for k in
d.keys()`, `for k, v in d.items()` and `sorted(d)` are what they were: loops over the dict itself,
no view made (`tests/cases/dict_views.py`). A dict itself where its keys are taken at once
(`list(d)`, `tuple(d)`, `set(d)`, `sorted(d)`, `min(d)`, `max(d)`) gives its keys view's list, a
snapshot in the dict's order (`tests/cases/dict_keys_taken.py`).

Dicts and sets cross the host boundary as themselves, without a copy (The host API and the
project file; SPEC.md 5.2 B13–B16).

`==` and `!=` on lists, dicts and tuples compare item by item, on sets by their elements (the
same size, and each element of one in the other), as CPython compares them
(`snakehead::py_eq`). A float nan item makes two containers unequal even when CPython finds the same
float object in both (its identity check), as for dataclass fields.

## Built-in functions

Besides those of the sections above (`print`, `len`, `abs`, `int`, `float`, `str`, `repr`,
`bool`, `ord`, `chr`, `sorted`, `min`, `max`, `sum`, `any`, `all`, `isinstance`, `next`), with
their facts in `Builtin_facts` (`tests/cases/builtins_more.py`):

- `print(..., sep=s, end=e)`: strs (or None, the default), evaluated after the values in the
  order written (`snakehead::print_with`, `print_stderr_with` with `file=sys.stderr`). Every
  argument is evaluated first, then each value is converted to its text in order (its `__str__`
  where its class has one), as CPython does: where a conversion comes before an argument that
  can have effects, the values are held in hidden locals first
  (`tests/cases/print_argument_order.py`). The text
  goes to the stream as it is, so a line may be written in parts (`end=""`); a line sink
  (`set_line_sink`, a host collecting each thread's lines) gets a line once its newline is
  written. In the browser build without node each write is shown as a line of its own.

- `round(x)` of a float is an int, a half to even (nan a ValueError, an infinity or a value
  beyond 64 bits an OverflowError: a conversion); of an int, the int. `round(x, n)` of a float is x correctly
  rounded to n decimal places on its exact binary value, a half to even, as CPython's
  `double_round` gives it (`round(2.675, 2)` is 2.67); the runtime takes the exact decimal
  expansion (`std::to_chars`, 1074 places) and reads the rounded digits back with `strtod`.
  `round(n, k)` of an int rounds to a multiple of `10 ** -k`, a half to even; a result beyond 64
  bits wraps modulo 2**64, as int arithmetic does (CPython gives a bigger int; SPEC.md 8.1 item 20). `round(x, None)` is `round(x)`.
- `divmod(a, b)`: `(a // b, a % b)` of ints, or of floats where either is one, by the same
  rules (and faults) as `//` and `%`.
- `pow(a, b)` is `a ** b`; `pow(a, b, m)` of ints is computed modulo m (64-bit products done in
  128 bits, or by doubling where there is no 128-bit division), a negative b through a's
  inverse modulo m as CPython 3.8 does, the result of m's sign; m 0 and a base with no inverse
  are ValueErrors. Floats with a modulus are rejected (CPython's TypeError).
- `id(x)` of a value with an identity of its own, as `is` compares it (SPEC.md 3.6 N9): an
  object of a class (not a value struct or a NamedTuple), a list, a dict, a set or a bytearray,
  whose heap object's address it gives (`snakehead::id_of`), the same for the object's life, as
  CPython's. `id()` of a value that is no heap object here (an int, a float, a str, a bytes, a
  tuple, a frozenset, a value struct), and of one that may be None, is not supported yet
  (`tests/cases/id_identity.py`, `tests/rejects/id_of_*.py`).
- A bool where CPython takes its int (bool derives from int): `True + True`, `2 * flag`,
  `-flag`, `+flag`, `~flag`, `int(flag)`, `float(flag)`, `abs(flag)`, and a bool compared with
  ints and floats or ordered (`5 > 3 == True`, `False < True`) compute with its int 1 or 0
  (`Builtins.bool_int`) and give an int (a float), as in CPython; `&`, `|` and `^` of two bools
  stay a bool. `~flag` warns (cpython-diff): CPython 3.14 also prints a DeprecationWarning there.
  A bool stored where an int is expected stays rejected (a compiled int cannot keep it a bool,
  SPEC.md 8.1 item 19; `tests/cases/bool_arithmetic.py`).
- `hex(n)`, `bin(n)`, `oct(n)` are `f"{n:#x}"` and so on; `format(x)` and `format(x, spec)` are
  `f"{x}"` and `f"{x:spec}"`, a spec that is not a literal read when the program runs (an
  invalid one CPython's ValueError, a fault).
- `hash(x)` gives CPython 3.14's values on a 64-bit platform: ints modulo the Mersenne prime
  `2 ** 61 - 1` with their sign, floats by their exact value (`hash(2.0) == hash(2)`), infinities
  +-314159, tuples by CPython's xxHash-based combination, frozensets by its shuffled exclusive
  or, a plain Enum member by its name's hash, an IntEnum or StrEnum member by its value's, an
  object by its own `__hash__` (-1 made -2, as CPython makes it). `hash()` of a nan is a
  ValueError, `cannot hash a nan` (SPEC.md 4.3 row 7): CPython hashes the float object's
  identity, which compiled code has not; a nan as a dict key or a set element is `cannot use a
  nan as a dict key or a set element`.
  **A str is hashed as CPython hashes it under `PYTHONHASHSEED=0`** (SipHash-1-3 of its code
  points as CPython stores them, one, two or four bytes each, with a key of zeros): CPython's
  own key is random per process, so a program printing a str's hash gives another number
  under CPython each run unless PYTHONHASHSEED is set; Snakehead gives the one fixed answer
  CPython gives with the seed 0. `tests/corpus_test.py` runs CPython with `PYTHONHASHSEED=0`.
  These are the hashes `hash()` gives; dicts and sets keep their own (they need only agree
  with equality, Dicts and sets).
- `issubclass(C, B)` of class names (a class is not a value in compiled code) is answered when
  the program is compiled; `issubclass(C, (B, D))` too. Anything else is rejected.
- `iter(xs)`, `reversed(xs)`, `map(f, xs, ...)`, `filter(f, xs)`, `zip(xs, ...)` and
  `enumerate(xs, start)` give iterators: script-heap
  objects with a generator's protocol (`snakehead::Iterator<T>`), so they are `Iterator[T]` values
  wherever a generator is one: in a `for` loop, `next()`, as an argument or a field, and in the
  builtins that take every element (`list`, `set`, `frozenset`, `sorted`, `sum`, `min`, `max`,
  `any`, `all`, `str.join`), which take them through the comprehension that collects them. So
  do generators: a generator call, or a generator (any `Iterator[T]`) held in a local or in a
  field of self or of a local (`sorted(g)`, `list(self.items)`); an iterator given by another
  expression (a method's result) is not taken yet: assign it to a local first.
  - `iter()` of a list follows CPython's list iterator (it sees appends, and stays at its end
    once it got there); of a str, its code points; of a generator, the generator. `for x in
    iter(xs)` is `for x in xs`.
  - `reversed()` of a list follows CPython's reverse iterator (it stops where its index is no
    longer in a list that shrank); of a str, its code points backwards. `reversed(range(...))`
    is supported only in a `for` loop (or a comprehension's), where it counts down from the
    range's last value (`snakehead::range_last`), its start read once.
  - `map()` takes a function value, a lambda, or a built-in of one argument (`map(str, xs)`,
    `map(str.upper, words)`, as the lambda calling it), whose parameter types are the
    sources' element types; several sources stop at the shortest, taken in order as CPython
    takes them. `filter(None, xs)` keeps the elements that are true; a function's result is
    tested as a condition is. What the function raises comes out of the loop or `next()`
    (Effects: resuming a map's iterator may raise what its function's type may).
  - `zip()` (`snakehead::zip_iter`) gives tuples of its sources' elements, taken in order, and
    stops at the first source that ends (an element taken before it from an earlier source is
    dropped, as in CPython); `strict=` is not supported yet. `enumerate()`
    (`snakehead::enumerate_iter`) gives `(count, element)` pairs, its `start` (positional or
    `start=`) an int. **`for t in enumerate(xs, start)`**, in a loop or a comprehension, makes no
    iterator: it is a loop over `xs` itself (any `for` source: a range, a dict's view, a
    generator...) with a hidden count (`Context.Hidden.count`) assigned with each element and
    increased before the body runs; a `start` that runs code (other than a constant or a name)
    keeps the iterator, which evaluates it after `xs` as CPython does. `dict(it)` of an iterator
    of pairs (`dict(zip(keys, values))`, `dict(enumerate(xs))`) is the dict comprehension taking
    them.
  - Sources are lists, strs and iterators (a dict and a set are rejected: loop over a dict, sort
    a set). A loop that lets go of a map or filter closes the generators it made itself
    (`map(f, gen())`), so their `finally` runs as CPython runs it when the map is dropped; one
    held elsewhere (`map(f, g)` with `g` a local or a field) is borrowed (`snakehead::borrow`) and
    stays open. A loop over an iterator that owns no generator (a list's, a map of lists) has
    no closing guard.
- `frozenset[T]` (`snakehead::frozenset<T>`, the set's table behind a handle no method changes) is
  hashable, so a dict key or a set's element (its key hash is an exclusive or of its
  elements', which no order changes). `frozenset()` (of a type annotated), `frozenset(xs)` of a
  list, a set, a str, a generator expression or an iterator; `len`, `in`, truth, `==`, `!=`,
  `<=`, `<`, `>=`, `>` (subsets), `| & - ^`, `union`, `intersection`, `difference`,
  `symmetric_difference`, `issubset`, `issuperset`, `isdisjoint` of one other frozenset, and
  `sorted()`. Like a set it is not iterated in its own order, nor printed (CPython's order is
  its hash order); a KeyError's message shows its elements in insertion order.

## Classes

- A method defined twice in one class body (two `def m` with no `@overload`) is a compile
  error at the second, which names the first's line (`Decl`, as the class is declared): CPython
  keeps the later def, mypy --strict rejects it (`no-redef`), and C++ cannot declare the member
  twice (before this check the generated C++ failed to compile). An Enum's methods had the
  check already. A module's function defined twice at its top level is rejected the same way
  (`Decl.module_shape`), where the later def used to win as in CPython: mypy --strict rejects
  it, and the compiler rejects what mypy --strict rejects (SPEC.md 3.1).
- `a is b` and `a is not b` of two objects (of script or host classes, either maybe None) test
  that they are the same object (`snakehead::same_object`, the pointers compared; `__eq__` is
  not called), as CPython does. Between classes neither of which derives from the other it is
  rejected (always False; mypy --strict rejects it too); on a frozen dataclass of values (a
  value struct, which has no identity of its own) too, and between lists, dicts, sets, a
  TypedDict or a Protocol value it is not supported yet.
- Two-phase construction (SPEC.md 4.2): every class with an `__init__`, its own or the one
  a dataclass generates (`__post_init__` included), is allocated whole and its `__init__` then
  runs as the member `init_` on the finished object (`snakehead::init(snakehead::make<Grid>(), w, h)`;
  `snakehead::init(grid_obj.make(), w, h)` for one in its function's frame). There is no C++
  constructor and no member or base initialiser: the fields are assigned in `init_`, in the
  order `__init__` assigns them. The caller checks `init_` as any call that can raise; the
  object a raising `__init__` leaves is garbage. A class without an `__init__` of its own
  inherits its base's `init_`; one with none anywhere is `snakehead::make<T>()` alone.
  - The object has its own class's C++ dynamic type (and its type, SPEC.md 5.2 A1) before any
    `__init__` runs, so a method a subclass overrides, called while a base's `__init__` runs,
    runs the override as CPython runs it: on `self`, through a function `self` is passed to, a
    closure capturing `self`, an implicit dunder call (`str(self)`) or `__post_init__`
    (`tests/cases/init_dispatch.py`). In a C++ constructor the object would have the base's
    dynamic type and every virtual call the base's version.
  - The rule has no exception and no trigger analysis: a class whose `__init__` only sets
    fields is made the same way (one more inlined call per object).
  - A field may then be read before it is set: one a subclass's `__init__` assigns after
    `super().__init__()`, where the base's construction lets `self` be seen (a method called on
    it, `self` passed on or stored, a dataclass's `__post_init__`), can be read by an override
    the base's `__init__` calls, or, when the base's `__init__` raised after storing `self`, by
    the code that caught the exception; one assigned after a `return` may never be set. Within
    one class the checker rules it out (`Decl.init_shape`). Such a field is in its class's
    `maybe_unset` (`Unset.classes`, `compiler/lib/semantic/unset.ml`) and has a bit in the class's
    `fields_set_`: a write sets it (`snakehead::set_field(this, &Child::late, &Child::fields_set_,
    0) = 1`, and a reflective `setattr` too), a read checks it (`snakehead::get_field(o,
    &Child::late, &Child::fields_set_, 0, "late")`: CPython's AttributeError, `'Child' object
    has no attribute 'late'`, as a fault at the read), and the effects count that read as a
    possible fault (`tests/cases/init_late_fields.py`, `tests/expect/init/`). Every other field
    is read and written directly. Past 64 such fields in one class, `fields_set_` is an array
    of 64-bit words, `std::uint64_t fields_set_[W]`, bit i being word i / 64's bit i % 64
    (decision 4; `Hir.set_words`, `tests/cases/super_init_skipped_wide.py` with 130
    and 70 of them): the runtime's `get_field`, `field_is_set` and `set_field` are generic over
    the member's type, so the call sites are the same, and `<f>_set_bit_()` and the reflection
    tables name the word that holds the bit. A class with 64 or fewer has one `std::uint64_t`.
  - Two such reads in one expression are evaluated in Python's order, left to right (item
    6, decision t12a; `tests/expect/init/checked_order.py`, `checked_order_args.py`): an
    operand that reads through a bit, with a later operand that does too, becomes a temporary
    (`Lexpr.seq_k`, `Cpp_shape.seq_needs_pre`, `Effects.has_checked_read`), and so does a
    method's receiver before such arguments and an augmented assignment's target before such a
    value. So the AttributeError names the field CPython names. This is for checked reads only:
    other faults keep the general rule (an operand that can fault is ordered against operands
    with effects, not against other faults), so of two other faults in one expression either
    may be the one reported.
  - Value structs (frozen dataclasses of value fields, value NamedTuples) are aggregates built
    with braces: no class derives from one, it has no virtual methods, and `__post_init__` in a
    frozen dataclass is not supported yet (it would run as an `init_` of its own then). Host
    code making an object of a script class makes it in two phases too
    (`tests/hosts/reentry/reentry_run.cpp`): `snakehead::make<T>()` of a class with an `init_` gives a
    `snakehead::unbuilt<T>`, which converts to nothing and which only `snakehead::init` takes, so host
    code cannot skip the `__init__` (`T* x = snakehead::make<T>();` does not compile). A script
    class deriving from a host class is allocated with the host class's default constructor
    (its `super().__init__()` takes no arguments) and runs its own `__init__` as `init_`.
- `super().m(args)` in a method (a generator method too) calls the method `m` the base classes
  give (the nearest above the class), on `self`, as itself: the C++ call names the class that
  defines it (`Entity::update(dt)`, the callee `Hir.Super`), so no override is called, as
  CPython's `super()` looks past the class; the analyses take that one method, not its
  overrides. A dunder method of the base's own works too (`super().__str__()`). Rejected:
  `super()` in a nested function or a lambda (CPython raises `RuntimeError`), a method no base
  defines (CPython's `AttributeError`), and, not yet, a host class's method or property, a
  generic method, and a method without hints.
- `super().__init__(args)` calls the base class's `__init__`: the base's `init_` on `self`,
  where the call is (`Grid::init_(side, side)`), so statements and fields may come before it
  and its arguments may use `self`. Called once at the top level of a subclass's `__init__`, it
  gives every object the base's fields; twice at the top level is rejected.
  - Under an `if`, a loop, a `with`, a `try` or a `match`, after a `return` that may run
    first, or not at all (item 6; `tests/cases/super_init_skipped.py`,
    `super_init_branches.py`, `super_init_skipped_reads.py`, `tests/expect/init/`), the base's
    `__init__` may not run: the base and the classes above it are `init_skipped`
    (`Decl.base_init_shape`). Every field of such a class may be read before it is set, so all
    of them are in its `maybe_unset` and go through the same bits as a late field (above):
    default-initialised (zero, as the cell is), set by a write
    (`snakehead::set_field(this, &Base::n, &Base::fields_set_, 0) = n`), checked by a read
    (`'Never' object has no attribute 'n'`). The bits are each object's own, so an object whose
    `__init__` ran reads as any other:
    - `hasattr(x, "n")` is the bit (`HasField`, `snakehead::field_is_set`), and `getattr(x, "n", d)`
      the default where it is not set. Where the field is always set, those tests are left out
      of the C++;
    - a class pattern on the field (`case Base(n=0)`, `case Base(n=m)`) tests the bit before the
      sub-pattern and does not match where it is not set, so matching goes on with the next case,
      as CPython's missing attribute (`tests/cases/super_init_skipped_pattern.py`).
      The narrowing stays sound: such a pattern covers no member of the subject's type, so the
      cases after it do not take its class test as failed (`case Say(n=m)` then `case int()` on a
      `Say | int`: a Say without n is still a Say there), and it is never the last case that
      becomes the match's `else`. The checker decides where it checks the match
      (`Check.pattern_field_may_be_unset`: the class that declares the field is `init_skipped`,
      or the field is a late one, from the `__init__`s of its chain); a subclass in a module
      checked after it that makes the field possibly unset after all is rejected
      (`Unset.pattern_reads`);
    - reflection answers from the bit too: `hasattr` False, `getattr` CPython's AttributeError
      (or the default), `setattr` sets it. `vars()` of an object of a class that is not
      `complete` (`DescFlags::complete` clear) lists the fields set on that object,
      from their bits (`tests/cases/super_init_skipped_vars.py`), in the order
      they were first set on that object (Reflection, the `vars()` order). So does a class with
      a late field (`tests/cases/reflect_late_field_vars.py`), where it
      used to fault (4.4);
    - bound to a Protocol (stored as one, `P_of[T]`, or passed to a function's Protocol
      parameter, a template of the class), as CPython allows (decision 6;
      `tests/cases/super_init_skipped_protocol.py`, `tests/expect/init/protocol_unset_*.py`):
      the Protocol's attribute that names such a field is read through the bit. Which
      attributes are is `Unset.protocol_bindings` (`Hir.proto_checked`): a binding of a class
      whose field may not be set, or of a Protocol value whose attribute is checked, to a fixed
      point. Only those Protocols pay. For each such attribute the Protocol's C++ has a function
      `P_n_(o)`, a template over the conforming type, that gives the field with its
      `snakehead::SetBit` (the word, the bit, the object): a class gives its own (`n_set_bit_()`, a
      member only of the class that declares a field a Protocol reads, `Hir.bits_exposed`), an
      erased value the one it holds, any other type none (a null word, so the test folds away).
      The erased Protocol struct holds that `SetBit` beside the attribute's reference, filled in
      by `P_of<T>`'s constructor. A read is `snakehead::proto_get(P_n_(o), "n")` (CPython's
      AttributeError, `'Lazy' object has no attribute 'n'`, at the read), a write
      `snakehead::proto_set(P_n_(o)) = v` (sets the bit). An ordinary Protocol, and an attribute no
      such class is bound to, is read as before (the reference, or the plain member in the
      template). A late field seen through a Protocol is read the same way.
    - a dataclass above such a subclass (decision 3;
      `tests/cases/super_init_skipped_dataclass.py`, `super_init_skipped_class_default.py`,
      `tests/expect/init/dataclass_*_unset.py`): its fields have bits, which its generated
      `__init__` sets (`snakehead::set_field`), and its generated `__repr__` and `__eq__` test them
      first (`snakehead::require_set`) in CPython's order of reads: `__repr__` its fields in order,
      `__eq__` field by field on both objects after `self is other`, as CPython 3.14 (the
      reference: the decision) compares. (3.12 built both tuples
      first, with no identity test: it named another field where both objects lack fields, and
      raised for `x == x` with a field not set, which is True on 3.14 and here.) A field an
      object has not set reads as the class attribute CPython 3.14 finds on the object's own
      class and then its bases, whatever the static type (`tests/cases/super_init_skipped_class_default_mro.py`
      probes each shape): a dataclass that declares the field in its own body with a constant
      default (`init=False` with `default=` too) gives that default; a slots=True dataclass that
      lists the field gives none (its slot descriptor takes the name, inherited fields included);
      a redeclaration without a default or with a `default_factory`, an inherited field and a
      plain class give nothing of their own, so the class above decides (`Hir.default_decision`,
      `Hir.class_default_of`); a `ClassVar` of a field's name is rejected. A field some class of
      the program gives a default (`Hir.defaultable`) has, beside its set bit, a default bit in
      the same array (`fields_set_`, its words after the set words, `Hir.default_words`). The
      C++ constructor of each class whose answer differs from its base's stores its default in
      the member and sets the bit, or clears it (a slots class), and runs after its bases', so
      an object holds its own class's answer from allocation: the object's class decides, at no
      cost on the read of a set field (the set bit is tested first; the default word is read only
      where it is clear) (`snakehead::get_field_d`,
      `field_is_readable`, `touch_field` for `+=`, `require_readable` in the generated methods,
      a Protocol's `SetBit::defaults`, reflection's `Member::default_words`). `hasattr` is the
      two bits, a class pattern tests them, and `vars()` reads only the set bit. A class with no
      such field, and a field no class gives a default, are as before. A field outside
      `__init__` with a constant default (`field(init=False, default=...)`) is not assigned by
      CPython's generated `__init__`, so neither does the compiled one where it has a bit
      (`Unset.class_attribute_only`): it is in `vars()` once `__post_init__` or a later write sets
      it. Such fields get bits in every dataclass of a chain that keeps an order record (Reflection,
      the `vars()` order); a dataclass in a chain without set bits still lists them from the
      start, as before.
      A `default_factory` field has no class attribute and is tested as any other.
      The fault of such a test is reported at the program's line that called the method, as
      CPython's traceback ends there, its generated methods having no line of the program:
      `snakehead::detail::unset_fault_in_caller` walks the stack (glibc `backtrace`,
      `CaptureStackBackTrace`) to the first frame, inline frames included, that the source map
      places in the program's code (`program_line`): runtime templates (`to_text`), object's
      `__str__` and `__format__` (`print(x)`, `str(x)`, f-strings) and other generated methods (a
      field's `__repr__` or `__eq__` inside a dataclass's) are passed. Generated methods are
      marked by a `g <C++ line>` record in the source map (`Decls.generated_method`), which reads
      as the record before it (the class's line) for any other report. On WebAssembly, where the
      runtime cannot read return addresses, the fault's location lists the offset of every frame
      outside the runtime (`wasm_all_frames`), and the driver's rewriting (`Driver.Wasm`,
      `snakehead run` and `snakehead symbolize`) takes the first frame, inline frames included, that is
      not in a `g` region (`compiler/tests/wasm/symbolize_test.ml`). Checked with clang 18 (modules and
      the header form) and GCC 13 on Linux, clang 18 and MSVC on Windows, and Emscripten 7. Ordering and hashing of a dataclass with subclasses are
      not supported, so they need no check.
- `__post_init__` of a dataclass runs after the fields are set, as the generated `__init__`
  calls it.
- `==` and `!=` between instances of one dataclass compare their fields, as the generated
  `__eq__` does (the same object first, so a nan field equals itself): numbers, bools, strs,
  Enums, other dataclasses, lists, dicts and tuples element by element, sets by
  their elements, `T | None`, unions
  (the member held; a union whose members' values can equal across members, such as
  `int | float`, is rejected), and other objects by identity (their default `__eq__`), through
  the runtime's `snakehead::py_eq`. The C++ is an `eq_` member. `in`, `index()`, `count()` and
  `remove()` on a list of dataclasses compare the same way (`snakehead::py_contains` and the like).
- Dataclasses (`tests/cases/dataclass_fields.py`, `dataclass_inheritance.py`,
  `dataclass_compare.py`, `dataclass_phases.py`):
  - `dataclasses.field()` with `default=`, `default_factory=`, `init=`, `repr=`, `compare=`,
    `hash=` and `kw_only=`. A factory is `list`, `dict`, `set`, a class, a function or a
    lambda without parameters; it makes a new value for each object. For a field in
    `__init__`, the value is made where a call leaves the argument out, after the arguments
    given (`snakehead::make<Inventory>(snakehead::list<Item*>(), ...)`), as CPython's
    `__init__` calls it after taking them; a field outside `__init__` (`init=False`) is set by
    the constructor, from its default or from a factory that builds a literal only (an empty
    `list`, `dict` or `set`, a lambda giving a literal). The effects and escape analyses see
    the factory's value where it is made: a factory allocates. A mutable default
    (`xs: list[int] = []`) is CPython's ValueError, rejected; so are `default=` with
    `default_factory=` and a field with `init=False` and no default. `metadata=` is a dict
    literal of constants (Reflection).
  - `@dataclass(eq=, order=, frozen=, unsafe_hash=, repr=, kw_only=)`. `slots=True` and
    `match_args=` are accepted and change nothing: `__slots__` only stops attributes outside
    the fields from being added, which the subset never does, and there is no `match`.
    `init=False` generates no `__init__`; the class writes its own, which the checker and the
    lowering handle as any class's (`cls.dnoinit`; no `dinit`), and the generated `repr`/`eq`/
    ordering and `fields()` still see the fields. Without its own `__init__` it is rejected
    (CPython would give object's constructor, which leaves every field unset).
    `order=True` gives `< <= > >=` (members `lt_`, `le_`, `gt_`,
    `ge_`), the fields compared as a tuple: the first that differs by `==` decides, all equal
    gives `<=` and `>=`; fields of ints, floats, bools, strs, fixed-width numbers, IntEnums and
    other ordered dataclasses. `eq=False` keeps object identity for `==`.
  - Keyword-only fields (`kw_only=True` on the class or the field, or after `_: KW_ONLY`)
    come last in `__init__` and take no positional argument; CPython's rule that a field
    without a default may not follow one with a default holds for the others, inherited
    fields included.
  - `InitVar[T]` fields are parameters of `__init__` passed to
    `__post_init__(self, x: T) -> None` in order, and are not stored; `ClassVar[T] = constant`
    (int, float, bool, Enum, fixed-width; in ordinary classes too) is a `static constexpr`
    member, read as `C.X`, `self.X` or `obj.X`, never assigned.
  - Inheritance: a dataclass deriving from a dataclass has its base's fields first; a field
    redefined (of the same type) keeps its place with its new default and options. Between
    them, or above them, may be ordinary classes without an `__init__` (the generated
    `__init__` would not call one: rejected). An ordinary class deriving from a dataclass
    inherits its `__init__` (its `init_`), or calls it with `super().__init__(...)` from its
    own. A dataclass's `init_` sets every field, its bases' too, and then calls
    `__post_init__`, so `__post_init__` runs once, the object's own class's.
    `repr_` and `eq_` are virtual there and go by the object's class: the name printed is the
    object's own class's (`type->name`), and `==` holds only between objects of one class, as
    CPython compares classes first. A frozen dataclass (a value struct) neither derives nor is
    derived from yet.
  - Hashing: a dataclass with `eq` and `frozen` (or `unsafe_hash=True`) and no `__hash__` of
    its own hashes the fields `__eq__` compares (or those with `hash=True`) as CPython's tuple
    of them would agree: it is a dict key and set element (`hash_key` beside the class calls
    `snakehead::hash_fields`), and `in` on such a set or dict works. Its fields must be ints, strs,
    bools, Enums or objects hashable themselves; a float field is rejected yet (CPython finds
    a nan only as the same object). An explicit `__hash__` with `unsafe_hash=True` is
    CPython's TypeError.
  - `replace(obj, **changes)` checks the keywords against the fields in `__init__` (a field
    with `init=False` is CPython's ValueError, as is a missing InitVar without a default) and
    makes a new object of the static type; the object must be a variable, of a class without
    subclasses. `astuple(obj)` gives a typed tuple of the fields (a nested dataclass a nested
    tuple); fields that `astuple` would copy deeply (lists, dicts, other objects) are
    rejected yet. `asdict(obj)` is supported only where every field has one type (int, float,
    bool, str, an Enum): its result is a `dict[str, T]`; a dataclass of fields of several
    types would need a dict of mixed values, which the subset has no type for, and is
    rejected with that reason. `fields()` reads the class's member table (Reflection).
- `__eq__` and `__hash__` of one's own: `def __eq__(self, other: object) -> bool` (mypy wants
  `object`; `==` only compares the class with itself, so `other` is of the class there,
  `isinstance(other, C)` is true and `NotImplemented` reads as False) and
  `def __hash__(self) -> int`. With `__hash__` objects are dict keys and set elements
  (`hash_key` and `key_equal` beside the class). Neither may raise.
- A frozen dataclass without a `__hash__` of its own is a dict key and a set element by its
  fields, as the `__hash__` `@dataclass(frozen=True)` makes: `hash_key`, `key_equal` (its
  `eq_`) and `check_key` (a nan field faults, as a nan key does) beside the class, written for
  the classes some key or element type reaches (`cls.hashed`).
- `__str__`, `__repr__` and `__format__` of one's own (`def __str__(self) -> str`,
  `def __format__(self, spec: str) -> str`), in frozen value dataclasses too: `print`, `str()`
  and `%s` call `__str__`, f-string `{x}` and `format(x)` call `__format__` (with the spec,
  `""` for none), `repr()`, `!r` and containers `__repr__`.
- **One virtual family** (the maintainer's option (a)): as in CPython, where `object.__str__`
  calls `__repr__` and `object.__format__` is `str(self)` for an empty spec, the three are
  virtual methods of the class that first defines one of them, whatever the declared type.
  `Decl.text_defaults` gives a class two defaults, kept as method records in no method list
  (`Hir.cls.dstr`, `dfmt`, like a dataclass's `dinit`): the default `__str__` on the class
  that first defines `__repr__` (or generates one) with no `__str__` above, and the default
  `__format__` on the topmost class that defines any of the three without `__format__`. A
  subclass's `__str__` or `__format__` overrides them (`Decl.overrides` makes them virtual),
  and `Hir.str_method` / `format_method` give what a call reaches: the class's own or
  inherited method, else the default. `print(x)`, `str(x)`, f-strings and `format()` call
  them (`Builtins.via_str`, `via_format`); their C++ (`str_() { return repr_(); }`,
  `format_(snakehead::str) { return str_(); }`) is written once something calls them
  (`dstr_used`, `dfmt_used`; a dataclass's `repr_` is then generated too). A default
  `__str__` counts as `repr()` for the evaluation order, a default `__format__` as its
  `__str__`; a virtual call as any override. A class deriving from a built-in (an exception,
  whose `__str__` is `BaseException`'s) or a host class, a frozen dataclass (a value struct,
  with no virtual methods), a NamedTuple and a TypedDict get no defaults; an Enum with
  members has no subclasses, so its own `__str__` and `__repr__` are all there is.
- A `T | None` of an object type prints as `None` or as the object's `__str__`, alone (`print`,
  `str()`, f-strings), and as its repr as a dataclass's field
  (`@dataclass class T: parent: "T | None" = None` shows `T(v=2, parent=T(v=1, parent=None))`)
  and in containers. A union holding objects prints them by `__str__` too. The runtime
  makes that text (`snakehead::str_text`, which `print`, `snakehead::format` and the generated
  `union_text_` call: the object's `str_()` where its class has one, else its repr), so no
  check for a user exception follows it: an `__str__` that may raise there (one of a subclass
  too) is rejected, and so is formatting such a value whose class (or a subclass) has a
  `__format__` of its own, which the runtime does not call (`Effects.runtime_text`, checked
  over the whole program).
- Tuples print as CPython prints them (`(1, 'a')`, `(7,)`), and so do frozen value dataclasses.

## Runtime type information

C++ RTTI is off (`-fno-rtti`, `/GR-`; SPEC.md 6). Snakehead's runtime type information is the
`snakehead::Descriptor` of an object's type (`runtime/include/snakehead/core.hpp`), behind the extension
pointer of the `snakehead::gc::Type` every heap object's header points to.

**Which types script code sees**:
a type is visible to
script code exactly when its `snakehead::gc::Type`'s extension pointer is set, to its descriptor. The
compiler sets it for every generated heap class, the runtime for its own types, and a host class
through `snakehead::heap_type<T>()`. An engine type keeps a plain `snakehead::gc::Type` with a null extension
until the Snakehead binding exposes it, by filling the pointer in with the descriptor it makes for
it; the core never reads the pointer. Debug builds check "extension pointer not null" in
`snakehead::descriptor_of`, which every RTTI read of an object goes through (`isinstance`, `type(x)`,
boxing into `Any`, a fault's message). The member table hangs off the descriptor.

**The descriptor.** An aggregate of `name` and `base`, then:

| field | what |
|---|---|
| `type` | its collector type (`&C::gc_type`); null for a type no heap object has (`int`, a value struct) |
| `module` | `__module__`: `"__main__"` for the program's first module, the module's Python name otherwise, `"builtins"` for the runtime's types, the stub's module for a host class |
| `id` | the type id: FNV-1a (64 bits) of `module.name`, `snakehead::type_id("shapes", "Circle")` (a `constexpr` function, so the descriptor stays a constant) |
| `kind` | a `snakehead::Kind`: `Class` for a heap class, `Value` for a value struct, `Enum` for an Enum (printed `<enum 'Color'>`), `Int`, `Str`, `List`... for the runtime's types; what `isinstance(x, list)` of an `Any` reads |
| `flags` | `snakehead::DescFlags`: `host` for a host class and one deriving from one; `closed` and `complete`, which reflection computes once the program reflects (Reflection; unset, the answer that is never wrong, otherwise) |
| `object_offset` | where the `snakehead::Object` part sits in the C++ object, `snakehead::object_offset_of<C>`: after the vtable pointer in a class with virtual functions, 0 otherwise |
| `depth` | the number of ancestors (0 for a root) |
| `display` | the ancestors, root first: `display[i]` is the one of depth `i`; `snakehead::ancestors<Shape, Square>` |
| `members` | reflection's member table once the program reflects (Reflection); null otherwise |

`name` stays what an uncaught exception prints (`inventory.StockError`; the first module's
classes unqualified, as CPython prints them); `__name__` is its part after the last dot. A
generated class's collector type and descriptor are written by the compiler, each pointing at the
other:

    const snakehead::GcType Cube::gc_type{sizeof(Cube), &snakehead::trace_object<Cube>, Square::gc_type.finalize,
        false, 0, &Cube::descriptor};
    const snakehead::Descriptor Cube::descriptor{"Cube", &Square::descriptor, &Cube::gc_type, "__main__",
        snakehead::type_id("__main__", "Cube"), snakehead::Kind::Class, 0, snakehead::object_offset_of<Cube>, 2,
        snakehead::ancestors<Shape, Square>};

A host class's by `snakehead::heap_type<T>()` (`snakehead::heap_type<T, &T::finalize>()` with a finalizer)
and `snakehead::describe<T, Ancestors...>("Name", "module")`: the ancestors given as
C++ types (a `static_assert` checks that `T` derives from each) give its base, depth and display
at compile time, so a host descriptor needs no initialisation order between translation units.
A descriptor written as an aggregate without them is a root (debug builds stop the program if it
names a base without a display).

**The subtype test.** `snakehead::is_subtype(d, c)` is `d == c || (c->depth < d->depth &&
d->display[c->depth] == c)`: two comparisons and a load, whatever the depth, across modules and
for host classes (which the base walk it replaces was not: it was linear in the depth). On a
chain of eight classes (`tools/rtti_bench.cpp`, clang 18 -O2, Windows), per test:

| | random pairs of depth 0-7 | one pair, depth 7 against depth 1 |
|---|---|---|
| the loop alone | 1.6 ns | 1.6 ns |
| the base walk | 12.0 ns | 2.9 ns |
| the display | 6.5 ns | 2.2 ns |

(A fixed pair lets the branch predictor learn the walk's loop; random pairs are its worst case.)

**Narrowing to a subclass.** `isinstance(x, C)` on a value of class type `B` (or `B | None`), `C`
a subclass of `B`, is `snakehead::is<C>(x)` (not None, and the descriptor test); `isinstance(x,
(C, D))` tests each; `type(x) is C` (`==`, `is not`, `!=`) compares descriptors,
`snakehead::type_of(x) == &C::descriptor`. They narrow `x` as mypy does (in an `if` and its `else`,
after `and`, `or` and `not`, after a body that leaves): a local reads as `static_cast<C*>(x)`, a
field is read again through `snakehead::narrowed_as<C, B>(x, where)`, which checks it once more (a
call since the test may have stored another object: a TypeError, `field 'item' of 'Holder':
expected Circle, got Shape`, as `snakehead::narrowed_member` for unions; a field that is None
by then and has an attribute read or stored is CPython's AttributeError, the attribute's name
passed as a third argument). A local a nested function assigns (`nonlocal`, a cell) is read the
same way as a field: `narrowed_as`, `not_none`, `narrowed_member` and `union_cast` with their
checks, since any call may have stored another value in it. `isinstance(x, (C, D))` narrows to the nearest class both derive from when that is
below `B`. This covers host classes and script subclasses of host classes (the host's class is a
`B` like any other). `isinstance(x, B)` of a `B` is true (of a `B | None`, `x is not None`);
`isinstance(x, D)` of an unrelated class is false (single inheritance), rejected when `x` is not
a plain read. No `dynamic_cast` anywhere.

**type(x).** `type(x)` is a type object, `type[B]` in the checker (`TType`), a `const
snakehead::Descriptor*` in C++: an object's descriptor (`snakehead::type_of`, `&snakehead::none_type` for
None); for another value one known when compiling (`&snakehead::int_type`, `&snakehead::list_type`,
`&snakehead::StrObject::descriptor`...), so the argument must then be a plain read (a name, a field,
a literal). It has `__name__`, `__qualname__` (the same: classes do not nest) and `__module__`
(`snakehead::type_attr_name`, `snakehead::type_attr_module`), prints as CPython prints it (`<class
'int'>`, `<class '__main__.Shape'>`, `<enum 'Color'>`: `snakehead::type_repr`) in `print`, `str()`,
`repr()` and f-strings, may be held in a local, and compares with `is`, `==` (the same: no
metaclasses) with a class, a built-in type name or another type object. `C.__name__`,
`C.__qualname__` and `C.__module__` of a class are constants.

**Value structs and Enums.** Their values carry no descriptor (decided here): they are never
behind a base-class type, so `isinstance` on them is answered by their static type, and adding a
header to every value would change their layout and cost. Their types have one (N10), a
constant the compiler generates, with a null `type`: a value struct's static member
(`const snakehead::Descriptor Point::descriptor{"Point", nullptr, nullptr, "__main__",
snakehead::type_id("__main__", "Point"), snakehead::Kind::Value};`, beside the struct), an Enum's a
constant next to it (`inline constexpr snakehead::Descriptor Color_type_{..., snakehead::Kind::Enum};`).
`type()` of one is its address (`&Point::descriptor`, `&Color_type_`), for its names, identity and
text.

**hasattr, getattr, setattr** with a constant name (a computed one is reflection's: SPEC.md 3.6,
Reflection).
Where the declared class has the attribute (a field or a method, its own or inherited) the call
is answered when compiling: `hasattr` is true (of a `B | None`, `x is not None`), `getattr(x,
"a")` is `x.a`, `setattr(x, "a", v)` (a statement) is `x.a = v`. Where only subclasses have it,
the compiler finds them among every class of the program (closed world: the program's modules
and its host stubs; a subclass deriving from another that has it is covered by that one):
`hasattr` is `isinstance(x, (S1, S2...))`, which narrows `x` as above; `getattr` (one such
subclass) reads `snakehead::attr_as<S, B>(x, "a")->a`, CPython's AttributeError (`'Shape' object has
no attribute 'r'`) as a fault when `x` is not one; `getattr(x, "a", default)` tests first;
`setattr` stores through it. The modules are checked one at a time, in import order, so the
subclasses are found among those checked so far and checked again once all are
(`Check.recheck_attributes`): a subclass with the attribute in a later module (one importing
this one) is an error that says to test `isinstance` instead. `x` and a default must be plain
reads. A ClassVar counts as an attribute.

**Structural types and dataclasses** ("Structural types", "Dataclasses"). A NamedTuple and a
dataclass are classes like any other: a heap one has its descriptor and narrows, a value one is
a value struct. A dataclass hierarchy's generated `__eq__` compares the two objects' descriptor
pointers first (CPython compares classes), and its `__repr__` names the object's own class by
`snakehead::type_short_name` (its `__qualname__`, without the module an imported class's descriptor
name carries). A TypedDict is a dict at run time: `type()` of one is `&snakehead::dict_type`;
`isinstance` of one or with one, and `hasattr`/`getattr`/`setattr` of one (its keys are no
attributes), are errors. A Protocol value is stored behind its erased wrapper (`P_of<T>`),
whose descriptor is the wrapper's, not the object's: `type()` and `isinstance` of a Protocol
value are errors until the wrapper forwards the object's descriptor, and `hasattr`/`getattr`/
`setattr` answer only the Protocol's own members.

**Type ids.** Stable across builds and processes (they depend only on the name). Once every
module is checked, the compiler hashes the program's classes, host classes and the runtime's
types and rejects two different names with one id (`Check.check_type_ids`). The instances of a
generic class share their generic's id and name (they are one Python class); their descriptors'
addresses tell them apart.

**For the other features** (their sessions call these):

- *`Any`.* A box holding an object can narrow it with the same
  test: `snakehead::is_subtype(snakehead::descriptor_of(o), &C::descriptor)` or `snakehead::is<C>(o)`, then `static_cast`; a
  box tag for a value of another type can be the runtime descriptor of its type (`&snakehead::int_type`,
  `&snakehead::float_type`, `&P::descriptor`...), so one comparison of descriptor pointers
  (or of `id`s, where a stable number is wanted, as in a serialised box) answers `isinstance` for
  every type. The checker side: `InstanceOf (x, c)` is the HIR test, `Narrow.narrowings` its
  narrowing.
- *`match`.* A class pattern `case C(...)` on a class-typed
  subject is `InstanceOf (subject, C)` and binds the narrowed subject as above.
- *Runtime-checkable Protocols.* The compiler sees every class (and host class), so for each
  `@runtime_checkable` protocol an `isinstance` tests it can compute the conforming types and
  emit their ids, sorted, as a `snakehead::ProtocolTable`; the test is `snakehead::conforms(x, table)`
  (a binary search of `x`'s type id). A table on the protocol's side, rather than a bit on each
  descriptor, because host descriptors are written by the host, not generated. A mod's classes
  (SPEC.md 9.1), loaded later, are in no table: the VM must add them or refuse the test.
- *Reflection* (Reflection, SPEC.md 3.6). `members` is where a class's member table attaches
  (names, kinds, fields with types, offsets and tags), one constant table per class, its address in
  the descriptor; nothing fills or reads it before step 1b.

**Not yet:** `isinstance` with a generic class; `isinstance` of a union with a subclass of a
member; `type()` of a union, a function or a generator; `type[C]` in annotations (a type object
as a parameter or a field); `__qualname__` of nested classes (none are supported); `getattr` and
`setattr` of an attribute several unrelated subclasses have; `hasattr` and `getattr` on values
that are not objects.

## Reflection

Decided (revision 2, decisions
N1–N10); the rules, the decisions and the steps are in SPEC.md 3.6, the design. **Steps
1a and 1b are implemented**: descriptors for every script-visible type, and fields by name
(`tests/cases/reflect_fields.py`, `tests/expect/reflect`, `tests/hosts/reflect_gc`). Properties,
methods, construction by name and build options are later steps; constant names are answered
when compiling, as "Runtime type information" describes.

**Where it hangs.** Every heap object's header points to its `snakehead::gc::Type` (the collector's
`gc_type`), whose `extension` pointer points to the type's `snakehead::Descriptor`. The
descriptor is a plain struct reached through that pointer; it does not derive from
`snakehead::gc::Type`, and the collector never reads it. `snakehead::descriptor_of(o)` reads
`o->type->extension`, and debug builds stop the program when it is null (a type script code
cannot see) or names another collector type. Every reflective read of an object goes through it.
Values of the types no heap object has (`int`, a value struct, an Enum) have descriptors with a
null `type`.

**The member tables** (`compiler/lib/lower/reflect_tables.ml`, `runtime/include/snakehead/reflect.hpp`). Once a
program reflects at all (a computed name, a `snakehead.reflect` call, `dataclasses.fields()` or
`vars()` anywhere: R2 = b), every class that is not generic gets a constant `snakehead::TypeTable`,
emitted after its struct and before its descriptor, whose `members` points to it; a program that
does not reflect is generated as before. A table lists its own class's members in declaration
order (fields, a dataclass's InitVars, ClassVars, methods; dunder names are left out, since
every operation faults on one), with their indexes sorted by name for a binary search; lookup
walks the bases. A field has its type (`snakehead::FieldType`: kind, width, `T | None`, class or
Enum, and whether step 1 reads it), its offset from the object's `snakehead::Object` part
(`offsetof (field) - snakehead::object_offset_of<Owner>`, which holds in every subclass: the
GCC/clang warning on `offsetof` of a non-standard-layout class is silenced around the tables),
its flags (`annotated` for a dataclass field, `init`, `repr`, `compare`, `hash`, `kw_only`,
`frozen`, `maybe_unset`), its tags and its metadata. Names, str tags and metadata keys are offsets
into the module's string pool, `reflect_pool_` (N6); a value struct among the tags is a constant
of its own beside the table. A private `__x` is listed as CPython stores it, `_C__x`. The table
also holds the order of `fields()` (the nearest dataclass's fields) and of `vars()`, as (depth,
index) pairs into the classes of the object's display.

**The flags** (3.4, 4.4):

- `closed`: a generated class or dataclass whose bases are all closed; not an exception class, a
  NamedTuple, a generic class or a script class deriving from a host class (CPython gives those
  attributes no table lists). Only a closed class answers "absent".
- `maybe_unset` and `complete`: the checker already makes `__init__` assign every new field at
  its top level before `self` is used (`Decl.init_shape`). So a field may be unset where
  reflection reads it only when it is assigned after `super().__init__()` and the base's
  construction lets `self` be seen (a method called on it, `self` passed on, a dataclass's
  `__post_init__`), or after a `return` in `__init__` (`Unset.classes`; such a field's direct
  reads are checked too, see Classes). Such a field is `maybe_unset`, and its member carries
  its bit in `fields_set_` (`set_offset`, `set_bit`: past 64 fields, the word that holds it),
  which `setattr` sets; a class without one, nor one above it, is `complete`. A dataclass's
  field is unset where a subclass's `__init__` skipped the dataclass's (decision 3), or
  for a field outside `__init__` with a constant default, which CPython's `__init__` does not
  assign; where some class gives such a field a class default, its member carries
  `default_words` too, and a read finds it where the object's own class gives one (Classes; a
  field with `init=False` and no default is rejected).
- The `vars()` order is the order `__init__` first assigns the fields, a base's at its
  `super().__init__()`, a dataclass's in its fields' order: CPython's `__dict__` order, for an
  object of a `complete` class. An object that is not complete
  lists the fields set on it, from their bits, in the order they were first assigned on that
  object, which it records (`Unset.order_root`, `snakehead::FieldOrder`): in a program that
  reflects, the topmost class of its chain that has set bits (the order root) holds
  `fields_order_`, a counter and a 16-bit stamp for each field of the layout (its size the
  largest layout among the root and the classes below it), and the first write of a field
  stamps it with the next count; a later write leaves the stamp. A field's index there is its
  place in the layout counted from the topmost class (`Unset.layout_index`, the member's
  `order`; the table's `order_offset` says where the record is). The writes that stamp: every
  write of a field with a bit (`snakehead::set_field`, a Protocol's `snakehead::proto_set`, a reflective
  `setattr`); a write of `self`'s field in an `__init__` of a class at or below the root
  (`snakehead::stamp_field`: a subclass may assign a base's field before `super().__init__()`);
  a dataclass's generated `__init__`, in its fields' order (not a field outside `__init__` with
  a constant default, which it does not assign: Classes); and the fields of the classes above
  the root, at once in their construction's order (`Unset.above_root_order`), where the root's
  `__init__` calls `super().__init__()`: those classes have no bits, so all their fields are
  assigned before anything can see the object. `vars()` lists the set fields by their stamps,
  then any set field without one in the order above; it allocates nothing (a fault's jump runs
  no destructor). The record's stamps are 16-bit, so a layout has at most 65534 fields (a
  larger one is rejected; no class table could list it anyway). Classes without bits and
  programs that do not reflect keep no record. A class whose construction may skip a base's
  `__init__` (item 6) counts its `super().__init__()` and its writes of a base's fields
  under an `if`, a loop and the like in the order above, where they first come, and a field no
  path sets comes last; the record overrides that order for its objects.

**What a computed name gives** (`getattr(o, name)`, `getattr(o, name, default)`, `hasattr`,
`setattr`): `o` must be an object of a class (not None, not a value struct, not a str or a number,
not an `Any` that is not narrowed: rejected), looked up through its dynamic descriptor. The
answers are SPEC.md 4.3's table, rows 14 to 23 (V2): a set field gives its value boxed as
`Any`; a ClassVar its value; an InitVar its class default where that is a literal int, float,
bool or str, or None (the table's member points to it as a `Tag`; `MemberFlags::has_default`
says there is one at all), else CPython's AttributeError (row 19); a method `True` for
`hasattr`; an absent name of a closed class `False`, the default, or CPython's AttributeError
(`'P' object has no attribute 'z'`). Every other answer the table cannot prove raises an
ordinary, catchable exception. `hasattr` and a three-argument `getattr` never raise
`AttributeError`, and a two-argument `getattr` raises it only where CPython does (review):
for a name a class that is not closed may have (row 14) and for a dunder name (row 15), where
CPython would answer, they raise `TypeError: cannot answer for 'n': 'C' is not a closed class
(SPEC.md 4.3)` (or `... a dunder name is not looked up by name ...`); `__dict__` of a closed
class is answered from its table (absent for a `slots=True` dataclass). `setattr` of such a
name is CPython's `AttributeError` text. The steps of 3.6 not built yet are the fatal error "a value the subset cannot represent"
(`Fatal::value`, rows 17 and 18): `getattr` of a method (the bound method, step 3), a property by
name, and a field kind step 1 does not read or write (a typed container, a union, a value
struct, an Enum in an `Any`, an InitVar whose default is not a literal). A `maybe_unset` field
answers from the object's own bit in `fields_set_` (item 6): not set, `hasattr` is False
and `getattr` CPython's AttributeError (or the default). `setattr` is a strict store (R4)
through the field's own store (the write barrier); every class is answered as CPython answers
for a `slots=True` dataclass (row 20): a name that is no field is `AttributeError: 'C' object
has no attribute 'n' and no __dict__ for setting new attributes`, a ClassVar, a method or an
InitVar with a class default `AttributeError: 'C' object attribute 'n' is read-only`. A frozen
dataclass (the object's own class: `TypeTable::frozen`) refuses every name, and a field of one
above it is refused, with CPython's `dataclasses.FrozenInstanceError: cannot assign to field
'n'` (an AttributeError; `from dataclasses import FrozenInstanceError` names it), before the
value is looked at. A value of another type than the field's is `TypeError: field 'n' of 'C'
takes T, not U` (a bool is not an int, an int not a float), a float an `f32` field would round
`TypeError: field 'n' of 'C' takes f32, not float: storing would round it`, and a finite float
beyond float32's range `OverflowError: 1e+300 does not fit in f32` (row 21).

**`snakehead.reflect`** (`cpython-compat/snakehead/reflect.py` under CPython, `Reflect_types` and the runtime
compiled): `fields(x)` of a class or an object lists `reflect.FieldInfo`s (`name`, `kind`, a
`reflect.Kind`, `optional`, `metadata`; `cls` is a type value, step 2); `get(o, name, T)`,
`get_optional(o, name, T)` read an annotated field as `T` (int, float, bool, str, a class, an
Enum, a fixed-width type: a `type[T]` form; an int field read as a float converts); `set(o,
name, v)` converts (an int into a float field, a float into `f32` by rounding, a range check
for fixed-width ints); `tag(f, T)` and `tags(f, T)` give the field's
`Annotated[...]` extras of type `T` exactly. Under CPython each checks what compiled code checks
and raises the exception compiled code raises (P3), with the same text for row 21 (`takes T, not
U`) and for a frozen dataclass: `tests/expect` files marked `# expect-cpython:` check that CPython
stops with it at the same line, and `tests/cases/reflect_errors.py` catches them on both sides.
Where compiled code stops with the fatal error for a raw `getattr` (a field kind not read by
name yet), `reflect.get` and `reflect.set` raise TypeError, as they do under CPython.

**`dataclasses.fields()`** of a dataclass or an object of one gives a tuple of `Field`s with
`name`, `init`, `repr`, `compare`, `hash` (None unless given), `kw_only` and `metadata`. A class
that is no dataclass, with none above or below it, is CPython's TypeError, rejected.
`field(metadata={...})` takes a dict literal of str keys and literal values (an Enum member or a
value struct would be boxed as `Any`: step 2). An `Annotated[T, ...]` field is a `T`; its extras
are constants (N5): literals, Enum members, frozen value dataclasses whose arguments have their
fields' types exactly (CPython keeps `Range(0, 1)`'s ints, compiled code would hold floats).

**`vars(o)`** only as what a `for` loop iterates at once (`for k, v in vars(o).items()`, `.keys()`,
`.values()`, or `vars(o)` itself), whose body changes no field (no field assignment, no write by
name, no call of script code): CPython iterates the live `__dict__`, compiled code a new
`dict[str, Any]` made when the loop starts (R6). Of an object that is not complete (a late
field, or a construction that may skip a base's `__init__`) it lists the fields set, in the
order they were first set (above). For a class that is not closed, or a slots dataclass known
only at run time, it raises CPython's `TypeError: vars() argument must have __dict__ attribute`
(row 22); a field step 1 does not read is the fatal error (row 18); `vars()` of a `slots=True`
dataclass is rejected.

**Accessors and errors** (4.6, P6). The runtime's status functions (`runtime/src/reflect.cpp`)
look names up and read and write fields without raising; the force-inlined wrappers
(`snakehead::reflect::getattr` ...) raise on a bad status in the generated function (or stop with
the fatal error), so the report names the Python line of the reflective call (`# expect-line:`
in `tests/expect/reflect`).

**Effects and escape** (4.5). Every reflective call is a `Reflect` builtin: it counts as
allocating, so `@noalloc` code that reaches one fails the build naming it; it may raise
AttributeError and TypeError, and `getattr`, `setattr` and snakehead.reflect's `get` and `set`
OverflowError too; every object it takes escapes, the receiver too (B2: steps 2 and 3 run code on
it), and so does a value `setattr` stores (`tests/escapes/reflect.py`, run under
AddressSanitizer). A reflective write ends the narrowing of fields as a call does: a narrowed
field is read again where it is used (`tests/expect/reflect/narrowing_ended.py`), and a
`range()` loop whose body writes by name keeps its index checks.

**Kinds.** A field's kind is its type's (`Kind.INT`, `Kind.CLASS` ...); a Literal's is its
values' type's; `T | None` is `T`'s with `optional`; a union of several types is `Kind.ANY`.
The support package
classifies annotations the same way.

**What each step adds** (SPEC.md 3.6):

- **1a (done).** To the descriptor: `kind` (a `snakehead::Kind`: `None`, `Bool`, `Int`, `Float`, `Str`,
  `Fixed`, `Enum`, `Class`, `Value`, `List`, `Dict`, `Set`, `Tuple`, `Type`, `Function`, `Any`),
  `flags` (`closed`, `host`, `complete`) and `object_offset`, where the `snakehead::Object` part sits
  in the C++ object. A constant descriptor per value struct and Enum replaces
  `snakehead::value_type<P>`. A box's tag is the boxed value's own descriptor, so `isinstance(v, list)`
  on an `Any` reads `kind`. `snakehead stubgen` writes host classes' descriptors (`descriptors=True`,
  "The host API and the project file"). Debug builds stop where script code reads the type of an
  object whose collector type has no extension pointer (`tests/expect/unseen`).
- **1b (done).** The member tables, `closed`, `complete` and `maybe_unset`, computed names on
  fields, `snakehead.reflect`, `dataclasses.fields()`, `Annotated` constants and `vars()`, as above.
  Not yet: an Enum's table (its members' names and values; step 2 with type values), value
  structs read by name.
- **1c and later.** The CPython side for engine classes, properties, methods, construction, build
  options, the engine binding and Reef, in SPEC.md 3.6's order.

## Fixed-width types

`from snakehead import i8, i16, i32, i64, u8, u16, u32, u64, f32, f64` (SPEC.md 3.3). In CPython
they derive from `int` and `float` (`cpython-compat/snakehead`), so the program runs unchanged and mypy
checks it. A value of one is stored in its width:

- fields (of classes and dataclasses, frozen value ones too), list elements, locals,
  parameters and results, constants, and host API parameters and results (`counter.scale`);
- **the integer types wrap**: `+ - * // % & | ^`, unary `- + ~` and
  `<< >>` of one keep its type and wrap modulo its width, with nothing to check
  (`Check.fixed_binop`, lowered to `snakehead::fixed_add<T>` and the rest in `core.hpp`). The
  other operand is the same type or an int, on either side; a shift takes the type of its left
  operand and an int count (`int << u8` is an int). `/`, `**` and a float operand give what the
  int they read as gives. Two widths do not mix (rejected: convert one). `x += 1` on an `i32`
  target keeps the `i32`;
- storing an `int` is explicit, as mypy requires: `i32(x)` keeps `x` modulo the width, the same
  as `wrap_i32(x)` (`WrapFixed`; a constant is wrapped by the compiler). A literal above
  2**63 - 1, up to 2**64 - 1, is accepted as the argument of `u64(...)` (bitboard masks:
  `u64(0xFF00000000000000)`); `u64(1 << 63)` and `u64(2**63)` compute an int first, which has
  64 bits, so they are written as the literal;
- a tuple literal (`(u8(255), u8(1))` is a `tuple[u8, u8]`, so its items and an unpacking of
  it keep the type), a conditional expression whose branches are of one fixed type, and
  `max()`/`min()` of arguments of one fixed type keep it, as CPython keeps the object. A
  fixed-width branch or argument beside an int (or another width) is rejected: convert one;
- a `u64` holds 0 to 2**64 - 1. Comparisons of one (with an int, a u64 or a float, exactly:
  `snakehead::cmp_lt` and the rest), its truth (a condition and `bool()`), `print`, `str()`, `repr()`, f-strings and format
  specs (`snakehead::format_u64`), `float()` and a float operand (one rounding of the u64), `/`
  (`snakehead::truediv_u64` and the two mixed forms: the exact quotient rounded once) and
  `hash()` (`snakehead::hash_u64`) take the whole range. `%d`, `%x` and `%o` read a
  fixed-width item of a tuple as an int (`"%d %x" % (u8(250), u8(3))`);
- a fixed-width integer where an `int` is expected (a parameter, a return, a typed variable or
  field, an element or key stored) is rejected with "write int(x)": CPython would keep the
  object there, and its arithmetic would wrap where compiled code's would not. Where it is only
  compared or taken as an index (`n in xs`, `xs.pop(n)`, `xs.insert(n, v)`, `xs.remove(n)`,
  `d[n]`, `d.get(n, v)`, `s.discard(n)`, `s.zfill(n)`: `Check.expect_read`) nothing keeps it,
  and CPython's `==` and `__index__` give an int's result, so it is accepted. A `u64` is
  compared there by its value (`snakehead::contains_u64`, `getitem_u64`, `get_u64`,
  `pop_u64`, `count_u64`, `index_u64`, `remove_u64`, `discard_u64`): above 2**63 - 1 no int
  of a list, set or dict equals it, so `m in xs` is False, `d.get(m, v)` is v and `d[m]` a
  KeyError, as in CPython. `d[m]` stays an `Index` in the HIR, so `d[m] op= v` and `del d[m]`
  take a u64 key too (`Lexpr.u64_key` lowers it to `getitem_u64`, `del` to `delitem_u64`);
  `d[m] = v` stores the key and asks for `int(m)`. Taken as an index (`xs.pop(m)`, `xs.insert(m, v)`, `xs[m]`,
  `s.zfill(m)`), one above 2**63 - 1 is an OverflowError fault, where CPython raises
  IndexError or OverflowError;
- `int(x)` gives a plain int; of a `u64` above 2**63 - 1, which no 64-bit int holds, it is an
  OverflowError fault (`snakehead::widen_u64`), where CPython gives the big int (documented;
  `tests/expect/fixed`). So are what read a u64 as an int and give an int: `round()`, `abs()`,
  `divmod()`, `**` and `pow(m, e, mod)` of one above 2**63 - 1 (until `int` has arbitrary
  precision). `round(x)` of a fixed-width integer is a plain int, as CPython's
  `int.__round__` gives, so it no longer wraps. `abs(i64(-2**63))` and `divmod(i64(-2**63),
  -1)` wrap as `abs(-2**63)` of an int does (`-2**63`; SPEC.md 8.1 item 20);
- `f32(x)` rounds to the nearest float (OverflowError for a finite value beyond its range), and
  arithmetic on an `f32` gives a plain `float`, so `x += 1.0` on an `f32` target is rejected;
- a local, field or constant first assigned `i32(...)` is an `i32`, and so is a list, set, dict
  or tuple literal of them, as mypy infers;
- dict keys and set elements of a fixed-width type are stored in the width; printed in
  containers too;
- `reflect.set` of a fixed-width integer field keeps the int modulo the width, on both sides;
- a module constant `f32(...)` of a constant float expression (`f32(1.0 / 3.0)`) is folded by
  the compiler, as double arithmetic gives it, then rounded; one of another value (`f32(math.pi
  / 2)`) would need a check when it is made, and is rejected.

An `i32` is a `std::int32_t`, an `f32` a `float`. `f32(x)` checks where it is, through
`fixed_overflow_`, which is not inlined and takes the Python line as an unused argument: the
fault is reported by its return address, and without the line the C++ compiler merges the
fault calls of two lines into one (the enum lookup's `enum_missing_` does the same).

That alone does not stop clang: its tail merging still shares the final `snakehead::fault` call
of several lines in one function (fault calls are cold and `[[noreturn]]`), and with it the
return address, so the fault was reported at another line, or at none when the shared call
lay in inlined runtime code. A build with debug information therefore passes
`-mllvm -enable-tail-merge=false` to clang and em++ (a build with `--no-debug` keeps the
merging; it reports no lines). `tests/corpus_test.py` checks the line: the innermost
traceback frame in the program's file must be CPython's (on wasm through `snakehead run`, which
turns the wasm offset into the line).

An uncaught user exception is reported the same way, at the line where it was first raised
(CPython's innermost frame): `snakehead::raise` is not inlined and keeps its return address in the
exception the first time, so a bare `raise` or a finally raising it again keeps that line.

A fault in a cleanup (`finally`, `__exit__`) on the way out of another fault replaces it, and
the report shows the first as its context, as CPython does: the first traceback, then "During
handling of the above exception, another exception occurred:", then the second (decided
`tests/cases/cleanups.py`).

## Differences from CPython (documented)

- An int where a float is expected is converted to a float (SPEC.md 8.1 item 14), with a
  `cpython-diff` warning at the site (Warnings): `x: float = 2; print(x)` prints `2.0` where
  CPython prints `2`; an int above 2**53 loses its low digits, which CPython keeps.

- A generator suspended inside `try`/`finally` or `with` and then dropped unfinished runs that
  `finally` (or `__exit__`) later than CPython: without reference counting, Snakehead closes it
  when the collector reclaims it (under a host) or at a stand-alone program's end, where CPython
  closes it as its last reference goes (SPEC.md 5.2 A8, 8.1 item 1). **A generator a named
  variable still holds when its function returns** (`g = gen()`, then `break` out of `for x in
  g`) is not closed at that return: its `finally` runs after the collection that finds it
  or at the program's end, and CPython's `Exception ignored in: <generator ...>` report for an
  exception it raises appears at that later point. It is never closed only when the program ends
  first and its end closes nothing (under a host that returns before a collection finds it and
  does not call `snakehead::close_suspended_generators()`; a stand-alone program's fatal error or
  its end's close limit: SPEC.md 8.1 item 1). A `for` loop
  whose only iterator is the generated object (`for x in gen()`) still calls `close()` at once,
  as CPython does (5.2 A8; `tests/cases/generator_scope_exit.py` pins both sides).
- A conversion to int past 64 bits (`int(1e300)`, until C9), which stays a fault no except clause
  catches, runs a generator's `finally` to its end without suspending at a `yield` in it; every exception,
  an operation's error included, suspends there as in CPython (C3).
- The report of an exception ignored while a loop closes a generator (CPython's
  "Exception ignored while closing generator") gives no address, and for a generator that
  ignored GeneratorExit no line (`tests/expect/generators/ignored_generator_exit.py`).
- A yield's value is the send type `S` (as mypy and ty): resumed with
  None where `S` cannot hold it (`next()`, a for loop, `send(None)`), it raises TypeError where
  the generator resumes ("a yield whose value is a int (the generator's send type) was resumed
  with None, ..."), where CPython goes on with the None and fails at the first operation that
  does not support it (SPEC.md 8.1 item 17; `tests/cases/generator_send_type.py`).
- Reflection (section 6; Reflection): where the member table cannot prove CPython's
  answer, a computed name faults (a class that is not closed, a field that may not be set yet, a
  method's bound method, an InitVar's class default, a dunder name, `setattr` of an unknown name
  or of a value of another type); `vars()` is a new dict, not the live `__dict__`, iterated at
  once; `Annotated` extras and metadata are constants. Each is a fault or a rejection, in
  `tests/expect/reflect` and `tests/rejects/reflect_*`.
- A loop's exit does not narrow: after `while isinstance(v, int): ...`, mypy takes `v` as a str
  and Snakehead still as the union (`tests/rejects/narrowing_after_while.py`). Test it again after
  the loop. (The negation of the whole condition, with `break` leaving the loop where it holds,
  is left out.)

## Warnings

**CPython's SyntaxWarnings are errors** (SPEC.md 7.1, docs/design/pedantic.md
2.0), always, with CPython 3.14's message and " (a SyntaxWarning in CPython)" after it. The
lexer (`compiler/lib/syntax/lexer.ml`) rejects an invalid escape sequence in a str, bytes or f-string
literal (`"\d"`, `b"A"`, `f"\{n}"`), an octal escape above `\377`, and a number followed
at once by a letter, a digit or `_` (`1if x else 2`, `0x1for x in xs`: "invalid decimal
literal", hexadecimal, octal, binary or imaginary; CPython warns before a keyword and rejects
the rest). `compiler/lib/syntax/cpython_warnings.ml`, run on each module's tree as it is loaded
(`Front`), before the checker, rejects what CPython's code generator warns of: `is` / `is not`
with a constant other than None, True, False and `...`, or a tuple of constants; an assert of a
non-empty tuple; a call of a literal; a literal subscripted that cannot be (None, `...`, a
number, a set, a generator expression, a lambda); a str, bytes, tuple or list literal indexed by
a literal that is not an int or a slice. `return`, `break` and `continue` leaving a `finally`
(PEP 765) are the checker's errors, as before. `tests/rejects/syntaxwarning_*.py` and the
finally rejects carry a line `# cpython: SyntaxWarning`, and `tests/rejects_test.py` checks, under
CPython 3.14 or later, that CPython warns of each.

Where the compiler compiles code whose behaviour differs from CPython (SPEC.md 8.1), it says so
when the program is checked or built, on stderr (`Syntax.Diag.warn`), after the last run of
the checker (inference runs it several times; each run starts the list again):

```
prog.py:4:16: warning: differs from CPython: an int where a float is expected is converted to a float, which prints as one (2.0 where CPython keeps the int and prints 2) [cpython-diff]
  hint: write 2.0 (a float literal)
```

- Three tags: `cpython-diff`, where the behaviour certainly differs, and `cpython-may-diff`
  ("may differ from CPython"), where it depends on the run; and `always-raises` ("always
  raises"), for code that raises whenever it runs, as it does in CPython:
  a read the order of initialisation of an import cycle shows always fails (D1, Modules
  above).
- `# snakehead: ignore[cpython-diff]` (or another tag, or several separated by commas) on
  the line silences the warnings of those tags there.
- `--no-cpython-diff-warnings` / `--cpython-diff-warnings=off|warn|error` for `check`, `cpp`,
  `build` and `run`, and the same for `cpython-may-diff` and `always-raises`; `error` prints
  them as errors and stops.
- A cause that does not depend on the site (`warn ~once`) is printed once per build, at its first
  site, with "(and N more sites)"; the others once per site.
- A probe whose code is not compiled gives none (`Diag.quietly`).
- `cpython-diff` (certain): an int converted where a float is expected (the argument,
  variable, field, return value, element of a list, dict or tuple literal, or a `float | ...`
  union), by the checker (`Types.int_as_float`); a constant int expression whose wrapped value
  is not CPython's, at its outermost operation (`Types.warn_wrapped`, from `Builtins.int_binop`
  and unary minus: SPEC.md 8.1 item 20).
- `cpython-may-diff`, by the checker: an `errors` of a codec given when the program runs
  (`Bytes_check.codec_choice`; the handlers "strict", "ignore", "replace" and
  "backslashreplace" are applied). By `Passes.cpython_diffs`
  after the analyses: a function or method on a
  cycle of script-to-script calls (`Effects.is_script_recursive_*`: the call graph's cycles
  without those through a host function that re-enters script code, which the depth counting
  of `Effects.is_recursive_*` does count: a cycle through the host is a real cycle left
  unreported, an accepted false negative); a generator that yields inside
  `try`/`finally` or `with`. A method warns once, as `Class.method`: a generator method's
  function (`Class_method`) and an Enum method's take the method's name, and a function at the
  place of one already warned is not warned again. The modules of `stdlib/` are not checked
  (SPEC.md 4.3 lists their differences). Then `hash()` of a str (once per build); `math.sin`/`math.cos` (once
  per module); `float ** float` whose base may be negative and exponent fractional; `hash()` of
  a float that is not a constant; `==`, ordering and `in` on lists and tuples of floats.
  SPEC.md 8.1 says, item by item, what is warned about and what is not visible.
- `tests/warnings_test.py` checks what `tests/warnings/*.py` print (`*.expected`) and the
  options. The inference's warning of a function never called is printed as before (not one of
  these tags).

## Generators

A generator is a heap object whose `next(out)` is a switch over its states (SPEC.md 7.4),
`final`, deriving from the runtime's `snakehead::Generator<Y, S, R>` (its element, send and return
types: `-> Iterator[int]` is `Generator<snakehead::Int, snakehead::NoneType, snakehead::NoneType>`). The
base holds `state` (0 before it starts, -1 when finished, `snakehead::running_state` while it
runs), `sent` (an `S | None`), `returned` and `exc_`, the exception it handles across its
suspensions; `Iterator[Y]` values are `snakehead::Iterator<Y>*`, its base, and `Generator[Y, S,
R]` values `snakehead::Generator<Y, S, R>*`. `snk_h_next(out)` counts the depth, then
`snakehead::resuming` (its `exc_` becomes the one being handled), runs the machine
`snk_h_step(out)` (whose first case raises ValueError, "generator already executing", for a
generator resumed while it runs), and `snakehead::suspending(this, ...)` puts the caller's
handled exception back. `next()`, the virtual one, also makes it the thread's running generator
(`Context::running`, by a link in its frame) around `snk_h_next`; a loop over a generator call
calls `snk_h_next` itself (nothing else holds that generator, so nothing resumes it while it
runs or after an error left it), and it is always inlined (`SNK_ALWAYS_INLINE`, clang). The
machine leaving with an exception (`state = -1; return snakehead::raised_out(this);`) turns a
StopIteration into `RuntimeError("generator raised StopIteration")` (PEP 479; "coroutine
raised" for a coroutine), with it as cause and context. An operation's error that the runtime
still raises by a jump finishes every generator it leaves: each running one is linked to the
one running when it was resumed, and a jump to a recovery record marks those above the
record's finished (`finish_running` in `errors.cpp`); a generator a loop resumed directly is
left running, which no one can see, and `close_generator` skips it.

- **Values.** Calling a generator makes it (`g = count(3)`; making one runs nothing and raises
  nothing). `next(g)` (StopIteration, a user exception, when it has finished), `next(g,
  default)`, `g.send(v)`, `g.throw(e)` and `g.close()` (the last three need a `Generator[Y, S,
  R]` annotation, as mypy does) are the runtime's `next_or_stop`, `next_or`, `send`,
  `throw_into` and `close_by_hand`. Each yield checks for a pending exception when it resumes:
  that is how throw() and close() reach it. `for x in g` over a value leaves it open; a loop
  over a call closes the generator when it ends, as CPython drops it. Their errors are
  CPython's exceptions (C3): `send()` of a value that is not None to a generator that has
  not started raises TypeError; each of the four, on a running generator, ValueError; a
  `close()` answered by a yield RuntimeError("generator ignored GeneratorExit"), the generator
  left suspended at that yield (a later `next()` resumes it), as in CPython. A generator that
  closes and is dropped while suspended is closed after the collection that finds it, or at a
  stand-alone program's end (its `close_dropped()` override, "The collector").
- **`x = yield v`** takes what `send()` passed (`sent`, then set to None, so a later `next()`
  sends None): `x` is an `S` (SPEC.md 7.4, as mypy and ty), taken by
  `snakehead::take_sent<holds_none>(x, sent, "S")`: where `x`'s type cannot hold None
  (`Hir.holds_none`) and the slot (`sent_slot_t<S>`, an `S | None`) is None, it raises
  TypeError and the machine leaves with it (Effects puts TypeError in the raise set). In an
  `Iterator[Y]` the value is None, and a local that holds only None is rejected. A bare `yield`
  in a generator of None.
- **A suspension inside a larger expression** (`total += yield n`, `f(self.a, await g())`,
  `if (yield 1) > 5:`) is rewritten right after parsing (`compiler/lib/syntax/suspend.ml`) into a
  statement before it, `sent_1 = yield n` (`returned_k` for yield from, `awaited_k` for
  await), which the expression then reads. What Python evaluates before the suspension goes
  into a local first (`operand_k`), unless reading it later gives the same (a constant, a
  name, a lambda, a literal of those): a field may change while the generator is suspended.
  An augmented assignment to a field or an item reads it first (`current_k = self.n`),
  updates the local (in place, as `+=` on a list does) and stores it back; a while condition
  becomes `while True:` with its statements and a `break`; `with a, b:` with a suspension in
  `b` is `with a: with b:`. A suspension evaluated only sometimes is rejected.
- **`return v`** in a `Generator[Y, S, R]` keeps `v` in `returned`. **`yield from g`** (and `x =
  yield from g`) keeps `g` in a field and resumes it through `snakehead::delegate` at one state:
  its values are handed on, what the outer generator is sent goes on to it, a thrown exception
  is raised where it is suspended, and closing the outer one closes it first and then raises
  GeneratorExit in the outer one, as CPython does. Its return value is the statement's. A
  generator of a subclass, or of members of the outer one's union, has its values converted
  as they are handed on (`snakehead::as_element`), and so does what the outer one is sent, for an
  inner one sent a base class or a union holding it (not one that may be sent None: a
  `next()` of the outer one sends it the outer type's nothing, where CPython sends None).
- **`next(g, d)` with a default of another type** gives the union of the two, as mypy does:
  `next(g, None)` of a generator of ints is an `int | None` (the runtime's `next_or` returns
  the default's type, the union).
- **What a resumed generator may raise.** A generator call's own raises are known; one known
  only by its type may raise what any generator of the program raises (their union, a fixed
  point of the effects pass) and ValueError (it may be running), plus StopIteration for
  next(), send() and throw(), and what throw() is given. A StopIteration a generator's body may
  let out is a RuntimeError in its raise set (PEP 479, at run time, above); where the body shows
  the escape, a `next()` or `send()` of its own outside every `try` whose clauses catch
  StopIteration (and every `with` whose `__exit__` may suppress), it is a compile error at that
  call (`tests/rejects/stop_iteration_leaks.py`).
- **Generator methods** (and async methods): the method `items(self, ...)` becomes a method
  that makes the generator function `Class_items(self, ...)`, emitted with the generators; the
  method itself is ordinary (virtual when overridden), defined out of line after the
  generators. A loop over a method no subclass overrides makes the generator directly.
- **Recursion through a generator**: every resumption counts its depth in `next()`
  (`snakehead::resume()` and an `activation`, C1 part 4; an inner generator's next() is
  called from the outer one's). Generators are emitted
  so that one making another comes after it. Of generators that make each other, the one
  placed first declares its member functions in its struct and defines them after the last
  generator; the ones it makes are declared (`struct pong;`) before the generators.
- **Generic generators** (and coroutines) are class templates of their type parameters:
  `template <class T> struct each final : snakehead::Generator<T, ...>`, the dependent base's
  `state`, `sent` and `returned` named with `using`, the descriptor a templated static
  member; a call makes `snakehead::make<each<snakehead::Int>>(xs)`. A generator or async method of a
  generic class is a generic generator of the class's type parameters (`Bag_each<T>`).
- **A generator nested in a function** (or an async def) becomes a module generator,
  `each_gen`, taking what it captures as its first parameters, and the nested name a closure
  whose call makes it: what it captures is read when it is made, as a closure reads it (a
  variable assigned again, or nonlocal in it, is rejected). Not in a method or a generic
  function yet.
- **A closure sharing a generator's variable** (assigning it with nonlocal, or reading it
  after the generator changes it): the variable is a field holding its cell, made when the
  generator starts.
- `except GeneratorExit` and `except StopIteration` by name; they catch no fault, so they are
  allowed around code that can fault.
- **The exception a generator handles** (SPEC.md 4.2, C3): an except clause of its machine
  (a try with a yield) takes the exception and makes it the generator's `exc_` and the one
  being handled (`snakehead::generator_handle`, the earlier one kept in `hprev_k`), until the
  clause ends (`generator_unhandle`, also before a `break` or `continue` that leaves it for a
  loop of the same machine); a finally with a yield does the same with the exception it holds
  (`fprev_k`). Each resumption makes `exc_` the one being handled, or leaves the caller's where
  the generator handles none, as CPython's exception stack does, so `sys.exception()`, a bare
  `raise` and a new raise's `__context__` after a yield are CPython's. A region's body that ends
  (by an exception too) ends the clauses inside it: `region_step` puts back what the generator
  handled when the region began (`hexc_k`).

A
`try`, a `with`, or a `for` loop over a generator that closes, with a `yield` inside, is a
region: its body is the member function `body_k`, a machine with its own state `tstate_k`,
which returns true at a yield and false when the body ends (normally, by `return`, `break` or
`continue`, which set a flag, or with an exception pending). The enclosing machine (next(),
or another region's body) resumes it at its own `case` by `snakehead::region_step`, whose
recovery record makes an operation's error that the runtime raises by a jump the pending
exception (C3; the machine starts again from `tstate_k` 0 the next time), and acts after
it on how it ended, for an operation's error as for a raise:

- try/except/else: the except clauses test the pending exception (`snakehead::raised_is<T>()`), the
  first that matches takes it, and a pending one no clause matches leaves the machine; else runs
  when nothing is pending and no flag is set. The clauses are code of the enclosing machine, so
  they may yield.
- try/finally: after the body the pending exception is held (`held_k`) while the finally runs,
  as `finally_k()` or, when it has a yield, as code of the machine, which suspends at the yield
  with it held, as CPython does (SPEC.md 7.4), and `snakehead::after_finally` makes it pending
  again. Only an error that stays a fault (an int's overflow until C9) runs `finally_k()`
  inside `region_step` (where a yield does not suspend, and a `yield from` or an `await` ends
  it) and goes on outward. A try with both except clauses and a finally is a try/finally around
  a try/except.
- with: the manager is a field (`with_k`); `snakehead::exit_with` gives `__exit__` the exception
  the body left, an operation's error too, which it may suppress (an error that stays a fault
  calls `__exit__(nullptr)`). A
  return, break or continue that a finally in the block cancelled by raising stays cancelled
  when `__exit__` suppresses that exception (`exit_with(m, suppressed)`; outside generators
  `snakehead::with_` returns whether it suppressed one).
- for over a generator that closes: the end of the loop, by an exception too, closes the inner
  generator (nothing happens when it finished).

A generator with such a region over a yield (a finally, an `except BaseException` or `except
GeneratorExit`, a with, a loop over another such generator, or a `yield from` of one) is closed
by a loop over it when the loop ends, with `snakehead::close_generator`: it raises
`GeneratorExit` where the generator is suspended (each yield checks for a pending exception
when it resumes) and resumes it, so its cleanups run; an exception they leave, or a yield
instead of finishing, is reported as CPython reports it and dropped. A loop over such a
generator calls `close()` when it ends, in a guard whose finally also runs on a fault. A fault
that leaves a generator leaves it finished (`finish_running`), so a later `close()` does
nothing. Pointer fields of a generator start null: the collector traces
it from when it is made, and rescans it at a mark's end (its fields change without the
barrier), so the regions' fields (`held_k`, `with_k`, the inner generators) are traced too.
`tests/hosts/regions` checks it: its driver holds generators in Handles and resumes them one
step per round while the collector runs in its test mode, with whole collections between
rounds; an exception held in `held_k` while a finally with a yield runs, a manager held only
in `with_k` and an inner generator held only by a loop field survive, and their cleanups print
what they held, as under CPython.

## Coroutines and tasks

`async def` and `await` (SPEC.md 9.4 C6, 9.5 S4), prototyped against a mock of the core's
scheduler before the core's own exists (`tests/hosts/tasks`).

- **An `async def` is a generator** (`snakehead::Coroutine<T>`, a `Generator<snakehead::Awaitable*,
  snakehead::NoneType, T>`) that yields what it waits on to the task running it; its result is
  `returned`. Calling one gives a `Coroutine[None, None, T]`, which a host function takes as a
  `snakehead::Coroutine<T>*` (stubgen writes `Coroutine[None, None, T]`) to run it as a task, or
  which is awaited. An async method is made as a generator method is.
- **`await coro()`** (and `x = await coro()`, `return await coro()`) is `yield from`: the
  coroutine runs inside the same task, and what the task is thrown reaches the innermost one.
  An await inside a larger expression (`await nap(1) + await nap(1)`) is rewritten as a yield
  is (Generators); in a finally clause it ends the finally a fault's cleanup runs. Coroutines
  may be generic and nested in functions, as generators.
- **`await w` of a host awaitable** (a host class deriving from `snakehead::Awaitable`, whose stub
  has `__await__(self) -> Generator[None, None, T]`, which stubgen writes from its `result()`):
  if `w->ready()` is false the coroutine yields `w` and suspends; when resumed, a pending
  exception (cancel, throw) leaves it, `snakehead::await_failed(w)` raises `w->error` (set by the
  host: the waited task's own exception object, the same object for every waiter, or an
  exception of the host's own, such as the mock's FetchError and TaskCancelled), and otherwise
  the result is `w->result()` (a str result, the host's `std::string_view`, is copied). The
  core carries no script values: the result stays in the awaitable.
- **What the host does** (tests/hosts/tasks/mockcore.cppm): it keeps each task's coroutine in
  a table its root tracer traces, resumes it with `next(w)` under `snakehead::guarded_call`
  (waiting on `w`, done, failed with the exception it took, or stopped by a fatal error, after
  which the mock ends the run as a host rebuilds the scene), and stores what a waiter gets in
  the Task, which is itself awaitable: the task's own exception, whatever its class (SPEC.md
  9.4 C6, C4: there is no `TaskFailed`), one object that each waiter raises in turn, in
  the scheduler's order, as the CPython twin does. Cancel is deferred to the end of the tasks
  stage, where TaskCancelled is raised where the task waits (a task that has not started ends
  at once); the object that leaves the task is the one its waiters get. `FetchError` and
  `TaskCancelled` (under `BaseException`, as `asyncio.CancelledError`) are the mock host's own
  exception classes (`from mockcore import TaskCancelled`): Snakehead knows neither by name.
- **A host's exception classes**: a host declares its own as host classes whose base is a
  built-in exception. In C++ a class derives from the runtime's class (`struct FetchError :
  snakehead::Exception`) with its `gc_type` and its `descriptor` (`describe<C,
  snakehead::BaseException, snakehead::Exception>("FetchError", "mockcore")`, its `__module__`
  the stub's module); stubgen writes it as `class FetchError(Exception)` (and with
  `descriptors=True` defines both, the built-in ancestors included) when the C++ base is spelled
  `snakehead::Exception` (qualified: stubgen reads the base as written, so a base named through a
  using-directive is not recognised); a stub may also name the built-in base by hand. Scripts
  make and raise it (`raise FetchError()`, as in CPython), subclass it, catch it, test it
  with `isinstance` and let it propagate as any exception; the host raises it too (`raise()`,
  `Awaitable::error`). An `await` of a host awaitable raises what a generator may raise plus the
  exception classes the program's stubs declare (every loaded stub's, not only the awaitable's
  host's).
- **The collector**: coroutine frames are generators, traced from when they are made and
  rescanned at a mark's end, with the awaitable and the inner coroutine they hold in fields.
  `tests/hosts/tasks` runs the tasks one frame at a time with the collector in its test mode,
  against its CPython twin (`mockcore.py`, which drives the coroutines with `send()` and
  `throw()`, no asyncio): nested awaits, the three kinds of task ending seen by waiters, two
  waiters of one failed or cancelled task getting one object, a cancel caught by the task and
  one an `except Exception` does not catch, a fetch that fails, a task spawned by a task, and with and
  try/finally around awaits.

## Jobs

`from concurrent.futures import InterpreterPoolExecutor, Future` (SPEC.md 5.3 J1 and J2): a job on
a thread and a heap of its own, under CPython's own names, a subset of `concurrent.futures`.

- **`InterpreterPoolExecutor(max_workers=None)`** (`TExecutor`, builtin `ExecutorNew`; a
  `snakehead::Executor*`): `max_workers` an int (CPython's `ValueError` for one <= 0, at most 256
  threads started) or None, the runtime's `default_max_workers()`: what the host set
  (`snakehead::set_default_max_workers`), else `SNAKEHEAD_MAX_WORKERS` (a number >= 0), else the
  machine's cores less one (at least 1); always 0 on WebAssembly. With 0 workers, which only the
  host and the environment can ask for, each job runs at its submit, on the caller's thread, still
  on its own heap: jobs run one after another in the order they were submitted, so a run's output
  is the same each time (`tests/cases/jobs_ordered.py`). CPython's other parameters
  (`thread_name_prefix`, `initializer`, `initargs`) are rejected, and so are `map()`,
  `shutdown(cancel_futures=...)`, CPython's other executors and `concurrent.interpreters`.
  `import concurrent.futures` is rejected too: the names are imported from it (`as` other names
  too). A module or package of the program named `snakehead` (or `concurrent`) is an error that
  asks to rename it: it would hide the support package.
- **`executor.shutdown(wait=True)`** (`JobOp "shutdown"`): later submits raise CPython's
  `RuntimeError("cannot schedule new futures after shutdown")`; with `wait`, the executor's jobs,
  queued ones too, are waited for and its workers joined. **`with InterpreterPoolExecutor(...) as
  ex:`** is checked as `try: ex = <it>; body finally: <it>.shutdown()`, `<it>` in a hidden local
  (`Check.check_with`), as CPython's `Executor.__exit__` shuts it down. An executor collected
  before its shutdown lets its workers end once its queue is empty.
- **`executor.submit(f, *args)`** gives a `Future[R]` (`TJob`, builtin `JobSubmit` with the
  executor first; a `snakehead::Future<R>*`), `R` being what `f` returns. `f` is a
  module-level function of the program, named directly: not a lambda, nested function, method,
  function value, generic, generator or `async def`. It takes positional parameters only, and
  every argument is given, each on its own (`submit(f, *xs)` is rejected). `Future[T]` is matched
  against type parameters as any generic type is: `Holder(ex.submit(f, x))` of a
  `class Holder[T]` whose constructor takes a `Future[T]` infers `T` (`tests/cases/jobs_generic.py`). Each parameter is **sendable**: int, float, bool, str, None, a
  fixed-width number, an Enum, a Literal, or a tuple (`tuple[T, ...]` too) or union of those. Anything else is rejected,
  and the error says why (a list can be changed, a class instance is shared, and so on). Since `f`
  must be named at the submit, no wrapper can forward a function to it.
- **What a job reaches** (`compiler/lib/semantic/jobs_check.ml`): the function, and everything it may call
  (constructors, methods with their overrides, closures and function values it makes), reads and
  assigns no module variable, reads no constant of a mutable type and none of the runtime's or
  the host's values (`sys.argv`, a host module variable; Finals and ClassVars of a number, a str,
  an Enum, or a tuple or frozenset of them are fine), touches no host API (a host function called
  or named as a value, a host class made, its methods, operators or context manager, any value of
  a host class), uses no `random`, and makes no executor and submits no job. The runtime calls some methods itself,
  with no call in the HIR (`__eq__` and `__hash__` for `in`, dicts and sets; `__repr__`,
  `__str__` and `__format__` for printing, through containers too), so every dunder method of
  every class whose values the job may hold (the types of its parameters, locals, results and
  expressions, their elements, a class's fields, bases and subclasses) is walked as well. The
  error names the job's function and the chain of calls down to the site, an implicit call
  marked "(implicitly)".
- **Output**: print from a job goes where the main thread's would: to the stream, or to the line
  sink the host set (`set_line_sink`, process-wide), one whole line per call, so two threads'
  lines never mix within a line. The sink is called outside the runtime's lock, so it must be
  thread-safe. A line a job began with `print(..., end="")` and never ended is given to the sink
  when the job ends.
- **Lowering**: `snakehead::submit_job(ex, +[](P0 a0, ...) -> R { return f(a0, ...); }, args...)`.
  The arguments are copied into the job's heap (`send()`: a str is copied, and tuples and
  variants are copied element by element). A worker of the executor's pool (`runtime/src/jobs.cpp`:
  started on demand up to `max_workers`, oldest job first) runs the call in a guarded call with the
  job's heap current, then seals that heap (`gc::seal_heap`: one full collection, and the free
  lists made ready to splice). `result()` of a job no worker has taken yet runs it on the caller's
  thread instead of waiting. Workers are started with `pthread_create` or `CreateThread`, not
  `std::thread`, whose `std::system_error` the runtime (built without exceptions) could not catch:
  a thread the system refuses (a process's or a container's limit) leaves the job to the pool's
  running workers, or, with none, runs it at once on the caller's thread, as the 0-worker mode
  does (CPython raises `RuntimeError("can't start new thread")` from the submit; the result is the
  same). A submit that finds more than 4096 jobs queued runs the oldest of its pool's itself
  before it returns, so a fan-out of many more jobs than workers holds at most about 4096 queued
  jobs' heaps (and heap ids: SPEC.md 5.3 J2).
- **`future.result()`** waits for the job. The first time, the caller's heap adopts the job's heap
  (`gc::adopt_heap`: O(pages), allowed while marking or sweeping), so what the job built is
  handed over as it is, without a copy; a sendable result (`detail::is_sendable`) with no
  exception, from a heap with at most 1 MiB live, is copied with `send()` instead, so that the
  job's heap is freed whole. It then gives the value (the same object every time),
  raises the exception that left the job (the same object every time, as `concurrent.futures`
  does), or faults again with the job's fault (its kind and message). Its effects: it may
  raise whatever any job function may raise. **`future.done()`** says whether the job has ended,
  without waiting. `cancel()`, `exception()`, `add_done_callback()` and a `timeout` are not supported yet.
- **Lifetime** : the job's state, with its heap, is deleted by whichever lets go of it last:
  the job's thread when the job ends, or the Future, which lets go at its first `result()` (after
  taking the value, the exception and a fault's kind and message into fields of its own), when it
  is collected untaken, or at once when the submit is an expression statement (lowered as
  `snakehead::drop_job(snakehead::submit_job(...))`). So no collection is needed to free a job's
  heap: a stand-alone program, which never collects, runs any number of jobs.
  `seal_heap` gives back the heap's empty pages and spares first, so an adopted heap brings only
  pages that hold objects (SPEC.md 5.3 J2: what those cost is open). A program waits for its jobs,
  queued ones too, before it exits, as CPython waits for its threads and `concurrent.futures` for
  its pending work.
- **Under CPython** (`cpython-compat/_snakehead_futures.py`, re-exported as `snakehead.futures`):
  CPython 3.14's own class runs a job in a sub-interpreter, which returns only what it can share
  or pickle, and CPython before 3.14 has none. So `cpython-compat/sitecustomize.py` (run at
  startup when the support package is on `PYTHONPATH`) puts a `ThreadPoolExecutor` subclass in
  `concurrent.futures` in its place, on every version: the same constructor, `max_workers=None`
  and `SNAKEHEAD_MAX_WORKERS` as compiled (0: each job at its submit), and `result()` of a queued
  job run on the caller's thread (SPEC.md 8.1 item 29). Programs keep CPython's spelling
  (`from concurrent.futures import ...`), so the hook must hold wherever CPython loads the module:
  it imports nothing at startup (a module beside the program still shadows a standard one); a
  finder stays first on `sys.meta_path` and gives the standard `concurrent.futures` a loader that
  installs the class each time the module is loaded (so `importlib.util.find_spec` first, or an
  import again after the module left `sys.modules`, still get it); a `concurrent.futures` already
  loaded when it runs (a `.pth` file imported it) gets the class at its first attribute read (a
  module `__getattr__`); the implementation is loaded by its path under a private name, so a
  program's own `snakehead.py` or `concurrent/` neither stands in for it nor is patched.
  `python -S` and `-I` run no sitecustomize: there the class is CPython's own, or missing before
  3.14, as without the support package.
- **The model** (SPEC.md 5.3): a job behaves like a sub-interpreter (J1);
  sendable values are copied in and the result adopted (J2), as built. **Not built:** J3, module
  globals of sendable types copied when the job starts (writes never reaching the caller, module
  top levels not run again). Until then the check above stands: a job reads no module variable
  but a constant, and assigns none. Whether a job may assign a global once J3 is built is open
  (J4).
- **Tests**: `tests/cases/jobs_basic.py`, `jobs_many.py`, `jobs_ordered.py` and `jobs_generic.py` (corpus and golden), `tests/rejects/job_*.py`,
  `executor_*.py` and `future_cancel.py`, `tests/corpus/mandel_jobs.py`, `tests/runtime/jobs_executor.cpp` (an executor's
  limit, shutdown, its errors and the 0-worker mode), `jobs_threads.cpp` (48 jobs while the main thread
  collects), `jobs_output.cpp` (print and faults on many threads; also run with
  `runtime_test.py --tsan`), `jobs_heaps.cpp` (100k jobs with no collection, states and memory
  bounded), `jobs_backlog.cpp` (20000 queued jobs with str arguments behind one busy worker: the
  queued jobs bounded), `jobs_pool.cpp`, `jobs_deterministic.cpp`, `jobs_shutdown.cpp` and
  `runtime/tests/gc/test_gc_adopt.cpp`, and `tests/cpython-compat` (the support package's executor).

## The formatter

`snakehead fmt FILE...` (`compiler/lib/fmt/`) formats each file in place as `ruff format` does:
black's style, line length 88, double quotes, magic trailing commas, two blank lines around
top-level definitions and one around nested ones. `--check` lists the files that would change
and exits 1; `--diff` prints the change as a unified diff (and exits 1 when there is one);
neither writes. A file that does not parse is reported as any user error is and left as it is,
and the command exits 1. `--no-infer` only formats, the one mode for now: type inference (step 2
of) will add the hints it finds to the tree and print it through the same printer.

How it works:

- The lexer keeps the comments as trivia (`Lexer.tokenize_with_trivia`,
  `Parse.module_with_trivia`); the parser never sees them, so what it accepts and every
  compiler output stay as they were.
- `Src` holds what the tree drops: the text (blank lines, literals as written), the tokens (the
  parentheses written around an expression, trailing commas, the second colon of `a[::]`) and
  the comments, each marked when printed. An f-string's fields are lexed again when printed,
  for the parentheses inside them.
- `Doc` is the layout IR and printer of ruff's formatter (itself Prettier's): text, soft and hard
  line breaks, groups printed flat when they fit on the rest of the line (measured up to the next
  possible break after them), `if_breaks` on a group's mode, line suffixes for trailing comments
  (their width counted), best-fitting variants, and `fits_expanded` (brackets measured broken
  while the optional parentheses around them stay flat).
- `Pyfmt` prints the tree: `Pyfmt.format_module ?source m` takes the tree (an API on the tree,
  not text, so a pass can fill in annotations first). A node with no location, as a pass makes
  them, is printed from the tree alone; the source only adds comments, blank lines and the
  literals' spelling. It follows ruff's rules: optional parentheses at a statement (added only
  when the expression breaks, omitted when it can split at its own last or first brackets,
  best-fitting for names and strings), binary chains split at the lowest precedence first, call
  arguments in a group of their own inside the brackets (`f(\n    a, b\n)`) but collections
  one item per line, fluent call chains, docstrings (quotes, first line stripped, re-indented),
  implicit concatenations joined when they fit, quotes chosen by the number of escapes, numbers
  normalised, comments kept as leading, trailing or dangling ones by ruff's placement (own line
  or end of line, indentation after a block, before `else`/`except`/`case`).
- A comment the printer finds no place for is an error: the file is left as it is rather than
  written without it.

`tests/fmt_test.py` compares `snakehead fmt --no-infer` with `ruff format` on every test case, every
corpus program and the formatter's own inputs (`tests/fmt/`: spacing, long calls, comments in
odd places, nested brackets, decorators, strings and f-strings, match statements, PEP 695 type
parameters), checks that formatting the output again changes nothing, and checks the command's
`--check`, `--diff` and parse-error behaviour. Known differences from ruff (v1):

- A split PEP 695 type parameter list gets no trailing comma: the subset's grammar has none
  there, and the output must parse again (`tests/fmt/generics.py`, the test's one known gap).
- A long `for` target with a long iterable: ruff splits the target
  (`for (\n    a,\n    b,\n) in f(x):`), snakehead fmt the iterable.
- A comment inside an expression outside brackets, a parenthesized operand or a parenthesized
  expression's first line (`(a +  # c` inside a subscript, say) moves to the end of its
  statement.

## Layout

| Path | What |
|---|---|
| `compiler/lib/syntax/` | hand-written lexer (indentation, f-strings), Menhir grammar, syntax tree, normalised dump; `ast_walk.ml`: the children of every node and the walkers on them (names a body assigns, what a definition refers to, the main guard, `__all__`, docstrings) |
| `compiler/lib/semantic/` | the loader (`front.ml`: modules, imports, reachability), the checker, definite assignment, effects (raises, faults, allocation), escapes, side-effect levels (`levels.ml`), `snakehead.build` (`project.ml`) |
| `compiler/lib/semantic/passes.ml` | the passes after the checker, over the whole program in a stated order (`Passes.analyse`): definite assignment, the fields that may be read before they are set (`unset.ml`), raises and faults, escapes, the claims and the effect rules, side-effect levels, then the restrictions that depend on how the lowering writes C++ |
| `compiler/lib/semantic/restrictions.ml` | everything not supported yet, decided on the checked HIR before the lowering (below), so the lowering never rejects what the checker accepted and `snakehead check` need not lower |
| `compiler/lib/semantic/cpp_shape.ml` | how the lowering writes C++, where a restriction depends on it, decided on the HIR and read by both the restrictions and the lowering: stable expressions, whether an expression needs statements before it (`needs_pre`), where locals are declared, a generator's regions and the generator a call makes, the order of a module's definitions and their C++ names, another module's private names |
| `compiler/lib/semantic/check.ml` | the checker's core: expressions, calls, statements, closures, comprehensions, and the module driver (`check_module`) |
| `compiler/lib/semantic/context.ml` | what the checker knows while it checks: a module's names, a function's scope, the checker's state (the body, the module and the program being checked), the names of the locals it makes |
| `compiler/lib/semantic/types.ml` | annotations, unions, type parameters and bounds, generic class instances, hashability, `assignable`, `expect_ty`, the unifier, constant folding |
| `compiler/lib/semantic/narrow.ml` | narrowing: what a test tells of a local or a field, how a narrowed value is read, what an assignment undoes |
| `compiler/lib/semantic/builtins.ml` | the builtins: container methods, math, operators, printing, `==`, `str()`/`repr()`, casts, Flag operators; it includes `builtin_facts.ml` and `exceptions.ml` |
| `compiler/lib/semantic/builtin_facts.ml` | each built-in's facts (`Builtins.info_of`, a `Hir.builtin_info`): how C++ calls it (a function, a method of the first argument, a form of the lowering's), whether it faults, what it allocates, its effect level, whether it writes its receiver, what it does with its arguments; the checker attaches them to every call and every later pass reads them there |
| `compiler/lib/semantic/exceptions.ml` | the built-in exception classes (one record each for the program) |
| `compiler/lib/semantic/format_parse.ml` | the `%`, `str.format()` and format-spec parsers |
| `compiler/lib/semantic/decl.ml` | declarations: signatures, Enums, classes (members, overrides, value structs), constants, `module_shape`, `init_shape` |
| `compiler/lib/semantic/stubs.ml` | reading host API stubs (`.pyi`) |
| `compiler/lib/semantic/stdmods.ml` | the standard modules (`stdlib/`): their directory, what a standard module may write, the built-in exceptions `raise` gives as faults, abc's abstract methods, the unsupported modules' errors |
| `compiler/lib/hir/` | the checked program (`Hir.program`: its modules, the first last): resolved calls, explicit conversions, statement ids, allocation sites' ids (the escape analysis's keys), the built-ins with their facts, the runtime's constants (`sys.argv`) as `runtime_const`; `Hir.children` and the statement walkers every HIR pass is written over (special cases, then the default over the children) |
| `compiler/lib/lower/` | HIR to the C++ tree, one module per concern (below) |
| `compiler/lib/lower/analysis.ml` | the side-effect levels (`Semantic.Levels`, computed by `Passes.analyse`), stable expressions and where locals are declared (`Semantic.Cpp_shape`), the list indexes proven in range (`prove_indices`, `--checks`) |
| `compiler/lib/lower/cnames.ml` | C++ names of types, classes, functions and other modules' names; literals; the headers a module needs |
| `compiler/lib/lower/comments.ml` | the Python source as comments: statements' lines, definitions' headers, docstrings |
| `compiler/lib/lower/lctx.ml` | the lowering's contexts (the function, the place in it), fresh names, leaving a function or a loop |
| `compiler/lib/lower/temps.ml` | temporaries: fresh ones, renumbered in order of appearance |
| `compiler/lib/lower/lexpr.ml` | expressions and calls: operands in Python's order, host calls, the built-ins in C++, the check after a call that can raise |
| `compiler/lib/lower/genregions.ml` | generators: what their lowering depends on, regions (try, with, for) as state machines of their own |
| `compiler/lib/lower/lstmt.ml` | statements: assignments, loops, returns, guards for try and with, suspending a generator |
| `compiler/lib/lower/enum_cpp.ml` | Enums and Flags as C++ text |
| `compiler/lib/lower/module_order.ml` | the order of a module's definitions in C++, prototypes, forward declarations |
| `compiler/lib/lower/decls.ml` | functions, closures, generators' structs, classes, constants, the module and its entry point |
| `compiler/lib/cpp/` | the C++ tree, its emitter, line records for the source map; `split.ml`: a module's tree as a header and a source (the header form) |
| `compiler/lib/driver/` | clang, MSVC, GCC (the header form) and Emscripten, the runtime (module or sources) built once per toolchain, the build, running a wasm build |
| `compiler/lib/fmt/` | `snakehead fmt`: the layout IR and printer (`doc.ml`), what the formatter reads of the source besides the tree (`src.ml`), literals (`strings.ml`), the AST printer (`pyfmt.ml`), `--diff` (`udiff.ml`) |
| `bin/` | the `snakehead` command |
| `runtime/` | the runtime: headers (`include/snakehead/`), sources (`src/`, with the generated Unicode tables), the C++ module (`modules/`) |
| `tools/unicode_tables.py` | writes the Unicode tables of str's case and class methods from CPython 3.14 |
| `tools/buildbench.py` | build speed: generates the chain and wide programs and their Rust twin, times clean builds and edits ("Build speed") |
| `cpython-compat/snakehead/` | the support package user code and stubs import: `cpp`, `reenters`, `virtual`, `noalloc`, `noraise`, the fixed-width types, `wrap_*`, `Ordered` |
| `stdlib/` | the standard modules Snakehead ships, in Snakehead (Standard modules) |
| `tests/` | the HIR walkers' unit test (`tests/hir`), parser differential test, corpus and feature cases (`tests/cases`) against CPython, rejects, golden C++ of the cases, host API tests, mypy, the support package |


## Restrictions

What the subset does not support yet is rejected before the lowering, on the checked HIR
(`compiler/lib/semantic/restrictions.ml`), with the message and place a user error has; `snakehead check`
runs every restriction and does not lower. The lowering only asserts them: one it meets anyway
is the compiler's bug, `snakehead: error: internal error: ...`.

- `Restrictions.check`, at the end of each module's check: constants of a type C++ cannot make
  constexpr, value classes that contain each other.
- `Restrictions.program`, the last pass of `Passes.analyse` (it reads what the analyses
  found): generators that make each other, two definitions with one C++ name, another module's
  private names, a re-entering host call or a call that can raise and returns nothing inside an
  expression, statements before a comparison chain's later operand or a constant, `yield from`
  or `await` in a finally clause a generator runs without suspending, a with target used after
  the block, a closure in a generic method, a generator local named as a member of its struct,
  `__exit__` parameters other than `(exc_type, exc, tb)` or using more than `exc`.
- `Restrictions.entry_point`, by the driver before it lowers a program with a generated main:
  the entry point (`snakehead check` accepts a module without one).

Where a restriction depends on how the lowering writes C++, both read the decision from
`compiler/lib/semantic/cpp_shape.ml`, so they cannot disagree: the order of a module's definitions and
their C++ names, where each local is declared (whether a with target can be the guard's
parameter), which try, with and for statements of a generator are regions, and whether an expression's C++ needs statements before it
(`Cpp_shape.needs_pre`: temporaries for Python's order, a call that can raise checked in a
temporary, `Color(v)` or `i32(x)` checked where they are, a comprehension's loops). The
lowering checks that last one against what it writes for every expression (`Lexpr.lexpr_k`),
so a disagreement is an internal error on the first program that shows it. The statement
contexts the restrictions walk (in a generator's state machine, in a finally run without
suspending, inside a guard's lambda; which outermost call is a statement of its own) mirror
`Lstmt` and `Genregions`. `tests/rejects_test.py` runs every reject through both `snakehead check`
and `snakehead cpp`.

## Global state

Every user error prints as `WHERE: error: MESSAGE`: `file:line:col` for a place in a program,
the file alone for an error of a whole file without a place, `snakehead` for an error of no file
(a missing toolchain or file, a bad option).

The passes keep these tables outside the HIR; each lives as long as said here (a process
compiles one program, or `snakehead build` one program per run):

| Global | What | Lifetime |
|---|---|---|
| `Hir.cur_mod`, `Syntax.Diag.file` | the module being checked, analysed or lowered, and its file (errors) | until the next `Hir.enter_mod` |
| `Hir.mod_files`, `mod_private`, `mod_pynames` | each module's file, private names, Python name | one program: reset by `Front.load_program` |
| `Hir.next_id`, `Hir.next_site` | statement ids (the source map) and allocation site ids | the process: unique across programs |
| `Context.fctx`, `mctx`, `pctx` | the checker's body, module and program state | as `context.ml` says: a body, a module (`reset_module`), the program |
| `Context.cffi_funcs` | the C functions of the generated modules a module imports (snakehead.ffi) | one module: `reset_module` |
| `Narrow.path_ids`, `path_info` | field narrowings' ids | the program, as variable ids |
| `Stubs.cache`, `Stubs.unusable` | stubs read, definitions left out | one program: `Front.load_program` resets the cache |
| `Ffi.modules`, `Ffi.imports`, `Ffi.library_of`, `Ffi.web` | the modules the project's cffi build files generate, which of them each module imports, the library keys for the build's target (snakehead.ffi) | one program: `Front.load_program` sets them (`Ffi.web`: `Build.build`, before it) |
| `Effects.recursive`, `any_generator_raises`, `fn_raises` | the recursive functions, what generators and function values raise | one program: set by `Effects.raises_and_faults` |
| `Escape.summaries`, `frame_sites`, `heap_reasons`, `reports` | parameter summaries, where each allocation site's object lives | one program: set by `Escape.run` |
| `Levels.func_levels` | side-effect levels of functions and methods | one program: set by `Levels.compute` |
| `Cnames.includes`, `used_modules`, `fixed_helper`, `union_helper` | what the module being lowered needs | one module: reset by `Decls.lower_module` |
| `Lctx.var_table` | the function being lowered | one function |
| `Analysis.verdicts` | each list index's range proof, by its list operand (the node) | one program: added to by `Decls.make_fctx` for each function |
| `Lctx.lblock_ref` | the statements' lowering, for an expression holding statements (a comprehension) | set once by `Lstmt` (the lowering of statements and expressions call each other across modules) |

## Tests

```
dune test                                           # tests/hir: Hir.children reaches every HIR constructor;
                                                    # tests/wasm: a wasm fault report rewritten with the source map;
                                                    # tests/cdef: snakehead.ffi's cdef grammar and build files
python tests/parser/diff_test.py                    # every corpus file: same tree as CPython's ast; ast_dump.py --batch
                                                    # (snakehead check's one CPython for all of a program's files) as the single dumps
python tests/parser/diff_test.py --allow-reject DIR # any directory: rejected, or the same tree
python tests/parser/diff_test.py --stdlib          # the running CPython's standard library (its test suite included, no
                                                    # site-packages): rejected, or the same tree (about 2 minutes)
python tests/parser/reject_test.py [--count N] [--seed S]  # mutants of the test inputs (tokens and lines deleted, doubled,
                                                    # swapped, replaced): what CPython's parser rejects is rejected, and
                                                    # what both accept gives the same tree; also a list of known invalid cases
python tests/corpus_test.py                         # corpus, tests/cases and tests/modules, each toolchain, against CPython
                                                    # (a file whose first line is `# python: >= 3.14` is skipped under an older CPython)
python tests/corpus_test.py --no-modules            # the same in the header form (hosts given as C++ modules must be rejected)
python3 tests/corpus_test.py --cc gcc [--cc gcc=PATH]  # GCC (Linux; the header form)
python3 tests/corpus_test.py --cc wasm              # the same under node (where emsdk is: WSL here)
python tests/rejects_test.py                        # tests/rejects: the expected error at the expected place, by check and by cpp
python tests/ffi_test.py [--cc msvc] [--cc wasm] [--no-modules]  # snakehead.ffi: tests/ffi against CPython's cffi (or tests/ffi/expected.json), with a library built from tests/ffi/tiny.c
python tests/expect_test.py [--cc msvc] [--no-modules] [--python EXE]  # tests/expect: runtime checks that stop a program, at their line; CPython stops alike where marked
                                                    # (`# python: >= 3.14` among the header lines: an older CPython skips that check)
python tests/escapes_test.py [--update]             # tests/escapes: where each object lives (--escapes)
python tests/checks_test.py [--update]              # tests/checks: the list indexes that keep their bounds check, and why (--checks)
python tests/golden_test.py [--update]              # tests/golden: generated C++ of tests/cases, tests/modules and the host tests (headers/: the header form)
python tests/fmt_test.py                            # snakehead fmt --no-infer writes what ruff format writes (cases, corpus, tests/fmt); idempotent
python tests/infer_test.py [--update]               # tests/infer (no hints): --show-inferred, mypy over the hints, the same C++, the record, D7
python tests/annotate_test.py                       # snakehead annotate on tests/infer: mypy, the same C++, idempotent, only hint lines; --check, --diff, the record
python tests/reuse_test.py                          # inference reusing instances across runs gives what whole-program restarts give
python tests/cli_test.py                            # errors of no place (a missing file, an unknown toolchain, no entry point) in the one format
python tests/notices_test.py [--cc clang] [--cc wasm]  # THIRD-PARTY-NOTICES.txt beside a built program: the runtime's, then notices(...) files
python tests/cache_test.py [--cc msvc] [--no-modules]  # the build cache recompiles exactly what each edit concerns
python tests/mypy_test.py                           # mypy --strict: support package, stdlib/, corpus, cases, modules, expect, host tests
python -m unittest discover -s tests/cpython-compat         # the support package
python tools/unicode_tables.py --check              # the Unicode tables are what CPython 3.14 gives
```

## Not yet

- Standard modules beyond the supported part (tier 1), each with what it waits on:
  `collections` (`deque`, `defaultdict`, `Counter`, `OrderedDict` with `move_to_end`): the
  loader takes `collections` as one of Snakehead's own modules (for `collections.abc`), so a
  `stdlib/collections/` would not be read, and `front.ml` is being rewritten in parallel; the
  classes also need dunder methods on user classes (`__len__`, `__iter__`, `__getitem__`,
  `__setitem__`, `__contains__`, `__bool__`), which Snakehead does not call yet. `key=` of
  `bisect`, `heapq.nsmallest`/`nlargest`/`merge` and `groupby`, `accumulate()` with a function
  of two types and `reduce()` with an initial value of another type: their signatures need
  generic overloads. `chain.from_iterable` (an attribute of a function). `starmap` of a function
  of other than two arguments and `zip_longest` of other than two iterables of one type (their
  types depend on the number of iterables), `filterfalse(None, ...)` (truth of a type parameter), `count()` of floats.
  `functools.partial` (ParamSpec), `cache`, `lru_cache`, `total_ordering` and `wraps`
  (function and class decorators), `cmp_to_key` (sort keys that are objects).
  `operator.itemgetter`, `attrgetter`, `methodcaller` (their types depend on the arguments'
  values) and operator's functions of other types (`concat`, `is_`, `not_`, `truth`, `pow`, the
  in-place forms). `abc.ABCMeta`, `register()`, abstract properties and class methods.
  The rest list, `math`, `random`, `time` and `sys` included, is in the table under
  Standard modules. A fault in a standard module is reported at its own line, not the caller's
  as CPython's C modules are. An iterator the modules make holds a generator it was given open
  where CPython closes it when dropped.
- Generators beyond the supported part: a suspension evaluated only sometimes (in a later
  operand of `and`, `or` or a comparison chain, a branch of a conditional expression, an
  assert's message), in an assignment target or a format spec, or in the condition of a while
  with an else clause; `yield from` or `await` inside a try or a with inside a finally clause;
  `yield from` a generator whose send type has None in one sent another type (what a `next()`
  of the outer one sends the inner one would be the outer type's nothing, not the None
  CPython sends); `StopIteration.value`
  (typeshed types it `Any`: it waits on `Any` narrowed where written); a generator nested in
  a method or a generic function, or sharing a variable assigned again or `nonlocal`.
- Coroutines beyond the supported part (each waits on a decision): async generators and `async
  for`, `async with`, script classes with `__await__` (only host awaitables and coroutines are
  awaited), and awaitables other than host classes deriving from `snakehead::Awaitable` (the
  core's own Futures, generic `Future[T]`, are SPEC.md 9.5 S2).
- dict and set beyond the supported part: dict views' `isdisjoint()` and `.mapping`, and the
  `typing` names of the views (`KeysView`, `ValuesView`, `ItemsView`) as hints, set iteration other than `sorted(s)` and
  printing a set (CPython's set order is its hash order),
  dataclasses hashed by their fields with float or fixed-width fields, or with subclasses, as
  keys.
- str: `str.format()` and `%` of a template that is not a literal.
- Generator expressions other than as the one argument of `sum`, `min`, `max`, `any`, `all`,
  `sorted`, `list`, `set` or `str.join` (for example `for x in (... for ...)` or one assigned to a
  variable), and `min`/`max` of a generator expression with `key=`: these are nested generators
  (with "generators nested in functions" under Generators).
- Modules beyond the supported part:
  - Waiting on later steps:
    - `from m import *` of a cycle's member while it is still initialising: rejected when compiling (`Build.check_cycle_reads`); other reads of a partly initialised module are checked at run time (PR 4c), cycles compile as one C++ unit (4b), and `snakehead check` accepts them (4a);
    - assigning or deleting another module's name (`m.X = v`, `m.X += 1`, `del m.X`): rejected when compiling, the error naming the form (`Front.no_module_store`); a store into what it holds (`m.X.f = v`, `m.X[i] = v`) is supported;
    - a module variable read where a `def` or `class` statement runs (a parameter's default, a field's default): rejected when compiling (CPython reads it when the statement runs); a `Final` constant works;
    - `from m import x` inside a function, of a variable a function of `m` rebinds: it reads `m`'s variable, not a copy taken at the import;
  - Rejected:
    - a module as a value (only `m.name`);
    - another module's private names;
    - an import inside a compound statement or a class body;
    - `from m import *` inside a function (Python rejects it too).
  - Checking only the modules an edit
  concerns: the C++ build is incremental, but the front end checks the whole program on any
  change (reachability and the effects over overrides are whole-program; it takes a fraction
  of a second against seconds per C++ module).
- Enums beyond the supported part: dunder methods other than `__str__` and `__repr__`, an
  IntFlag's negative values, and an IntEnum, StrEnum or IntFlag member passed to builtins other
  than those listed under Enums.
- Range proofs beyond R1's (counters bounded by lengths and length aliases of local
  lists, below): calls in the loop body (R3, after B2), `while` loops, lists of known length;
  no hoisting of loop-invariant conversions.
- Classes beyond the supported part: printing an object without `__str__`, `__repr__` or a
  generated `__repr__` (CPython shows its address: rejected, as is printing a
  `@dataclass(repr=False)` object; so is `repr()` of a declared type whose class has only
  `__str__`, even where a subclass adds `__repr__`), a format spec on an object whose class has
  no `__format__` of its own or inherited (even where a subclass has one), a union or a
  `T | None` printed alone whose `__str__` may raise or formatted where its class has a
  `__format__`, `yield` with a range over a computed stop, `__post_init__` in a frozen
  dataclass, `return NotImplemented` in `__eq__` where it can be reached (it reads as False;
  CPython falls back to identity). A float field that is nan makes two dataclasses unequal
  even when CPython finds the same float object in both (its identity check); the same object
  is equal to itself.
- Dataclasses beyond the supported part: `@dataclass(init=False)` without an `__init__` of the
  class's own, `field(metadata=...)`, `fields()` (no run-time description of a class), a
  default factory outside `__init__` other than a literal, an InitVar with a factory or in a
  frozen dataclass, `asdict()` of fields of several types (a dict of mixed values) or of
  fields it would copy deeply, `astuple()` of lists, dicts and other objects, `replace()`,
  `astuple()` and `asdict()` of an expression other than a variable or of a class with
  subclasses, frozen dataclass inheritance (value structs), a dataclass deriving from a class
  with an `__init__` or from a host class, order comparisons of a class with subclasses or of
  a generic dataclass, a generic dataclass or one with subclasses as a dict key, a ClassVar
  of a type other than a constant's or in a generic class, a ClassVar read through an
  expression other than a variable, `__eq__` written in a class below a dataclass compared
  through the dataclass's type, and a generated `__repr__` or `__eq__` replacing one written
  in a base class.
- Generics beyond the supported part: type parameter defaults (PEP 696), operators other than
  `+ - * / // %`, unary `-` and comparisons on constrained type parameters, a generic function as
  a value where the type expected has type parameters of the callee open once the call's
  other arguments are checked,
  and deriving from a generic class.
- Closures beyond the supported part: `nonlocal` of a variable assigned only after the nested
  function; a closure in a generator sharing a parameter the generator changes (its cell, made
  when a function starts, is not one of the generator's fields yet); generic methods and host
  classes' methods as values.
- match statements beyond the supported part: `__match_args__` written in a class (only
  dataclasses and NamedTuples have one), value patterns of an `Any`, names bound inside `|` alternatives that take parts out, mapping patterns of
  anything but a dict, and sequence patterns of anything but a list or a tuple (as CPython
  never matches a str).
- Unions beyond the supported part: `isinstance` on a value that is not a union, operations
  other than `==` and `!=` on a union before narrowing (CPython raises TypeError for most of
  them across members), `==` on unions with float, list, tuple or class members, narrowing an
  expression other than a local or a field of a local or self (`m.name` of an Enum member),
  fixed-width members.
- `Any` beyond the supported part: narrowing by `isinstance` with a tuple of types, by
  `type(x) is T` or by a `match` value pattern; storing a list, dict or set of another element
  type, a tuple, an Enum member, a function or an instance of a generic class as `Any`; `is`
  between two `Any` values; printing or comparing a container of `Any` values; an augmented
  assignment to a narrowed field.
- Host APIs beyond the supported part: a `frozenset` across the boundary; a host method that
  re-enters script code, a static one, or one taken as a value; a virtual host method's
  allocations checked at run time (SPEC.md 5.2 B18); `@borrows` (B1); a `snakehead::fn` or a list as a traced host field (keep them in
  a Handle or a root tracer); traced fields of classes of another API; downcasting a host
  class to a script class (`isinstance` on a value that is not a union, see Unions); a host
  function returning a nullable pointer (`T | None`); no pyproject for the package (tests put
  `python/` on the path).

## Exceptions (planned)

**What is built (E1, step 1 of question 1).** The runtime part: `exceptions.hpp` has
`Function`, `Traceback`, `BaseException` with question 2's fields and CPython 3.14's built-in
classes (no groups); `fault()` and its family make the object of their kind's class
(`args = (message,)`, a `KeyError`'s `(key,)`) and still jump; cleanup records go on outward as
before, a host entry returns the object (`Outcome`, `enter`, `enter_each`; `guarded_call` and
`guarded_loop` stay, on top of them); the guards match by class (`except<A, B>`), set and put
back `handling`, and pass `__exit__` `(type, value, traceback)` where its `exit_` takes three;
`raise()` sets `__context__`; the returning raise family, `tb_here`, `enter()` / `activation`
and `snakehead/check.hpp`'s macros exist for C1; `fatal()` replaces the runtime's `abort` and
`exit` calls (status 1 for every kind, as an uncaught exception: the decision of
under a host the entry returns "stopped"; `restart()`). The
compiler is unchanged, so nothing a program does differs but the exit status of a fatal error.
Where E1 differs from the text below: a class's own attributes (`StopIteration.value`,
`SystemExit.code`, `OSError`'s) wait for C2, since `Any` is defined after the classes; `args`
and `notes` are kept as their heap objects (`args_`, `notes_`); a `MemoryError` fault has no
object (making one would allocate; M1 makes exhaustion fatal); the exception's own fields are
traced by `trace_object` for every subclass, since a class the compiler writes does not call its
built-in base's `trace_fields`; a fatal error on a pool worker ends the process (v5 step 5
decides what a waiter gets), and one in a job run on the caller's thread stops the caller's host
entry; script code run inside the caller's state (a job on the caller's thread, a host entry
entered from a cleanup while a fault unwinds) has the caller's fault, its object, the handled
exception and, for a job, the depth kept aside and put back (`save_outer`); `Job::result()`
raises the job's fault with its own object (a `KeyError` keeps its key); `host.h` gains `snakehead_stopped()` and `snakehead_restart()`, and
`snakehead_host_raise` is left for H1.

**What is built (C1, part 1: errors of operations are catchable; step 2 of question 1).**
`try_` holds a recovery record of its own (`detail::catching_faults`) and `try_finally` and
`with_entered` hold theirs as before: a fault that lands on one makes its object the pending
exception there (`detail::fault_to_pending`), so the except clauses, the finally and `__exit__`
see it as any other. The object keeps the fault's kind and message (`fault_kind_`,
`fault_text_`): an uncaught one is reported as the fault (its kind, message and place), and a
fault while it is handled has it as the report's context ("During handling"). The compiler knows CPython 3.14's whole built-in hierarchy (no groups): an except
names any class, a tuple of classes or nothing (bare: `BaseException`); `except ()` and a
clause that names no class are rejected at compile time; a built-in class is raised and
constructed with any positional arguments, boxed as `Any` (`snakehead::exception_with`;
keyword arguments are rejected at compile time, as CPython raises `TypeError`). The fault
model's rules are gone (no broad-except rule, no override contract: a call already tests what
an override raises). `effects.ml`'s raise sets hold the faults by class: the operation's own
(`ZeroDivisionError`, a float power's `OverflowError`, `IndexError`, `KeyError`, `AssertionError`,
`ValueError` of an enum, `RecursionError` for every call of the program's code since part 4), the methods the
runtime calls on objects (text dunders, `__eq__`/`__hash__`), function values given to
built-ins, and `Exception` for host functions and methods (what the host reports);
`--effects` and `.snki` say "may raise" with the classes and no longer "may fault".
**Part 2:** each built-in's classes, CPython's (`Effects.builtin_raises`, and `runtime_raises` by
the runtime function's C++ name; a conversion to int past 64 bits is none of them); the methods a dataclass
generates (`__eq__`, `__repr__`, `__hash__`, which have no HIR body) are nodes of the recursion
test, whose callees are what they run on the fields, and count their depth on a cycle (item
1: a dataclass nested through its fields raises RecursionError instead of overflowing the stack);
`x in s` hashes `x` on an empty set or dict as CPython does (item 5). The tables are a
claim the compiler trusts: after a `try`, a `with` or a generator loop, the test of the pending
exception is emitted only when Effects finds one may escape. So a class missing from a table
would leave a fault's exception pending where nothing tests it; the safety net is
`snakehead::onward_if_raised()`, emitted in place of that test, which sends such an exception on
outward as the fault it was (`raise_onward`: one cold branch). A missing class then changes only
the `--effects` report and what `@noraise` accepts. In a generator's body the net is
`onward_unless_closing()`, which leaves pending the `GeneratorExit` that `close()` delivers at a
yield (Effects does not count it); the net also follows a loop over a generator. Snakehead's own errors, not CPython's: a nan
hashed (`hash()`, a dict key, a set or frozenset element, alone or in a tuple) raises ValueError
(CPython tells a nan by its object, which compiled code cannot); a tuple holding a nan compared by
`sorted`, `list.sort`, `min` or `max` compares by value, with no error (since V1). `sum()` of floats without a float start is a
compile error that says `sum(xs, 0.0)` (SPEC.md 4.3 row 6), so its empty case raises nothing. **Part 3:** "fault" is
out of the compiler: the flag that an operation can fail (one of its raise set's classes, or a
conversion to int past 64 bits) is `fails` (`mfails`, `bfails`, `expr_fails`, ...), a standard module's
`@cpp(faults=...)` is `@cpp(raises=...)`, and the compiler's comments and the C++ comments it
writes say "error" (a "jump" in a generator's regions, where the runtime still longjmps); the
runtime's own names (`snakehead::fault`, `FaultKind`, `cleanup_on_fault`, `refault`) wait for the
conversion and C3. Every test is a macro of question 7 on a line of its own: `SNK_CHECK(line)`
after a call or an operation the flag reports, `SNK_RAISE(object, line)` for `raise X`, `SNK_PASS`
after a guard and after a bare `raise`; a user function, method, closure and module top with a
test has `static constexpr snakehead::Function fn_{name, file, def line}` (`"<module>"`,
`"<lambda>"`) and `SNK_FRAME(T)`, each guard's lambda with a test `SNK_FRAME(void)`, and a
standard module's code `SNK_LIB_FRAME` without `fn_`; a module with a test includes
`snakehead/check.hpp` in its global module fragment (the header form: its header). A
`with` gives `with_` the frame and its line (`snk_fn_`, for `__enter__` or `__exit__` raising); a
loop that closes its generator tests next() inside its guard, at the `for`'s line; a call that
may raise on a continuation line takes that line; `$start`, which the compiler makes, has
`SNK_LIB_FRAME`. So an
exception passing a frame's test gets the frame's traceback entry (question 3; nothing prints
them before E3). `SNK_FRAME` and `SNK_LIB_FRAME` take `...` (a type's template arguments hold
commas), and the lowering puts an object with a comma outside brackets in parentheses for
`SNK_RAISE`. The names the macros declare are escaped in a program (`fn_`, `snk_ret_`,
`snk_fn_`, `depth_`, `snk_onward_`, the macros' own). A generator's machines (`next()`, `body_k`, `finally_k`)
keep `if (snakehead::raised())`, whose exit also marks the generator finished, until C3 rewrites
them. **Part 4** (C1): every function, method, closure and lambda of the program and the
module's top count their depth, `SNK_ENTER()` under the frame (so such a function has
`fn_` and `SNK_FRAME` with no other test), and every generator's `next()` with
`snakehead::resume()`, which tests only the depth (close() and throw() resume a generator with
an exception pending); `Effects.counts_func` and `counts_meth` say which (not `stdlib/`, the
host's methods, `$start`; a function of `stdlib/` on a call cycle still counts). Each of them
has `RecursionError` in its raise set, so every call of one is followed by its test;
`--effects` leaves RecursionError out of its lines, the `.snki` summary keeps it.
`recursion_guard` is left only in the methods a dataclass generates, on a cycle (they are
runtime code and still fault). Until Q1, the runtime calls some of the program's code without a
test after it: a method of the list `Decls.runtime_called` (`__eq__`, `__hash__`, `__lt__`,
the text dunders, a value struct's operators) declares `snakehead::runtime_called snk_onward_;`
under its frame, before `SNK_ENTER()`, whose destructor sends an exception pending at its
return on as a fault (`onward_if_raised`): the exception then reaches the innermost guard as an
error of a runtime operation does, instead of the runtime going on with it pending (and calling
the program's code again, whose `enter()` would find it pending: a fatal error in a debug
build). Transitional, until Q1: that jump skips the destructors of the runtime frames it passes
(the `std::string` a container's repr builds in `str.hpp`, a dict probe's state), against 5.2
I1, as the runtime's own faults there already do; Q1 makes those loops test and return. A key
function given to `list.sort`, `sorted`, `min` or `max` needs no such form: those test after
each call and return with the exception pending, the list as it was (`sort_keyed_`), as
`map()` and `filter()` do after their function. (d) of question 4 is not built: every function counts. Transitional: a conversion to int past 64 bits (`int(1e300)`, until C9; int arithmetic wraps,
SPEC.md 3.3) stays a fault that no except clause catches: `fault_to_pending` leaves it one, the cleanups
run on its way out (a raise or a fault in a finally or `__exit__` there replaces it, as CPython's
would, with it as the `__context__`), a job's keeps it for `result()`, and it is not in the raise
sets; a generator's region drops a raise in its cleanup on such a fault's way out; `raise
KeyboardInterrupt` (or a subclass) was rejected at compile time until 4.6 was built (C8), as
`raise SystemExit` was until C6; the operator, `__str__` and host-virtual rules check
user classes only (a built-in raise inside those methods is not rejected until Q1 and H1); a
`MemoryError` fault has no object and goes on
outward everywhere; the uncaught report gives `Type: arg` for one
`str`, `int`, `float`, `bool` or `None` argument only (E3); a tuple clause's `as` variable has
the classes' nearest common base as its type.

**What is built (C2: exception objects and statements).** `e.args` is a
`tuple[Any, ...]` (`snakehead::exception_args`, `()` made at its first read). A class of the
program's with no `__init__` takes any positional arguments, boxed, as its args
(`exception_with<C>`); one with an `__init__` keeps its positional arguments as args before
`init_` runs (`exception_new`, BaseException.__new__'s rule: `Hir.exception_sites` records, by
allocation site, how many; each is read twice, so the lowering holds one that is not a name or a
literal in a temporary); `super().__init__(...)` that reaches a built-in exception sets them again
(`set_exception_args`, `()` for none). Where the class's `__init__` always does so (a top-level
`super().__init__(...)` before any return, reaching BaseException's or a base `__init__` that does
so in turn: `Check.init_sets_args`), the constructor boxes nothing. Otherwise its arguments are
boxed; where one is of a type an `Any` cannot hold, args stay `()` for that construction and a
cpython-may-diff warning says so. The escape analysis lets every argument of such a constructor
escape. `str(e)`, `repr(e)`, `print(e)`, f-strings and `%` of an exception (or of an
exception or None) follow BaseException's `__str__` and `__repr__` (KeyError's `__str__`) from
args (`exception_str`, `exception_repr` in `errors.cpp`), or call the program's `__str__` /
`__repr__` where the class or one above it defines one; where only a class below the static one
defines it, a test of each such class chooses (a local or `self` only; a `T | None` with one is
rejected). A value in args is shown as CPython shows None, bool, int, float, str, a `list[Any]`, a
`dict[str, Any]` and an exception; an object of another class as `object.__repr__` does (its own
`__repr__` is not reached through the box). `__cause__`, `__context__`, `__suppress_context__`
(read only) and `__notes__` (AttributeError before `add_note()`) are runtime reads; `add_note(s)`
and `with_traceback(tb)` (a traceback or None) runtime calls. `raise X from Y` evaluates X, then
Y (an exception, a class, which is called, or None), and raises `snakehead::with_cause(X, Y)`. A
bare `raise` in a clause with a name raises that object as before; anywhere else (a clause
without a name, a finally, also one inside a named clause, a function a handler calls) it is
`snakehead::reraise()`, which raises
`handling` again (SNK_PASS: no traceback entry, as CPython) or RuntimeError("No active exception
to reraise") at its line (SNK_REQUIRE). `sys.exception()` reads `handling` (a generator's own
since C3). The `as` name used after its clause is a compile error that says so (CPython:
NameError at run time). An `__exit__` that uses `exc_type` or `tb` has the three-argument `exit_`
(`const Descriptor*`, the exception, `Traceback*`), which `detail::call_exit` already passes; one
that does not keeps the one-argument form; `exc_type` reads as a type object (`__name__`, printed
as `<class 'KeyError'>`). Not in C2: writing `__cause__`, `__context__` or `__suppress_context__`,
`__traceback__` (built in E3, part 2), `StopIteration.value` and `SystemExit.code` (built in C6), an exception
`__init__` taking `*args` (rejected), printing `e.args` (an `Any`, rejected by 3.2's rule until it
is narrowed), and OSError's `[Errno n]` text.

**What is built (C3: generators).** The plan, as built:

- *An exception through a finally that yields suspends there.* The region machines already held
  a raised exception in `held_k` across a finally that is code of the machine; what could not
  be held was an operation's error, which the runtime still raises by a jump, caught by
  `cleanup_on_fault`, which ran the finally as a callback. `snakehead::region_step` replaces it:
  its record turns the jump into the pending exception (`fault_to_pending`, as `try_`'s record
  does), resets the region's `tstate_k` (the body's machine was left mid-way) and returns "the
  body ended", so the except clauses, the finally (which suspends with the error held),
  `__exit__` (given the error) and an inner generator's close act on it as on a raise. A try
  with only except clauses gets the record too (an operation's error raised where it was
  suspended in the try was not caught by its clauses before). Only an error that stays a fault
  (a conversion to int past 64 bits until C9; a `MemoryError` with no object) runs the old cleanup inside
  `region_step` and goes on outward.
- *A resumed generator gets back the exception it handles.* Each generator keeps `exc_`
  (CPython's `gi_exc_state`); an except clause or a finally with an exception that is code of its
  machine sets it and `handling`, and puts back the earlier value (`hprev_k`, `fprev_k`) when it
  ends, before a `break` or `continue` leaving it, and when a region's body ends (`hexc_k`);
  `resuming()` makes `exc_` the one being handled (or leaves the caller's, where it is null, as
  CPython's `_PyErr_GetTopmostException` walks past an empty frame) and `suspending()` puts the
  caller's back. A fault that lands on a region's record also puts back `hexc_k`, and the record
  itself `handling`. C2's compile error for a bare `raise` after such a yield is gone.
  `throw_into` raises the thrown exception with `exc_` as the one being handled (none before
  the generator starts, after it finished, or where it handles nothing: never the caller's, as
  CPython's `_PyErr_ChainStackItem`), so its `__context__` is what the generator handles where it
  is suspended (a yield from: the outer generator's). A finished generator lets go of `exc_`
  and its regions' and clauses' exceptions (`hexc_k`, `hprev_k`, `held_k`, `fprev_k`):
  `suspending()` calls its generated `snk_h_release()` (`holds_exc`). Past the depth limit a
  running generator is left running, so a re-entry there still raises ValueError.
- *Running, finished and the jumps.* While `snk_h_step` runs the state is `running_state`, so a
  resumption raises ValueError: the machine's first case (`case snakehead::running_state:`), not
  a test before it, which kept a loop over an inlined generator from keeping its shape (0.4 ns a
  resumption against 2.9). A jump past a generator's `next()` (an error caught further out) would
  leave it "running" for ever: each `next()` under way links itself, by a `RunningLink` in its
  frame, to the one running when it was resumed (`Context::running`), every recovery record
  notes the innermost, and a jump to a record marks those above it finished (`finish_running`)
  before `longjmp`, as an exception leaving them does. The link is two stores to the thread's
  context, which also kept an inlined loop from keeping its shape: a loop over a generator call
  calls `snk_h_next`, without it.
- *StopIteration and PEP 479*: `raised_out()`, where the machine leaves with an exception (a
  cold call on a path already taken only then; a test in `suspending()` cost every resumption
  of an inlined loop 2.5 ns), tests the pending exception's class and raises the
  RuntimeError with it as cause and context; the effects pass puts RuntimeError for it in the
  generator's raise set. The compile error is kept only where the body shows the escape (a
  `next()` or `send()` of its own outside every try that catches it). The `StopIteration` object
  is still made only where code can observe it (rule 2 of "Tasks, jobs and asyncio").
- *Values.* The field `sent` is an `S | None` (`sent_slot_t<S>`), None until `send()` sets it
  and after the yield takes it; `NothingSent<S>` is gone. (`x = yield v` was an `S | None`
  here; since the decision it is an `S`, `take_sent` raising TypeError for a
  None the target cannot hold.) `send()`'s
  TypeError, the ValueError of a running generator and `close()`'s RuntimeError are raised in
  the returning form, not faults.
- Not done: a user class's `__next__` (and `__iter__`) is not called by `next()` or `for` yet
  (calling `__next__` by name is rejected too), so "a user `__next__` may raise StopIteration"
  waits for the iterator protocol of classes. The machines still test `if
  (snakehead::raised())` and are not framed (C1 part 3), so their traceback entries wait for E3.
  Dropped generators are G1's.
- Cost (clang 21 on Linux, release, ns a resumption, a micro-benchmark of 10^7 resumptions,
  base 0.2 at f2536d77 against this): a loop over a generator call 0.42 against 0.42; through an
  `Iterator[int]` value 2.1 against 2.75 (the running link and the handled-exception test);
  a generator suspended in a try/finally 5.9 against 7.9 (also `region_step`'s handled
  exception); `send()` 3.0 against 3.9 (the None slot and the unstarted test).

**What is built (C6: small language items).**

- *`sys.exit(status)`* is a statement the checker makes a `raise` of `snakehead::system_exit(box)`
  (`exception_with<SystemExit>()` for no argument): SystemExit(status), with no args for None, as
  CPython's `sys.exit` makes it. The status is what typeshed's `sys._ExitCode` allows (an int, a
  bool, a str, None or a union of them; anything else, keyword arguments and more than one
  argument are compile errors). Used inside an expression it is a compile error (it raises,
  and Snakehead has no `NoReturn` yet). The narrowings and the count of 4.7 take a `sys.exit()`
  statement for the end of its block (`Check.is_sys_exit`, which resolves the name: `import sys
  as s; s.exit()` too). `raise SystemExit(...)` is no longer
  rejected (nor, since C8, is `KeyboardInterrupt`: "Interrupt checks" below). Uncaught, `run_main` ends the program with
  `system_exit_status` (CPython's `_Py_HandleSystemExit`): no report; 0 for no code or None,
  the int (a bool's 0 or 1), otherwise `str(code)` on stderr and status 1. A host entry is not
  changed (9.4 C2 is open).
- *`SystemExit.code`* is `int | str | None` as typeshed types it (`exception_code`, from args as
  CPython's `__init__` sets it); a code the union cannot hold (a bool, a float, the tuple of
  several arguments) raises TypeError where it is read, a run-time difference (the PR's decision
  item). *`StopIteration.value`* is `Any` as typeshed has it (`exception_value`: the first
  argument, or None). A generator's end gives `next()`, `send()` and `throw()`
  StopIteration(value) for a return value that is not None (`Iterator::stop_args`, a virtual
  with a null default; `Generator<Y, S, R>` boxes `returned`), and a later `next()` one with no
  value; a return value an `Any` cannot hold (a `list[int]`, a value dataclass) gives no value.
- *`return` / `break` / `continue` leaving a `finally`* stay compile errors; `in_finally` is the
  number of loops around the clause, so a `break` or `continue` of a loop inside the clause is
  accepted, and a function defined in the clause has its own scope (a `return` there was already
  accepted).
- *`typing.cast(T, x)`* (`from typing import cast`): accepted only where x's type after narrowing
  is a subtype of T by the class and union rules (a subclass to a base, not a Protocol; a value
  to a union or an Optional holding its type; a union to a wider union; a Literal to its type),
  and then compiled as the assignment to a T. Rejected: from or to Any, int to float and bool to
  int (CPython keeps the value, which prints otherwise), and a cast to the type x has already
  (mypy --strict's `warn_redundant_casts` rejects it too).
- *`snakehead.narrow(T, x)`* (`from snakehead import narrow`; the support package's function
  under CPython): `Builtin Narrow T`, lowered by x's type to `narrow_any_int` ... `narrow_any_object<T>`
  (an Any: int, float, bool, str, list, dict or a class), `narrow_object<T, U>` (an object or
  None, T a subclass or a base of its class: `D | None` to `Base` tests None only),
  `narrow_member<K>` (a union of int, float, bool, str, None and classes, T a member) or
  `narrow_member_object<K, T>` (T a subclass or base of the one class member related to it;
  several related members are not supported yet). An upcast of a non-optional object is the
  assignment. Each returns x as the T or raises TypeError("expected T, got
  U"), the support package's text. A value whose static type is T already is given back; one
  that can never be a T (a Square for Circle, an int for float) is a compile error, since the
  call always raises. Not built: an Enum T, a union with other members. An Any holding a bool
  narrowed to int raises TypeError (an int cannot hold the bool CPython gives back), as reading a
  bool narrowed to int out of an Any does; `narrow(int, b)` of a `bool` value is typed int, as
  mypy types it, and gives 1 or 0 (a cpython-diff warning: it prints as an int). Types are
  compared with `equal_ty` and classes by `==` (a class record is cyclic). `send(None)` to a
  generator whose send type is None now compiles (a `nullptr_t` overload of `snakehead::send`).
- *`int ** int`*: a constant negative exponent gives a float (before C6). The type for an
  exponent whose sign is not known when compiling waits on decision 5; until then it is
  an int, and a negative exponent raises ValueError at run time (`ipow`). *`sum()` of floats*
  without a float start was done in C1 part 2.

The rest is a design note, not a description of what is built. It is task P1,
for the decisions as SPEC.md sections 3.1, 4, 5.2, 7.4, 7.5 and 8.1 have them in
(read at 68cfb0b9: no row of 4.3's table stops the program any more except rows 17 and 18
and the nan sort until Q1, since resolved: CPython's sort, `listsort.hpp`; generators alive at a normal program end are closed; `dict`, `set`,
`list` and `str` move to the engine; replaced, : they are Snakehead's, in `snakehead/`, SPEC 5). The tasks E1, E3 and C1 to C3 follow it; "What
each task takes" at the end says how. Section numbers are SPEC.md's. The file names
`errors.hpp`, `errors.cpp`, `report.cpp` and `generators.hpp` are those task A0 gives
the parts of `core.hpp` and `core.cpp`.

This is the third version, after two rounds of independent review (the pull request has both).
No choice changed; the reasons for questions 1 and 4 did after the first round, with the
measurements, and the second round made (d) of question 4 exact about host calls, counted how
much code it covers, and placed the conversion against the containers' plan.

The choices, one line each:

| | Question | Choice |
|---|---|---|
| 1 | How an error becomes a catchable exception | The pending exception everywhere: a failing operation makes the object, leaves it pending and returns; generated code tests after it. No `longjmp` for an exception |
| 2 | The exception object | A heap object with `args`, cause, context, notes and traceback as fields; made by ordinary code at the failure, since nothing jumps there |
| 3 | The frames of a traceback | An entry added as the exception passes each frame's test, from constants the compiler writes (function, file, line). No shadow stack, no return address |
| 4 | The depth count | A counter in the runtime context, counted at every user function's entry and exit, and left out by the compiler where it proves the nesting ((d) below); it shares no record, there being none |
| 5 | Fatal errors | One `[[noreturn]] snakehead::fatal(kind, text)`; a `longjmp` only here, to the host entry; status 1 |
| 6 | The order of checks | Every operation that can raise is a C++ statement of its own, followed by its test, in Python's order; nothing is left for the C++ compiler to order |
| 7 | The spelling of a test (after the reviews) | One macro line a test (`SNK_CHECK(line)`, `SNK_REQUIRE(ok, line)`), and one `SNK_FRAME(T)` line a function that says what a failed test returns (`SNK_ENTER()` under it where the frame counts its depth); no `goto` |

### What was measured

Prototypes, kept outside the tree (their sources, the patch scripts and the run scripts are
attached to the pull request that added this section): hand-patched copies of the C++ that
`snakehead cpp --no-modules` writes for `tests/corpus/aobench.py` and for `ops.py`
(a program written for this, below), a one-file form of `tests/hosts/reentry` (its script, its
mock host and its driver), and `micro.cpp`, hand-written against the
runtime. The copies were rewritten into the shape the pending model needs (a statement per user
call and per operation that can raise) and carry macros that select a mechanism at compile
time. In the pending variants the operations really return at a failure (`p1.hpp` has returning
forms of the float and int divisions, `sqrt`, `int()`, the list index and the dict lookup); in
the others they are the runtime's own, which jump. Built against the runtime of `0.2` at
96d88da4 with the driver's flags without debug information: `-std=c++20 -O2 -ffp-contract=off
-fno-exceptions -fno-rtti -DSNAKEHEAD_NO_MODULES`; MSVC `/std:c++20 /O2 /GL /fp:precise /EHs-c-
/GR-` with `/LTCG`; Emscripten adds `-sSUPPORT_LONGJMP=wasm`.

Toolchains: on Windows 11, clang 18.1.7, clang 23.1.6 and MSVC 19.43; under WSL2 on the same
machine, clang 18.1.3, g++ 13.3.0 and Emscripten 4.0.9 run by node 24.4. Each number is the
best of 9 runs (nodes: 11 or 15), the variants run in turn. Between two runs of the same
executable the best differs by about 3% on Windows and 5% to 6% under WSL and node; between
two sessions under WSL the same executable differed by up to 15% (nodes, clang: 43.3 and 36.6
microseconds), so a WSL row is compared only inside one session.

The variants:

- **today**: the generated code as it is. Errors of operations jump (`longjmp`), functions on a
  call-graph cycle count depth, a `try` without `finally` has no recovery record.
- **count**: a depth count in every function (the shape of `snakehead::recursion_guard`), errors
  still jump. Question 4 alone.
- **frames**: the jump model with a traceback: a frame record pushed and popped in every
  function (an array of `{function, line}`, whose height is the depth), the line stored into it
  before each statement that calls or can raise, and a recovery record in every `try`.
- **pending**: the pending model as 4.3 words the count: the depth count in every function, a
  test of the pending exception (`if (pending) { add the traceback entry; return; }`) after
  every user call and every operation that can raise, operations that return at a failure, no
  record in any `try`, `with` or generator region.
- **pending, leaf rule**: the same, but a function that can start no other activation counts
  nothing, and a call of such a function that raises nothing has no test (point 2 for the
  owner).
- **tests only**: the pending model's tests without any count.
- **(d)**: the copy of each function that option (d) of question 4 runs when the nesting is
  proven: no count, and no test after a call that can raise nothing but `RecursionError`. In
  aobench and ops every function has such a copy, and the one compare `main` would make is left
  out; in nodes `update()` makes the compare on every call.

**aobench** (float arithmetic in small functions), 128 x 128 pixels, 2 x 2 subsamples: 41.4
million activations, 29.4 million of them of `Vec`'s five operator methods, which call nothing;
54.9 million tests in "pending". Time of `render`, each variant against today's code:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| today | 105 ms | 98 ms | 104 ms | 133 ms | 120 ms | 136 ms |
| count | +12% | +11% | +3% | +10% | +9% | 0% |
| frames | +16% | +27% | +21% | +16% | +13% | +7% |
| pending | +21% | +22% | +15% | +21% | +16% | +19% |
| pending, leaf rule | +13% | +16% | +13% | +12% | +10% | +3% |
| tests only | +6% | +7% | +9% | +5% | +2% | -8% |
| (d) | +5% | +4% | +3% | +4% | +3% | -9% |

The rewriting into one statement per call alone is -1% to +1%. The -8% and -9% on WebAssembly
came out the same in two sessions, so they are an effect of the code's shape in the engine,
not run-to-run noise.

**"count" and "tests only" do not add up to "pending".** Pending costs 3 to 6 points more than
their sum natively and 28 points more on WebAssembly. One cause was found: with the tests in
it, `Vec.normalized()` is no longer inlined into its callers (clang 23's assembly of
`ray_sphere_intersect` has the call in "pending" and not in "count"). Forcing it inline brings
the excess to about nothing with clang 18 on Windows (+17% for pending, against 12 + 4) and
with g++, but not with clang 23, clang on Linux or WebAssembly (+20%, +18%, +14% for pending,
against 10 + 4, 8 + 2 and -1 - 9). What else is at work there was not found; one candidate is
that every test's exit path also has to decrement the count. So the per-event figures (about
0.3 ns for the count, 0.1 ns for a test) hold for each alone and not for both together, and
"tests only" is not used below as a bound for anything: (d) was built and measured instead.

**ops** (operations that can raise, `try` and generators; written for this, since the corpus
has no such program that runs long enough to time: `tests/corpus/paths.py` and `app.py` run
once, in microseconds). Four parts: list indexing with `//` and `%`; a dict counted up with `in`
and `d[k] += 1`; a `try`/`except` around a call that raises a user exception once in 1024
times and a `try`/`finally`, per iteration; two generators consumed by `for`, one suspended
inside a `try`/`finally`. 15.2 million activations (10.2 million of them resumptions), run
with `n = 10000`:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| today | 206 ms | 206 ms | 242 ms | 214 ms | 196 ms | 509 ms |
| count | +8% | +3% | +1% | +4% | -2% | +4% |
| frames | +28% | +31% | +20% | +26% | +22% | +14% |
| pending | -22% | -24% | -26% | -18% | -24% | -6% |
| (d) | -27% | -30% | -27% | -23% | -25% | -9% |

The total hides what gains and what loses. "pending" against today's code, by part:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| list indexing with `//` and `%` | +9% | -1% | -5% | +7% | 0% | +2% |
| dict lookups and stores | +5% | +1% | +6% | -1% | -1% | +3% |
| the two `try` statements | -59% | -60% | -56% | -54% | -54% | -19% |
| the two generators | -31% | -30% | -32% | -28% | -29% | +4% |

So the operations themselves cost nothing to a little in the returning form (-5% to +9%; the
rewriting into one statement per operation alone gives +10% for indexing with clang 18 on
Windows, and +4% to -7% with the others), and the whole gain is the recovery records that the
`try`/`finally` and the generator's region lose. In milliseconds with clang 18 on Windows,
today / pending / frames: 72.7 / 79.1 / 74.4, 16.1 / 16.8 / 16.4, 51.5 / 21.0 / 98.7, 63.7 /
43.8 / 71.8; the jump model is slower because the `try`/`except` gains a record.

**nodes** (one activation of 4 to 5 ns per node, entered from the host), 10,000 nodes, 600
frames, microseconds per frame, one recovery point per frame:

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| today | 35.1 (*) | 37.8 (*) | 36.6 | 41.2 | 281 |
| count | +4% | +6% | +16% | +4% | +4% |
| frames | +10% | +19% | +18% | +9% | +5% |
| pending | +4% | +11% | +15% | +2% | +3% |
| (d): one compare in `update()` | +1% | +8% | +10% | -1% | +2% |

(*) both Windows columns with the recovery records' frame field cleared (below); with the
runtime as it is, 46.9 to 49.5 (clang) and 48.1 (MSVC), of which 10 to 14 microseconds are the
7.6 faults a frame that this program raises, each two `longjmp`s (and the variants are then +4%,
+10%, +6% and +3% with MSVC, diluted by that). In an earlier session under WSL the three
variants were +11% to +19% (clang) and +10% to +12% (g++). So a program that is one small
activation per call pays 2% to 19% on Linux for the count and its test, as its per-event cost
predicts (0.3 ns on 4 ns), and 4% to 11% on Windows.

The host entry of each `update()`, three ways (today's code, microseconds per frame): one
recovery point per frame 49.1 (clang 18, Windows), 49.4 (MSVC), 43.3 (clang, Linux), 40.5
(g++), 287 (wasm); a recovery point per call (`guarded_call`) 95.8, 101.8, 95.0, 85.1, 321; an
entry per call that pushes no record, inside one record for the frame, 65.6, 60.5, 60.8, 52.3,
307.


**The pieces** (`micro.cpp`), nanoseconds:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| a `try` with no record, per entry | 0.0 | 0.0 | 0.0 | 1.4 (*) | 0.1 | 0.4 (*) |
| a `try` with a recovery record (`setjmp`, push, pop), per entry | 4.6 | 4.8 | 5.5 | 6.0 (*) | 4.8 | 4.5 (*) |
| raise and catch, pending, through 0 / 1 / 10 frames | 25 / 38 / 169 | 25 / 39 / 170 | 34 / 47 / 209 | 30 / 49 / 234 | 34 / 60 / 275 | 239 / 271 / 441 (**) |
| raise and catch, `longjmp` and the same objects | 54 / 71 / 207 (***) | | | 50 / 71 / 247 | 54 / 81 / 283 | 396 / 409 / 577 (**) |
| the `longjmp` alone | 29 / 30 / 41 (***) | | | 19 / 21 / 20 | 19 / 18 / 19 | 242 / 252 / 251 (**) |
| `xs[i]`: no return at the failure / a flag read after / the result says so | 0.46 / 0.69 / 0.46 | 0.47 / 0.70 / 0.46 | 0.50 / 0.68 / 0.49 | 0.54 / 0.81 / 0.51 | 0.55 / 0.75 / 0.55 | 0.62 / 1.08 / 0.62 |
| `a / b` (float): the same three | 1.06 / 1.07 / 1.05 | 1.05 / 1.05 / 1.05 | 1.04 / 1.04 / 1.03 | 1.18 / 1.17 / 1.18 | 1.15 / 1.16 / 1.13 | 1.15 / 1.48 / 1.12 |
| `x in xs`, a user `__eq__` per element: today / counted and tested | 1.17 / 1.45 | | 1.16 / 1.41 | 1.22 / 1.50 | 1.52 / 1.56 | 0.52 / 0.98 |

"The same objects": the exception and one traceback entry (an object of three words) per
frame, allocated on the collector's heap. (*) the whole iteration, the compiler having folded
the loop's body; the other columns subtract a loop without the `try`. (**) with the runtime's
capture of the JavaScript stack taken out of `raise()` and of the fault path; with it, as `0.2`
is, every raise or fault on WebAssembly costs about 25,000 ns, whatever the mechanism. (***)
with the frame field of the recovery record's `jmp_buf` cleared after `setjmp`, which makes
`longjmp` a restore of registers. As `0.2` is, a `longjmp` on Windows runs the system's
unwinder and costs 800 ns or more (measured 800 to 1430 with the three Windows compilers);
5.2 I1 already forbids what that unwinding would be for, so the cost is avoidable, and it is
not held against the jump model here. (On `0.2` as it is, the one line in `push_recovery` takes
nodes from 49.5 to 35.4 microseconds a frame; it writes a field of the C runtime's
`_JUMP_BUFFER`, which is declared in `<setjmp.h>` but is no documented interface: point 11 for
the owner.)

**The driver's default build** (`-g -DSNAKEHEAD_DEBUG`, tail merging off; clang 18, Windows), where
the pending model's debug check runs at every function entry and before every operation that
can raise (question 1): aobench 104 ms today, pending +20% without the check and +21% with it,
(d) +6% and +9%; ops 205 ms today, pending -21% and -20%, (d) -26% and -27%.

**Code size** (the `.text` of the program's own object file, bytes; today / pending / (d)):
aobench 13541 / 15638 / 14187 (clang 18, Windows), 13788 / 15862 / 14412 (clang, Linux), 12745
/ 15748 / 13944 (g++): 2.1 to 3.0 KB more for 59 tests and 14 entries, 30 to 40 bytes each. ops
16494 / 16109 / 15832, 16424 / 15880 / 15735, 18136 / 17569 / 16815: smaller, the guards'
instantiations with records being gone. Compile time of the program's source did not change
(0.83 s both ways for aobench, 0.87 and 0.85 s for ops; the runtime's headers are most of it).

**The order of two operands** (question 6): `both(first(x), second(x))`, where both fail, at
`-O2`. The right one fails first with MSVC, with clang on Windows and with g++; the left one
with clang on Linux and with em++.

**CPython 3.14.4**, for the rules of question 3: a bare `raise` adds no entry for its own
frame, also in a function a handler calls (whose caller then adds one at the call's line);
`raise e` adds a second entry for the frame that caught `e`; an exception that passes a
`finally` or a `with` has one entry for that frame; one raised by `__exit__` has the frame's
entry at the `with` line; a `RecursionError`'s innermost entry is the caller's line of the call
that went too deep; an entry names the function by its plain name (`boom`, not `K.boom`).

**The size of the conversion** question 1's choice asks of the runtime, by two rough scripts
(this note's and the reviewer's; names are matched as text, so these are orders of magnitude):
110 to 137 calls of the `fault` family in 82 to 94 functions; by the runtime's own call graph
about 230 functions can then raise, and about 440 calls of them inside the runtime need a test
(an overestimate: `Int`'s overflow checks, which P2 turns into promotions, are in it). The
operators among them, which have no place for a test in today's spelling: `list::operator[]`,
the tuple's, `dict::operator[]`, `Int`'s `operator%`, and the dict and set iterators'
`operator!=`.

**How much code (d) covers.** aobench and ops are its best case: every function qualifies.
Counted over the sources with a script (`dcover.py`: Python's `ast`, calls resolved by name and
by the annotations, so an approximation of what the compiler would find; static call sites,
not calls made):

| | functions | qualify | call sites of user functions: no count and no test / an entry compare / counted and tested |
|---|---|---|---|
| `tests/corpus/` (5 programs) | 37 | 100% | 100% / 0% / 0% |
| `tests/cases` (109 files) | 1095 | 88% | 53% / 29% / 17% |
| `tests/hosts` (26 files) | 201 | 96% | 83% / 3% / 12% |
| `tests/modules` (18 files) | 72 | 97% | 94% / 0% / 5% |

What does not qualify there: functions on a cycle of the call graph (20 in `tests/cases`),
calls through a value (a parameter that is a function, a stored closure) and calls of a method
a subclass overrides (60 functions have one), and whatever calls those. The script is
optimistic in two ways (an operand whose class it cannot tell is taken for a built-in type; a
name imported from another module is taken for runtime code) and knows nothing of the rule for
host calls that re-enter (question 4). None of these files is a game script, where methods the
host calls, overridden methods and callbacks held as values are the rule: there every method
the host enters makes the entry compare (the nodes row), and code that calls through values
pays the full count and test (the "pending" rows: about 0.3 to 0.5 ns per activation, +15% to
+22% on a program of nothing but small calls). So the "(d)" rows are what the best case gives,
not an expectation for a game.

**Not measured:** the share of (d) in a real game script, and by calls made instead of call
sites; Linux and WebAssembly outside WSL2 and node; arm64 and Android; MSVC without
`/GL`; the counting copy of (d) and its entry compare in a program with recursion (only the
copy that does not count, and the compare in nodes); the real exception object (`args`, the
chain), only a stand-in of the same allocations; guard pages for native stack exhaustion; the
cost of the test after a user method in a real container operation (only the loop of
`micro.cpp`); a module of the size of a real game script, for code size.

**Memory (M1, SPEC.md 4.3).** `core.hpp` has the rule's two pieces. `check_request(cpython_bytes,
own_bytes)`, inline at the operation's line: above `max_request` (`2**60`) bytes as 64-bit CPython
asks for them, `MemoryError()` with no message (`detail::request_refused`, reported at the caller's
line as `fault_overflow` is); beyond `snakehead::gc::space_bytes` (the collector's reserved range,
the largest object it could ever make) the fatal error `out of memory` at once. Sizes are
`request_bytes(count, unit)`, which saturates at `UINT64_MAX`, so no product wraps under a limit.
The repetitions call it before they allocate and then reserve the whole result in one step (a
list no longer doubles its way up): `list` (8 bytes an element for CPython, the slot's size for
the heap), `str` (an inline test on the UTF-8 bytes against the heap's range, then the out-of-line
`detail::repeat_overflows` for CPython's `OverflowError` past 2\*\*63 - 1 code points and the
PEP 393 width), `bytes` and `bytearray` (`bytes_fit` in `bytes.cpp`, its fault deferred as the
other construction errors are). The collector's `out_of_memory` status (`gc_failed`) is the fatal
error, so a fault never lacks its object for memory any more. The low-memory warning is
`set_low_memory` / `memory_figures` / `check_low_memory` (`core.cpp`; C entries in `host.h`):
`collect_step()` and `collect()` check after their work, once for each finished mark, at depth 0.
Effects (`effects.ml`, `arith_raises`): `s * n` and `b * n` raise `MemoryError` and `OverflowError`,
`ba * n` and `xs * n` `MemoryError`, `bytes(n)` `ValueError`, `MemoryError`, `OverflowError`,
`bytearray(n)` `ValueError`, `MemoryError`.

### 1. How an error becomes a catchable exception

**Options.**

- **(a) Jump.** A failing operation makes the exception and `longjmp`s to the innermost
  recovery record, which turns it into the pending exception (4.7 allows it). Operations stay
  as they are, `[[noreturn]]` at the failure, and the runtime's 110 to 137 raise sites keep
  their shape. But every `try` then needs a record, where today a `try` without `finally`
  pushes none, and the jump skips the frames between, so their traceback entries must come
  from somewhere else: a shadow stack, pushed and popped by every function.
- **(b) Pending.** A failing operation makes the exception, leaves it pending and returns a
  value nobody uses; generated code tests for a pending exception after each operation that
  can raise, as it already does after each call that can raise a user exception, and leaves
  the frame through the same path.
- **(c) Both**, by operation: 4.7 allows it, and it is how the tree gets from today's code to
  (b) (below), but as an end state it pays for both: the records of (a) and the tests of (b).

**Choice: (b).** Nothing jumps for an exception. The `longjmp` stays for fatal errors alone
(question 5), which only host entries catch.

**Why, on what evidence.**

- **A `try`, a `with` and a generator's region cost nothing to enter under (b), and a record
  each under (a)** (4.5 to 6 ns). That decides ops, the one program here that has them in its
  loops: pending is 18% to 26% faster than today's code natively (6% on WebAssembly), the jump
  model with its frames 20% to 31% slower (14%). `try: d[k]` / `except KeyError` in a loop is
  ordinary code since .
- **The traceback is free under (b) and costs every call under (a).** An exception that leaves
  every frame through a test can record that frame there, on the cold path (question 3). The
  jump model's frame records cost 13% to 27% on aobench natively (7% on WebAssembly) and 5% to
  19% on nodes, and nothing takes them out: a record is needed in every frame an exception
  might cross.
- **What (b) costs on the hot path is mostly the count, which can be left out.** Pending as
  4.3 words the count is +15% to +22% on aobench, as much as "frames" (and more on
  WebAssembly: +19% against +7%), and +2% to +15% on nodes. With (d) of question 4, which the
  specification allows without a change, it is +3% to +5% on aobench (-9% on WebAssembly) and
  -1% to +10% on nodes. The shadow stack has no such way out. Without (d), the two models cost
  about the same on call-heavy code, and (a) is the cheaper one on WebAssembly.
- **Generators:** an exception that passes a `finally` with a `yield` must suspend there
  (7.4). Under (a) that `finally` runs as a callback inside the guard that caught the jump
  (`cleanup_on_fault`), which cannot suspend; names it as C3's risk. Under (b) the
  `finally` is code of the enclosing machine, as it already is for user exceptions
  (`genregions.ml` holds one across a `finally` in `held_k` today), and `cleanup_on_fault`,
  `finally_on_unwind` and the fault path of every region go away.
- **5.2 I1 stops binding the raise** (question 2), and **an exception never crosses a host
  frame by a jump** (5.2 I3, B4), because it never jumps at all.
- **Not a reason:** the cost of one raise. With the same objects made and the cheap `longjmp`,
  the pending model takes 25 to 41 ns where the exception is caught in the raising frame and
  the jump model 46 to 62 ns; through ten frames 169 to 294 ns against 207 to 449 ns. The
  pending model is no slower, and neither figure matters beside the others here.

**What (b) costs, which (a) does not.**

- **The conversion.** Every place that raises changes from "does not return" to "returns a
  value nobody uses", and every caller of such a place, in the runtime too, must test: 110 to
  137 sites in 82 to 94 functions, and a few hundred calls inside the runtime (above). It
  reaches into the lowering, since some raising operations return a reference or are operators
  ("The forms" below). Under (a) none of that work exists. It is several tasks' worth, spread
  over files that tracks Q and C own, and with the containers moving to the engine (5,
  decided; replaced, : they are Snakehead's, in `snakehead/`, SPEC 5) the part of it in `list.hpp`, `dict.hpp` and `str.hpp` is no longer a
  mechanical edit of Snakehead's headers but part of how the core's containers report a failure
  (plan Q0).
- **A test left out is silent in a release build** (the code runs on with the unused value),
  where a jump cannot be missed. Three rules bound it, and what a release build does beyond
  them is point 8 for the maintainer:
  1. **The test follows the operation before any use of its result** (question 6, rule 2),
     and where the operation yields a value, the unused value is the type's zero, never read
     before the test; where it yields a place (an element, a slot), the failure is a null
     pointer that the test itself reads.
  2. **Debug builds check it:** with `SNAKEHEAD_DEBUG` (the driver's default build), every
     operation that can raise and every function entry first check that nothing is pending and
     stop with the place if something is (`snakehead::detail::expect_clear()`), so a missing test
     fails at the next operation, in the test suites. Measured at 1 to 3 points on aobench and
     ops.
  3. **A runtime function that can raise says so** in its declaration (a `SNAKEHEAD_RAISES` marker
     that expands to nothing, and `[[nodiscard]]` where its result is the status), so that a
     review and a script can find callers that do not test.
- **Code size:** 30 to 40 bytes for each test that has an entry to add, +2 to +3 KB on aobench;
  a module with records to lose gets smaller (ops).

**The forms.** `snakehead::raised()` reads `context.raised`, as today. Where the operation's own
result can say it failed ("fused"), the test costs nothing measurable (0.46 against 0.46 ns);
where a flag is read after it, 0.2 to 0.5 ns.

```cpp
// x = xs[i] // d                              (line 13 of shapes.py, in area())
const snakehead::Int* t1 = xs.at(i);               // null: IndexError is pending
if (t1 == nullptr) [[unlikely]] {
    snakehead::tb_here(&fn_, 13);                  // this frame's traceback entry (question 3)
    return {};                                 // in a guard's body: return;
}
snakehead::Int x;
if (!snakehead::floordiv(*t1, d, x)) [[unlikely]] {   // ZeroDivisionError is pending
    snakehead::tb_here(&fn_, 13);
    return {};
}
```

The operations that return a reference or are operators today need a new spelling, which the
lowering (`lexpr.ml`, `lstmt.ml`) writes; this is part of the conversion, not of the runtime
alone:

- **A read of an element** (`list::operator[]`, the tuple's, `dict::operator[]`): a pointer to
  the element, null at a failure, read once into a value before anything else runs. No shared
  dummy element: a failed read must not hand out a place that can be written.
- **A store** (`xs[i] = v`, today `xs.store(i) = v`): an operation that takes the value,
  `xs.assign(i, v)`, with the check, the write barrier and the result in one; no reference
  leaves it.
- **`xs[i] += f()`** is a read, then `f()`, then a store, each with its own check, as CPython's
  `BINARY_SUBSCR` and `STORE_SUBSCR` are: the index is checked again at the store, and no
  pointer into the list is held across `f()` (which may grow or empty it). The same for
  `d[k] += f()`: a lookup, then a store.
- **`//`, `%`, `/`, `**`, the shifts** with an operand that is not a constant: functions whose
  result says whether they failed (`snakehead::mod(a, b, out)`), not `Int`'s operators; a constant
  divisor that is not zero keeps the operator, which then has no check to make.
- **A loop over a dict or a set that changed size:** the range-`for` stays; the iterator's
  `operator!=` leaves `RuntimeError` pending and ends the loop, and the lowering tests after
  the loop statement, with the `for`'s line.
- **Everything else, and every call:** the flag form.

**From today's code to (b)**, in three steps, with what each kind of recovery record does in
each:

1. **E1, the compiler unchanged.** The runtime gets the objects and the returning `raise`
   family. `fault()` and its family keep jumping, and now make the exception object (its class
   from the kind, its `args` from the text; `fault_key` passes the key itself, so that
   `e.args[0]` is the key and not its repr). **A cleanup record** (`try_finally`, `with_`, a
   region's) runs its cleanup and goes on outward with `refault()`, exactly as today: the
   unchanged compiler writes a test after a guard only where `Effects.stmt_raises` is not
   empty, so nothing may be left pending at one. **A host entry's record** ends the jump and
   returns the object. Nothing a program can do differs from today (the compiler still rejects
   `except KeyError`), which is what "the suites still pass with the compiler unchanged" needs.
2. **C1.** The lowering writes the test after every operation that can raise and after every
   guard, so a pending exception can now sit anywhere. From here on a cleanup record makes the
   jump the pending exception, runs its cleanup and returns, and `try_` holds a record too,
   where a jump becomes pending and the `except` clauses see it. The record in every `try` is
   the transition's cost (4.5 to 6 ns each), not the end state's.
3. **The conversion.** The jumping sites become returning ones, operation by operation, with
   the lowering's spelling where the form changes. When the last is gone the records leave
   `try_`, `try_finally`, `with_` and the regions, and `fault()` is deleted.

What waits for step 3: a traceback has the frames a jump skipped only once the sites that can
jump are converted, so E3's comparison of whole reports waits; a generator can hold an exception
at a `yield` in a `finally` only without `cleanup_on_fault`, so C3 waits. What does not: C1's
`except` clauses and C2's objects work in step 2, given step 1's `fault_key` and the other
sites whose `args` are not one `str` (there are few: `KeyError`'s key at four sites of
`dict.hpp`; the rest carry a text). has no task for step 3: see "What each task takes".

### 2. The exception object

**Options.** (a) Today's shape, widened: the kind and a text kept in the runtime context, and
the object made only where a handler binds it. (b) A heap object made at the raise, with
CPython's attributes as fields.

**Choice: (b).** `except E as e`, `raise ... from`, `__context__`, a traceback that grows as
the exception travels, and one object reaching several waiters (9.4 C6) all need an identity
from the first moment.

```cpp
struct Function {                 // a constant the compiler writes, one per user function
    const char* name;             // "area", "<module>", "<lambda>", "<genexpr>"
    const char* file;             // the Python file, as the program was built
    std::int32_t line;            // of the def
};

struct Traceback : Object {       // tb_next, tb_lineno; no tb_frame (4.2)
    Traceback* next;
    const Function* function;
    std::int32_t line;
};

struct BaseException : Object {
    tuple_of<Any> args;           // the constructor's arguments (BaseException.__new__)
    BaseException* cause;         // __cause__
    BaseException* context;       // __context__
    Traceback* traceback;         // __traceback__: the outermost entry, or null
    list<str> notes;              // __notes__: no object until add_note()
    bool suppress_context;        // set by `raise ... from`
};
```

- A class's own attributes are fields of its class (`StopIteration::value` and
  `SystemExit::code`, each an `Any`; `OSError`'s), and every built-in class is a C++ class with
  a descriptor, in CPython's hierarchy, so that `except LookupError` is today's `is_instance`.
  The exceptions that are Snakehead's own since (4.3's rows 7, 10 to 12, 14, 15, 20 to 23) are
  objects of CPython's classes with the texts 4.3 proposes: nothing sets them apart here.
- `str(e)` and `repr(e)` are computed from `args` by CPython's rules when asked for; no text
  is kept. A raise of the runtime therefore only makes `args`: `KeyError(key)` boxes the key
  (the key escapes, 5.1), `IndexError("list index out of range")` holds a `str`.
- **5.2 I1.** The raise does not jump, so it is ordinary code: `raise_key_error(key)` allocates
  the object, boxes the key, stores `args`, sets `__context__` and leaves it pending, and
  returns. The collector does not run inside a call (5.2 I2), so nothing made there can be
  reclaimed half-built. What I1 still constrains is a fatal error's jump, which can come out of
  any allocation: the raise path holds nothing with a destructor while it allocates (a message
  is a `snakehead::str` or a buffer on the stack, never a `std::string` live across `make`), as the
  runtime's own types already guarantee (5.2 A2). `fault_built`, which stages a `std::string`
  before the jump, goes away at step 3.
- **What a raise costs:** the object (six words of fields), its `args` cell, and one
  `Traceback` per frame passed: 25 to 35 ns natively, and 13 to 25 ns per frame (240 ns and 20
  ns per frame on WebAssembly without the JavaScript stack), measured with a stand-in (today's
  one-field exception and an entry of three words; the `args` cell is not in that number). A
  raise of the runtime whose `args` are constant may share one `args` cell made at first use.
  `@noalloc` is judged on paths that do not raise (4.5), so none of this breaks a claim.
- **The pending exception and the one being handled** are two fields of the runtime context:
  `raised` (pending, as today) and `handling` (what `sys.exception()` reads, what a bare
  `raise` raises again, and what a new raise takes as its `__context__`). A guard sets
  `handling` when a clause takes the exception or a `finally` or `__exit__` runs with one in
  flight, and puts the earlier value back when the clause ends; a generator or coroutine keeps
  its own across suspensions (4.2), as a field, swapped in and out at each resumption.
- **What the collector must see:** `raised`, `handling` and every shared `args` cell are roots
  of the runtime; a generator's `held` exceptions and its own `handling` are traced fields; an
  exception's `args`, `cause`, `context`, `traceback` and `notes`, and a `Traceback`'s `next`,
  are traced fields. An exception handed to a host (question 5) is a raw pointer, which the
  collector does not see on the host's stack (5.2 I2): a host that keeps it past its next
  collector step holds it in a `Handle`.
- **`raise()` sets the context as CPython does:** the new exception's `__context__` is
  `handling`, unless that is the exception itself, and a cycle the link would close is cut
  (`_PyErr_SetObject`'s rule).

### 3. How a traceback gets its frames

**Options.**

- **(a) A shadow stack:** every function pushes a record, and a raise reads the stack. It is
  the one way that works when a jump skips frames, and it would give a fatal error its frames
  too. It costs on every call whether anything is raised or not ("frames" against "count" on
  aobench: 4 to 18 points more natively), and the line store is a write no compiler can remove
  (any call might read it).
- **(b) Return addresses captured at the raise**, symbolised when the traceback is formatted:
  today's way for the one frame a fault reports. It costs nothing before a raise, but there is
  no return address on WebAssembly (today's stand-in, the JavaScript stack, costs 25,000 ns a
  raise and leaves the report to be rewritten outside the program, which
  `traceback.format_exc()` inside the program cannot do); the C++ compiler inlines user
  functions into each other, so frames are missing unless the debug information's inline
  records are walked; and without debug information there are no lines at all, where 4.2 makes
  the traceback a value a shipped game may read and log.
- **(c) An entry added as the exception passes each frame's test**, from constants in the
  generated code. It needs every frame left through a test, which is question 1's choice.

**Choice: (c).** The test after an operation or a call is where a frame learns an exception is
passing; there, on the cold path, `snakehead::tb_here(&fn_, line)` puts a new `Traceback` in front
of the exception's chain, exactly as CPython's `PyTraceBack_Here` does. The function's name,
its file and the line are constants the compiler writes, so the traceback is the same on every
toolchain and target, WebAssembly included, with or without debug information, and costs
nothing until something is raised.

**Where an entry is added** (CPython 3.14's behaviour, measured above):

- at the test after an operation or a call that left an exception pending: the line of that
  operation, in the frame that performed it;
- at a `raise X` and a `raise X from Y`: the line of the statement (so `raise e` in the frame
  that caught `e` gives that frame a second entry);
- **not** at a bare `raise`, in whatever function it stands;
- **not** at the test after a guard (`try_`, `with_`) for an exception that was already
  pending inside it: its frame's entry was added where it first appeared in the frame;
- by `with_` itself, with the line of the `with`, for an exception `__enter__` or `__exit__`
  raises; by the generator operations for what a resumed generator raises into its consumer;
  at the test after a loop over a dict or set that changed, with the `for`'s line;
- never in runtime code and never in a module of `stdlib/` (4.8: library frames do not
  appear): those are compiled without `Function` constants, and their tests only return.

A `RecursionError` is raised by the callee's entry before it has a frame, so its innermost
entry is the caller's, at the line of the call, as in CPython. The same object raised again at
another place (a task's exception at each of its waiters, 9.4 C6) gets the new frames in front
of the ones it has, as CPython's does.

**Lines and text.** The line is the Python line, known when the statement is lowered; no
source map is read to find it. The report (4.8) and the `traceback` module need the *text* of
the line: from the source map as today, or from the `.py` file beside the program as CPython's
`linecache` reads it; without either, the frames are printed without their source lines, which
is what 4.8 proposes for a build shipped without its map. What the source map and the
symbolisers remain for is the report of a fatal error (question 5).

**Consequences.** The checks need no longer be inlined to be located (`SNAKEHEAD_INLINE` on the
runtime's checks was for the return address), and merging the failure paths of two lines can
no longer mislabel them, since each passes its own constants: `-mllvm
-enable-tail-merge=false` and GCC's two flags are needed only for a fatal error's native
frames. A shipped binary contains its scripts' function names, file names and line numbers.

**Built (E3).** Two kinds of entries make an exception's traceback. The constant ones
are (c) above: `SNK_CHECK`, `SNK_RAISE` and `SNK_REQUIRE` add them with `tb_here(&fn_, line)`, in
framed functions and, since E3, in the generator machines too (`body_k`, `finally_k` and
`snk_h_step` have a `fn_` of the generator's name, and their unframed tests add the entry). A
fault, an operation's error that still jumps to its recovery record (4.7), leaves frames with
no test, so the jump records them as native entries: `unwind()` walks the stack from the
faulting frame up to the frame holding the record (`_Unwind_Backtrace` on Linux,
`RtlVirtualUnwind` on Windows: on the raise path only) and
keeps each return address in a `Traceback` entry (`pc`, the innermost marked `leg`). Nothing is
symbolised until a report is written: then each address becomes C++ frames (with their inline
frames: DbgHelp, or `llvm-symbolizer` once per object file), and the source map's frame records
(7.5: `f` for a function's braces, `c` for a generator machine's, `l` for a guard's lambda,
which belongs to the function around it) turn those into the program's frames, a function's
Python name, line and source text. The main guard's call is the `<module>` frame: `main()`
passes its line to `run_main`. The report (`format_exception_text`) is CPython's: the chain
from the first cause or context with its two sentences, `[Previous line repeated N more
times]` after three repeats, the last line and the notes; an unraisable exception's report is
CPython's too, without the chain or the notes. On WebAssembly the native leg is not walked: a jumped fault's
frames come from `snakehead run`'s rewrite, as before.

**Built (E3, part 2).** `e.__traceback__` (a `TracebackType | None`) is
`snakehead::exception_traceback_read`, `tb.tb_next` and `tb.tb_lineno` are `traceback_next` and
`traceback_lineno`; `tb_frame` and `tb_lasti` are rejected, `tb_next` cannot be assigned, and
`e.__traceback__ = tb` (of a name) is `with_traceback(tb)`. A script sees one entry per frame, as
CPython's: reading `__traceback__`, and handing it to an `__exit__` (`detail::call_exit`),
resolves the chain's native entries in place (`materialize` in `report.cpp`, the report's own
`resolve` telling which entry each frame came from), each becoming the constant entries of its
frames, the first in the entry itself and the others linked after it, so that an entry a script
or an `__exit__` already holds keeps its place. The other readers (`tb_next`, the traceback
module's helpers) do not resolve: they skip an entry with no frame of the program, so walking a
chain stays linear. A native entry whose addresses the symboliser could not answer is left as it
is (the report still resolves it, and a later read tries again). Resolving looks each address up
in a per-process cache of its located frames (the source-map section, function and lambda
records found by binary search over sorted records, `map_index`); an address the symboliser
failed on is not cached. A resolved frame's `Function` constant is made once per function (name,
file, def line) and kept for the process. Neither cache knows of a module unloaded or loaded
again at the same addresses (a later host-module reload would have to clear both), and the
`__str__` registry below is not unregistered at unload either. `materialize` changes the chain
when it is read, which is safe while one thread runs a script; shared heap two
threads reading one exception's traceback would race on it, and it will need a compare-and-swap
of each entry or a lock then. The raise and the quiet clause pay nothing for this: the walk at a
jump is part 1's, and nothing is resolved until a script reads the traceback (measured: below).
A class that defines `__str__` registers a call of it with the runtime beside its descriptor (a
`static const bool <class>_str_registered_ = snakehead::register_exception_str(...)` of internal
linkage, decls.ml, which `split.ml` keeps in the implementation unit; the registry is guarded by
a mutex; the C++ call is virtual for overrides below); a generic exception class's own `__str__`
is rejected, as it has no one descriptor to register with. The report's last line, the
unraisable report and the `traceback` module use it (`exception_text`), run under an entry of its
own with the pending exception and the fault's state kept aside, and write CPython's
`<exception str() failed>` when it raises or is stopped (in a finalizer, BaseException's own
text). A fatal error inside it still stops the script: the traceback module's call stops again
at the innermost host entry after the state is restored (`exception_report_str`), and the report
of an uncaught exception writes the fatal error's message, then the report with `<exception str()
failed>`, and exits with status 1 (`tests/expect/memory/str_fatal_*`). The `traceback` module is
`stdlib/traceback.py` (Standard modules). On WebAssembly the stack is still not walked, so
`__traceback__` and the module hold only the constant entries (the frames a test passed); the
frames a jump left are missing there, and the report keeps its `in <function> (wasm offset ...)`
line for `snakehead run` and `snakehead symbolize` to rewrite. A table from code offsets to
frames (names, files, lines only) built with the web export could fill them in later; it is
optional, decided with the export (review, question B). Measured (WSL, clang 21,
`--release`, 5 runs interleaved, base 0.2 at c7e1eaa4): a `KeyError` taken by a quiet clause 188
to 237 ns on 0.2, 184 to 222 ns with this; by a clause with `as e`, 886 to 1293 ns and 862 to
989 ns; a raise whose clause reads `e.__traceback__.tb_lineno`, 2.9 to 3.5 us once the addresses
are cached. The first read in a process pays for the symboliser: 27 to 32 ms on Linux, where
`llvm-symbolizer` is started as a process for each batch of new addresses (on Windows, DbgHelp's
first `SymInitialize` and the loading of the program's PDB); each later read of new addresses
starts it again.

### 4. The depth count

4.3 counts one for each activation of a user function and each resumption of a generator or
coroutine, and raises `RecursionError` in the activation that would be the 1001st (the 201st on
WebAssembly, where V8's default stack sets the limit: `snakehead::default_depth_limit`).

**Options.** (a) A counter in the runtime context, incremented and tested at entry and
decremented at every exit, in every function (today's `recursion_guard`, which only functions
on a cycle have). (b) The height of the shadow stack of question 3 (a). (c) Counting only where
it can matter, by a rule of the specification (functions on a cycle, or all but leaves).
(d) Counting in every function as 4.3 says, but in a second copy of each function, entered
only when the first cannot prove the limit is out of reach.

**Choice: (a) as the meaning, with (d) as how the compiler pays for it.** (d) as ruled below
changes no behaviour, so it needs no word of the specification; after the measurements it is
no longer an optional extra but what makes question 1's choice cheap, so it belongs in the
plan (as its own step after C1, which can start with the plain count). It is a compiler pass
of its own, which emits two copies of each function that qualifies: point 10 for the maintainer.

```cpp
if (!snakehead::enter()) [[unlikely]]     // ++depth > depth_limit: depth is put back, and
    return {};                        // RecursionError is pending; the caller's test adds
snakehead::activation depth_;             // its line. The destructor is --depth.
```

- **Its cost** is the "count" row: +3% to +12% on aobench natively, nothing on WebAssembly;
  +4% on nodes, +16% with clang on Linux; -2% to +8% on ops. And since any call may be the
  1001st activation, every user call needs a test after it, also a call of a function that
  raises nothing else; together they are the row "pending". Why the two together cost more
  than their sum is only partly explained (above).
- **(d):** a function *qualifies* when no cycle of the call graph and no call the compiler
  cannot resolve is reachable from it; it then has a nesting the compiler knows (`D`, the
  longest chain of activations below it). Entered from code that counts (or from the host),
  it tests `depth + D <= depth_limit` once, and then runs a copy that counts nothing and in
  which a call of another qualifying function has no test for `RecursionError`; otherwise it
  runs the counting copy. Only the first function of such a chain makes the compare.
- **A host call that may re-enter script code** (a `@reenters` function, a virtual host method)
  needs the true depth around it, and a copy that does not count does not know its own
  nesting: the same function is reached at different depths along different chains. The rule
  that keeps 4.3 exact: **a function with such a call qualifies only as the first function of
  a chain.** There its nesting is known (it is the activation the compare was made for), so it
  adds one to `depth` around the host call and takes it off after. For its callers it counts
  as a call the compiler cannot resolve, so they do not qualify and reach it from counting
  code. `update()` in nodes is that case: entered from the host, first of its chain, one
  compare, one store each way around `emit()`, which is what its row measures. The
  alternative, adding the upper bound `D` around the host call in any copy, would raise
  `RecursionError` in the re-entered code earlier than the 1001st activation, and would need
  4.3 reworded; it is not taken.
- **Measured:** the copy that does not count is +3% to +5% on aobench (pending: +15% to +22%)
  and -23% to -30% on ops natively; in nodes, where every `update()` makes the compare, -1%
  to +8%, and +10% with clang on Linux (pending: +2% to +11%, and +15%). **How much code
  qualifies** is counted above: all of the corpus, 88% of the functions of `tests/cases` with
  53% of the call sites free of count and test, and an unknown share of a game script, where
  it is expected to be lower. Where a function does not qualify it pays the row "pending".
  **Not measured:** the counting copy and the compare in a program that recurses; the code
  size of two copies (the copy that does not count is smaller than "pending": +0.6 to +1.2 KB
  on aobench against +2.1 to +3.0).
- **It shares no frame record**, because question 3 needs none. Had (a) of question 3 been
  taken, the count would be the stack's height and free; the records cost more than the count
  saves.
- **`activation` has a destructor** (5.2 I1 names it already). No exception skips it, since
  none jumps; a fatal error's jump does, and the host entry that catches it puts the depth
  back from its record, as a recovery record does today.
- **The interrupt check at a function's entry (4.6)** can ride on the compare where there is
  one: in a counting copy and at the first function of a chain, a request sets `depth_limit`
  to 0, and the slow path tells the two apart and puts the limit back. A copy that does not
  count has no compare at its entry and so no check there; it is a chain without a cycle, so
  it ends or reaches a loop's back edge, which needs a test of its own in every copy. Where
  the interrupt arrives is a listed difference (8.1 item 7), so C8 may use this. Built (C8): every function counts (no copies yet), so its entry tests the shared flag
  beside the depth in the same unlikely branch (`enter_and_poll`) instead: the limit is per
  thread and a request comes from another thread or a signal handler, which cannot reach it.

### 5. Fatal errors

**One entry:** `[[noreturn]] SNAKEHEAD_COLD void snakehead::fatal(Fatal kind, const char* text)`, with
`enum class Fatal { none, memory = 1, native_stack = 2, host_contract = 3, value = 4 }`. It
replaces `std::abort()` in `unwind()` ("a fault crossed a host function"), `gc_failed`,
`host_allocated`, `finalizer_misuse`, `object_layout_fatal` and the rest. Since the owner's
decisions, `value` is left with the reflective rows 17 and 18 of 4.3's table (the nan
sort was the other, until CPython's sort was ported: `listsort.hpp`); every other row is an exception.

What it does, in order:

1. Records the kind in the runtime context (`stopped`). While it is set, every host entry
   returns "stopped" at once without running script code (4.4: the host does not go on with
   the same script state), and no generator is closed (5.2 A8).
2. Flushes stdout and writes the report (4.8): `Fatal error: <the kind's sentence>`, the text,
   and the Python lines of the native stack as far as the build can name them (below).
3. **Stand-alone** (under `run_main`, no host function under way): `std::_Exit(1)` for every
   kind, the status of an uncaught exception (the decision, in
   place of 120 + kind: the report tells the two apart). No `finally`, no `__exit__`,
   no close of a generator, no static destructor, no `atexit` function runs; stderr is flushed
   first.
4. **Under a host:** `longjmp` to the innermost host entry's record, which puts back the depth
   and the count of entries under way and returns "stopped". This is the one `longjmp` left, and
   it happens once per fatal error, so its cost on Windows (800 ns or more with the C runtime's
   default `setjmp`, above) does not matter in the end state; only the transition, where
   exceptions still jump, pays it. A host function that called that
   entry returns to script code, where `host_returned()` sees `stopped` and jumps on to the next
   entry out; no host frame is ever jumped over (5.2 I3).
5. **With a host function's frames between the stop and the nearest entry** (a host function
   that does not re-enter and called a runtime operation that ran out of memory, 5.2 B15):
   there is no jump that I3 allows, so the process ends with the kind's status, as today's
   `abort()` ends it.

**What the host entry returns:**

```cpp
struct Outcome {
    BaseException* raised = nullptr;   // an exception left the script code; no longer pending
    Fatal stopped = Fatal::none;       // a fatal error: rebuild the scene or exit
    explicit operator bool() const { return raised == nullptr && stopped == Fatal::none; }
};
template <class F> Outcome enter(F&& f);                       // guarded_call's successor
template <class B, class E> Fatal enter_each(std::int64_t n, B&& body, E&& on_raised);
```

- **`enter()` pushes a record**, as `guarded_call` does today, because a fatal error must have
  somewhere to land without crossing the host's frames: 4.5 to 5 ns a call. It is what a host
  function that re-enters script code uses, and an engine that calls `update()` node by node.
- **`enter_each`** is `guarded_loop`'s successor: one record for the batch, and
  `on_raised(i, e)` for each element that left an exception, after which the loop goes on.
  Inside it an element costs the count of entries and a test, 1 to 2 ns: this, and not
  `enter()` alone, is the measured "entry that pushes no record".
- The exception object replaces `fault_name()` and `entry_uncaught()`; the host formats it
  with the report's formatter (4.8) or raises it in the script frame that called it (5.2 B4,
  B5), and keeps it in a `Handle` if it outlives the host's next collector step (question 2).
- `snakehead/host.h` gives the same in C: the outcome, and (as built by H1) `snakehead_host_fault(class_name,
  text, size)`, widened to every built-in class, and `snakehead_host_raise(exception)` for an
  object (the names planned here were `snakehead_host_raise` and `snakehead_host_raise_object`;
  the existing entry kept its name, so hosts did not change). They leave the exception pending;
  the test after the host call in generated code adds the caller's entry and goes on as after
  any call.
- **`snakehead::restart()`**, which the host calls at script depth 0 after it dropped what it
  throws away: it clears `stopped`, `raised`, `handling`, the depth and the count of entries.
  It touches neither the heap nor any module's globals. Whether a host may go on with the
  modules' state as the fatal error left it, or must make them anew, 4.4 does not say (point 9
  for the maintainer).

**A raise where nothing can test.** Under the pending model a raise is only as good as the
test after it, and host C++ has none. The rule: `raise()` is `fatal(host_contract)` when no
host entry is under way (script depth 0: the engine itself called a raising operation), and
when a host function called through `host_call` is the innermost thing running (the count of
host calls differs from the innermost entry's, where `unwind()` checks it today). One case
escapes it: a virtual method of a host class is called through `host_method_virtual`, which
is not counted, because a script override may be what runs (5.2 B18). If the host's own
implementation calls a raising operation there, the exception stays pending, the host code
runs on with the unused value, and the generated test after the call raises it at the call's
line: it is not lost, but the host ran on. Debug builds catch it (`expect_clear()` in the next
operation). The sound cure is not a count but the containers' own interface: with `dict`,
`set`, `list` and `str` in the engine (5, they are Snakehead's, in `snakehead/`, SPEC 5), the operations the core offers its own C++ should
be the ones that report a failure in their result and never raise (the fused forms above are
exactly that), with Snakehead's layer turning a miss into the exception; then host code has no
raising operation to call. That is for the containers' design (Q0), not decided here.

**The frames of a fatal report.** A fatal error passes no frame, so question 3 gives it
nothing. Its report takes its lines from the native stack, with today's code: the return
addresses (the system's stack walk on Windows and Linux, the JavaScript stack on WebAssembly),
the symboliser, then the source map. That names every user frame only in a build with debug
information, and on WebAssembly only after `snakehead run` or `snakehead symbolize` rewrote it. (Point
1 for the maintainer.)

**Native stack exhaustion is not designed here**: it was not
prototyped, and 4.3's sentence "the runtime has native stack for that depth on every target"
may not be keepable, since a frame's size is the C++ compiler's choice, grows with the objects
the escape analysis puts in it (5.1), and under a host the stack is the host's thread. What
was measured: comparing the stack address at every entry costs 4 points on aobench on top of
"pending" (clang 18, Windows). What is done today: a stand-alone Windows executable reserves 8 MiB of
stack, as Linux gives its main thread, since the linkers' 1 MiB did not hold 1000 activations of
an MSVC dev build ("Build profiles").

### 6. The order of checks against the C++ compiler

**What can go wrong.** C++ fixes the order of statements and leaves much inside one open: the
operands of most operators and the arguments of a call. It is not hypothetical: of two failing
arguments, MSVC, clang on Windows and g++ fail the right one first, clang on Linux and em++
the left one. Second, a C++ compiler may assume undefined behaviour does not happen, so code
that uses a failed operation's unused value before its test (a null dereferenced) could have
the failure reasoned away. Across statements the compiler must keep observable order: a
raise is a call that writes the runtime context, and it cannot be moved over another call or
merged with one that passes other arguments.

**The rules for generated code.**

1. **One operation that can raise per C++ statement.** Every operation whose raise set is not
   empty is evaluated into a temporary by a statement of its own, in Python's order, followed
   by its test. The lowering already does this for calls that raise and for operands with
   effects (`Lexpr`, `Temps`, `seq`); "can raise" becomes one more reason, with the same
   machinery. No two such operations ever share a full expression, so there is nothing left
   for the C++ compiler to order.
2. **The test dominates every use** of the operation's result: nothing reads the unused value
   of a failed operation, and a null place is read by nothing but its test.
3. **Operands are evaluated before the operation's own check, in Python's order, and a store
   checks again:** `xs[i] = f()` evaluates `f()`, then `xs`, then `i`, then checks the index;
   `xs[i] += f()` reads `xs[i]` (and checks), then runs `f()`, then stores with a second check
   of the index, holding no pointer into the list in between; `a.m(g())` evaluates `a`, then
   `g()`, then enters `m`, whose depth check comes last. `aug_reorder` and the `order` lists of
   calls hold the first halves of these today.
4. **The compiler may leave a check out, never move one** (4.1). Leaving out is what
   `Analysis.verdicts` (an index under a proven bound), the `raw` counters of `range()` and a
   second read of a field whose set bit was just tested do. Hoisting a check out of a loop,
   testing two indexes with one compare, or doing a later statement's check first are not
   allowed, however cheap.
5. **Inside the runtime,** an operation with several checks makes them as statements in
   CPython's order (the step of a slice before its length, the base of `int(s, base)` before
   the digits), and calls a user method (`__eq__`, `__hash__`, `__lt__`, `key=`) as a
   statement followed by its test (4.2): any of them can raise, if only `RecursionError`.
   Measured in a loop: 0.05 to 0.5 ns more per element.
6. **Flags stay as they are:** `-ffp-contract=off` and `/fp:precise`, no `-ffast-math`.

**The checks this covers** (each is a place where a program that catches the exception sees
which came first): indexing and slicing with their stores; dict and set lookups, `pop`,
`popitem`, `remove`; `/`, `//`, `%`, `divmod`, `**`, shifts; the conversions `int()`,
`float()`, `chr()`, `ord()` and a store into a fixed-width type; a field read through a set
bit; a read of a narrowed field, `Any` or union member, and an overload's result (4.3, rows 10
to 12: `TypeError`, `AttributeError`); a nan as a key or hashed (row 7); the count of an
unpacking; the step of a loop over a dict or set that changed (after the loop statement,
question 1); `next()`, `send()`, `throw()`, `close()`; `assert`; the entry of every user
function (the depth); the size checks of 4.3 (`OverflowError`, `MemoryError`). The interrupt
check of 4.6 is ordered only against itself: where it is delivered is a listed difference.

**How it is kept true:** `tests/cases/fault_order.py` grows into a set of cases that catch the
exception and print which one it was (two failing operands, a failing operand and a failing
operation, an augmented assignment whose value empties the list, arguments against the
callee), compared with CPython on every toolchain, since the toolchains differ exactly here.

**Not verified:** that today's lowering never hoists or merges a check. The cases above
(`Analysis.verdicts`, `raw`, set bits) leave checks out; `cpp_shape.ml` and `lexpr.ml` were not
audited line by line for a moved one. C1 does that audit.

### 7. The spelling of a test

**[Decided]** (the macros, in the return form, with the prefix `SNK_` and a
test on a line of its own; points 12 to 14 below). The section was added after the reviews
above, which did not see it. It changes no choice of questions 1 to 6: the same operations, the
same tests, in the same order. It changes how a test is written in the generated C++.

**What it answers.** "The forms" (question 1) writes each test as four lines, so
`x = xs[i] // d` becomes ten lines of C++, eight of them the two tests. Every statement that can
raise grows the same way, and the generated code is meant to be read (SPEC.md 1). Here a test
is **one line, a macro**, and the function says once what a failed test returns:

```cpp
// L11: def area(xs: list[int], i: int, d: int) -> int:
snakehead::Int area(const snakehead::list<snakehead::Int>& xs, snakehead::Int i, snakehead::Int d)
{
    static constexpr snakehead::Function fn_{"area", "shapes.py", 11};
    SNK_FRAME(snakehead::Int);
    SNK_ENTER();                                        // the depth (question 4)
    // x = xs[i] // d
    const snakehead::Int* t1 = xs.at(i);
    SNK_REQUIRE(t1 != nullptr, 13);                     // IndexError is pending
    snakehead::Int x;
    SNK_REQUIRE(snakehead::floordiv(*t1, d, x), 13);    // ZeroDivisionError is pending
    snakehead::Int y = scale(x);
    SNK_CHECK(14);
    return y;
}
```

**The macros.** Seven, with fixed meanings; the lowering writes nothing else for a test, the
test at a function's entry included.

| Macro | Where the lowering writes it | Expands to |
|---|---|---|
| `SNK_FRAME(T)` | once, at the top of a user function's body, or of a guard's lambda in one, that has a test, after its `fn_`; `T` is its return type (`void` for a lambda) | `using snk_ret_ = T; [[maybe_unused]] static constexpr const snakehead::Function* snk_fn_ = &fn_;` |
| `SNK_LIB_FRAME(T)` | the same, in a module of `stdlib/` and in runtime code, which have no `fn_` | the same with `snk_fn_ = nullptr` (also `[[maybe_unused]]`) |
| `SNK_ENTER()` | right under `SNK_FRAME`, in a function that counts its depth (question 4); not in a lambda, not in the copy of (d) that does not count | `if (!snakehead::enter()) [[unlikely]] return snk_ret_(); snakehead::activation depth_` |
| `SNK_CHECK(line)` | after a call, and after an operation whose failure only the flag shows (the flag form) | `if (snakehead::raised()) [[unlikely]] { SNK_HERE_(line); return snk_ret_(); }` |
| `SNK_REQUIRE(ok, line)` | after an operation whose own result says it failed (the fused form): a null place, a false status | the same with `!(ok)` as the condition |
| `SNK_PASS` | where question 3 adds no entry: after a guard for an exception already pending inside it, after a bare `raise` | `if (snakehead::raised()) [[unlikely]] return snk_ret_();` |
| `SNK_RAISE(object, line)` | a `raise X` and a `raise X from Y`, after the object is made | `snakehead::raise(object); SNK_HERE_(line); return snk_ret_();` |

The exit of a failed test is `return snk_ret_();`, with `snk_ret_` the alias of the frame
(`return void();` is valid C++, so one spelling serves a function and a lambda). The depth
stays as question 4 has it: `activation` is a local whose destructor takes the count back, so
no exit has more to do than return. The line is the Python line, the constant of question 3.

- **The entry test is a macro of its own**, not part of `SNK_FRAME`: a guard's lambda and the
  copy of (d) that does not count have a frame and no entry test, so one macro would need two
  variants anyway, and a line of its own keeps the count visible in the text, where (d)'s
  audit reads it. It adds no traceback entry: a `RecursionError` gets its innermost entry at
  the caller's test (question 3).
- **The traceback entry is decided per function, not per translation unit.** `SNK_HERE_(line)`
  (internal to the header) is
  `if constexpr (snk_fn_ != nullptr) snakehead::tb_here(snk_fn_, line);`. A library frame
  then compiles to a plain return (question 3: library frames do not appear), and the text of
  library code has the same shape as user code. A define set per translation unit would not
  work in the header form (SPEC.md 7.3): the inline bodies of `stdlib/` headers are included
  into user translation units, so the define would either leak into them or be missing for
  them. This is valid C++20: the address of an object of static storage duration (a
  function-local `static constexpr` such as `fn_`, or one at namespace scope) is a constant
  expression and is never null, so `&fn_ != nullptr` is a constant `true`; `snk_fn_` is itself
  `static`, so a guard's lambda reads it without a capture, as it reads the enclosing
  function's `fn_`. The branch that `if constexpr` discards outside a template is still
  checked, which it passes, since `tb_here` takes a pointer. Not built in the prototype
  below.
- **Where they are defined:** a header of macros only, `snakehead/check.hpp` (runtime C++
  headers are `.hpp`; `.h` is the C API of `host.h`). A macro does not cross a module boundary,
  so a generated module includes it in its global module fragment, beside the standard headers
  it already includes there; the header form includes it directly.
- **The prefix is `SNK_`**, not the runtime's `SNAKEHEAD_`: these names stand on every second
  line of a function that can raise, and `snk` is already Snakehead's short form in file names
  (`.snkmap`, `.snkstub`, `.snki`). Point 13 for the maintainer.
- **A test is a line of its own, directly under its operation** (rule 2 of question 6: it
  dominates every use). Point 14 for the maintainer has the other layout.
- **What the macros do not hide:** the operation, its temporary, the guards and the order
  (question 6, rule 1) stay as written C++. A macro hides only the failure path, which is the
  same few statements everywhere.
- **Rule 3 of "a test left out"** (question 1) gets easier to check by script: in generated
  text, a call of a `SNAKEHEAD_RAISES` function is followed by a line that starts with `SNK_`.

**Two forms were built: with a `return`, and with a `goto`.** The maintainer allowed a `goto` in
generated code where a macro wraps it (SPEC.md 4.7 has "no `goto`" as decided),
so both were tried. The `goto` form has the same four test macros, which jump to one exit, and
instead of `SNK_FRAME` it brackets the body: `SNK_BEGIN` opens a block and `SNK_END(T)` closes
it and writes the exit (`} return T(); snk_fail_: return T();`). The block is needed because
C++ rejects a jump past the initialisation of a local that is still in scope at the label.

| | return form (`SNK_FRAME`) | goto form (`SNK_BEGIN` / `SNK_END`) |
|---|---|---|
| lines added to a function that has a test | 1 | 2, and the whole body one level deeper |
| SPEC.md 4.7 | unchanged | "no `goto`" becomes "no `goto` but the test macros'" |
| warnings (clang and g++ `-Wall -Wextra -Wpedantic`, MSVC `/W4`) | none | none with clang and g++; MSVC `/W4` gives C4702 (unreachable code) for the first `return T()` of a function whose every path returns; none at the driver's `/W3` |
| code size, clang 18 (Windows) | 1130 | 1181 |
| code size, clang 21 (Linux) | 1352 | 1375 |
| code size, g++ 15 | 1449 | 1445 |
| code size, MSVC 19.43 | 1197 | 1070 |

Code size is the bytes of code in the object file of a toy (three functions, 24 tests) at
`-O2` or `/O2`. The toy counted each frame with an explicit `++depth` at entry and a `leave()`
before each exit, not with question 4's `activation`, so the numbers are for that shape. In the
same shape, the tests written out as question 1 has them gave the return form's numbers, so the
macros themselves add nothing there. The toy was not rebuilt with `activation`.
A mock of the runtime's pending model with four functions written in each form (a fused test,
a flag test in a loop, a `try_` whose body is a lambda, a `switch` as a generator's resume has,
a `raise`) prints the same traceback entries and leaves the same depth with clang 18 on
Windows, MSVC 19.43, and clang 21 and g++ 15 under WSL. The sources are attached to the pull
request that added this section.

**Choice: the return form**. The `goto` form buys one thing,
a single exit per function, and nothing measured needs one: the compilers merge the exits of
the return form themselves (g++ to the same size, clang to a smaller one), and the form costs a
level of indentation in every function that can raise and a change to a decided line of the
specification. MSVC is the exception (127 bytes less with the `goto`, about 5 bytes a test).
The `goto` form stays the fallback if a frame's exit ever has more to do than return, which
question 4's `activation` keeps from happening for the depth; changing form then is a change of
the header and of two lines per function, not of the tests.

**What this does not settle, and was not measured.**

- The toy and the mock are not the corpus: the prototypes of "What was measured" (aobench, ops,
  nodes) were not rebuilt with the macros, so "no cost" is shown for code size on the toy only,
  and whether either form changes what the C++ compilers inline (the `Vec.normalized()` case of
  "What was measured") is not known.
- Stepping through a test in a debugger, and how `clang-format` lays the macros out, were not
  tried.
- The debug check of question 1 (`expect_clear()` before every operation that can raise) is a
  statement before the operation, not part of its test; it is not in these macros.

### 8. Interrupt checks (4.6; built: C8)

- **Where:** the entry of every function or method that counts its depth and is on a cycle of
  calls (`Effects.polls_at_entry_*`: `SNK_ENTER_POLL`, whose test is
  `snakehead::enter_and_poll()`), and the back edge of every loop of a function that counts,
  comprehensions' included. Code that runs without end loops or recurses, so these bound the
  time between two safe points: a chain of calls without a cycle ends or reaches a loop (the
  note on counting copies above makes the same argument). Polling every entry cost +28% on
  aobench (an inlined vector method's entry in its hot loop). Library code that counts nothing
  (stdlib/, but for a function on a cycle) polls nowhere. A generator's resumption is not a
  safe point (its loops are).
- **How a loop polls:**
  - A loop over a range with no `break` leaving it, outside a generator's machine, is
    **strip-mined** (`lfor_range`): an outer loop with `SNK_SAFEPOINT(line)` takes the next
    block of at most `snakehead::poll_block_steps` (4096) steps, and an inner loop without a
    test runs it, which the C++ compiler unrolls, vectorises or folds as it would the loop
    without one. The block's end comes from `snakehead::range_block_end(i, stop, step)`
    (compared on 64 unsigned bits, no overflow), or, for a loop counted down on its trip count
    (`reversed(range(...))`), from `range_block_steps(left)`. A `return`, a `continue` and a
    test's return need nothing; a `break` would have to leave both loops, and a generator would
    keep the block's end across a yield, so those keep the per-iteration test. 4096: the test is
    under 0.03% of the cheapest body, every unroll and vector width fits a block, and the time
    between two safe points stays 4096 bodies.
  - Every other loop (`while`, a loop over a list, a dict, a generator, a range with a `break`)
    tests at the top of its body (`SNK_SAFEPOINT(line)`; in a generator's machine, which has no
    frame, `if (!SNK_POLL())` and the generator's exit), so that `continue` needs nothing.
  - A **leaf range** does not poll: constant bounds of at most 4096 steps, and a body that runs
    no loop and calls none of the program's functions or methods nor a function value
    (`Effects.leaf_body`). Its whole run is at most 4096 bodies of bounded time. A built-in that
    calls back into the program (a `key=`, a `__repr__`) is not counted: the code it runs polls
    in its own loops and recursions. Any other constant range polls once per block, so a short
    one polls once, at its first step.
- **The analyses:** `Effects.polling_loops` (the polling loop statements, by id) is filled
  before the raise sets; such a loop may raise `KeyboardInterrupt`, and so does a function
  whose entry polls (beside `RecursionError`), whatever the kind of build (4.5, 4.6).
  `@noraise` and `--effects` leave it out as they leave `RecursionError` out (4.5: "judged on
  the shipping build's shape"). The lowering reads `Effects.polls`, so a loop has a safe point
  exactly when its raise set says so.
- **The runtime** (`snakehead/interrupt.hpp`, `src/interrupt.cpp`; not errors.hpp): one
  `std::atomic<std::uint32_t>` shared by every thread (always lock-free: a `static_assert`), 0
  when there is nothing to do. A safe point is a relaxed load and a branch predicted not
  taken; the rest is `safepoint_slow()`, out of line: the first safe point of a thread that
  takes requests to clear the request bit raises `KeyboardInterrupt()` (no args, as CPython's
  handler), first raised at the safe point's place (its caller's return address), so the report
  of an uncaught one names a line of the program. `request_interrupt()` is one `fetch_or`,
  async-signal-safe. `interrupt_pending()` reads the bit.
- **Which thread takes it:** as CPython delivers a signal to its main thread only, every thread
  but a job's worker (jobs.cpp calls `set_takes_interrupts(false)` on its workers): the thread
  of `run_main`, or a host's threads that enter script code. A worker passes its safe points
  (through the slow path while a request waits) and leaves the request to the main thread. So a
  job that loops while the main thread waits in its `result()` is not interrupted by the first
  Ctrl+C; the second ends the process (below). A job run on the caller's thread (no workers, or
  `result()` of one no worker took) is the caller's code and takes it.
- **The poll callback:** `set_interrupt_poll(fn, data, every)` sets it and a second bit. Only
  the thread that set it polls, once in `every` of its safe points (default 1024). While it is
  set, every safe point of every thread takes the slow path (a call, a thread-local count, a
  compare: a few nanoseconds, per block of a strip-mined loop or per iteration of another), so
  a host that can watch from a thread of its own and call `request_interrupt()` keeps the fast
  path; a host that sets none pays nothing.
- **Stand-alone** (`run_main`): a SIGINT handler (`sigaction`, `SA_RESTART`: a system call it
  interrupts is restarted, so `time.sleep` and `input()` finish first) or, on Windows, a
  console control handler for Ctrl+C (`SetConsoleCtrlHandler`; Ctrl+Break and closing keep
  their default), each doing one `fetch_or`; none on WebAssembly. **A second Ctrl+C** while the
  first still waits for a safe point (the program is blocked in `input()`, a sleep, a C
  function, `result()`, a deadlock) ends the process: SIGINT's default action (`signal(SIGINT,
  SIG_DFL); raise(SIGINT)`, async-signal-safe), on Windows the handler's FALSE (the default
  handler ends it). After an uncaught `KeyboardInterrupt` (the report, then the closes of 5.2
  A8) the program ends as CPython's does: killed by SIGINT with its default action;
  `STATUS_CONTROL_C_EXIT` on Windows; 130 on WebAssembly. `snakehead run` ignores SIGINT while
  the program runs (on Windows the C runtime's SIGINT, which takes the console's Ctrl+C), so a
  Ctrl+C at the terminal reaches the program alone, which reports and ends; it gives 130 for a
  program SIGINT ended.
- **Methods the runtime calls** (`__eq__`, `__hash__`, `__repr__`, `__str__`, `__lt__`, ...,
  `runtime_called` in decls.ml): one on a cycle of calls polls at its entry, and a
  `KeyboardInterrupt` pending where it returns into the runtime takes the transitional path
  of those methods until Q1 (`onward_if_raised`: it goes on as a fault to the innermost guard,
  skipping the runtime frames' destructors), as any exception they raise does today.
- **The kinds of build:** the generated C++ is the same; `snakehead build --shipping` (and
  `run`; only under a host: `build(main=...)` or `build(runner=...)`; refused on `check` and
  `cpp`) compiles every unit it compiles for the program (its modules, the host's sources and
  main) with `SNAKEHEAD_NO_INTERRUPT_CHECKS`, which turns `SNK_ENTER_POLL` into `SNK_ENTER`
  (the depth alone) and `SNK_POLL()` into `true`, in a build directory of its own
  (`<toolchain>-<profile>-shipping`). The runtime is the same in every kind (nothing of it
  reads the macro).
- **Not built:** `terminate_script()` (4.6, proposed: it needs a fatal stop "by the host",
  which is 4.4 and 4.8's report, track R); a `time.sleep` cut short by Ctrl+C (CPython's sleep
  returns early and raises; here the sleep finishes, then the next safe point raises).
- **Cost** (release, clang 21, Linux, median of 5 against the base, the machine shared): aobench
  +1%; a tight range loop of arithmetic with a dependency +0.3%; a range loop of calls to an
  inlined function +8%; a nest of range loops clang folds to a closed form stays folded (2 ms);
  recursive fib +6% (the entry's poll); a nest of `while` loops clang folded loses the fold
  (2 ms to 330 ms: `while` keeps the per-iteration test).

### Tasks, jobs and asyncio: what they need of this

**[Proposed]** (added after the reviews, which did not see it; nothing was built or
measured for it.) Two questions of the maintainer: does a pending exception kept in the thread's
context get in the way of the task system, and can the design be one that does not hold back an
asyncio implementation later. Read for it: SPEC.md 4.2 and 9.4, and
`docs/design/execution-model-v5.md` at 5768f3d7. No choice
of questions 1 to 7 changes; three rules are made explicit, and three points go to the maintainer.
Point 15 was decided. Points 16 and 17 are deferred until after 0.3: the maintainer
said asyncio comes after 0.3.

**The pending exception is the thread's, and it never survives a suspension.** `raised` is one
field of the per-thread context (question 2), and any number of tasks, generators and
coroutines of a thread share it. That is sound because of an invariant the questions above
imply and nowhere state:

- **At every suspension, and when a resumption starts (before any `throw_into`), `raised` is
  null.** A resumption that delivers an exception (a cancellation, or `raise(e)` at a waiter's
  suspension, SPEC.md 9.4 C6) makes it pending only after that point. A raise leaves the frames
  of the running task through their tests until something takes it: a clause, or whatever
  resumed the task, which stores the object as the task's result. An exception in flight
  across a suspension (a `yield` or an `await` inside a `finally`, an `__aexit__` that awaits)
  is not pending: it is in the generator's `held` field (C3), and becomes pending again when
  the `finally` ends. `handling` is the other half: each generator and coroutine keeps its own
  and swaps it at each resumption (question 2).
- **Debug builds check it** where they check the rest: `expect_clear()` at a suspension, and
  at a resumption before the exception it delivers is thrown in, so a path that suspends with
  something pending stops in the test suites.
- Since the collector runs at script depth 0 on the main heap and at a worker task's own
  `await`s (v5, 4.4), `raised` is null whenever a collector looks; it stays a root (question 2)
  because a close (G1) runs script code in an entry of its own.

**Jobs and worker tasks (execution model v5).** v5 keeps the per-thread context ("the
per-thread context exists already", its section 4) and a job enters the runtime with its own
heap as the current one. So a worker's `raised`, `handling` and depth are its own, and a job
runs on one thread from its entry to its end: nothing here needs a lock or an atomic, and the
test stays a load of a thread-local.

- **A job is entered through `enter()`** (question 5) like any script code the host runs, and
  what it leaves is the `Outcome`'s exception.
- **What crosses to the waiter is decided only in part.** v5 keeps XD-Exc (b): "same type,
  `args` copied when sendable, else their `repr()`". The object itself does not cross (a job
  has a heap of its own), so identity is lost at that boundary, and v5 says nothing of the
  traceback, the notes, the cause and the context. Decided by the maintainer
  (point 15): the traceback entries and the notes are copied too, and the cause and the
  context are converted by the same rule.
- **A kernel over `SoA[T]`** has its rule already (v5, 4.3.1): the first block in block order
  with a violation is replayed row by row and raises, the same exception at the same row for
  any number of threads. Where the replay runs is the job runtime's to say; if on a worker,
  the exception crosses as any job's.
- **The depth count** of a job starts at the worker's own count, which is 0 at a job's entry.
  A job's 1001st activation is then counted from the job, not from the frame that submitted
  it; under CPython a thread has its own recursion depth too.
- **A worker task need not stay on one worker.** v5 says "place by worker" (4.4) but not
  whether a worker task resumes on the worker it started on. Nothing here needs that: by rule 1
  below nothing is pending at a suspension, `handling` is the coroutine's own and swapped in at
  each resumption, and a suspension ends the activations of the step, so a resumption counts
  from the depth of the thread that runs it. A worker task may move between workers at its
  `await`s; its heap moving with it is the job runtime's matter, not this note's.
- Tasks off the frame are gone since and worker tasks are not built (v5 step 5), so none
  of this can be tested today.

**asyncio.** SPEC.md does not have it (3.4's allowlist stops at `contextlib` and `traceback`),
and nothing here plans it; the maintainer said that asyncio comes after 0.3. What
follows is what an asyncio written in Snakehead, or the engine's task system taking its shape,
needs of exceptions, and where each stands:

| What asyncio needs | What gives it | State |
|---|---|---|
| A future keeps an exception and raises **the same object** at each awaiter, the traceback growing at each | the heap object of question 2; `raise(e)` at the waiter's suspension adds the waiter's frames in front (C4, SPEC.md 4.2 for tasks) | in the plan |
| Cancellation: an exception thrown **into** a suspended coroutine at its `await`, which may catch it, clean up, raise it again or swallow it | `throw_into(g, e)`, which C7 needs for `@contextmanager`; the class under `BaseException` (4.2) | in the plan for generators; the same entry serves a coroutine |
| `await` inside `finally` and inside `__aexit__` with an exception in flight (`asyncio.timeout()`, `asyncio.TaskGroup`) | the `held` field (C3). The jump model could not suspend there at all (question 1) | in the plan |
| `sys.exception()` and a bare `raise` per task | each coroutine's own `handling` (C4) | in the plan |
| The loop catches everything a callback raises and lets `SystemExit` and `KeyboardInterrupt` through | CPython's hierarchy (E1), `except BaseException` | in the plan |
| "Task exception was never retrieved": a report of an exception that is **not pending**, from a finalizer | the report's formatter takes an object (E3; G1 uses it for "Exception ignored") | rule 3 below |
| A coroutine's return value | `StopIteration.value` (4.2) | rule 2 below |
| `ExceptionGroup` and `except*` (`asyncio.TaskGroup`, since 3.11) | decided "later; rejected until then" (4.2). Nothing of the pending model stands in the way: a group is an object with a tuple of exceptions, and `except*` is one more kind of clause of `try_` that splits the pending object and leaves the rest pending | deferred until after 0.3: point 17 |
| An exception from `run_in_executor` / `to_thread` is the same object in the awaiting task | under v5 that is a job, and the object does not cross; its type, `args`, traceback and notes do (point 15, decided) | a difference from CPython |

The rules this makes explicit, for E1, C3 and C4 to keep:

1. **Nothing is pending across a suspension** (the invariant above), checked in debug builds
   at the suspension and at the start of the resumption, before any `throw_into`.
2. **A resumption reports how it ended in its result, not by an object.** A generator's or
   coroutine's step ends in one of three ways: it yielded, it returned, it raised. Today's
   `next(out)` says the first two by its `bool`. That shape stays: the `StopIteration` object
   is made only where code can observe it (a `next(g)` without a default, a user `__next__`,
   an explicit `raise`), never for a `for`, a `yield from` or an `await` that consume it. An
   event loop resumes a coroutine once per wakeup, and an allocation per completed `await`
   would be a cost every asyncio program pays.
3. **The report's formatter and the `traceback` module take any exception object,** pending or
   not, on any thread whose heap holds it.

What was not looked at: `contextvars` (not a matter of exceptions), how deep a chain of
`await`s counts against the depth of question 4, and asyncio's own API surface.

### What each task takes

Files as gives them.

- **E1** (`errors.hpp`, `errors.cpp`, `host.h`, `check.hpp`): `Function`, `Traceback` and
  `BaseException` as in question 2, and the built-in hierarchy as classes; in the context, `raised`,
  `handling`, `depth`, `depth_limit`, `stopped`, with `raised` and `handling` as roots; the
  returning raise family (`raise(e)`, `raise_index_error()`, `raise_key_error(Any)`,
  `raise_text<E>(str)`, ...), `SNAKEHEAD_RAISES` and `expect_clear()`; `tb_here(const Function*,
  int)`; `enter()` and `activation`; the guards matching by class (`except<A, B>`, a bare
  `except` as `except<BaseException>`), setting and restoring `handling`, `with_` passing
  `(type, exception, traceback)` and taking the `with` line; `fatal`, `Outcome`, `enter`,
  `enter_each`, `restart`, the C entries of `host.h`; the rule of "a raise where nothing can
  test"; `snakehead/check.hpp` with the seven macros of question 7. For step 1 of question 1,
  `fault()` and its family keep their names and still jump, make the object, and cleanup
  records go on outward as today; `detail::fault_key` in `dict.hpp` passes the key (one
  function of a file E1 does not own: before K5 starts, or K5 makes it). Measure
  aobench, ops and nodes before and after.
- **The conversion** (step 3 of question 1) is in no task. Proposed as two tasks
  each with its part of the lowering's new forms:
  **R1, outside the containers**, right after C1: the about 60 sites in what A0 leaves of
  `core.hpp` (`Int`'s operators, the narrowing checks), `int.hpp`, `any.hpp`, `builtins.hpp`
  and `modules.hpp`, which it owns for its duration (V1 comes after it on `any.hpp` and the
  narrowing checks; the three sites of `reflect.*` are V2's; the generator operations are
  C3's). **R2, the containers**, after K5 and C1, as proposes: the about 45 sites
  that are then in Snakehead's wrappers (`list.hpp`, `dict.hpp`, `str.hpp`), each "the core's
  operation, which reports in its result, then the raise"; the core is not touched. E3's
  comparison of whole reports and C3 need both done; C1 and C2 need only step 1's
  `fault_key`.
- **C1** (the lowering, `effects.ml`, the HIR): one raise set per operation and call, with
  `RecursionError` in every user call's; a statement and a test per operation that can raise
  (question 6, rules 1 to 4) and a test after every guard, each test one macro line of
  question 7 (`SNK_CHECK`, `SNK_REQUIRE`, `SNK_PASS`, `SNK_RAISE` for `raise X`) on its own
  line under its operation; a `static constexpr snakehead::Function fn_` and `SNK_FRAME` per
  user function and for the module's code, `SNK_LIB_FRAME` and no `fn_` in `stdlib/` modules;
  `SNK_ENTER()` (`enter()` and `activation`) in every user function and every generator's
  `next()`, in place of `recursion_guard` on cycles; no `raise_fault<>`; the audit of
  question 6. With C1, README.md's "How the generated C++ looks" and SPEC.md 4.7's example are
  rewritten in the macros (point 12); 4.7's "no `goto`" stands. With C1, `try_`
  and the cleanup records turn a jump into the pending exception (step 2). **After C1,** as a
  step of its own: (d) of question 4, and the new forms of question 1 as the conversion
  reaches each operation.
- **C2** (the same files): `handling` is what a bare `raise` and `sys.exception()` read; `raise
  X from Y` sets `cause` and `suppress_context`; the `as` name is cleared when its clause ends;
  `add_note`, `with_traceback` and the attributes are fields of question 2's object. The
  traceback rules of question 3 are the ones to test against CPython (`raise e` against a bare
  `raise`).
- **C3** (`genregions.ml`, `generators.hpp`): a region's cleanup runs on the pending path only,
  so `cleanup_on_fault` and `finally_on_unwind` go, and a `finally` with a `yield` holds the
  exception in the generator's `held` field across the suspension (`after_finally` exists for
  it); a generator has its own `handling`, swapped at each resumption, both traced; a
  resumption is an activation (`enter()`); "already executing" is a state of the generator
  tested in `next()`; PEP 479's conversion is a test of the pending exception's class where
  the body's machine ends. The rules of "Tasks, jobs and asyncio": nothing pending across a
  suspension, with `expect_clear()` in debug builds at each suspension and at the start of
  each resumption, before `throw_into` (rule 1); a step reports how it ended in its result,
  and `StopIteration` is made only where code can observe it (rule 2). It needs the
  conversion done for the operations a generator's body can use.
- **C4** (tasks): a coroutine keeps its own `handling`, as a generator does. A waiter gets the
  failed task's own object by `raise(e)` at its suspension: `e` keeps the traceback it has and
  gains the waiter's frames in front, at each waiter in turn, as CPython's does when several
  tasks await one failed task; its `__context__` is not set to itself. `TaskCancelled` is a
  class under `BaseException` in E1's hierarchy, with no fields of its own (point 16). Rules 1
  and 2 of "Tasks, jobs and asyncio" hold for a coroutine as for a generator: `expect_clear()`
  at each suspension and at the start of each resumption, before the waiter's `raise(e)` or a
  cancellation is thrown in; no `StopIteration` object for an `await` that consumes it.
- **C7** (`contextlib`, built: Standard modules): its module is library code, so it has no
  `Function` constants and adds no traceback entries (4.8). `@contextmanager`'s `__exit__`
  throws the same object into the generator (`gen.throw(e)`) and compares what comes back by
  identity, which the object of question 2 gives; `with_`'s three arguments and its own entry
  for a raising `__exit__` are E1's.
- **C8**: the entry check may share the depth compare (question 4).
- **E3** (`report.cpp`, the test runners, `traceback`): the report and the `traceback` module
  walk `__traceback__` (function, file, line) and read no address; the source text comes from
  the source map or the `.py` file; the symbolisers, `snakehead symbolize` and the tail-merging
  flags remain for fatal reports only. The source map needs no function names. The formatter
  and `traceback` take any exception object, pending or not (rule 3 of "Tasks, jobs and
  asyncio"). The capture of the JavaScript stack leaves `raise()` (25,000 ns a raise on
  WebAssembly today).
- **H1**: the outcome and the two `snakehead_host_raise` entries; an exception a host function
  left pending gets the caller's entry at the test after `host_call` and after
  `host_method_virtual`, like any call; the `Handle` rule for an exception the host keeps.
- **M1** (`list.hpp`, `str.hpp`; after K2 and K3, in Snakehead's wrappers): the size
  checks of 4.3 are returning raises (`OverflowError`,
  `MemoryError`: the operation yields an empty value and leaves the exception pending);
  exhaustion is `fatal(memory)`, which may come out of any allocation (question 2's I1).
- **Q1** (user methods that raise inside containers and sorts; after K5, K6, E1 and C1, as 
  has it): rule 5 of question 6. A user `__eq__`, `__hash__`, `__lt__` or `key=` is called
  through a form whose result says whether it raised (`KeyOps` and `less`); the core's
  operation stops at the first that did, leaves the container as CPython leaves it and reports
  *failed* in its own result, and Snakehead's wrapper finds the exception pending. Every such call
  can raise at least `RecursionError`, so none is exempt. Measured in a loop at 0.05 to 0.5 ns
  per call; not measured in a real `sort` or dict probe.
- **V1** (`any.hpp`, `str.hpp`, the narrowing checks): since these rows raise ordinary
  exceptions, so `union_cast`, `narrowed_member`, `not_none` and the overload checks become
  operations that can raise, in the returning form, with a test after them in generated code
  (they are in question 6's list); only rows 17 and 18 (and no longer the nan sort, now CPython's) call
  `fatal(value)`.
- **G1** (dropped generators): a close is `GeneratorExit` raised into the generator as the
  pending exception, run in a host entry of its own (`enter`), with `handling` put aside
  around it; what a close leaves pending is taken there and reported with E3's formatter as
  CPython's "Exception ignored" (7.4). At the normal end of a stand-alone program (5.2 A8)
  `run_main` closes the generators still suspended in a region after `main` returned,
  after a `SystemExit`, and after the report of an uncaught exception; after a fatal error
  `stopped` is set and `_Exit` runs, so none is closed.
- **v5 step 5** (the job runtime, Sendable types and worker tasks; not a task): a job
  is entered through `enter()`, and what crosses to its waiter is point 15's: the type, `args`
  by XD-Exc (b), the traceback entries and the notes copied, the cause and the context
  converted by the same rule. XD-Exc (b) in the v5 design gets point 15 when that page lands
  on `0.2`.

## Integers (planned)

After Snakehead 0.1: in Snakehead 0.1 `int` stays a 64-bit integer whose
arithmetic wraps modulo 2**64, as `i64`'s does, with no OverflowError (SPEC.md 3.3, 8.1 item 20;
`snakehead::Int`'s `+ - *` are unsigned 64-bit operations, `<<` keeps the low bits, `//` and
`%` define the most negative int `// -1` as itself and `% -1` as 0; a constant expression folds
the same way, `Types.fold_int`, with a cpython-diff warning where its value is not CPython's);
this note and its tasks I1, I2, I4 and C9 come after that release. Below, "today"
predates that: `Int` then checked for overflow and faulted.

A design note, not a description of what is built: nothing of it is implemented. It is task P2,
for decision 3 ("Integers") as SPEC.md section 3.3 has it (read at
68cfb0b9), with 4.3 (its table's rows 1 to 4, the memory rule), 4.5 (`@noalloc`) and 5. The
tasks I1, I2, C9 and I4 follow it; "What each task takes" at the end says how. An
integer operation that raises reports as the exception mechanism has it (the pending
exception; read at 54ac25a3), and the containers are those. Section numbers are SPEC.md's
after; `int.hpp` is the file task A0 gives `Int`. Today (`0.2` at 96d88da4)
`snakehead::Int` is one `std::int64_t` whose `+`, `-`, `*` and `<<` check for overflow and fault.

This is the fourth version, after three rounds of independent review (the pull request has
them). The fourth stops refining section 7: eager freeing is now an open design with its
holes and its real measurement written down, a task of its own after the collector plan, and
a point for the maintainer (20); and it corrects four tilts in point 11's table. Before that: the
third version, after two rounds. The third restates section 7 as "at most once on every path, by
one owner" (the second
still freed a returned value under a `finally`, and one value twice), measures the `range()`
loop as designed (the body's counter tagged: the headline for `ints` is +37% to +65%, not +43% to
+51%), lists what assumes one mutator thread, and lays out the maintainer's alternatives for the
cost and for `@noalloc` (points 11 and 17) without choosing. What the second changed: the
choices stood. What changed: section 7's rule for what may be freed (the first freed a value
a `max()` still held) and the interface rules it needs; three rules of section 2 written so
that they read one way (2.4, 2.6); the rules this note adds to 3.3 are no longer written as
settled but put to the maintainer (points 14 to 18, and wider points 2, 3, 5, 6, 7); the
`range()` loop behind the headline figure is designed (section 8) and both of C9a's bounds
are given; a game-shaped program, code size and what `@noalloc` would accept are measured;
and the task split is set against file ownership. Decided since the first version and
taken in: one build of the core, with the collector, under CPython too, and the
containers as `engine::Array`, `Map`, `Set`, `String` in `the engine's containers/` (the engine's for now, not built on 0.2, folded into Snakehead's containers after 0.2).

The choices, one line each:

| | Question | Choice |
|---|---|---|
| 1 | The tagged word | 64 bits on every target, 32-bit WebAssembly too. Bit 0 clear: a small integer, the value times two, -2**62 to 2**62 - 1. Low bits `01`: the address of a big integer plus one. The words 3 and 7: `False` and `True`. The collector is told by the type's trace function, which tests `(word & 3) == 1` |
| 2 | The range rules | One range per local, from its definitions, found in dependency order (strongly connected components, in rounds), cut where it is read by facts from the conditions in force; a formula per operation (a table, which is the rule); rule 3 as a count over the loops around each `v += e`, stopped by an assignment `v = e` at the top of a loop's body. Much of this fills gaps of 3.3 and is the maintainer's to accept (points 1, 2, 6, 7, 14, 15) |
| 3 | 128 bits | `snakehead::i128`: `__int128` with clang, g++ and Emscripten, two words and intrinsics with MSVC; 128-bit division is the runtime's own on Windows, with clang too. A proven value is an `int64_t` when its range fits, else an `i128` |
| 4 | `list[int]`, `dict[int, V]` | They store the word; their trace tests each element's tag (0.26 to 0.42 ns each natively). The engine's API keeps fixed-width integers (decision 4, option (a)), for a reason that does not expire |
| 5 | Conversions | I1's library behind the slow paths: CPython's hash, the 4300 digits counted exactly, correctly rounded `float()` and `/`; the texts are in a table. `+`, `-`, `*` and the bit operations cannot raise an exception |
| 6 | The host boundary | Converted at the call, after the arguments are evaluated: `OverflowError`, pending. The width comes from the stub; which text is point 9 for the maintainer |
| 7 | Eager freeing | **Open: not designed here.** Three versions of a rule each failed review; the last halves the heap growth of the simplest loop (111 MB against 207 and 0) and still frees a live value in one case. It becomes a task of its own after the collector plan, with a prototype; I1's `own`, I4 and I5 wait for it, nothing else does. Whether to keep it at all is point 20 |
| 8 | The cost with no range | Against today's code with its comparisons repaired: programs with no integer work in their loops, under 8% (the spread); code whose hot statements are arithmetic on plain `int`s, +37% to +65% natively (`ints`, with the `range()` loop of section 8 as designed) and +33% to +58% (a game-shaped loop: 2.1 to 3.5 ns more per object per frame natively) |

### What was measured

Prototypes, kept outside the tree (their sources, the scripts that build and run them and the
raw results are attached to the pull request that added this section):

- **`rt_tag`**: a copy of the runtime of `0.2` in which `class Int` is replaced by the tagged
  word of section 1 (`int_tagged.hpp`), with the same interface, so that the whole runtime and
  the C++ the compiler writes build against it unchanged; its slow paths (`int_big.cpp`: a big
  integer on the collector's heap; `+`, `-`, `*`, comparison and decimal text, through
  `std::vector`); `trace` of an `Int` tests the tag; a list is indexed by a machine integer
  directly; the collector's copy has the new entry of section 7.
- **`rt_fix`**: the runtime as it is, plus comparison overloads of `Int` against `int` and
  `std::int64_t`. On `0.2` those comparisons go through `double` (task I0 below); `rt_tag` has
  the same overloads, so **`rt_fix` is the like-for-like baseline**, called "repaired" below,
  and "today's" is the runtime untouched.
- **`ints.py`**, written for this: the corpus has no program that does integer work long
  enough to time (`paths.py` and `app.py` run for microseconds). Eight parts, each timed:
  `sum_squares` (`total += i * i % 7` under `range(n)`), `sieve` (a `list[int]` read and
  written, an inner `while`), `collatz` (a `while` of `//`, `%`, `3 * x + 1`), `lcg` (masked
  multiply-add), `gcd_sum` (calls with `int` arguments, `%` in a `while`), `matmul`
  (`list[list[int]]`), `histogram` (a `dict[int, int]`), `units` (10,000 objects with three
  `int` fields, a method of three integer statements called 6 million times). Its output is
  the same under CPython 3.14.4 and in every variant. Compiled by `snakehead cpp --no-modules`
  once; every toolchain builds that C++.
- **The corpus**: `aobench.py` (128 x 128, 2 x 2 subsamples)
  and `tests/hosts/reentry` in a one-file form (10,000 objects, 600 frames; its driver
  printing five digits instead of three), each against the three runtimes.
- **`micro.cpp`**, hand-written against the runtime and built against `rt_fix` and `rt_tag`:
  four kernels in the form the compiler writes today and in the form C9b would write once the
  program states its widths ("machine"); 128-bit sums and `(a * b) % m`; a collection of a
  heap that is one list of 4 million ints, and of a million objects; one cell taken and given
  back.
- **`ranges.ml`**: the algorithm of section 2 in a scratch copy of the compiler, which prints
  each `int` operation's range and counts, per program and per function with what it calls.

Flags: the driver's without debug information, `-std=c++20 -O2 -ffp-contract=off
-fno-exceptions -fno-rtti -DSNAKEHEAD_NO_MODULES`; MSVC `/std:c++20 /O2 /fp:precise /EHs-c- /GR-`
(no `/GL`: the driver has none); Emscripten adds `-sSUPPORT_LONGJMP=wasm`.

Toolchains: on Windows 11, clang 18.1.7 and MSVC 19.43; under WSL2 on the same machine, clang
18.1.3, g++ 13.3.0 and Emscripten 7.0.1 run by node 24.4. Each number is the best of 9 runs
(WebAssembly 7; nodes 21, on WebAssembly 11), the variants run in turn, each toolchain alone
on the machine. An earlier session, with other work running beside it, gave totals up to 20%
higher for every variant and the same order between them; percentages below 5% are inside the
spread.

**The variants** of `ints`: *today's* and *repaired* as above; **tagged**: `rt_tag`, with
`range()` counters still machine integers, as the compiler writes them today (under the design
that takes one test of the bound per loop, section 8); **tagged, no machine counters**: the
same with every counter tagged, which is what the rules alone give when the bound is a
parameter; **the other layout**: `rt_tag` with a small integer as the value times two plus one
and a pointer as it is.

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| `ints`, today's code, total | 334 ms | 520 ms | 374 ms | 521 ms | 1024 ms |
| repaired, against today's | -14% | -29% | -14% | -27% | -17% |
| tagged, against today's | +27% | +6% | +27% | +5% | +25% |
| tagged with a machine counter in the body of `range()` loops (not the design: section 8), against repaired: total | +48% | +49% | +47% | +43% | +51% |
| sum_squares | +25% | +86% | +27% | +27% | +33% |
| sieve | +14% | +13% | +14% | +18% | +16% |
| collatz | +116% | +72% | +121% | +75% | +54% |
| lcg | +82% | +41% | +76% | +41% | +805% |
| gcd_sum | +15% | +6% | +12% | +13% | +3% |
| matmul | +71% | +48% | +82% | +68% | +34% |
| histogram | +70% | +141% | +76% | +84% | +64% |
| units | +144% | +63% | +113% | +377% | +63% |
| tagged, no machine counters, against repaired: total | +58% | +65% | +61% | +55% | +73% |
| its matmul | +207% | +125% | +235% | +158% | +99% |
| the other layout, against the chosen one: total | +10% | +2% | +9% | +10% | +5% |
| aobench, tagged against repaired | +1% | 0% | -1% | -7% | -2% |
| nodes, tagged against repaired | +8% | -4% | +3% | +1% | 0% |
| nodes, tagged against today's | +3% | 0% | +2% | -2% | -2% |

Reading it:

- **Today's code is not the baseline it looks like**: repairing the comparisons alone takes
  14% to 29% off `ints`. Against today's code as it is, this table's tagged runtime is +5% to
  +27%, and against the repaired runtime +43% to +51%. **Neither is the design's cost**: this
  table's "tagged" keeps a machine counter inside the body of every `range()` loop, which the
  designed loop does not; with the designed loop `ints` is +37% to +65% natively (the table under
  "The `range()` loop" below, and section 8).
- **Per part, the cost is where integer arithmetic on plain `int`s is all there is**:
  `collatz`, `lcg`, `histogram` and `units` are 1.4 to 2.4 times slower natively (`units` 4.8
  times with g++, `lcg` 9 times on WebAssembly: both below); `sieve` and `gcd_sum`, whose time
  is memory and division, +3% to +18%.
- **`units` is slower by what is no longer inlined**: the method `update()` (three integer
  statements) stops being inlined into its loop when its fast paths grow. With `noinline` on
  both sides (`micro.cpp`), the same method is -2% to +31% natively and +50% on WebAssembly.
- **`lcg` on WebAssembly** is a multiply by a constant inside a mask. In today's code the C++
  compiler sees that it cannot overflow and drops the check; with the tag it cannot see it,
  and a checked 64-bit multiply is a library call there (no instruction gives the high half
  of a product; today's `sum_squares`, whose `i * i` is checked, already pays it: 5.9 ns an
  iteration). A test that both values fit 32 bits before the multiply would avoid the call;
  not tried.
- **The programs with no integer work in their loops stay under 8%**: aobench is -7% to +1%
  against the repaired runtime. It has no
  integer operation in its loops, so 5% to 7% is the spread of this method for programs of
  this size. "Under 8%" is what is shown, not "free".
- **The other layout is slower in total on every toolchain** (+2% to +10%).

**The pieces** (`micro.cpp`):

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| sum_squares: checked / tagged / machine (ms) | 31.4 / 36.4 / 14.5 | 30.6 / 56.7 / 18.8 | 30.2 / 36.4 / 13.8 | 36.5 / 54.0 / 25.8 | 77.6 / 99.3 / 25.9 |
| lcg: checked / tagged / machine | 29.8 / 53.6 / 29.8 | 47.1 / 67.1 / 28.1 | 31.1 / 54.5 / 31.1 | 42.6 / 57.1 / 41.2 | 16.6 / 119.5 / 16.8 |
| collatz: checked / tagged / machine, `i64` stores | 39.4 / 85.8 / 48.6 | 102.6 / 119.9 / 54.2 | 42.9 / 86.2 / 46.6 | 67.0 / 87.4 / 83.5 | 59.8 / 113.9 / 70.7 |
| units, not inlined: checked / tagged / machine, `i32` fields | 8.3 / 10.9 / 11.3 | 12.8 / 16.0 / 10.5 | 9.6 / 9.4 / 10.7 | 12.5 / 14.3 / 12.9 | 16.3 / 24.5 / 11.9 |
| a sum of products: 64 bits / 128 bits (ns per element) | 0.47 / 0.59 | 0.42 / 0.55 | 0.55 / 0.63 | 0.88 / 0.85 | 0.75 / 3.13 |
| `(a * b) % m` through 128 bits (ns) | 3.0 | 4.5 | 3.2 | 4.8 | 17.5 |
| a mark of one `list[int]` of 4 million: today / tagged (ms) | 0.001 / 1.03 | 0.000 / 1.47 | 0.001 / 1.33 | 0.001 / 1.67 | 0.003 / 1.85 |
| a mark of a million objects, tagged build: three `i32` fields / three `int` fields (ms) | 10.2 / 12.5 | 11.9 / 12.7 | 7.6 / 7.6 | 20.4 / 19.5 | 12.3 / 13.9 |
| the same in the checked build, where neither is traced | 12.7 / 11.6 | 12.6 / 12.2 | 7.4 / 7.2 | 18.6 / 18.7 | 14.4 / 13.0 |
| a 32-byte cell: taken and given back / taken / its share of the collection after (ns) | 4.0 / 2.5 / 2.8 | 6.1 / 5.2 / 4.9 | 5.3 / 17.7 / 3.1 | 6.7 / 3.4 / 3.5 | (*) |
| a sum in big integers, 4 million steps, MB allocated: nothing freed / both values freed by hand / under section 7's rule as written (the product freed, the running total not) | 207 / 0 / 111 | 207 / 0 / 111 | 207 / 0 / 111 | 207 / 0 / 111 | (*) |

"Checked" is the kernel as the compiler writes it today, against `rt_fix`; "tagged" the same
source against `rt_tag`; "machine" what C9b would write (the program has `i32` parameters,
`i64` for what the `while` carries, `i32` fields): the same source in both builds, and the
figure is the `rt_fix` build's. (The other build's figure for identical code differs by up to
25% with g++, 65.7 against 83.5 ms for collatz: code placement, which is the size of the
spread for single kernels.) (*) On WebAssembly the sum without giving back ran out of memory:
1.4 GB of garbage in 7 runs with no collection between them (the micro program never reaches
an idle point); the rows after it did not run.

- **A proven operation is faster than today's**, having no check: `sum_squares` in machine
  integers takes 33% to 71% of the checked form's time.
- **A value carried round a `while`, declared `i64` and stored with `i64(...)`**, is computed
  in 128 bits and tested at the store (`collatz`, machine): -47% (MSVC) to +25% against the
  checked form. So stating widths gives back about today's speed, not more, where every step
  is a store.
- **128 bits**: a sum of products in an `i128` costs 1.0 to 1.3 times the 64-bit loop natively,
  with MSVC's two-word struct as with `__int128`, and 4.2 times on 32-bit WebAssembly.
- **The collector**: a `list[int]` costs 0.26 to 0.46 ns per element to mark where it costs
  nothing today (the loop compiles away). A million objects with three `int` fields against
  three `i32` fields: -1 to +2 ms on 8 to 20, and the same two classes differ by as much in
  the build where neither is traced, so nothing is shown either way.
- **Giving a cell back**: 4.0 to 6.7 ns for a cell taken and given back, against 2.5 to 5.2 ns
  to take one (17.7 with clang on Linux, where the 320 MB it takes are fresh pages) and 2.8 to
  4.9 ns more for its share of the collection that frees it later. About the same; what is
  gained is the memory, and how much depends on the rule: 207 MB with nothing freed, 0 with
  everything freed by hand, 111 under the rule section 7 got to (the review's count; the
  prototype itself only has the first two).

**How much the rules prove.** Counted by `ranges.ml` over every program of the corpus and the
tests that `snakehead check` accepts on its own: static sites, every reachable function, the
`stdlib/` modules a program imports included. An operation is an `int`-typed `+ - * // % ** <<
>> & | ^ ~`, unary minus or `abs()`, or an augmented assignment of an `int`.

| | programs | `int` operations | proven: 64 bits | proven: 128 bits | no range | `int` locals with a range | `range()` counters with a bound |
|---|---|---|---|---|---|---|---|
| `corpus` (`reentry.py` is in `tests/hosts`) | 4 | 27 | 13 (48%) | 0 | 14 (52%) | 0 of 12 | 2 of 12 |
| `tests/cases` | 109 | 790 | 400 (51%) | 16 (2%) | 374 (47%) | 57 of 448 | 71 of 114 |
| `tests/hosts` | 14 | 121 | 46 (38%) | 2 (2%) | 73 (60%) | 5 of 36 | 21 of 24 |
| `tests/modules` | 12 | 29 | 7 (24%) | 0 | 22 (76%) | 1 of 7 | 1 of 1 |
| `ints.py` | 1 | 49 | 11 (22%) | 0 | 38 (78%) | 1 of 24 | 0 of 16 |

Why an operation has no range, by its first operand without one (the first four rows
together, 483 operations): a local without a range, 167 (a `while` loop's variable, an
accumulation the rules do not cover, a copy of a parameter); a parameter of plain `int`, 149;
a field of plain `int`, 61; a call's result, 55; a `range()` counter whose bound has no range,
18; an element of a `list[int]` or a dict value, 15; the operation itself (its result leaves
128 bits, or the operation has no rule), 18.

- **About half of the integer operations are proven as the programs stand**, almost all in 64
  bits. What is proven is mostly arithmetic with a constant that narrows (`i % 3`, `x & 1`)
  and on `range()` counters with constant bounds; few locals have a range of their own (57 of
  448 in `tests/cases`).
- **This is not the expected share for a game.** These are tests, written to exercise the
  compiler, with literal bounds; `tests/hosts`, the nearest to scripts under an engine, has
  40%. And it counts sites, not operations executed: in `ints`, 22% of the sites are proven
  and they are not the ones in the inner loops.
- **Of the `range()` counters, 95 of 151 have a bound** by the rules (the bound is a constant
  or has a range). Today all of them are machine integers; under the design the others are
  too, by one run-time test per loop (section 8), which is why the "tagged" row and not the
  "no machine counters" row is the design's cost.

**A game-shaped program** (`game.py`, written for the second version: 10,000 objects with
float positions and five plain `int` fields, hit points, a cooldown, a state, two counters;
one method per object per frame, 600 frames; a tile count indexed from the positions; the
same output under CPython 3.14.4 and in every variant). Milliseconds per frame; two sessions,
the second on a busier machine (its absolute times are higher), each row compared inside its
session:

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| today's code | 0.057 | 0.095 | 0.067 | 0.071 | 0.196 |
| repaired, against today's | -4% | -18% | -3% | -20% | -4% |
| **tagged, against repaired** (first session / second) | **+40% / +36%** | **+45% / +52%** | **+33% / +50%** | **+58% / +52%** | **+43% / +36%** |
| tagged, against today's as it is | +35% | +18% | +28% | +27% | +37% |
| the five fields declared `i32`, today's compiler, repaired runtime, against plain `int` repaired | +7% | +15% | +8% | +10% | +3% |
| the same on the tagged runtime (today's lowering: no C9b) | +41% | +58% | +38% | +45% | +16% |

In absolute terms (first session): 5.5 / 7.7 / 6.5 / 5.7 / 18.8 ns per object per frame
repaired, 7.7 / 11.2 / 8.6 / 9.0 / 26.8 ns tagged: 2.1 to 3.5 ns more per object natively, 8.0
on WebAssembly; for 10,000 objects 0.02 to 0.04 ms of a frame natively. So the shape of a game
script's update loop costs +33% to +58% after C9a. Declaring the
fields `i32` brings it to +3% to +15% of the plain-`int` version (what is left is today's
checked store, a call that is not inlined), but only where the arithmetic is then done in
machine integers, which is C9b: on the tagged runtime with today's lowering the `i32` version
is hardly better than the plain one.

**The `range()` loop** (section 8 has the design and the table). With the designed fast path
(`mk_rloop.py`: the bound read once, the body's `i` a tagged word made by a shift), `ints` is
+65% (clang, Windows), +50% (MSVC), +56% (clang, Linux), +37% (g++) and +44% (wasm) against
the repaired runtime; with a machine counter in the body, +47 / +60 / +41 / +37% / +46% in
the same session; with the counter tagged too, +69 / +88 / +67 / +49% / +65%. The second
version measured a patch that read the bound once but left the body's counter a machine
integer, and called it the design; the review built the designed one and found the
difference.

**Code size**, the `.text` of the program's own object file (bytes; repaired / tagged):
`ints` 19002 / 22705 with clang on Windows (+19%), 16542 / 21288 with clang on Linux (+29%),
16178 / 23354 with g++ (+44%); `game` 8306 / 10568 (+27%), 6951 / 9257 (+33%), 7343 / 9894
(+35%). Before `own` arguments, before a real library, and not measured with MSVC or
Emscripten.

**What `@noalloc` would accept.** The prototype, following direct calls and constructors
(not overrides, not calls through values; without 2.7's conversion sites), over the programs
the compiler accepts on their own; `@realtime` is today's claim:

| | claimed functions | of them reaching an integer operation | of those, rejected | all functions | reaching an integer operation | of those, reaching one without a range |
|---|---|---|---|---|---|---|
| `corpus` | 0 | 0 | 0 | 30 | 10 | 9 |
| `tests/cases` | 7 | 4 | 4 | 1190 | 415 | 339 |
| `tests/hosts` | 0 | 0 | 0 | 116 | 46 | 39 |
| `tests/modules` | 3 | 1 | 1 | 94 | 29 | 25 |

All five claimed functions that do integer work would be rejected (`Body.step`: `self.steps
+= 1` on a plain field; `count_in`, `total`: an element of a `list[int]` summed; `fib`;
`capped`), and 412 of the 500 that reach an integer operation (82%) reach one without a
range. The counts are of (program, function) pairs: a function of a module that several test
programs import, a `stdlib/` one included, is counted once per program. Half of the operations are
proven, but a function is accepted only if all
of its own and its callees' are. Point 17.

**Found on the way:**

- On `0.2`, `Int` against an `int` literal or a `std::int64_t` compares through `double`
  (`operator==(Int, double)`, `compare_exact`): `x != 1`, `x % 2 == 0`, and the bound test of
  every `for i in range(n)`. That is a wrong result above 2**53, not only a slow one: `n ==
  9007199254740993` is true for `n = 2**53`. Task I0 below.
- clang for Windows has `__int128` but links no 128-bit division (section 3).
- MSVC's two-word integer written through a pointer cast is 12 times slower than through a
  local (section 3).

### 1. The tagged word

**Options.**

- **(a) One 64-bit word, a small integer when bit 0 is clear** (the value times two), a
  pointer plus one otherwise. Arithmetic on two small integers needs no untagging for `+`, `-`,
  `&`, `|`, `%` and the comparisons; a zeroed word is the integer 0.
- **(b) The same with the tag the other way round** (small: the value times two plus one; a
  pointer as it is), which is what most Lisp and Ruby systems use. A zeroed word is then a null
  pointer, which is no integer, so every cell the collector hands out zeroed, every `Int()` and
  every `memset` of a new list needs a second step.
- **(c) A wider value** (16 bytes: a 64-bit integer and a tag or a pointer beside it), so that
  every 64-bit integer stays inline. Lists of `int` double in size, an `int` no longer travels
  in one register, and `Any` (16 bytes today) grows to 24.
- **(d) A float-style box** (NaN boxing): nothing to gain, `int` and `float` are told apart by
  the type system already.

**Choice: (a).**

```
bit 0 == 0             a small integer: the word is the value * 2      -2**62 ... 2**62 - 1
(word & 3) == 1        a big integer: the word is its address + 1
word == 3, word == 7   False, True: a bool held where an int is expected
```

**Why.**

- (a) against (b), measured with both layouts in the same prototype (`ints`, "the other
  layout" above): (b) is slower in total on every toolchain here, by 2% to 10%, and (a) needs
  no initialisation: `snakehead::gc::allocate` hands out
  zeroed cells, and a zeroed `int` field or list slot is already 0.
- (c) keeps what today's `Int` has (64 bits inline) but pays for it in every list, field and
  argument; the values between 2**62 and 2**63 that (a) sends to the heap are hashes and bit
  masks, which a program holds in `u64` or `i64` fields (fixed-width, never tagged).

**The rules of the representation.**

1. **One form per value.** A big integer is never in the small range: an operation whose
   result fits gives the small word. So equal words are equal integers, two unequal small words
   are unequal integers, and only a comparison with a big integer or a bool on one side
   looks inside. (`True == 1` is the one case of two different words that are equal.)
2. **The range held in the word is -2**62 to 2**62 - 1, on every target.** The word is 64 bits
   on 32-bit WebAssembly too (a wasm `i64`, as today's `Int` is): the address is its low 32 bits
   plus the tag. A word of 32 bits there would send every value above 2**30 to the heap (a
   colour, a time in milliseconds) and would make the points where a program allocates differ
   between targets. Point 3 for the maintainer says why this range is more than "the
   implementation's".
3. **The collector tells a pointer by `(word & 3) == 1`**, in the type's trace function, which
   then marks `word - 1`. The layout needs the two low bits of an address to be clear: cells
   from the collector's pages are aligned to 16 bytes (`snakehead::gc::alignment`), large ones come
   from `calloc` (16 bytes on the 64-bit targets, 8 on 32-bit WebAssembly), and a constant
   outside the heap (rule 7) is declared with that alignment. The collector itself learns
   nothing: `Tracer::mark` takes an object pointer as today. The test must be made before `mark`:
   `mark` accepts any
   address inside a page and would take an odd small integer that happens to point into the
   heap for the cell around it.
4. **Every place that holds an `int` and can be reached from the heap is traced and has the
   write barrier**: a field (a class that has only `int` and `float` fields gets a trace
   function, where today it has none to run), a list element, a dict key or value, a tuple
   item, a union's alternative, an `Any`'s payload, a closure's cell, a generator's frame.
   The runtime already calls `trace(Tracer&, const Int&)` for each of these (it does nothing
   today), and `snakehead::shaded(v)` is the barrier of every store of a traced value, so the
   change is that one function's body and that the lowering writes `shaded()` for `int`
   stores into the heap (`self.n = shaded(e)`, `xs.assign(i, shaded(e))`), where today it does
   for references only. A store of a value the compiler holds as a machine integer needs
   neither (it is encoded small or freshly allocated; a new object is grey already).
5. **A bool in an `int`** (4.3's table, row 1) comes from two places only: an `Any` narrowed
   by `isinstance(x, int)` while it holds a bool, and a `bool` assigned or passed where an
   `int` is declared. Arithmetic takes it as 0 or 1 and gives an int, on the slow path (the
   fast path's test `((a | b) & 1) == 0` already fails for it), unary plus included (the
   checker drops `+x` today). `&`, `|` and `^` of two bools give a bool, as in CPython.
   `str()`, `repr()`, `print`, formatting without a number presentation, `type()` and
   `isinstance(x, bool)` read the tag. A value the compiler holds as a machine integer is
   never a bool: see "Held as a machine integer" in section 2.
6. **`Any`** keeps its 16 bytes: its `int` alternative holds the word (and is traced by rule
   4); its `bool` alternative stays, and narrowing it to `int` gives the word 3 or 7.
7. **A constant outside the small range** (a literal, a `Final`, a folded expression such as
   `2**100`) is an object the compiler writes into the program's data: the same header and
   limbs as a heap one, immortal, outside the heap. Reading it is loading a word: no
   allocation at any evaluation, so it is neither of 2.7's two kinds of site, whatever its
   size (a literal beyond 128 bits has no range and still allocates nothing). It needs no
   root: `Tracer::mark` ignores an address that is in no page and no large cell, as it does
   for every pointer outside the heap today. It is never owned (section 7): a constant is not
   an operation's result, and `release` is never reached with one. That holds for a program
   image that stays loaded as long as the heap does. Where a module can be unloaded or
   replaced while the heap lives (hot reload in development, a mod), a word in the heap may
   outlive the image's data: such a module's big constants are instead made on the heap when
   the module is loaded and held by a root of the module (one allocation per constant per
   load, none per evaluation). Which modules are of that kind is the reload design's to say
   (point 19).
8. **What a person sees.** A fatal report and every text the runtime prints go through the
   decimal conversion, so they show the number. A debugger shows the raw word unless told
   otherwise: C9a ships a `snakehead.natvis` entry and a gdb / lldb summary for `snakehead::Int`
   (small: the word shifted; `False` / `True`; big: sign, limb count and the first limbs).
   Not designed further than that.

**The operations** (the prototype's `int_tagged.hpp` has them all). The fast path of `a + b`
is `((a | b) & 1) == 0`, the 64-bit add, and its overflow flag; of `a * b`, the same test and
`(a >> 1) * b` with its flag; `a % b` and the comparisons work on the words as they are;
`a // b` shifts both down and the quotient up. Everything else is one call of a function of
`bigint.cpp` that is marked cold, takes the two words and returns a word. An index, a count, a
shift amount and the like are read by `Int::as_index()`: the value of a small word, 0 or 1
for the words of `False` and `True` (`xs[True]` is `xs[1]` in CPython); a big one raises what
CPython raises for it there (`IndexError: cannot fit 'int' into an index-sized
integer`, `OverflowError` of the same text for `[0] * n`, and so on; I1 lists them against
CPython). `Int::value()` goes (counts about 310 uses of `Int` and 490 of `int64_t` in
the runtime to look at).

### 2. The range rules as an algorithm

3.3 gives four rules. This section makes them an algorithm over the HIR (`Hir.stmt`,
`Hir.expr`: one `var` per Python variable, structured statements, no SSA), with every choice
the four rules leave open written down, so that two implementations give each expression the
same range. `ranges.ml` of the prototype implements it (with doubles for bounds, which I2
replaces: 2.1).

**What the rules are for, and what they are not.** They define, for every `int` expression of
a function, a *range* or none. The claims of 4.5 and the report of `--effects` and `--ranges`
read exactly that. The code generator reads it too, and may also do what no program can see
(keep the counter of `for i in range(n)` in a machine integer after one test that `n` is
small, test a tag once for a whole expression): that is not a range, changes no report and
makes nothing acceptable under `@noalloc`.

#### 2.1 Bounds

A range is a pair of bounds `[lo, hi]`, `lo <= hi`, each a mathematical integer. While it is
computed, a bound may also be missing (`-inf` for `lo`, `+inf` for `hi`): `min(x, 100)` of an
`x` without a range is `[-inf, 100]`, and `max(0, min(x, 100))` is `[0, 100]`. **An expression
has a range when both bounds are present.** A bound below -2**127 becomes `-inf` and one
above 2**127 - 1 becomes `+inf`, as soon as it is computed: nothing is tracked beyond 128
bits (so `(a * b * c) % m` has the range `%` gives it, and the product in it has none; and
`(a * b) // c` has no range when the product leaves 128 bits, though the quotient may fit:
point 15). The
compiler computes bounds exactly: products of two 128-bit bounds need 256 bits before they are
cut, so I2 brings a small exact integer type of its own (point 12).

#### 2.2 What has a range by itself (rule 1)

3.3's rule 1 names a constant, a fixed-width type, `range()`, `len()` and the narrowing
operations. The rows on `IntEnum` and `Literal`, on a `bool`, and (in 2.3) on a conditional
expression and `pow(a, n, m)`, and 2.5's row on a `for` over a container of fixed-width
elements, are this note's additions: each follows from a type or from another row, and each is
the maintainer's to accept (point 6).

| Expression | Range |
|---|---|
| an integer literal; a module constant (`Final`) folded to an int; an `IntEnum` member; a value of a `Literal[...]` of ints | the value; for a `Literal` type, from its smallest to its largest value |
| a read of anything whose type is fixed-width: a field, an element, a parameter, a local, a call's result, a host function's result (`Widen`) | the type's: `i8` ... `i64`, `u8` ... `u64` (`u64`: 0 to 2**64 - 1) |
| a `bool` used as an int | `[0, 1]` |
| `len(x)` of a list, tuple, str, dict, set or frozenset | `[0, 2**60]` (point 5). These are the only things `len()` takes today; `len(range(...))` (up to 2**63 - 1 in CPython) and a user `__len__` are not in the subset and would need rows of their own |
| the variable of `for v in range(a, b, s)`, `s` a constant | for `s > 0`: `[lo(a), hi(b) - 1]`; for `s < 0`: `[lo(b) + 1, hi(a)]` |
| a local | its range (2.5), cut by the facts in force (2.4) |
| a parameter, a field, an element, a dict value, a call's result of plain `int`; an `int` out of an `Any` or a union; `int()`, `round()`, `sum()`, `hash()`, `ord()`, `divmod()`, `list.index()` and every other built-in not in this table | none (rule 4; point 6 lists the built-ins that could have one) |

#### 2.3 Operations (rule 2)

3.3 says an operation gives "the exact interval of its result". For `+`, `-`, `*`, `//`,
`<<`, `>>`, unary minus, `abs` and `**` that is what the table below computes. For `%`, `&`,
`|` and `^` the exact interval of two intervals has no closed form (the smallest `x % y` over
two intervals is a number-theory question), so **the formulas here are the rule**, not their
exactness (point 1). `a`, `b` are the operands' bounds; arithmetic with a missing bound gives
a missing bound, except that 0 times anything is 0.

| Operation | Result |
|---|---|
| `a + b`, `a - b` | `[lo(a) + lo(b), hi(a) + hi(b)]`, `[lo(a) - hi(b), hi(a) - lo(b)]` |
| `a * b` | the smallest and the largest of the four products of bounds |
| `-a`, `abs(a)` | `[-hi(a), -lo(a)]`; `a` when `lo(a) >= 0`, `-a` when `hi(a) <= 0`, else `[0, max(-lo(a), hi(a))]` |
| `a // b` | `b` is split into its part below 0 and its part above 0 (0 itself raises); for each part, the smallest and largest of the four floor quotients of bounds (a quotient by a missing bound is 0, or -1 when the signs differ); the hull of the parts. No part: none |
| `a % b`, `b` one constant `m != 0`, `a` with a range and `lo(a) // m == hi(a) // m` | `[lo(a) % m, hi(a) % m]` |
| `a % b`, `lo(b) > 0` otherwise | `a` itself when `lo(a) >= 0` and `hi(a) < lo(b)`; else `[0, hi(b) - 1]`, and `[0, min(hi(a), hi(b) - 1)]` when `lo(a) >= 0` |
| `a % b`, `hi(b) < 0` | the mirror image: `a` itself when `hi(a) <= 0` and `lo(a) > hi(b)`; else `[lo(b) + 1, 0]`, and `[max(lo(a), lo(b) + 1), 0]` when `hi(a) <= 0` |
| `a % b`, `b` of either sign | `[min(0, lo(b) + 1), max(0, hi(b) - 1)]` |
| `a & b` | both `lo >= 0`: `[0, min(hi(a), hi(b))]`; one `lo >= 0`: `[0, that operand's hi]`, whatever the other is (a range for an operand that has none: this is `x & 0xFF`); else, both with ranges, `[-P, P - 1]` |
| `a \| b`, `a ^ b` | both `lo >= 0`: `[max(lo(a), lo(b)), P - 1]` for `\|`, `[0, P - 1]` for `^`; else, both with ranges, `[-P, P - 1]`. `~a` is `a ^ -1` in the HIR and comes out as `[-P, P - 1]` |
| `a << n` | with `k = max(lo(n), 0)`: the smallest and largest of `lo(a) * 2**k`, `lo(a) * 2**hi(n)`, `hi(a) * 2**k`, `hi(a) * 2**hi(n)` |
| `a >> n` | the same four with floor division by the power; by a missing `hi(n)` a bound becomes 0, or -1 if negative |
| `a ** n`, `n` one constant `>= 0` | `n` odd: `[lo(a)**n, hi(a)**n]`; `n` even: `[0, max(...)]` when `a` spans 0, else the smaller and the larger of the two powers; `n == 0`: `[1, 1]`. Any other exponent: none |
| `min(a, b, ...)`, `max(a, b, ...)` | `[min of the los, min of the his]`, `[max of the los, max of the his]` |
| `x if c else y` | the hull of `x` under the facts of `c` and `y` under those of `not c` |
| `pow(a, n, m)` | as `a % m` of an `a` without a range |

`P` is the smallest power of two with `-P <= min(lo(a), lo(b), 0)` and `max(hi(a), hi(b), 0)
<= P - 1`. A division or shift that would raise (`ZeroDivisionError`, a negative count) has
the range of the cases that do not.

#### 2.4 Facts: a comparison on the branch taken

A *fact* is `v op e`: a local `v` of type `int` that no closure assigns, one of `<`, `<=`,
`>`, `>=`, `==`, and an `int` expression `e`. It cuts the range of each read of `v` where it
is in force, by the bounds of `e` computed where the comparison stands (`v < e` gives `hi(v)
<= hi(e) - 1`, `v >= e` gives `lo(v) >= lo(e)`, `v == e` both). Facts are about locals only: a
field compared and read again may have changed in between; read it into a local.

Where facts come from, with `c` a condition:

- `v op e` and `e op v` (turned round) give that fact where `c` holds, and the opposite one
  (`<` for `>=`; none for `==`) where it does not; `!=` gives `==` where it does not hold.
- `a < v < b` (a chain) and `c1 and c2` give the facts of each part where they hold, and
  nothing where they do not; `c1 or c2` gives the opposite facts of both where it does not
  hold; `not c` swaps the two.
- `if c: A else: B`: `A` has the facts of `c` holding, `B` those of it not holding. After the
  statement: if `A` always leaves (its last statement is `return`, `raise`, `break`,
  `continue`, a failed `assert`, or an `if` both of whose blocks do), what holds at the end of
  `B`; the same the other way round; otherwise what held before, less the facts dropped below.
  `assert c` is an `if not c` whose block always leaves.
- `while c: B`: `B` has the facts of `c` holding; after the loop, if `B` has no `break` of
  this loop, those of `c` not holding.
- the second operand of `and` / `or` and the branches of a conditional expression, likewise.

**When a fact is dropped.** A fact `v op e` is dropped where `v`, or any local that occurs in
`e`, is *defined*: by any row of 2.5's table, not by `=` alone. So it is dropped at an
assignment and an augmented assignment, at a `for` whose target it is, at an unpacking, at
`with ... as v`, at `v = yield`, from there on. And because a loop's body may run before what
stands above it runs again, at the head of a `while` or a `for` every fact on a local that
the loop defines anywhere in its body (its own target included) is dropped, for the body and
for what follows the loop.

**What holds after a statement.**

- After an `if`: as above (the end of the block that does not leave, or what held before
  less the facts on what either block defines).
- After a `while`: what held at its head (after the drops above), plus `c` not holding when
  the body has no `break` of this loop.
- After a `for`: what held at its head after the drops above. Nothing gained in the body.
- After a `try` or a `with`: what held before the statement, less the facts on every local
  the statement defines anywhere in it. **Nothing gained inside it survives**: a fact from an
  early exit in the `try` body is not true on the path through a handler. The handlers, the
  `else` and the `finally` start from the same state.

Three programs that pin these down (the prototype prints the ranges on the right; the literal
reading of "an assignment to `v`" or of "any definition is a reset" would print the wrong
ones):

```python
def f(k: int) -> int:                # f(0) returns 10000
    s = 0
    for i in range(1000):
        for s in range(min(k, 5)):   # defines s, but may run zero times: it stops no count (2.6)
            pass
        for j in range(10):
            s += 1                   # [1, 10004]; not [0, 14]
    return s

def g() -> int:                      # returns 198
    i = 0
    if i < 1:
        for i in range(100):         # a for target is a definition: the fact i < 1 is dropped
            pass
        return i * 2                 # [0, 198]; not [0, 0]
    return 0

def h(n: int) -> int:
    try:
        if n > 100:
            raise Bad()              # an early exit: n <= 100 holds in the rest of the try body
        check(n)                     # may raise too
    except Bad:
        pass
    return n * 2                     # no range: h(500) gets here with n == 500
```

All of 2.4 is this note's reading of five words of 3.3 ("a comparison on the branch taken"):
point 14.

#### 2.5 The range of a local

A local has **one range for the whole function**: the hull of what its definitions give.
(3.3 does not say whether a range belongs to a variable or to a point of the program; a range
per point needs a fixed point over loops, whose widening would have to be part of the
language. Point 2.) Facts are what makes a read narrower than that.

The definitions of an `int` local `v`:

| Definition | Gives |
|---|---|
| `v = e`; `v: T = e` | the range of `e` under the facts in force there |
| `for v in range(a, b, s)` | 2.2's row |
| `for v in xs`, over a list, tuple, set, dict or str | the element type's range (2.2: fixed-width, `bool`, `Literal`), else none |
| the variable of a comprehension's `for` (`[e for v in ...]`): a local of the comprehension's own scope, in the HIR a hidden loop | as the `for` rows above; the comprehension's loop counts as a loop for 2.6 |
| `v += e`, `v -= e`, `v *= e` and every other augmented assignment | the operation on `v`'s own range and `e` (so it depends on `v`) |
| a parameter; a target of an unpacking; `x = yield`; `with ... as v`; a `for` over a generator; a local shared with a closure that assigns it or reads it after it changes (`Hir.var.boxed`) | none for plain `int`, the type's for a fixed-width type |

A local's range is found from the ranges of the locals its definitions mention, so the locals
are taken in dependency order:

1. **The graph.** `v` depends on `w` when `w` occurs in an expression of a definition of `v`
   (for a `range()` loop its bounds), in the `e` of a fact in force at a definition of `v` or
   as that fact's variable, or, for `v += e` / `v -= e`, in the bounds of a `range()` loop
   around it; and `v` depends on itself when it has an augmented assignment.
2. **Components.** The strongly connected components of that graph are taken dependencies
   first. A local alone in its component and not depending on itself gets the hull of its
   definitions. The others are settled by rounds:
3. **A round.** Every local of the component not settled yet is evaluated with the unsettled
   locals of the component having no range (all at once, from the state at the start of the
   round). Those whose definitions all have a range are settled with the hull. (This is `x =
   (x * 1103515245 + 12345) & 0x7FFFFFFF`: the `&` has a range whatever `x` is.) If a round
   settles none, rule 3 is tried on each unsettled local (2.6) and those it gives a range are
   settled. Rounds repeat until one settles nothing; what is left has no range (rule 4: the
   variable of a `while` loop, `v *= e` in a loop, `a, b = b, a + b`).

The rounds only ever settle, never revise, and each depends on the state at its start alone,
so the result does not depend on the order locals are visited in.

#### 2.6 Rule 3: `v += e` and `v -= e` under bounded loops

It applies to an unsettled local `v` when:

- every definition of `v` is either a *base* definition (any row of 2.5's table but an
  augmented assignment) that has a range with `v` and the other unsettled locals having none,
  or `v += e` / `v -= e` (the augmented statements, not `v = v + e`: point 7) whose `e` has a
  range under the same condition; and there is at least one base definition;
- each `v += e` has a finite *count*: walk outward from the statement through the loops around
  it. At each loop, first look at that loop's body: if an **assignment statement `v = e`**
  stands there as a statement of the body itself (not inside an `if`, a `try`, a `with` or an
  inner loop) before the statement that holds the `v += e`, stop: the count is the product so
  far. Only `v = e` stops a count: it always runs when control passes it. A `for` whose target
  is `v` is a base definition and stops nothing, because it may run zero times (the first
  program of 2.4). Otherwise
  multiply by the loop's bound and go on. Past the outermost loop, stop. The bound of `for x
  in range(a, b, s)` is `max(0, ceil((hi(b) - lo(a)) / s))` for `s > 0` and `max(0,
  ceil((hi(a) - lo(b)) / -s))` for `s < 0`, when those bounds are present; of a `for` over a
  list, tuple, set, dict or str, `2**60` (2.2's bound for `len`); a `while` and a `for` over a
  generator have none, and the count is then not finite.

Then the range of `v` is the hull of its base definitions, widened at each end by the sum, over its
augmented assignments, of `count * e` (for `-=`, of `-e`), each term taken as `[min(0, count *
lo), max(0, count * hi)]` (a statement under an `if` may run fewer times, down to none).

The count is right because between two runs of an assignment that stands at the top of a
loop's body, the statement runs at most the product of the bounds of the loops inside that
one; and a base definition that is not such an assignment only adds its range to the hull.

This is wider than 3.3's sentence in three ways, each the maintainer's to accept (point 7): it
applies outside any loop (count 1), with several base definitions, and to an `e` that reads
`v` under a fact.

#### 2.7 Held as a machine integer; the small range

For the generated code, an `int` expression with a range is held in a machine integer:
`std::int64_t` when the range fits it, else `snakehead::i128` (section 3); without a range it is
the tagged word. Three refinements:

- **A selection keeps what it selects.** `min`, `max`, a conditional expression, a plain
  read and a `bool` passed where an `int` is declared give one of their operands back. They
  have the range of 2.2 and 2.3 (the claims read it), but they are held as a machine integer
  only if every operand they can give back is. Otherwise the result is the tagged word it
  selected, which may be a bool (section 1, rule 5): `max(0, min(x, 1))` of `x == True`
  prints `True` in CPython. A local is held as a machine integer
  when it has a range and every one of its definitions is; this is settled after the ranges,
  by clearing locals until nothing changes.
- **An operation is done in the width of its result**: operands are widened to it (a tagged
  operand of `x & 0xFF` or `x % 10` goes to a runtime function that takes the word and returns
  a machine integer; neither allocates).
- **A machine integer that goes where a plain `int` is** (an assignment to a local without a
  range, a store into a field or an element, an argument of a plain `int` parameter, a result,
  an `Any`, a `print`) is encoded: shifted, when its range is inside the small range; else by
  a test and, outside the small range, an allocation. **That conversion is an allocation
  site**, which 4.5 does not name: `self.n = h & 0xFFFFFFFFFFFFFFFF` on a plain `int` field
  allocates for half of the possible values. So the small range, -2**62 to 2**62 - 1, has to
  be part of the rules, and the same on every target (point 3).

What `@noalloc` then rejects in the `int` domain: (1) an operation of 2.3's table, or an
`int()`, `round()`, `sum()`, `divmod()`, that has no range (not `min`, `max`, a conditional
expression, a copy or a comparison: they make no new integer); (2) a machine integer whose
range is not inside the small range, converted to a plain `int`. `--effects` lists each with
its line, and `--ranges` prints one line per `int` expression: the range, or the operand that
has none (as the prototype does: "a parameter of plain int", "a field of plain int", ...).

#### 2.8 Worked examples

Run through the prototype (`bench/examples.py`, `SNAKEHEAD_RANGES=lines`); ranges as it prints
them.

```python
total = 0
for i in range(100):
    total += i                # 3.3's own: i is [0, 99]; total has a reset [0, 0] and one
                              # `+=` with count 100 and e in [0, 99]: [0, 9900]. 64 bits.

self.score += 1               # 3.3's own: a field of plain int has no range: none.
                              # With `score: i32`: self.score = i32(self.score + 1), whose
                              # sum is [-2**31 + 1, 2**31], and the store checks the width.

def bounded(xs: list[int], n: int, m: i32) -> int:
    count = 0
    for x in xs:
        if x > 0:
            count += 1        # count 2**60 (a loop over a list), under an if: [0, 2**60]
    low = n & 0xFF            # [0, 255] whatever n is
    k = n % 10                # [0, 9]
    c = max(0, min(n, 100))   # [0, 100]; held tagged: it gives n back, which may be a bool
    area = m * m              # [-2**62, 2**62]: 64 bits
    cube = area * m * m * 2   # [-2**125, 2**125]: 128 bits
    seventh = cube * cube     # leaves 128 bits: none

def narrowed(n: int) -> int:
    if n < 0 or n > 1000:
        return 0              # the if always leaves: after it n >= 0 and n <= 1000
    total = 0
    for i in range(n):        # i is [0, 999], the loop's bound 1000
        total += i * 3        # [0, 2997000]

x = n                         # no range (n is a parameter)
while x != 1:
    x = x // 2 if x % 2 == 0 else 3 * x + 1    # x depends on itself through `=`: none.
    steps += 1                                 # `+=` under a while: no count: none.
                                               # x % 2 alone is [0, 1].
for i in range(1, 20):
    f *= i                    # accumulation by multiplying: none, though the loop is bounded

for row in rows:              # rows: list[list[i32]]
    s = 0                     # a reset at the top of the outer loop's body
    for v in row:
        s += v                # the count stops at the outer loop: 2**60 times an i32,
                              # [-2**91, 2**91]: 128 bits
    if s > best:
        best = s              # best: the hull of 0 and s: 128 bits

x = 12345
for _ in range(n):
    x = (x * 1103515245 + 12345) & 0x7FFFFFFF  # round 1 settles x at [0, 2**31 - 1]; the
                                               # product is then [0, 2**61.04]: 64 bits
    acc ^= x                                   # `^=` is no rule: none (point 7)
```

### 3. 128-bit machine integers

**Options for a value proven to fit 128 bits but not 64.** (a) `__int128` where the compiler
has it and a struct of two words elsewhere; (b) the struct everywhere; (c) proofs up to 64
bits on MSVC and 128 elsewhere; (d) such values tagged after all, with the allocation left
out of `@noalloc`'s count.

**Choice: (a)**, behind one type `snakehead::i128` in `int.hpp`, with no operation that checks
for overflow (the proof is the check). (c) and (d) are not open: the rules are the language's
and a program accepted on one toolchain is accepted on all (3.3).

- **clang, g++, em++:** `__int128` (Emscripten has it on 32-bit WebAssembly, with its
  library's division).
- **MSVC:** `struct { std::uint64_t lo; std::int64_t hi; }` with `_addcarry_u64`,
  `_subborrow_u64`, `_mul128`, `_umul128` and `_udiv128` on x64; on arm64 `__mulh` /
  `__umulh` and plain carries. Measured on x64: a sum of 64 by 64 products is as fast as
  clang's (the sum of products above); written through a pointer cast into the struct instead of
  a local it was 12 times slower, so the form matters. Without intrinsics the same sum is 4
  times slower and the division 40 times: the portable form is for a toolchain nobody has
  tried, not a fallback to accept.
- **Division on Windows is the runtime's own on every toolchain.** clang for Windows compiles
  `__int128` division into a call of `__modti3` / `__divti3`, which live in compiler-rt, and a
  link against the MSVC libraries does not have them (the prototype's first build failed
  there). So `floordiv`, `mod` and `divmod` of `i128` are functions of the runtime: by a
  64-bit divisor two machine divisions (`_udiv128`; a `divq` for clang), by a 128-bit divisor
  a shift-subtract loop (rare: the divisor has to be proven above 64 bits).
- **What uses it:** a product of two 64-bit values, sums under long loops, `u64` (0 to 2**64
  - 1 does not fit `int64_t`: a read of a `u64` field is an `i128`, or the machine `uint64_t`
  where it is only compared, masked or stored back), and the store into a fixed-width type,
  which is a range test of the wide value (`i64(3 * x + 1)`: the product in 128 bits, then
  the test; measured as collatz's machine form).
- A local, a parameter of a generated helper and a temporary may be an `i128` (16 bytes); a
  field, an element and a host value never are (they are plain `int`, tagged, or fixed-width).

### 4. `list[int]`, `dict[int, V]` and the collector

**What they store.** The word: 8 bytes per element or key, as today. `list[i32]`, `list[u8]`
and the other fixed-width lists store the machine integer and are not traced.

**Options for the trace of a `list[int]`.** (a) Test every element's tag at every mark. (b) A
flag in the list, set by any store of a pointer word (`flag |= word & 1`, no branch), so that
a list that never held a big integer is skipped; it costs every store one OR and the core's
array a field that only Snakehead's integer uses. (c) Two list types, switched when the first big
integer arrives.

**Choice: (a) now.** Measured: 0.26 to 0.46 ns per element (1.0 to 1.9 ms for 4 million
elements, against nothing today, where the loop compiles away); an object with three `int`
fields costs nothing measurable more to mark than one with three `i32` fields (the difference
is inside the spread of the 7 to 20 ms that marking a million objects takes). A mark's work
is counted in objects, and a list is one object, so a list of 10 million plain ints is a step
of 2.6 to 4.6 ms that cannot be split today; that is true of a list of 10 million
references too, and worse there. (b) is the way out if it shows in a game; `list[i64]` is the
program's own way out.

**A `dict[int, V]` or `set[int]`** stores the word as the key. Its hash is CPython's (section
5): for a small word the value itself reduced modulo 2**61 - 1, with -1 becoming -2; equality
is equality of words unless one side is a big integer or a bool. In terms `KeyOps<Int>`
"cannot fail", so the table pays nothing for the mechanism of user keys. The trace tests each
key's tag (and each value's, for `dict[K, int]`).

**For ** (its decision 4: `int` as an element or key in the core; still the maintainer's to
confirm). This design supports option (a) there and gives it a reason that does not expire:

- The core's containers (`engine::Array`, `Map`, `Set`, `String` in `the engine's containers/`,
  decided; the engine's for now, not built on 0.2, folded into Snakehead's containers after 0.2) are templates over what they store, and their trace calls a trait of the
  stored type. They are the same objects under both hosts since the maintainer chose one build of
  the core, with the collector, under CPython too: a fixed-width array of `int32_t`
  is what the CPython binding and a script both hand to the engine. Snakehead instantiates
  `engine::Array<snakehead::Int>` and `engine::Map<snakehead::Int, V>` with its own trait (the tag test); the
  core's sources never name `snakehead::Int`, and nothing
  about the integer moves to the engine.
- Engine C++ never sees a tagged word (3.3, proposed there): an engine function takes
  `engine::Array<std::int32_t>*`, `engine::Map<const engine::String*, std::int64_t>*` and the like, which
  a script writes `list[i32]`, `dict[str, i64]`. A script's `list[int]` is another type and
  does not pass, as has it; this is not "until the integer's move is decided": the tagged
  word is not a type engine code should read, because every read would need the test and the
  big-integer library behind it.
- Option (b) (a 64-bit `engine::Int` slot now, tagged later) would put a type into the
  engine's API whose meaning changes under it. Not needed.
- Option (c) (copy at the call) remains possible per function, in the binding, where an API
  wants to accept a script's `list[int]`: it allocates and raises `OverflowError` for a big
  element, as section 6 has it for one argument.

### 5. `hash()`, `str()`, `int()`, formatting, `float` and the 4300 digits

All of it is I1's library (`bigint.hpp`), called by the slow paths; a small word takes
today's code. The behaviours below were read off CPython 3.14.4 (`probe.py`).

| | Rule |
|---|---|
| `hash(n)` | the value modulo 2**61 - 1 with the sign of `n`, and -1 becomes -2 (`hash(2**61 - 1) == 0`, `hash(-(2**61)) == -2`, `hash(2**200 + 5) == 131077`); `hash(True) == 1`. Computed limb by limb |
| `str(n)`, `repr(n)`, `print`, `f"{n}"`, `format(n, "d")`, `"%d" % n`, the `,` and `_` groupings | `ValueError: Exceeds the limit (4300 digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit` above 4300 digits (the sign not counted). The digits are counted, not estimated: 10**4299 converts and 10**4300 does not |
| `hex`, `oct`, `bin`, `format(n, "x")` and the other power-of-two bases | no limit |
| `format(n, "e")`, `"f"`, `"g"`, `"%"` | through `float(n)`: its `OverflowError` |
| `int(s)`, `int(s, base)` | bases that are powers of two: no limit; else `ValueError: Exceeds the limit (4300 digits) for integer string conversion: value has N digits; use sys.set_int_max_str_digits() to increase the limit`, `N` counting digits only (not the sign, underscores or blanks), checked before the digits are converted |
| `float(n)`, and an `int` operand of float arithmetic (`n * 1.5`, `n + 1.5`, `math.sqrt(n)`) | correctly rounded, ties to even (`float(2**53 + 1) == 9007199254740992.0`); `OverflowError: int too large to convert to float` from 2**1024 - 2**970 on |
| `a / b` | the quotient correctly rounded, also when `float(a)` alone would overflow (`10**400 / 10**399 == 10.0`); `OverflowError: integer division result too large for a float` |
| `int(x)`, `round(x)`, `math.floor`, `math.ceil`, `math.trunc` of a float | exact for every finite float (`int(1e300)` has 301 digits); `OverflowError: cannot convert float infinity to integer`, `ValueError: cannot convert float NaN to integer` |
| `n < x`, `n == x` with a float | exact, as today (`compare_exact`), extended to big integers: `10**400 < 1e308` is false and `10**400 == inf` is false |
| `a // b`, `a % b`, `divmod` | floor rule; `ZeroDivisionError: division by zero` (CPython 3.14's text for all three) |
| `a << n`, `a >> n` | `ValueError: negative shift count`; `a << n` whose result cannot exist is the memory rule of 4.3 (I1 probes CPython's own `OverflowError: too many digits in integer`, raised for `1 << 2**70`) |
| `a ** n`, `pow(a, n, m)` | `n >= 0`: exact; `pow` with a modulus: `ValueError: pow() 3rd argument cannot be 0`; a negative exponent with a modulus is the modular inverse (3.8 and later) or `ValueError: base is not invertible for the given modulus` |
| an index, a repeat count, a slice bound, `range()`'s arguments, `chr()` | a big integer where CPython wants a machine size: `IndexError: cannot fit 'int' into an index-sized integer` for `xs[n]`, `OverflowError` of the same text for `[0] * n` and `"a" * n`; a slice bound is clamped (`"abc"[:2**70]` is `"abc"`); `chr(2**70)` is `ValueError: chr() arg not in range(0x110000)`; `range(2**70)` iterates |

**The limit is not configurable.** `sys.set_int_max_str_digits` is not in the subset, so the
limit is always 4300 (CPython's default, which 3.1 names as the reference configuration).

**How an operation that raises reports** : by the pending exception. Every function of
`bigint.hpp` that can raise is marked `SNAKEHEAD_RAISES`, makes the exception object, leaves it
pending and returns a value nobody reads (a zero word); generated code tests after it, as
after any operation that can raise (question 1; one such operation per C++ statement,
question 6). Which integer operations can raise: `//`, `%`, `divmod` (`ZeroDivisionError`),
the shifts (`ValueError`; the memory rule), `pow` with a modulus, `**` (the memory rule; a
negative exponent is a float by type, 3.1), the conversions of the table, an index or count
too big, a store into a fixed-width type (`OverflowError`). **`+`, `-`, `*`, the bit
operations, unary minus, `abs` and the comparisons cannot raise an exception**: their one way
to fail is the heap running out while a big integer is made, which is the fatal error (4.4), a
`longjmp` from inside the allocation, not a pending exception. So they stay operators with no
test after them, and the expression `a * b + c` stays one C++ expression. A proven operation
on machine integers raises nothing except by a zero divisor, a negative shift, or its store.

### 6. The host boundary

A host function's `int` parameters and results and a host class's integer fields are machine
integers of a declared width (3.3). The stub declares it: `def scale(n: i32) -> i64`. What a
stub's plain `int` means is not decided here (point 16): if it is `i64`, a host result
declared `-> int` (19 of them in the stubs under `tests/hosts`) has a range outside the small
one, and storing it in a plain `int` field is an allocation site that `@noalloc` rejects.

- **Into the host:** the call's argument is converted where the call stands, after all the
  arguments are evaluated and before the host function is entered, in parameter order: an
  argument held as a machine integer by its range test (none, when the range fits the width);
  a tagged one by its tag and then the range. Outside the width, big integer or not:
  `OverflowError`, pending, with this call's traceback entry. It is one ordered
  checks.
- **Out of the host:** a result or a field read has the type's range (2.2) and no check. A
  `u64` above 2**63 - 1 is that integer (4.3's row 4).
- **The message** cannot be "the one the desktop CPython binding gives" as 3.3 words it,
  because the binding gives several: its hand-written C++ converts with `PyLong_AsLong` (11
  of its 29 `PyLong_As...` calls; `Python int too large to convert to C long`, and a C `long`
  is 32 bits on Windows and 64 on Linux), `PyLong_AsLongLong` (`int too big to convert`),
  `PyLong_AsSsize_t` and the `"i"`, `"n"`, `"K"` formats of `PyArg_ParseTuple`, each with its
  own text and width. Point 9.
- **A callback into script code** (a virtual a script overrides, an entry) passes machine
  integers the other way: encoded as 2.7's third item says (an `i64` argument into a plain
  `int` parameter is a test and, above the small range, an allocation, so such an override is
  not `@noalloc` unless its parameter is declared `i64`).

### 7. Eager freeing: an open design

**Not designed here.** Three versions of this section each gave a rule for what may be freed
at once, and three rounds of review each found a program on which the rule freed a value
that was still held, or freed nothing where it mattered. The rule is unimplemented, and it
rests on a collector with one mutator thread that runs only at idle points, which is being
redesigned (the plan for a collector with several mutator threads). So this section records
what is asked, how far the rule got, what is still wrong with it and what was measured, and
leaves the design to a task of its own, after the collector plan, **with a prototype that
runs the examples below** (point 20).

**What asks** (3.3): a big integer that escape analysis shows is kept nowhere (an
intermediate result, the old value of a local that is overwritten) is freed at once; and it
already lists the limit as a difference (8.1): the collector does not run inside a call, so a
long calculation whose big integers are stored and dropped can exhaust the heap where
CPython would not.

**The rule as far as it got** (the third version's): each value has one owner, decided when
compiling. A temporary (the result of an operation that makes a new integer, standing
directly as an operand of another such operation, a comparison or a conversion that keeps
nothing) is owned by the operation that takes it. An *exclusive* local (tagged, in an
ordinary function, not shared with a closure, every definition an operation's result, every
use a consuming one or a `return`) owns its value, which is freed at the local's next
definition and where the function returns; a statement that is exactly `v = v op e` may
build the result in `v`'s cell. Each operation is told by a constant which operands it owns,
read on its slow path only. Four interface rules for the library: a function never returns
an operand's own cell unless it owns it; two owned operands may be one cell; an operation
that raises has consumed nothing; the object carries its allocated size, which is what
`release` is given.

**What is wrong with it, found and not closed:**

- **The free at a `return` is placed before the clean-up.** `try: return 0` / `finally: x =
  x + 1; print(x)`: `x` is dropped at the `return`, then the `finally` builds in place in the
  cell just dropped. The free belongs where control leaves the function, after every
  `finally` and `__exit__`; and "at a `return`" must mean after its result is evaluated
  (`return v + w`).
- **A temporary can have two uses.** The middle operand of a chained comparison (`0 < a * b
  < 10`) is read twice, so "owned by the one operation that takes it" frees it once too
  often or leaves it undefined; the key of `d[a * b] += 1` (a read and a store of one value)
  is not covered by either list. `divmod`'s result is a tuple, and its two integers are not
  owned by anything.
- **It does not free in the loop it is for.** An accumulator starts from a literal (`s = 0`,
  `f = 1`), which is not an operation's result, so the local is not exclusive and nothing of
  it is freed. Also given up without being said: a definition by a conditional expression, a
  truth test of a local (`if x:`), a local used as `range(x)`.
- **One statement the third version added was not verified:** that an unassigned slot holds
  the word 0 on every path, when a local declared inside a loop's body is a fresh C++
  variable in each iteration. (The other one is verified: on `0.2` a generator's frame is a
  rescanned object, `snakehead/lib/lower/decls.ml`, the comment near line 344, so the `range()`
  loop's `next()` / `more()` need no barrier there, as section 8 says.)
- **Everything about `release` assumes one mutator thread**: it tests `marking` and then
  frees; it rewrites a page's bitmaps and a size class's free list with no synchronisation;
  it assumes no sweep runs beside it; the pacing count is a plain subtraction of globals.
  More of the note assumes the same, and waits on the collector plan where that changes: no
  stack is scanned, which is why a tagged word in a local, in a `RangeLoop` on the stack or
  inside one of I1's functions needs no root; the `shaded()` of an `int` store is priced at
  today's barrier; and the trace reads a 64-bit word whose write is two stores on a 32-bit
  target, which a concurrent marker could see torn.

**What was measured** (the micro program and the review's rerun of it; a sum over 4 million
steps, each step a product that is a big integer added to a running big total):

| | allocated per run |
|---|---|
| nothing freed eagerly (C9a without this section) | 206.9 MB |
| both the product and the old total freed by hand at each step (the best any rule could do) | 0 MB |
| **the rule as written**: the product is a temporary and is freed, the total starts from the literal 0 and is not | **111 MB** |

So in the simplest loop the rule halves the growth and does not remove it. In time, a cell of
32 bytes taken and given back costs 4.0 to 6.7 ns natively, against 2.5 to 5.2 ns to take one
and 2.8 to 4.9 ns more for its share of the collection that frees it later: giving back buys
memory, not time. On WebAssembly the loop with nothing freed ran out of memory after 1.4 GB,
with no idle point in between: 8.1's difference at work. What freeing does to the time of
big-integer arithmetic was not measured (the prototype's arithmetic hides it).

**The collector's entry as prototyped** (in the copy of `gc.cpp` that `mk_rt.py` makes; such
an entry is accepted): `void release(void *cell, std::size_t bytes)
noexcept`, for an object with no finalizer and no rescan. A small cell's bit in the page's
`alloc` map is cleared and the cell goes to its size class's free list; a large one is
removed from the table of large objects and `free`d; during a mark it does nothing (the
object may be on the mark's work list); the pacing count goes back, never below what the
last step recorded. Exercised outside a mark and a sweep only. It is part of the same open
design, not a settled interface.

**What follows for the tasks.** The big integer keeps a capacity field so that a later
design can build in place. I1 has no `own` argument for now; I4 and I5 (`release`) wait for
the design task. I0, I3, I1 without `own`, I2, C9a, C9c and C9b do not depend on any of this:
without eager freeing every big integer is the collector's, which is correct and is the
first row of the table.

### 8. The cost where no range is proven

The numbers are in "What was measured". Against today's `Int` with its comparison overloads
repaired (the like-for-like baseline), for the state after C9a (everything tagged but
`range()` counters):

- **Programs with no integer work in their loops stay under 8%**: aobench is -7% to +1%,
  with no integer operation in its loops, so 5% to 7% is the spread of the method; that is
  not a claim that it is free.
- **Code whose hot statements are integer arithmetic on plain `int`s is 1.3 to 1.7 times
  slower**: `ints` +37% to +65% in total with the loop below, and the game-shaped loop `game` +33%
  to
  +58% (2.1 to 3.5 ns more per object per frame natively, on 5.5 to 7.7; 0.02 to 0.04 ms a
  frame for 10,000 objects). `game`
  is the evidence for game scripts, and it is not "near the corpus": objects with plain `int`
  fields and a method per object per frame are exactly what the tag costs most (`units`, the
  same shape with nothing else in it: +63% to +377%, of which most is a method that is no
  longer inlined).
- **Where it comes from**: two more branches per operation (the tag test and the overflow
  flag; today's code has the flag alone), the tag test repeated for each use of a value
  because the slow path's result joins the fast path's, and more code per operation: the
  programs' own code is 19% to 44% larger, which is what pushes small methods over the C++
  compiler's inlining limit. On WebAssembly a checked multiply that the C++ compiler can no
  longer prove safe is a library call (lcg: 9 times slower).

**The `range()` loop when the bound has no range.** The counter of `for i in range(a, b, s)`
can stay a machine integer although `i` has no range by the rules. The design, which 3.3
neither asks for nor forbids (point 8):

```cpp
snakehead::RangeLoop r(a, b, s);      // reads the bounds once: one test of each tag
snakehead::Int i;
while (r.next(i)) {               // the body is written once
    ...
}

SNAKEHEAD_INLINE bool RangeLoop::next(Int& i)
{
    if (cur < stop) [[likely]] {  // both machine integers; s > 0 shown
        i = Int::small(cur);      // a shift: cur is inside the small range
        cur += step;
        return true;
    }
    return more(i);               // cold, not inlined
}
```

`stop` is the loop's stop cut to the small range, and when the start is not small it is set
so that the fast test fails at once. `more()` ends the loop when the true stop is reached;
otherwise (a bound that is a big integer, or the counter leaving the small range) it makes
the next value with big-integer arithmetic and hands it to the same body. So there is one
body, no second copy and nothing out of line but `more()`; `range(2**70, 2**70 + 3)` runs
three times through `more()`. **The body gets `i` as a tagged word**: by the rules it has no
range, so what the body does with it (an index, `i * j`) is tagged.

What the first two versions left out:

- **The bounds are read once and kept.** `range(a, b)` evaluates its arguments once, so the
  loop holds copies of the two words (and of a big current value on the cold path); the loop
  itself keeps them alive, whatever the body assigns.
- **In a generator or a coroutine the `RangeLoop` is part of the frame**, a heap object: its
  words are traced with the frame. A frame is a rescanned type (traced again at the end of
  each mark), so a write to them by `next()` or `more()` needs no barrier; a counter shared
  with a closure is a store into a cell and takes `shaded()`, like any `int` store.
- **The step is a constant** in today's HIR (`ForRange`), so its sign selects the loop's form
  when compiling. If a variable step enters the subset, `next()` gains one branch on the
  sign, and a zero step raises `ValueError: range() arg 3 must not be zero` where the loop is
  set up, tested before the first iteration like any operation that can raise.

**Measured** (`mk_rloop.py`: the designed fast path, the bound read once and the body's `i`
made by a shift; `more()` does not exist). `ints` against the repaired runtime, one session on
a busier machine than the first (absolute times 20% to 40% higher; rows compare inside it):

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| tagged, the body's counter a machine integer (the first version's "tagged" row) | +47% | +60% | +41% | +37% | +46% |
| **tagged, the designed loop** | **+65%** | **+50%** | **+56%** | **+37%** | **+44%** |
| tagged, the counter tagged too | +69% | +88% | +67% | +49% | +65% |
| matmul alone, the three forms | +83 / +197 / +247% | +51 / +62 / +169% | +42 / +204 / +242% | +49 / +87 / +132% | +20 / +25 / +65% |

**So C9a's cost on `ints` is the middle row, +37% to +65% natively, not the first version's +43% to
+51%.** That figure was the cost of a loop whose body keeps a machine counter, which the
design does not give: a machine `i` in the body needs either a range for `i` (the bound is
an `i32`, or the function tests it: `if n > LIMIT: return`), or a second copy of the body
for the cold path, which point 8 would allow a later optimisation to make and which is not
designed here. Where the counter indexes lists (matmul) the designed loop is close to the
fully tagged one; where it is only a counter it is close to the machine one.

**What takes the cost back**, in the order of what it costs to build:

1. **The range rules as they are.** About half of the static integer operations of the corpus
   and the tests are proven, and a proven operation is faster than today's, having no check
   at all (`sum_squares` in machine integers takes 33% to 71% of the checked form's time). But
   the operations that are proven are not the ones this cost is about: fields and parameters
   of plain `int` are never proven.
2. **The program states widths**, and C9b uses them. `game` with its five fields declared
   `i32`, compiled by today's compiler against the repaired runtime, is +3% to +15% against
   the plain-`int` version on the same runtime (a checked store per update, which today's
   lowering does not inline); that is close to what C9b would emit. **Without C9b, declaring
   widths does not help**: the same program on the tagged runtime, with today's lowering, is
   +16% to +58%, because the arithmetic between the read and the store still goes through the
   word. For a value carried round a `while`, declared `i64`: -47% to +25% against today's
   checked code (collatz, hand-written).
3. **Later, in the code generator alone**: one tag test per expression instead of per
   operation, and a 32-bit test before a multiply on WebAssembly. Neither built.

**Not the expected case, and no claim about what is.** `ints` is the worst case by
construction (every hot statement is integer arithmetic on plain `int`s, with bounds that are
parameters, so the rules prove 22% of its operations and none of its loop counters). aobench
is the best case: no integer work. Which of the two a game script is nearer to
depends on how much of a frame is integer bookkeeping on fields; `game`, written to look like
one, is nearer `ints`. No game script exists to measure, and this note does not predict one.
What can be said: after C9a and before C9b a script pays for every operation on a plain `int`
field; after C9b it pays where fields are left plain, and a claimed function may not leave
them plain at all (point 17).
### What each task takes

Files as gives them. Against this proposes two small tasks in front (I0, I3), one that
waits (I5),
C9 cut in two, and I4 reduced; "The split against " below says what moves and why, and
point 18 puts it to the maintainer of the plan.

- **I0, new: the comparison overloads of today's `Int`** (S; a bug fix, which deserves an
  issue of its own). On `0.2`, `x == 0`, `x != 1` and the bound test of every `for i in
  range(n)` (`i < n`, a `std::int64_t` against an `Int`) compile to the `(Int, double)`
  overloads and `compare_exact`, because an `int` or `std::int64_t` converts to `double` by a
  standard conversion and to `Int` only by a user-defined one. **It gives wrong results
  today**, not only slow ones: `n == 9007199254740993` is true for `n = 2**53` (CPython:
  false), and a `range()` loop that counts `i < n` near 2**53 counts one too many (the
  review of this note ran both). Twenty-four one-line overloads (six comparisons, `int` and
  `std::int64_t`, either side) repair it and make `ints` 14% to 29% faster in total. `Int` is
  in `core.hpp` today and in `int.hpp` once A0 is merged; A0 moves text without editing it,
  so I0 does not wait: it edits whichever file holds the class when it starts, and the one of
  A0 and I0 that lands second rebases a move. Every number of this note that says "repaired"
  has these overloads.
- **I3, new: exact integers for the compiler** (S; one new file, `compiler/lib/syntax/bigint.ml`, and
  its tests; nothing else; can start now). Sign and magnitude; add, subtract, multiply,
  floor-divide, compare, shifts, powers, decimal text in and out. I2 needs it for bounds (128
  bits, and their 256-bit products), C9a for literals and constant folding. Point 12 is
  whether it is ours or zarith.
- **I5, new: the collector's entry** (S; `gc/gc.hpp`, `gc.cpp` and the collector's
  tests). **It waits**: `snakehead::gc::release` belongs to the eager-freeing design task, which
  comes after the collector plan (section 7). Nothing starts on it from this note. had
  it in I4; when it is built it is a task of its own, so that I4 stays out of
  `gc/`, where G1 works.
- **I1** (`bigint.hpp`, `bigint.cpp`, their unit tests; parallel with everything, as 
  has it). It defines the word's layout as constants (section 1), so that it can be tested
  before `Int` changes: its functions take and return `std::int64_t` words. One function per
  operation of section 5 (`add`, `sub`, `mul`, `floordiv`, `mod`, `divmod`, `pow`, `pow_mod`,
  `lshift`, `rshift`, `and_`, `or_`, `xor_`, `neg`, `abs`, `compare` with a word and with a
  double, `hash`, `to_double`, `truediv`, `from_double`, `to_str` with a base, `parse`,
  `bit_length`, `from_i128`, `to_i64` and `to_i128` saying whether it fits, `as_index`), each
  one written **without an `own` argument**: eager freeing is an open design (section 7),
  and a session taking I1 from this bullet does not build `own`, `release` or building in
  place. Every big integer I1 makes is the collector's. The object: header,
  capacity, signed limb count, limbs; the limb width is I1's to choose and measure. The
  functions that can raise are marked `SNAKEHEAD_RAISES`: written returning form if E1
  is merged when I1 starts; otherwise with today's `fault()`, and then `bigint.cpp` joins the
  list conversion task R1. The 4300 digits bound the decimal conversions, so the
  quadratic algorithms are enough there; multiplication and division are not bounded. Tested
  against CPython 3.14 with generated cases: bools, the boundaries of the small range, the
  results that equal an operand (`a + 0`, `a * 1`, `abs`, `a << 0`: a new object each time).
- **I2** (`ranges.ml`, `snakehead check --ranges`, `compiler/bin/main.ml` for the flag; after I3): section
  2 as written, with exact bounds. The prototype's `ranges.ml` is its starting point; what it
  lacks: exact integers (it uses doubles), 2.7's "held as a machine integer", the conversion
  sites, and the built-ins of point 6 if the maintainer adds them. It offers the compiler
  `Ranges.of_expr` (the range or none, with the reason), `Ranges.held` (64 bits, 128 bits or
  tagged) and `Ranges.conversions` (the sites of 2.7 that may allocate). Tests: the worked
  examples, the three programs of 2.4, and a directory of cases with their expected
  `--ranges` output.
- **C9a, the word** (after I1, **I2**, V1, K5 and the end of track C, which includes
  conversion R1 and R2: `Int`'s operators are then already in the returning form, and
  C9a rewrites them once). C9's files, **plus** `compiler/lib/hir/hir.ml` (`Int of int64`
  becomes an exact integer), the literal's path through `compiler/lib/syntax` and `check.ml`
  (constant folding of any size), and `effects.ml`. `check.ml`, `hir.ml` and `effects.ml`
  are the chain's files and C9a is the chain's last task, so it owns them in its turn. What
  it does: `Int` becomes the word, with I1 behind its slow paths; `value()` becomes
  `as_index()` through the runtime; `trace` and `shaded` of an `Int`, and the lowering's
  `shaded()` on `int` stores into the heap; the bool tag in `any.hpp`; `KeyOps<Int>` and the
  element trait for the core's containers; `str`, `repr`, formatting, `hash`, `int()`,
  `float()` through I1; big constants in the program's data (section 1, rule 7); the
  `range()` loop of section 8; `fault_overflow` and its expect tests go; rows 1 to 4 of 4.3's
  table; the debugger views. **And the `@noalloc` rule of 2.7 in `effects.ml`, from I2's
  ranges**: had that check arrive with C9, and it must, or between C9a and a later task
  `@noalloc` would accept functions that allocate. Everything else in the lowering is
  unchanged: what is not a `range()` counter is tagged. After C9a every program has CPython's
  results; it is the slowest state (the "tagged" rows). Measure the corpus, `ints`, `game`
  and nodes before and after, on the toolchains of this note.
- **C9b, machine integers** (the same files, after C9a): `snakehead::i128` (section 3); the
  lowering's kinds by I2's `held` (`cpp_shape.ml`, `lexpr.ml`: today's `KRaw` becomes two
  widths); operations in the width of their result; the conversions of 2.7; a store into a
  fixed-width type as a range test of the wide value; the host call's conversions (section
  6); `--ranges` in the build's header comment. And a build mode for the tests that asserts
  every proven range at run time (`lo <= value <= hi` after each proven operation): the
  soundness test of I2's rules, run over the corpus and the cases.
- **I4, eager freeing in the compiler** (`escape.ml`, the lowering). **It waits**, with I5
  and an `own` argument for I1's functions, for the eager-freeing design task after the
  collector plan (section 7 and point 20); if the maintainer drops eager freeing, the three do
  not exist.

**The split against .**

| | Here | Why |
|---|---|---|
| I4 owns `gc/` (give one cell back) | **I5**, a task of its own (not "G0": that name is the collector plan's), which waits for the eager-freeing design | G1 owns those files later; nothing needs the entry before that design exists |
| I4 owns `effects.ml` (the promotion counts as an allocation) | in **C9a** | no window in which `@noalloc` accepts what allocates |
| I1 "nothing else" than its two files | unchanged; written without `own`, keeping the capacity field | nothing in I1 depends on eager freeing |
| C9 after I1, I2, C5 and every other C task | **C9a** (needs I1, I2, I3) then **C9b** | C9a alone makes Snakehead correct; C9b makes it fast and can slip |
| C9's file list | plus `hir.ml`, the literal's path in `compiler/lib/syntax`, `check.ml`, `effects.ml` | literals and constants of any size; the claim |
| (no task) | **I3** | I2 and C9a both need exact integers; neither should own the other's dependency |
| (no task) | **I0** | a wrong result on `0.2` today |
| R1 converts `Int`'s raising operators | before C9a (R1 is in track C) | C9a rewrites converted code once; I1's sites join R1's list unless E1 is merged first |

```
now:  I0   I3   I1, without `own` (after this note is accepted)
      I3 ─ I2
C9a after I1, I2, V1, K5 and the end of track C (R1, R2 included)
C9a ─ C9c ─ C9b ─ I4
waiting for the eager-freeing design task (after the collector plan): I5, `own` in I1, I4
```

**Eager freeing is out of this split**, as the bullets say: I1 has no `own` argument, and
I5 (the `release` entry) and I4 (the analysis) are not started. Section 7 is an
open design; a design task of its own comes after the collector plan, with a prototype that
runs section 7's examples, and I1's `own`, I5 and I4 wait for it. I1 is written without
`own` (the object keeps a capacity field). I0, I3, I1, I2, C9a, C9c and C9b depend on none
of it.

**C9a is larger than L**, by what the reviews and added to it (literals and
constants of any size, the claim's rule, the `range()` loop, the debugger views). Cut in two,
both in C9's place in the chain: **C9a** as described but without big literals and constants
(a literal outside 64 bits stays a compile error, as today) and without the debugger views:
the runtime, the trace, the containers' trait, the conversions, the `range()` loop, the
claim's rule. That is the part that must land whole. **C9c** (M, after C9a): `hir.ml`'s exact
literals, constant folding of any size, big constants in the program's data (and on the heap
for reloadable modules), the debugger views. It needs I3; C9a then needs I3 only through I2.

### Not measured, not verified

- **A real big-integer library.** The prototype's slow paths (`int_big.cpp`) do `+`, `-`, `*`,
  comparison and decimal text only, through `std::vector`, 180 to 450 ns an operation. No
  figure here says what arithmetic on big integers will cost; I1 measures it.
- **Eager freeing** (section 7) is an open design: no rule was built, the prototype frees by
  explicit calls, and the 111 MB figure is the review's count of what the last rule would
  free, not a run of an implementation.
- **The `range()` loop of section 8**: its fast path as designed was measured in one session
  on a busy machine; the cold function for a big bound does not exist, and the prototype
  stops there. In a generator's frame, with a closure's cell: not built.
- **Several mutator threads, a concurrent marker**: nothing here was designed or measured
  for them; section 7 lists what assumes their absence.
- **The design's own lowering.** No compiler emits machine integers by range: the "machine"
  rows are hand-written C++ of what C9b would emit, for four kernels, and `game_i32` is
  today's compiler on `i32` fields (64-bit checked arithmetic and a checked store, which is
  close to, not the same as, C9b's code). The prototype's runtime keeps `Int::value()` (it
  stops on a big integer where the design raises) and has no `shaded()` on `int` stores into
  fields; the review added that barrier to every such store of `ints` and measured +47%
  against +48%.
- **The counts** (operations proven, claimed functions rejected) are of static sites, in
  programs that are tests and not games; the prototype's bounds are doubles (a bound within
  one part in 2**52 of 2**63 or 2**127 may be put on the wrong side); it has neither "held as
  a machine integer" nor the conversion sites of 2.7 (so the claims count misses that kind of
  rejection), follows direct calls and constructors only (not overrides, not calls through
  values), and no soundness test was run on it (C9b's assertion mode is that test).
- **Code size** was measured for two programs' own object files with clang and g++, not for
  a runtime with a real library, not with `own` arguments, not with MSVC or Emscripten.
- **Toolchains:** Windows 11 on x64 and WSL2 on the same machine; node for WebAssembly. No
  arm64, no Android, no browser, no MSVC for arm64 (section 3's `__mulh` form is unbuilt). The
  MSVC builds are without `/GL`, as the driver builds.
- **The collector's entry** was exercised by the micro program only: given back outside a
  mark and a sweep. "Does nothing during a mark" and "works during the lazy sweep" are read
  from `gc.cpp`, not tested.
- **No game script exists to measure.** `game.py` is this note's guess at one (60 lines).
- **CPython's own limits for integers too big to exist** (`1 << 2**70` is `OverflowError: too
  many digits in integer`; where that turns into `MemoryError`) were probed at one point
  only. I1 probes the boundary.
- **Whether `n: int = flag`, a bool assigned to an `int`, prints `True` today** (it must
  after C9a, by the bool tag): not run.
- No test suite was run: the change is documentation only. CI: not run (the runner is
  offline).

## Build speed (planned)

A design note, not a description of what is built: only S1, S2 and S3 are implemented (task B1,
"Build profiles" under "Building and running", with its measurements below in S1; task B4, the
interface and implementation units, under S2 and "The build cache"; task B3, the parallel
build, under S3). The goal, set
by the maintainer, is **a snakehead build that is faster than Rust's** on the same game
code. This note measures where Snakehead stands, says where the time goes, and proposes the steps
B0 to B8 with the questions Q1 to Q5 for the maintainer. The maintainer answered Q1 to Q5 on
("Decisions" at the end); SPEC.md 7.6 changes with the tasks that build them.

### What "faster than Rust" is measured on

Two generated programs of the same shape, one in Snakehead and one in Rust, written for the
comparison (the generators of these measurements were kept outside the tree; task B0 wrote
them again as `tools/buildbench.py`, see its docstring for how its programs differ in detail).
Each module has about 95 lines: two classes deriving from a
common `Entity` base and overriding `update` and `score`, a frozen `Vec` value type with
operators, a `dict[str, int]`, `list` fields, and five functions. `core.py` holds `Vec` and
`Entity`, and `game.py` imports every module and runs them. In Rust these are a `Copy` struct,
a trait with `Box<dyn Entity>`, `HashMap` and `Vec`, in one crate with one `mod` per module.

- **chain:** `mod_i` also imports `helper_{i-1}` from `mod_{i-1}`, so the import graph is a
  chain as deep as the program is long. This is the worst case for an incremental build and
  for the critical path of a parallel one.
- **wide:** every module imports only `core`. This is closer to a game: shallow and broad.

The edits are those a game programmer makes all day: the body of a free function in `mod_0`,
the body of a method in `mod_0` (`Walker0.score`), and the body of a method of the base class
in `core` (`Entity.score` in the drafts; in `tools/buildbench.py`, `Entity.base_score`, which
`Entity.score` and the overrides call, since Snakehead takes `super()` only as
`super().__init__()`). Every edit adds `+ 0` or the like, so the program's output does not
change.

### Where Snakehead stands

Measured on Linux (a 4-core cloud container), clang 18.1.3, Snakehead at 4744cce7 (`0.2`), Rust
1.97.0. The times are wall-clock seconds of a single run each. A Snakehead clean build includes the
runtime module (about 13 s, once per build directory).

| chain program | Snakehead today | Rust debug | Rust release |
|---|---|---|---|
| 100 modules, 9.5k lines: clean | 77 | 2.8 | 4.7 |
| 100: function body edit | 1.2 | 0.50 | 4.9 |
| 100: method body edit, `mod_0` | 62 (102 files) | 0.88 | 4.5 |
| 100: method body edit, `core` | 68 | 0.46 | 4.6 |
| 400 modules, 38k lines: clean | 480 | 9.4 | 19.5 |
| 400: function body edit | 6.2 | 2.2 | 18.8 |
| 400: method body edit, `mod_0` | 485 (402 files) | 3.5 | 19.7 |
| 400: method body edit, `core` | 451 | 2.1 | 19.0 |
| 400: nothing changed | 0.05 | 0.07 | 0.07 |
| 400: check only (`snakehead check`, `cargo check`) | 4.2 | 4.6 | |

The other sizes, Snakehead (chain): 10 modules clean 19 s and method edit 6 s; 50 modules 42 s
and 31 s; 200 modules 173 s and 153 s; 400 modules, as above.

The front end of the chain and wide programs, `check` / `cpp` (`cpp` adds lowering and writing
the C++), in seconds:

| modules | wide | chain |
|---|---|---|
| 100 | 0.43 / 0.54 | 0.46 / 0.54 |
| 200 | 1.17 / 1.26 | 1.49 / 1.51 |
| 400 | 3.18 / 3.89 | 3.88 / 4.52 |

Read together:

- **snakehead's own front end is as fast as `cargo check` today** (4.2 s against 4.6 s at 400
  modules), but it grows about as the square of the program: 2.7 times for twice the modules,
  in the wide program too.
- **All of the remaining difference is the C++ build**: about 50 times Rust's debug build on a
  clean build, and more than 100 times on a method edit.
- The cache works where it should: an unchanged program is as fast as cargo, and a function
  body edit compiles one module.

### Where the time goes

**1. One clang process at a time.** `Toolchain.run` waits (`waitpid`) on each compile, so a
clean build is the sum of every module's compile. Three of the container's four cores are idle.

**2. A method edit recompiles every importer, directly or not.** The interface unit holds the
member functions, because MSVC compiles copies of them into importers (see "The build cache").
So a method body is part of `cpp-interface`, and an object's key holds the summaries of its
whole import closure. In the chain program, one method edit recompiled all 402 files. Game code
is mostly methods.

**3. One module, `mod_50.cppm` (203 lines), compiled alone** (seconds, median of three; the
imported BMIs already built):

| flags | time |
|---|---|
| `-O2 -g -DSNAKEHEAD_DEBUG` (what the driver passes today, always) | 0.70 |
| `-O2` | 0.66 |
| `-O0 -g -DSNAKEHEAD_DEBUG` | 0.43 |
| `-O0` | 0.30 |
| `-fsyntax-only` | 0.10 to 0.15 |
| a module of one function that imports `snakehead`: `-fsyntax-only` / `-O0 -c` | 0.026 / 0.10 |

- The optimiser is more than half of a compile, and the driver has no build without it.
- **Loading `snakehead.pcm` (9.8 MB) is cheap** (0.026 s; clang reads a BMI lazily). The fixed cost
  of a compile is the process and the code it generates.
- `-ftime-trace` of the `-O0 -g` compile: front end 90 ms, function code generation 110 ms,
  back end 103 ms (39 ms of it debug types). **Of the 180 functions defined in `mod_50.o`, 122
  are weak instances of `snakehead::` templates.** Every translation unit generates code again for
  the runtime's containers and helpers at the types it uses.
- **The cost of a module grows with the depth of its imports.** `-fsyntax-only` takes 0.12 to
  0.15 s for `mod_50` in the 100-module chain, and 0.24 to 0.29 s for `mod_200` in the
  400-module chain. Its BMI grows the same way (`mod_200.pcm` 251 kB, `mod_399.pcm` 464 kB),
  since a BMI that has bodies carries what they reach. Emitting a BMI (`--precompile`, 0.44 to
  0.49 s for `mod_200`) costs about another 0.2 s.

**4. The link** of the 400-module program's 406 objects: GNU ld 0.48 to 0.58 s, lld 0.21 s
(warm file cache both).

**5. The front end's quadratic part.** `perf` on `snakehead check` of the wide 400-module program
puts the top samples in `Effects` (`e`, `st`: `callees_of`'s walk), `Hir.children`, `compare_val`,
string building (`Buffer.add_string`, `CamlinternalFormat`: the keys `meth_key` and `func_key`
are made with `Printf`), and hashing them. The cause is in `Effects.raises_and_faults`
(`compiler/lib/semantic/effects.ml`, the recursion test before "the function values the program makes").
For every function and method, it walks the call graph again from that node with a fresh
table. It also walks the body again (`callees_of (body_of x)`) at every node it visits. That is
O(N × (N + total body size)) for N functions. The fixed points after it walk every body again
on every round, and the number of rounds grows with the depth of the call chains.

### The design

Each step stands alone and is measured on B0's programs before the next one starts. The
estimates come from the measurements above and are marked as estimates. Steps S1 to S6 keep
the C++ path. Step S7 is a direction, decided only if S1 to S6 fall short.

**S1. Profiles: `dev` and `release`.**

- `dev` compiles with `-O0 -g -DSNAKEHEAD_DEBUG` (the debug flags as today), and links with lld
  when it is found (`ld.lld` on Linux, `lld-link` with clang on Windows).
- `release` is today's `-O2`, with the link-time optimisation SPEC.md 7.6 already says release
  builds use (ThinLTO with clang, `/GL /LTCG` with MSVC; not built today).
- The profile is one of the build's options, so it is part of every key and of
  `<program>.inputs`. The two profiles use separate directories (`<toolchain>-dev`,
  `<toolchain>-release`), so switching profiles does not throw either cache away.
- `dev` is the default, and `--release` asks for the optimised build (decision 1).
- A fault's location does not depend on optimisation: since (P1, "The frames of a
  traceback") the frames come from constants the compiler writes, not from return addresses.
  Until that lands, the check of the fault location runs in both profiles (corpus_test).
  Run times are measured on `release` (`tools/xm1_native`); the step-0 tool did not go through
- Estimate: a module compile drops from 0.70 to 0.43 s, and a link from 0.5 to 0.21 s.
- **Built (B1).** As above, with a ThinLTO cache beside the executable (a release
  link after an edit generated the whole runtime's code again, about 40% longer than
  with the cache). Measured in WSL2 (16 threads), clang 21.1.8 with ld.lld 21, median of three,
  seconds; "before" is `0.2` (`-O2 -g`, GNU ld):

  | program | build | clean, runtime included | program alone | function-body edit |
  |---|---|---|---|---|
  | | dev | 5.08 | 0.38 | 0.37 |
  | | release | 7.52 | 0.58 | 0.74 |
  | `tests/cache/farm` (4 modules) | before | 9.33 | 0.74 | 0.30 |
  | | dev | 5.13 | 0.60 | 0.28 |
  | | release | 7.43 | 0.77 | 0.53 |

  Run time (best of five, `--no-debug`): aobench 128x128 0.123 s before, 0.397 s dev, 0.121 s
  release. Release is as fast as before, dev
  about three times slower, as expected of `-O0`.

  On Windows (the same machine, outside WSL; clang 18.1.7 with lld-link, MSVC 14.43), same
  columns:

  | program | build | clang | MSVC |
  |---|---|---|---|
  | | dev | 7.28 / 1.07 / 1.05 | 7.51 / 0.49 / 0.37 |
  | | release | 9.43 / 1.10 / 1.28 | 8.83 / 1.92 / 1.80 |
  | `farm` | before | 11.95 / 1.42 / 0.44 | 9.33 / 0.90 / 0.30 |
  | | dev | 7.28 / 1.64 / 0.87 | 7.81 / 0.78 / 0.27 |
  | | release | 9.77 / 1.79 / 0.97 | 9.09 / 2.11 / 1.69 |

  **lld-link is slower than link.exe here when it writes a PDB**: linking a program's five
  objects with `-g` takes lld-link 0.57 s, link.exe 0.23 s (0.12 s incremental, its default
  with `/DEBUG`); without debug information lld-link takes 0.19 s. So a Windows clang dev edit
  is slower than before (1.05 s against 0.78 s) although its compile is faster.
  The maintainer then chose link.exe (incremental) for Windows clang's dev link, lld-link for its
  release link (decision 3 below). Measured again with it (Windows clang, same columns):
  `farm` dev 5.57 / 1.15 / 0.37
  and release 8.24 / 1.54 / 0.87. A dev edit is now faster than before (0.45 s against 0.78 s).

**S2. Interface and implementation units (both profiles, decision 2).**

- Each Python module becomes two C++ files:
  - `m.cppm` (`export module m;`): the declarations. Classes with their members declared, not
    defined. Enums, constants, inline and constexpr functions, templates (generic functions
    and classes, and their descriptors), and the declaration of every other function.
  - `m.impl.cpp` (`module m;`, its object `m-impl.o`): the definitions. Every member function out of line, the bodies
    of the namespace-scope functions, and the heap classes' `gc_type`s and `descriptor`s.
- `Cppgen.Split` already makes this split for the header form, and the header form keeps
  member functions inside classes only to make them inline. In this form they move out like
  any other body: the split is `Split.split` with one more rule.
- Only generic classes keep their members inside the class.
- **The key.**
  - The interface unit is keyed by its text and the interface units of its import closure. A
    method edit does not change it, so its BMI is not rebuilt.
  - The implementation unit is keyed by its text and the same interface units.
  - **The summaries' facts leave the object keys.** Every build regenerates every module's C++
    (in memory) from the whole program. So a fact that changes an importer's code (a callee
    that may now raise, a method that is now virtual) already changes that importer's text,
    and a fact that does not change it does not change its object either. An object is a
    function of its own text and the BMIs it reads, and only those go into its key.
  - The summaries stay. `snakehead` reads them, and S6 builds on them.
- **MSVC's copies of member functions** are no longer a reason to key on bodies, since the
  interface unit has none.
- **The source map** gets a `file` section for the implementation unit, as for the header
  form's `.cpp`.
- **Faults** in a member function are reported at its line in `m.impl.cpp`.
- Estimate for a method edit in the 400-module chain: one implementation unit (about 0.4 s at
  `-O0`), plus the link (0.21 s), plus the front end (4.5 s today; S6), against 485 s today.
- **Built (B4).** As above ("The build cache" says how), with these details:
  - The implementation unit is `m.impl.cpp` and its object `m-impl.o`: a module's name has no
    `-`, so neither can be another module's file. It repeats the interface's headers and
    imports, and exists for every module, empty or not.
  - The header form (`--no-modules`, and so GCC) makes the same split since B4b (
    compilers without C++20 modules get the build-speed gains too): `m.hpp` holds
    the declarations, `m.cpp` the bodies, member functions among them, and an object is keyed by
    the headers it includes (comments blanked), not by the summaries. A release build without
    link-time optimisation keeps the member functions in the header (below).
  - The interface unit's own key is its text with its comments, so a change of its comments
    alone (an inferred signature, the file's new place) compiles that unit again, not its
    importers, whose keys hold the interface with its comments blanked.
  - **Decision 2's check.** `reentry` (tests/hosts/reentry) and `aobench`, `--release
    --no-debug`, in WSL2 with clang 21.1.8 and ld.lld (a load of about 8 from other work), 15
    alternating runs each, new time over old (best runs), in two rounds:
    reentry 0.983 and 1.024 (10000 x 3000), aobench 0.989 and 1.098 (256,
    2): noise. The executables agree: `aobench` has `.text` sections of the same
    size as before, and its disassembly differs in the order of functions and an empty
    module initializer. Each is one module (reentry with its host's), so its bodies are in one
    translation unit as before, and ThinLTO inlines across units. So `release` keeps the split.
  - **Across modules, without link-time optimisation** (the review of B4b): those
    three are one module each, so they did not see what the split costs a call into another
    module. `tests/modules/vecbench` calls `vec.Vec`'s `dot` and `getx` from another module in
    a loop (`vecbench.py 200000000`, `--release --no-debug`, WSL2, best of 5 runs, seconds;
    "before" is `0.2` at 88be98f4, "split" this branch at 8c29f523, before the rule below,
    "now" with it; "no lld" is clang with `ld.lld` hidden, so `Toolchain.lto` is false):

    | toolchain, form | link-time optimisation | before | split | now |
    |---|---|---|---|---|
    | GCC 15, headers | none | 0.15 | 0.66 | 0.17 |
    | clang 21, headers, no lld | none | 0.16 | 2.10 | 0.16 |
    | clang 21, headers, ld.lld | ThinLTO | 0.16 | 0.16 | 0.15 |
    | clang 21, modules, ld.lld | ThinLTO | 0.15 | 0.15 | 0.15 |
    | clang 21, modules, no lld | none | 2.08 | 2.05 | 2.04 |

    - In the header form a method defined in its class is inline, so before B4b every
      includer could inline it; out of line in `m.cpp` only a link-time optimiser can. So a
      release build without link-time optimisation (GCC, Emscripten, clang without lld)
      keeps the methods in their classes (decision, release must not get
      slower at run time; edit speed matters in dev): "The header form". With ThinLTO the
      split costs nothing.
    - **The module form had already paid this** without link-time optimisation, before B4: a
      member function defined in its class in a named module is not implicitly inline (C++20
      [dcl.inline]), and clang compiles no other module's non-inline bodies, so `vecbench`
      takes 2.1 s with clang without lld whether the bodies are in the interface or the
      implementation unit. Emscripten's release (no LTO) is such a build: it pays that for
      every call into another module, as before B4. Asking for LTO there is a later task.
    - GCC could link with `-flto=auto` instead; not done here, since the rule holds without
      it.
  - **MSVC's dev profile** (`/Od /Ob1`) inlines only functions marked inline or defined in
    their class, and the split takes the methods out of their classes, so in dev a method is
    no longer inlined even within its module. clang's and GCC's dev (`-O0`) inline nothing at
    all, so this puts MSVC's dev where theirs already was, and it is dev only: release is
    `/O2 /GL` with `/LTCG`. `/Ob2` in dev would inline them again at the cost of stepping
    through inlined code in the debugger and of some compile time; marking the moved bodies
    `inline` would need them in every unit calling them, which is what the split removes.
    Neither is done.
  - **Measured** with `tools/buildbench.py --no-rust --jobs 3 --repeat 3` in the dev profile,
    in WSL2 (16 threads, clang 21.1.8 with ld.lld 21, a load of 8 to 10 from other work),
    seconds; "before" is `0.2` at 88be98f4. Clean builds are one run each, so their noise is
    large:

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 18.7 | 1.44 | 18.9 (102 files) | 18.1 (103) |
    | | B4 | 25.2 | 1.40 | 1.21 (1) | 1.11 (1) |
    | wide, 100 modules | before | 25.7 | 1.89 | 2.05 (3) | 20.3 (103) |
    | | B4 | 20.8 | 1.30 | 1.35 (1) | 0.99 (1) |
    | chain, 400 modules | before | 272 | 5.85 | 256 (402) | 271 (403) |
    | | B4 | 218 | 6.86 | 8.17 (1) | 8.57 (1) |
    | wide, 400 modules | before | 84.6 | 4.79 | 8.53 (3) | 72.8 (403) |
    | | B4 | 70.8 | 4.09 | 3.91 (1) | 3.40 (1) |

    - A method edit compiles one implementation unit, as a function body edit does, also in
      the base class every module derives from: 256 s to 8 s on the 400-module chain.
    - What is left of an edit is the front end (`check` alone is 2.2 to 2.8 s at 400 modules
      under this load), the lowering and the link: S6b's.
    - A clean build compiles twice the units (805 at 400 modules), each smaller. The chain's
      critical path is still the 400 `--precompile` jobs, of smaller BMIs.
  - **Measured in the header form** (B4b) with `tools/buildbench.py --no-rust --jobs 2 --repeat
    3 --snakehead-flag=--no-modules`, the same machine (a load of 4 to 8 from other work),
    seconds; "before" is `0.2` at 88be98f4, "B4b" the branch merged with `0.2` at c6fc8f80.
    The chain of 400 modules did not build in the header form, before or then: each module's
    header includes the one before it, past clang's include depth (`#include nested too
    deeply`, 200). Since the sources include their import closure first ("The header form")
    it builds; its row is of the branch at 84034ad7.

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 115 | 2.84 | 89.9 (102 files) | 131 (103) |
    | | B4b | 81.7 | 2.20 | 1.96 (1) | 1.88 (1) |
    | chain, 400 modules | before | does not build | | | |
    | | B4b | 275 | 5.09 | 5.25 (1) | 5.18 (1) |
    | wide, 100 modules | before | 66.7 | 1.87 | 3.03 (3) | 64.1 (103) |
    | | B4b | 75.5 | 2.07 | 2.13 (1) | 2.01 (1) |
    | wide, 400 modules | before | 250 | 3.17 | 9.30 (3) | 352 (403) |
    | | B4b | 319 | 5.00 | 5.37 (1) | 5.20 (1) |

    - A method edit compiles its module's source alone, as in the module form: 352 s to 5 s
      on the 400-module wide program.
    - A clean build compiles as many units as before (one source a module), each with its
      member functions out of line; its rows are one run each under a changing load, too few
      to tell whether the wide program's clean builds (+13% and +28%) are slower.

**S3. A parallel build.**

- The build becomes a graph of jobs, run by `-j N` workers (default: the number of cores; a
  worker is a system thread blocked in `waitpid`, which works with OCaml's `Unix` on Windows
  too). The jobs:
  - `precompile m.cppm -> m.pcm`, after the BMIs it imports;
  - `m.pcm -> m.o` (clang) and `m.impl.cpp -> m-impl.o`, after the BMIs they read;
  - the link, after every object.
- With clang this is the two-phase compile (`--precompile`, then `-c m.pcm`). MSVC writes the
  IFC and the object in one compile, and still runs in parallel once the IFCs it imports exist.
- Each job's output is kept and printed whole, in the order the jobs were listed, so the
  output of a parallel build reads like that of a serial one. `--explain` prints in that order
  too.
- The critical path is the deepest chain of `precompile` jobs. A BMI without bodies (S2) is
  smaller, and so is its import chain. In the chain program that path is 400 deep, which is the
  case that needs S5 or S7 to beat Rust's clean build.
- **Built (B3).** As above (`compiler/lib/driver/jobs.ml`), with these details:
  - **The jobs.** A unit's compile is one job, or with clang a module interface's two:
    `--precompile` (the BMI, which importers wait for) and `-c` from the BMI (the object).
    The runtime's units are jobs of the same graph, so the program's modules start once
    `snakehead.pcm` is written, while the runtime's objects are still being generated. A module
    waits for the BMIs of its whole import closure (a BMI it reads names the ones it imports),
    the host's interfaces for the ones listed before them, the host's other sources and the
    entry point for every BMI; in the header form nothing waits. MSVC (one compile writes the
    IFC and the object) and Emscripten keep one job a unit.
  - **`-j N`** (`--jobs N`), default `SNAKEHEAD_JOBS`, else the number of cores
    (`Domain.recommended_domain_count`). A job that others wait for goes first, the longest
    chain of waiting jobs first, then the list's order. On a machine that others share, or in CI,
    the default is a lot of compiles at once: a clang takes about 230 MB for a small module and
    more for a large one, and a 16-thread machine runs 16 of them. Set `SNAKEHEAD_JOBS` (or
    pass `-j`) there; the default is not capped.
  - **The output** of each job (stdout and stderr, in one file) is printed whole when the jobs
    listed before it have been printed, with its `--explain` line; MSVC's only when it fails,
    as before. When a job fails, no job listed after it starts, the ones before it still run,
    and the build stops with the first failure in the list's order: what a serial build
    prints. `tests/cache_test.py` checks that `-j 1` and `-j 3` print the same `--explain`
    lines, and that a build in which every compile fails prints the first failure alone.
  - **The cache under parallel and concurrent builds.** An object's `.key` is removed before
    its compile and written after it succeeded, whole (written beside and renamed), so a build
    stopped between the two compiles it again. The runtime's `.key` holds a stamp of its
    compile, which the program's keys read instead of the runtime objects' times (those are
    not known before the jobs run). A build holds the build directory's lock
    (`<dir>/snakehead.lock`, released when the process ends) from its first look at the cache to
    its link: two builds into one directory, as a build with and one without `--no-debug`
    are, run one after the other (`note: waiting for another build in DIR`), so neither
    compiles an object the other is writing or keys it (cache_test runs two at once). Where the
    file system has no locks (`lockf` fails with ENOLCK, EINVAL, EOPNOTSUPP or ENOSYS) the build
    goes on without one and prints `note: DIR cannot be locked`: two builds into one directory
    are then not serialised, and a debug object can be paired with a no-debug key as before B3.
    On NFS a hung lock daemon can make the wait for the lock last as long as it hangs. `snakehead
    stubgen` holds the lock too, to the end, since clang reads the runtime's module (`snakehead.pcm`)
    in it. A job's `on_success` that raises (a file it reads is gone) fails that job: no later
    job starts, the running ones are waited for, and the exception is raised after them.
    Builds into different directories meet only in the shared cache: each file written
    there goes through `Toolchain.write_file_atomic`, a temporary of its own (process id and a
    random part) renamed over the target; a rename that is refused (Windows, the target open in
    another process) is success when the target already holds the same text. The cached MSVC
    environment is written so too. `cache_test` runs four cold builds into one fresh cache.
  - **The link's key** names the whole link command (`Toolchain.link_flags_key`: the driver, the
    toolchain, every flag, the libraries as named, the symbols pulled), not only the stack
    reserve, and the build's inputs record names it too, so a changed link flag (the Emscripten
    `-sSTACK_SIZE`, `SNAKEHEAD_LINK_FLAGS`, a new Snakehead's) links again, compiling nothing.
  - **Measured** in WSL2 (16 threads, with other work on the machine: a load of about 3),
    clang 21.1.8 with ld.lld 21, `tools/buildbench.py --no-rust` in the dev profile, one run
    each, seconds. "before" is `0.2` at 22760322, "-j 1" and "-j 3" this build (3 jobs, as the
    machine was shared; the default is the cores):

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 28.2 | 0.71 | 22.5 | 22.8 |
    | | -j 1 | 28.3 | 0.74 | 24.1 | 22.5 |
    | | -j 3 | 10.3 | 0.74 | 8.39 | 8.25 |
    | wide, 100 modules | before | 28.9 | 0.74 | 1.06 | 23.2 |
    | | -j 1 | 27.6 | 0.73 | 1.04 | 22.7 |
    | | -j 3 | 10.1 | 0.68 | 0.85 | 8.29 |
    | chain, 400 modules | before | 194 | 2.55 | 192 | 195 |
    | | -j 3 | 125 | 2.42 | 125 | 117 |
    | wide, 400 modules | before | 95.0 | 1.89 | 3.74 | 90.5 |
    | | -j 3 | 31.5 | 1.77 | 3.23 | 30.1 |

    - The two steps of a clang module cost nothing beyond the noise of these runs serially
      (`-j 1` against before), and three jobs build the wide program three times as fast.
    - The chain gains less at 400 modules (1.6 times): its critical path is the chain of 400
      `--precompile` jobs, about 0.3 s each, as S3 above expected. S2's smaller BMIs, then S5
      or S7, are what shorten it.
    - An edit that compiles one module is not faster: what is left of it is the front end and
      the link (S6b).

**S4. The runtime's template instances, once per program (prototype first).**

- 122 of `mod_50.o`'s 180 functions are instances of runtime templates that every module
  generates again (`snakehead::list<T>` at the module's `T`, and so on).
- The front end knows every instantiation the program makes. It can write one more
  translation unit, `<program>_instances.cpp`, that instantiates them explicitly, and an
  explicit instantiation declaration (`extern template`) of each in the interfaces that use
  them.
- Only `dev` does this: `release` keeps them inline.
- The prototype measures the gain on `mod_50` first (estimate: code generation and back end
  from 213 ms to about 90 ms) and checks clang's and MSVC's support for `extern template`
  across a named module's interface.

**S5. Batches (only if S1 to S4 fall short of the clean-build target).**

- Several Python modules in one C++ named module, each still its own namespace, so that a
  clean build pays the fixed costs once per batch instead of once per module.
- A module edited since the last clean build leaves its batch and is compiled alone, so an edit
  never compiles a whole batch.
- This complicates the cache, the source map and the BMI graph, so it is prototyped only after
  S1 to S4 are measured.

**S6. A front end that grows with the program, then with the edit.**

- **S6a, algorithmic: no change of form.**
  - The recursion test becomes one pass of Tarjan's strongly connected components over a call
    graph whose edges are collected once.
  - The fixed points of `raises_and_faults` and `realtime_and_rules` work on per-function
    local facts collected once (what a body raises itself, its call edges), with a worklist
    over the reverse edges, instead of walking every body on every round.
  - `func_key` and `meth_key` are made once per function and kept in it, not formatted with
    `Printf` at every lookup.
  - Then `perf` again, until `check` of the 400-module programs grows linearly. Target: 1 s or
    less at 400 modules.
- **S6b, per module.**
  - Lowering runs only for the modules whose C++ may change: a module's own HIR changed, or
    one of the facts it read did. Lowering records the facts it reads, as inference records the
    records it reads ("Instances reused across runs" under Inference).
  - Checking runs again only for the modules whose source or imported interfaces changed. The
    whole-program analyses then run on per-function summaries, not on bodies.
  - The state lives in a cache on disk (decision 4), so that separate `snakehead build` runs, CI
    and the editor share it:
    - **Where:** `<build dir>/<toolchain>-<profile>/front/<module>.hir`, one file per module.
    - **The key:** the Snakehead executable's digest, the module's source digest, the interface
      summaries of the modules it imports (the same closure as an object's key), the project's
      options and the record of written hints (`snakehead.hints`).
    - **What:** the module's checked HIR, its interface summary, its per-function local facts
      (the inputs of the whole-program analyses), and the inference records it read and wrote,
      written with OCaml's `Marshal`. Since `Marshal` is not type-safe across versions, the
      executable's digest in the key is what makes reading safe. A file that does not read back
      is ignored and the module is checked again.
    - **Cross-module references:** a module's HIR points at other modules' functions, classes
      and fields. On disk such a reference is its key (`func_key`, `meth_key`, the class's
      qualified name), and loading links it to the entity of the module that defines it, which
      is loaded or checked first (the import order). This relinking is the main new code.
    - A resident `snakehead watch` can come later on top of the same cache, keeping it in memory.
  - **Built (B6, part 1).** The per-function digest that the cache's keys need is
    independent of where a function is: a line moved above `tests/cases/closures.py` used to
    change 16 functions' digests and rename 30 closure entries, and now changes none. The
    change is described under "Timings". The cache itself (the disk state, cross-module
    relinking, the facts-read record, inference per component) is not built; it is the next
    part of B6, discussed.
  - **Built (B6, part 2).** The key plan (the "plan" stage: the keys and what is up
    to date) recomputed each unit's *whole* import closure, and each interface unit's digest
    for every (unit, imported unit) pair, on every build, and re-read the runtime's newest
    time twice. In the chain program that is O(N^2) (the closure is as deep as the program),
    and at 400 modules it is the largest stage of an edit after the compile. Now each unit's
    closure and each interface digest are computed once per build, the runtime's newest time
    once, and a file's digest once (the runtime's, the collector's and Class's headers are
    read once, not once per unit). The values are unchanged — the unit import graph is acyclic
    (import cycles are merged into one unit), so the memoized closure is the same set, and
    `deps_of` still sorts — so no object key changes and no object is left stale; the closure
    and interface caches are per build and the file digests reset at its start. A back edge,
    which no unit graph has, keeps the node itself (a superset of the deps). Measured on
    Windows (clang 18.1.7, `build --timings`, `-j 4`, one function body edit, the plan stage;
    the median of three edits, after one clean build):

    | program | before | after |
    |---|---|---|
    | chain, 100 modules | 0.24 s | 0.11 s |
    | chain, 200 modules | 0.82 s | 0.19 s |
    | wide, 100 modules | 0.12 s | 0.11 s |

    The wide program barely moves (its closure is shallow); the chain, whose closure is as deep
    as the program, falls about 2 times at 100 and about 4 times at 200 modules, and the gap
    grows with N. `tools/buildbench.py --no-rust --repeat 3 -j 4 -n 100 --shape chain` agrees on
    the whole edit: 1.52 → 1.36 s (a function's body), 1.75 → 1.60 s (a method's body, `mod_0`),
    1.40 → 1.25 s (`core`). The before figure grows with the square of the modules (0.24, 0.82:
    about 3 s at 400 by that growth); the after figure grows with the modules it checks (0.11,
    0.19), so the saving is the largest exactly where the 0.3 s criterion is judged. 400 modules
    was not measured on this machine.

    The rest of B6 — the per-module disk cache of checked state, and lowering/emission
    skipped when a module's own HIR and the facts its lowering reads are unchanged — is not
    built. Keying a lowering cache on the interface summaries alone would be unsound: the
    summaries leave out the recursion and safe-point facts (`counts_func`, `polls_at_entry_*`)
    and the unset facts that lowering reads, so a change there would not invalidate the
    module. It needs the facts-read record (point 2) before it can be safe.
  - **Built (B6, part 3).** The facts-read record itself: `Semantic.Facts` records,
    per function, method and class, each whole-program fact its lowering read and the value it
    read (the recursion/counts/safe-point facts, raises and fails of callees, a loop's poll, a
    value's raises through its type, the global raise tables, unset and escape-frame facts). The
    `--timings` JSON's `facts` holds each module's records by owner: the record's size and a
    digest of it. The owners and the ids are stable names (a function's module and C++ name, a
    method's `meth_key`, a class's qualified name, a closure's ordinal), so a line moved above a
    function changes no record; a fact that changes (a callee now raises) changes the records of
    the lowerings that read it. `tests/cache_test.py` checks both on a copy of `tests/cache/farm`.
    The details are under "Timings".

    Measured on `tools/buildbench.py --generate`'s wide 100-module program (Windows 11, clang
    18.1.7, `build --timings -j 4`, four edits, medians, the record on and then off on the same
    program): `lower` 0.111 → 0.128 s and `digests` 0.014 → 0.017 s with the record on, so about
    0.02 s more per edit on 1311 owner-records; an ordinary build (recording off) pays a flag
    test per accessor. The cache
    is not enabled: its key also needs a resolver that re-derives each recorded value from the
    freshly checked program without lowering, and the record does not yet cover
    `Cpp_shape`'s rebound-variable facts, constants, `Effects.runtime_text` or reflection.
    Those and the cache format are the next part;.
  - **Where an edit's time goes now** (Windows, clang 18.1.7, `tools/buildbench.py --generate`
    wide 100 modules, default jobs, `build --timings`; one run): an edit that compiles one
    implementation unit takes 1.35 s. The front end is 0.52 s (parse 0.16, check 0.05,
    analyses 0.08, lower 0.09, emit 0.03, program 0.12), the key plan 0.13 s (every unit's
    import closure), the compile 0.29 s and the link 0.21 s. So skipping `lower` and `emit`
    alone saves 0.12 s; the rest of the front end (parse, check, analyses, program) is what
    S6b's cache must remove. After B6 part 2 the plan is no longer the second cost (above); the
    front end's stages (parse, check, analyses, program, lower and emit) are what remains for
    the disk cache of checked state.
- **Inference without a fixed cap of runs.** A program whose inference needs more than 500 runs
  stops with "type inference did not settle". The generated program of "Inference" stops there
  at 160 groups (6.7k lines), and its time grows with the square of the records. The restarts
  become local to a strongly connected component of the unannotated functions, and the cap
  counts per component.
- Estimate for a method edit at 400 modules after S1 to S3 and S6: front end 0.2 to 0.3 s, one
  implementation unit 0.4 s, link 0.21 s, so about 0.9 s against Rust's 2.1 to 3.5 s. A
  function body edit gets the same.

**S7. A direction, not a plan: a code generator of Snakehead's own for `dev`.**

- After S1 to S6, what is left of a compile is mostly clang parsing C++ that Snakehead wrote: the
  90 ms front end of a 200-line module, and the process.
- Emitting LLVM IR directly (or using a fast code generator in the manner of Cranelift), and
  caching objects per function rather than per module, removes that cost. The C++ path stays
  the reference and the `release` path.
- It means two back ends with the same semantics, so it is decided only on S1 to S6's numbers,
  if the clean build still loses to Rust.

**Also: the fastest loop needs no compiler.** The same source runs on CPython with the same
results (SPEC.md 3.1). On the desktop, a game runs under CPython and the engine while it is
being written, with hot reload, and is compiled only to ship it. Snakehead's build speed matters
for shipping and for testing the compiled build, and S1 to S6 are for those.

### Targets

For the 400-module programs, chain and wide, in the `dev` profile, against Rust's debug build
on the same machine:

| | Rust debug (chain) | target | steps |
|---|---|---|---|
| function body edit | 2.2 s | under 1 s | S1, S6 |
| method body edit (`mod_0`, `core`) | 3.5 s, 2.1 s | under 1 s | S1, S2, S3, S6 |
| nothing changed | 0.07 s | as today (0.05 s) | |
| clean build | 9.4 s | 9.4 s or less | S1 to S4; then S5 or S7 |

Estimate for the clean build after S1 to S4, wide program, 4 cores: 400 modules × about 0.2 s
÷ 4, plus the `precompile` jobs, plus the runtime. That is 30 s or more: still about 3 times
Rust's. **The edit targets are within reach of S1 to S6. The clean-build target is not without
S5 or S7**, and that is why they come last, decided on the measured numbers.

### The tasks

| task | what | needs |
|---|---|---|
| B1 | S1: profiles, lld, `release` with LTO | |
| B2 | S6a: SCCs, local facts and worklists in `Effects`, keys made once; `check` linear | |
| B3 | S3: the job graph, `-j`, two-phase clang compiles | |
| B4 | S2: interface and implementation units, the new keys, the source map; `cache_test.py`'s table again; the `release` measurement of decision 2 | B3 |
| B5 | S4: prototype of the instances unit, then the implementation if it pays | B4 |
| B6 | S6b: per-module checking and lowering on the disk cache, inference per component | B2 |
| B7 | S5 prototype, or the S7 decision | B1 to B6 measured |

B0, B1 and B2 are small and independent of each other, and come first. B2 helps every build,
in every profile.

### Decisions

The questions this note asked, answered one by one:

1. **The default profile: `dev`.** `snakehead build` and `snakehead run` build `dev`, and `--release`
   (and `build(release=True)` in snakehead.build) is the optimised build, as with cargo. The timing
   tools pass `--release`.
2. **The `release` form: S2's split in both profiles, with link-time optimisation in
   `release`** (ThinLTO with clang, `/GL /LTCG` with MSVC) to inline across modules. The cache,
   the source map and the tests have one form. B4 measures aobench and the reentry test with
   ThinLTO against today's form first. If the split is slower than noise, `release` keeps
   today's form and this decision comes back to the maintainer.
3. **The linker: lld when it is found** (`ld.lld` on Linux, `lld-link` with clang on Windows),
   falling back to the platform's linker with a one-line note. MSVC builds keep `link.exe`, with
   `/INCREMENTAL` in `dev`. Amended after B1's measurement: clang's `dev` builds
   on Windows link with `link.exe`, incremental (lld-link writing a PDB was slower), and lld-link
   links its `release` builds, for ThinLTO; Linux uses lld in both profiles. The two MSVC
   fault-line differences B1 found ("Build profiles") are accepted until P1.
4. **S6b keeps its state in a cache on disk**, not first in a resident process: separate
   `snakehead build` runs share it. S6b above says what the cache holds and how it is keyed. A
   resident `snakehead watch` may come later on top of it.
5. **What "faster than Rust" is held to:** the edit rows of the targets (a function body edit
   and a method body edit under 1 s on the 400-module chain and wide programs, `dev` profile,
   faster than Rust's debug build on the same machine) are a release criterion of the compiled
   export (the engine's 0.3). The clean build is a goal, not a criterion, until S5 or S7 is
   decided.

### Limits of this note

- One machine (a 4-core Linux container), clang 18 only, and one run per number in the size
  tables (medians of three only in the per-module table). MSVC, Windows clang and WebAssembly
  were not measured.
- The two programs are generated and regular. A real game has bigger modules, more generic
  code and a shallower import graph than the chain.
- The Rust twin is close to the Python program, not equal: it prints 3740 where the 10-module
  Snakehead program prints 3742, from a detail of the update step. That does not matter for
  build time.
- The estimates for S2 to S6 are sums of measured parts, not measurements of the steps. Each
  step's task measures it.

## Build speed: the header form by default

The maintainer made the header form the default (SPEC.md 7.3): `--modules` (or
`build(modules=True)` in snakehead.build) still builds C++20 modules, but `snakehead cpp`, `build`
and `run` build a header and a source per module unless it is given. Three changes came with it.

- **A shared runtime cache** (`SNAKEHEAD_CACHE_DIR`, or `%LOCALAPPDATA%\snakehead\cache` /
  `$XDG_CACHE_HOME/snakehead`, off with `SNAKEHEAD_NO_CACHE`). The runtime's objects (header form:
  `runtime/src/*.cpp` and the collector's `gc.cpp`; module form: the runtime module) are compiled
  once per toolchain, profile, debug information and `SNAKEHEAD_CLANG_FLAGS`, keyed also by the
  runtime's path and newest file and by this Snakehead executable's digest, and copied into a
  build directory that has none (`Build.runtime_cache_dir`). Every file is written beside and
  renamed into place, so a build that stops halfway publishes nothing the next one trusts; a
  cache entry is used only when every file is there and its `<object>.key` holds this key. The
  build directory's lock still serialises builds into it; two builds that miss the cache at once
  simply compile twice and publish equal files.
- **A precompiled header of the runtime's headers** (`Build.runtime_pch`): the header form's
  units each include `snakehead/snakehead.hpp`, `snakehead/check.hpp` and
  `snakehead/class/class.hpp`, about 9,000 lines; one clang `-include-pch` of them, cached by the
  same key as the runtime plus the project's defines (`SNAKEHEAD_DEBUG`,
  `SNAKEHEAD_NO_MODULES`, the project's, shipping's), is loaded by every unit instead. The PCH
  is built with exactly the flags and include directories of the units, so the preprocessed
  state matches; the generated headers still include those headers, and `#pragma once` in the
  PCH turns the includes into no-ops.
- **Interfaces import only what their declarations name** (the module form, `--modules`): every
  name from another module is written fully qualified (`Cnames.qualify`), so an import whose
  namespace an interface's text does not name is one only its bodies use, and it is left to the
  implementation unit (which imports it as before). The interface still waits for the BMIs it
  names, and at most those (`Build.generate`'s `interface_imports`, `Build.interfaces_closure`),
  so a chain of modules no longer serialises its interfaces: only the modules a declaration
  reads do. A module's initialization is unaffected: the generated code calls each imported
  module's `snk_h_init` itself, and C++ import declarations only carry names. An importer's
  object is still keyed by its whole Python import closure when it is an implementation unit,
  whose bodies can call anything imported; an interface's key holds the interfaces it names.

Measured on Windows 11, 16 logical cores, clang 18.1.7, Rust 1.99.1, on the 100-module chain
and wide programs of `tools/buildbench.py`. The machine was shared with other work, so the
absolute numbers are higher than on an idle one, and both Snakehead and Rust were slowed alike;
the clean rows are the best of three interleaved runs, the edit rows the median of three.

| 100 modules | header form (the default) | module form (`--modules`) | Rust debug | Rust release |
|---|---|---|---|---|
| chain, clean (warm cache) | 12.4 s | 24.2 s | 7.4 s | 2.9 s |
| chain, clean (cold cache: runtime and PCH compiled too) | 17.5 s | — | — | — |
| wide, clean (warm cache) | 12.4 s | 23.3 s | 4.8 s | 2.9 s |
| wide, clean (cold cache) | 15.0 s | — | — | — |
| chain, function body edit (`helper_0`) | 2.5 s | — | 1.35 s | |
| chain, method body edit (`Walker0.score`) | 3.4 s | — | 1.46 s | |
| wide, function body edit (`helper_0`) | 1.7 s | — | 1.21 s | |
| wide, method body edit (`Walker0.score`) | 2.2 s | — | 1.26 s | |
| nothing changed | 0.15–0.28 s | — | 0.11 s | |
| check only (`snakehead check` / `cargo check`) | 0.39 s | — | 0.92–1.06 s | |

The same generated programs, on the same machine, before and after the three changes (the base
is the tree at 7a742bab; both rows are the header form, built into a fresh directory, best of two
interleaved runs):

| header form, 100 modules | before | after |
|---|---|---|
| chain, clean | 22.9 s | 10.4 s |
| chain, one function body edit | 3.30 s | 2.42 s |
| wide, clean | 20.6 s | 12.6 s |
| wide, one function body edit | 3.09 s | 2.40 s |
| a small program (`tests/cache/farm`, clean) | 6.5 s | 1.24 s |

The runtime cache removes the runtime's compile from every program after the first for a
toolchain (header form: 15 source compiles plus the collector's; module form: the module interface
and implementation unit), and the PCH removes the runtime headers' parse from every unit; the
small program shows the runtime's share of a build (it has four sources of its own). A generated
source of the chain, whose header includes its whole closure, compiles in about half the time
with the PCH; in the wide program (a header of its own only) the runtime headers are most of what
it parses.

**Shared runtime library (DLL/.so): not built, and why.** The runtime keeps per-thread state in
headers as `inline constinit thread_local`: `snakehead::context` (the exception and fault state,
errors.hpp) and `snakehead::gc::detail::current` (the calling thread's heap, gc.hpp). Header-inline
functions compiled into every generated translation unit read them directly (the recursion
guard and the allocator's fast path), and the runtime's sources do too. A DLL holds its own copy
of both, so the script code in the executable and the runtime in the DLL would use different
exception and heap state. And a thread-local cannot be exported from a DLL at all: clang rejects
`__declspec(dllexport) thread_local` with "cannot be thread local when declared 'dllexport'"
(MSVC's rule is the same). Moving every access behind exported functions would add a call to the allocation
fast path and the recursion guard, which the no-frame-impact requirement (SPEC.md 4.3) does not
allow. What is built instead is the shared **cache** of the runtime's objects above: the runtime
is compiled once per toolchain and profile, not once per program, which is the build-time part
of the DLL's benefit; each program still links its own copy of the runtime's code, so there is
nothing to bundle beside an executable. (On Linux, ELF's unique symbols would let the two
copies be one, so a shared library there is possible later; it does not help the Windows build
the owner measured.)
