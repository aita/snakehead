# Compiled modules seen from a VM, and loading them (planned)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note, not a description of what is built: nothing of it is implemented, and the VM it
serves does not exist yet (SPEC.md 12 plans "a bytecode VM ... for dynamically typed code"). It
answers three questions:

1. How a VM running dynamically typed Python imports a library that Snakehead compiled to C++.
2. What is linked when the program is built and what is loaded while it runs: the program's own
   modules, the standard modules (`stdlib/`) and external packages.
3. How a development build loads and reloads a compiled module without linking the program again.

The decisions are at the end ("Decisions"), each with the options it chose among. What
the note changes in SPEC.md is listed under "What SPEC.md would say".

## 1. Constraints from what is built

- **Whole-program compilation.** Only what the program reaches is compiled, the standard modules
  too (docs/stdlib.md). The effect summaries (raises, allocates), the escape analysis and the
  devirtualisation facts (`.snki`'s `overridden in`) are computed over the whole program.
- **Generics are C++ templates**, instantiated per use (docs/types.md, "Generics"). Nothing can
  instantiate one while the program runs.
- **`Any` is a 16-byte box** whose tag is a `snakehead::Descriptor` (docs/types.md, "Any"). It cannot
  hold a `list[int]`, a tuple, a set, an Enum member, a function, a generator, an instance of a
  generic class or a host object today.
- **No shared runtime library** (docs/build.md, "Shared runtime library"): the runtime keeps two
  per-thread variables in headers, `snakehead::context` (errors.hpp) and
  `snakehead::gc::detail::current` (gc/gc.hpp), as `inline constinit thread_local`. A Windows DLL
  holds its own copies, and a `thread_local` cannot be `dllexport`ed.
- **A template's descriptor is a static data member** (`ListIter<T>::descriptor`,
  builtins.hpp), one per instantiation. Type identity (`isinstance`, an `Any`'s tag) compares
  descriptor pointers.
- **Targets**: Windows and Linux natively, WebAssembly, later iOS and Android. A shipped product
  contains no compiler (SPEC.md 1); iOS does not allow code to be loaded after review, and the
  web build has no file system to load from.

## 2. Prior art

The systems closest to this one mix compiled and interpreted code on one heap. OCaml, often the
first to compare with, does not: its bytecode and native worlds share only C primitives.

| System | How compiled and interpreted code meet | Fixed at build / loaded at run time | Consistency check | Generics across the boundary |
|---|---|---|---|---|
| OCaml | They do not: a library ships as `.cma` (bytecode) and `.cmxa` (native); utop loads bytecode | `-custom` / `-output-complete-exe` link the runtime and C stubs in; Dynlink loads `.cmo`/`.cma` or `.cmxs`, which resolve the runtime against the main program | CRC of each `.cmi`, and of `.cmx` for native code ("inconsistent assumptions") | Uniform representation; `.cmx` inlining data ties distribution to source (opam), `-opaque` cuts it |
| CPython | Extension modules (`PyInit_*`) | `PyImport_Inittab`, then frozen modules, then the path; `.pyd`/`.so` at run time | Stable ABI (abi3), ABI tags in file names | Everything is `PyObject*` |
| mypyc | Two entries per function: the native body, and a wrapper that checks and unboxes | An ordinary extension module; calls inside it are bound early | CPython's ABI; units rebuilt from source | Type variables erased; interpreted subclasses of native classes forbidden unless `allow_interpreted_subclasses` |
| MicroPython | Frozen bytecode and C modules in one VM | Manifest (frozen) and `USER_C_MODULES` at build; native `.mpy` at run time, linked only against an explicit table (`dynruntime.h`), no static data | `.mpy` version and architecture | Dynamic typing |
| .NET NativeAOT, Unity IL2CPP | No VM; reflection is the dynamic side | Closed world; roots declared (`rd.xml`, `link.xml`, `[Preserve]`) | At build only | Reference types share one body (`__Canon`); value types need their instantiation, missing ones fail at run time; IL2CPP's full generic sharing fills the gaps with slow shared code |
| Julia | One runtime; interpreter, JIT and cached native code | Sysimages, per-package native caches | Cache keyed by version, flags, dependencies; invalidation on redefinition | Specialised per use, JIT for the rest |
| GHC / GHCi | GHCi links `.o`/`.so` and interprets the rest | Static by default | ABI hash of `.hi` (with unfoldings under `-O`) | Dictionaries |
| Swift / Rust | — | Rust: `dylib` is one-compiler only, `cdylib`'s C ABI is the stable one; Swift: resilient only with library evolution | Crate hash; `.swiftinterface` | Rust monomorphises (source distribution); Swift can share unspecialised code |
| Dart / Flutter | JIT VM in development, AOT in the product | The product is closed; no loading on iOS | Snapshot version | All generated ahead of time |
| Lua, Erlang | `lua_CFunction`; NIFs | `package.preload` or `require` / `load_nif` | Version only | Dynamic typing |
| Emscripten | — | `MAIN_MODULE` / `SIDE_MODULE`; system libraries only in the main module, dead code elimination only with `MAIN_MODULE=2` | — | — |

What applies here:

- **mypyc's two entries** are the boundary's shape (section 4).
- **IL2CPP**: one shared instantiation serves only types of one layout. `list[int]` and
  `list[Any]` differ, so a single `T = Any` instantiation does not serve a `list[int]` another
  compiled function returned (section 5).
- **NativeAOT, IL2CPP, GraalVM native-image**: a closed world with a dynamic entry needs its
  roots declared. Snakehead has such a declaration already: the reflection configuration (SPEC.md
  3.6, N2 to N4).
- **MicroPython**: a product of frozen bytecode, modules linked at build time and no compiler is
  complete. Its native `.mpy` limits (an explicit table, no static data) are what a module
  without a shared runtime meets.
- **OCaml**: the two-level CRC check, and source distribution where inlining data crosses units.

## 3. What is linked at build time, and what is loaded

**A shipped product is closed when it is built.**

| What | How it gets into the product |
|---|---|
| The program's compiled modules, and `stdlib/` modules compiled code reaches | Compiled with the program and linked statically, as today |
| External packages written in the subset | Distributed as source and compiled with the consumer's toolchain, as opam and cargo do: generated C++ depends on the toolchain, the profile, the runtime's version and its templates |
| Python code outside the subset, for the VM (the program's, `stdlib/` modules only the VM uses) | Compiled to VM bytecode at build time and embedded (frozen), so the product needs no bytecode compiler and no file system |
| C extensions (numpy and the like) | Not supported |
| Native code loaded while the program runs | Development builds only (section 8); in a product it stays SPEC.md 11's open point |

- **One module, one implementation.** A module is either compiled or frozen bytecode in a given
  product, never both: two copies would make two descriptors of each class, and `isinstance`
  would fail between them. A module the VM imports and compiled code also reaches is compiled
  and exported. Both at once is a build error.
- **One `sys.modules`** for the VM and compiled code. A VM import of a module the product does not
  hold raises `ModuleNotFoundError`, saying which declaration adds it (section 6).
- **Bytecode for `stdlib/`.** The standard modules are plain Python, so the VM can run them as
  bytecode. A module only the VM uses is frozen (smaller, and no type check of dynamic values
  against narrow standard signatures).

## 4. The module record and the boundary

Each compiled module exported to the VM gets a C struct, `snakehead_module_<name>`:

- the ABI version and the two hashes of section 7;
- its init function, which runs the module's top once, in CPython's import order;
- its export table: for each public name, a thunk, and the signature as data (parameter names,
  kinds, defaults, and each parameter's type as a descriptor);
- its descriptors.

A product links the records into a static table, as CPython's inittab. A development build may
also find one in a DLL by name (section 8).

**The record is C.** C++ has no ABI across toolchains: name mangling (MSVC's against the
Itanium ABI's), class and vtable layouts, the standard library's types (MSVC's STL, libstdc++
and libc++ differ, and MSVC's debug and release builds differ by `_ITERATOR_DEBUG_LEVEL`),
templates and inline functions instantiated in each module with their static data, and the C
runtime's heap all depend on it. So the record, its thunks and the signature data use C types
only (pointers, fixed-width integers, `Any`, `Descriptor`, which are plain structs), as Rust's
`cdylib` and CPython's extension modules do. That is the boundary that lasts. The C++ between a
development DLL and its executable is another matter (section 8).

**The thunk** is `Any (*)(const Any* args, std::size_t n)`, positional only: the VM binds keywords
and defaults from the signature data, so a thunk stays small. It checks each argument's tag,
unboxes it (`snakehead::unbox_*`), calls the native function and boxes the result. The native
function is unchanged; the thunk is mypyc's wrapper. An exception is the pending exception
(SPEC.md 4.7), the same object on both sides.

**A wrongly typed argument is a `TypeError`** at the thunk. CPython running the same `.py` may
accept it and go on. This is a difference of the "compiled raises where CPython succeeds" kind
(SPEC.md 3.1, 4.3 row 20) and is listed in 8.1.

**Functions exported to the VM have unknown callers**: their arguments escape, and they are
roots of the effect analysis. Calls between compiled functions are unaffected.

## 5. Values across the boundary

The VM's values are `snakehead::Any` boxes; compiled objects become VM values without a copy. The
box and the descriptor need more than they hold today, before any VM:

- **Every type a box may hold**: `list[int]` and the other typed containers, tuples, sets, Enum
  members, functions, generators, instances of generic classes, host objects.
- **An element table in the descriptor**: get (to `Any`), a checked set, `len`, `iter`. A
  compiled `list[int]` is shown to the VM as itself; a VM write of a `str` into it is a
  `TypeError`. Copying at the boundary is rejected: it breaks aliasing, which CPython keeps.
- **Attributes and methods by name**: reflection's steps 2 to 4 (SPEC.md 3.6). The VM is one more
  user of the member tables.

**Generic functions.** An exported generic function's thunk chooses by its arguments' descriptors
among:

1. the instantiations the program already has;
2. instantiations the project declares for the VM (IL2CPP's `UsedOnlyForAOTCodeGeneration`);
3. the `T = Any` instantiation.

None fits: a `TypeError` naming the missing instantiation. A function that cannot be instantiated
at `Any` (a bound or a constraint `Any` does not meet) is not exported, with a warning at build.

The order the thunk tries them in:

1. **An instantiation the arguments fit as they are** (1 or 2 above): it is called.
2. **Otherwise, the arguments can be passed to the `T = Any` instantiation as they are**: it is
   called.
3. **Otherwise**: the `TypeError`.

The third case is a container whose layout differs: the `T = Any` instantiation's `list[T]` is a
`list[Any]`, which a compiled `list[int]` is not, and the thunk does not copy one into the
other (a copy breaks aliasing). For `heapq.heappush(heap, item)`:

| What the VM passes | What is called |
|---|---|
| a `list[int]` compiled code made, and `5`; the program has `T = int` | the `T = int` instantiation |
| the same; no `T = int` instantiation | a `TypeError` naming `heappush[int]` and saying to declare it |
| a list the VM made (`list[Any]`), and `5` | the `T = Any` instantiation |
| a list the VM made whose items are all ints | still the `T = Any` instantiation |
| a `list[int]` and `"x"` | a `TypeError`: the list fits `T = int`, `"x"` does not |

- **The argument object's own descriptor decides**, never its contents: a list the VM made is a
  `list[Any]` object whatever it holds. Reading the contents would walk the list, and a `str`
  stored into it later would break the type it was given.
- **A scalar fits both**: the VM's `5` may go to `T = int` or to `T = Any`. Where several
  instantiations fit, **the most specific is taken** (`T = Derived` before `T = Base`); `T = Any`
  is always last.
- **Whichever is called, the result is CPython's** on the same `.py`; only the speed differs, and
  whether the result comes back boxed.
- The last row's `TypeError` differs from CPython's in its reason and message: CPython stores
  `"x"` and raises at the comparison. It is one of the thunk's listed differences (section 4).

**Later: an unspecialised instantiation, as Swift's.** Each exported generic function could also
get one instantiation that takes its type parameters' descriptors, extended with a value
witness table as Swift's (size, trace, box, unbox), and works for any `T` on a slower path. The
third case would then run instead of raising. `Descriptor` is already close to Swift's type
metadata, but it is another emission path for the compiler: it waits until the `TypeError` is
shown to get in the way.

## 6. Declaring what the VM may import

No new declaration: the VM is one more host. What it may import is the reflection configuration
(SPEC.md 3.6, N2 to N4) and the registration output for hosts (9.5 S3), extended with modules.
Granularity is the module: an exported module exports its public names (`__all__`, or the names
not starting with `_`). The declaration is a root of the closed world, as NativeAOT's `rd.xml`.

## 7. Consistency checks

Two levels, as OCaml's `.cmi` and `.cmx` CRCs, and a third for development builds:

- **What the VM and frozen bytecode check**: a hash of the runtime's ABI (the layout of `Any`,
  `Descriptor`, `gc::Type`, and the profile) and a hash of the module's export table.
- **What compiled modules check against each other**: `.snki`'s `cpp-interface` hash, which covers
  templates and inlined code. It already decides rebuilds (docs/build.md).
- **What a development DLL checks against its executable**, in addition: a key of the C++ ABI
  they share (section 8): the toolchain and its version, the target (its C++ ABI: MSVC's or the
  Itanium ABI), the standard library (MSVC's STL, libstdc++ or libc++), the C runtime (static
  or dynamic), the options that change layouts or inline code (the profile, `SNAKEHEAD_DEBUG`,
  `SNAKEHEAD_GC_DEBUG`, `_ITERATOR_DEBUG_LEVEL`, `_HAS_EXCEPTIONS`), and a hash of the runtime's
  headers. The build cache already keys the runtime's objects by toolchain and profile
  (docs/build.md); this key is that, written into both binaries.

In a statically linked product the first two are checked when it is built; the record keeps
them for frozen bytecode and for section 8. The third exists only in development builds.

## 8. Loading a compiled module in development

A development build keeps what does not change in the executable (the runtime, the VM,
`stdlib/`, the host) and builds the modules being edited as DLLs (`.so` on Linux). A DLL holds no
runtime: it imports the runtime's symbols from the executable, as an OCaml `.cmxs` resolves
against the main program.

**One toolchain for both.** Unlike the record of section 4, the code of a development DLL and
of its executable meet in C++: generated code calls the runtime's C++ functions, shares its
class layouts and inline functions, and the runtime's descriptors and templates. That works
only between binaries built by the same toolchain, of the same version, with the same options
and the same runtime headers, as Rust's `dylib` and OCaml's `.cmxs` require of theirs.
`snakehead build` builds both, so it holds by construction; the key of section 7 refuses a DLL
built otherwise, and names what differs. The prototype of 8.1 paired an MSVC executable with a
clang DLL only because what passed between them was a C struct; the C++ of a real development
DLL is not mixed so.

**The C runtime's heap.** With the static C runtime (`/MT`, what Snakehead's Windows toolchains
link), each DLL has a C runtime and a heap of its own: memory one allocates and the other frees
is corrupted. Script objects are not at risk (they come from the collector, which is the
executable's), but anything the runtime's inline code allocates with `new` or `malloc` in a DLL
and frees in the executable is (decision 8). On Linux, `malloc` is the process's.

Three more things stand in the way.

### 8.1 Per-thread state

Only two variables: `snakehead::context` (errors.hpp) and `snakehead::gc::detail::current`
(gc/gc.hpp).

- **Linux, macOS**: ELF and Mach-O TLS resolve a shared object's reference to the executable's
  TLS. With the executable linked `-rdynamic`, this is expected to work as it is.
- **Windows**: a `thread_local` cannot be exported. Two ways:
  - **(a) Read the executable's TLS directly.** MSVC's and clang's implicit TLS access is: the
    TEB's slot array (`gs:[0x58]`), indexed by the module's `_tls_index`, plus the variable's
    offset in the module's TLS block. The executable computes its `_tls_index` and the two
    offsets at start-up and exports them as data; a DLL built for development reads
    `__readgsqword(0x58)` and follows the same steps. No call is added: one load of an offset
    replaces a constant, which keeps SPEC.md 4.3's no-frame-impact rule nearly intact.
  - **(b) An exported accessor.** In the development profile, each access is a call to a function
    the executable exports. Slower, certain to work.

**The prototype** (`tools/dll_tls/`, `python tools/dll_tls/run.py`): an executable with two
`inline constinit thread_local` variables of the runtime's shapes (an aggregate and a pointer),
and a DLL that holds no `thread_local` and gets the executable's TLS index and offsets once, at
load. Built with MSVC and with clang (release options: `-O2`, the static C runtime, no
exceptions), and run in all four pairs of executable and DLL toolchains:

- **Correct on every thread**: the DLL reads and writes the executable's values on the main
  thread, on a thread started before the DLL was loaded, and on 16 threads started after it,
  10,000 rounds each, each thread with its own values. The executable's TLS index was 0 with
  both toolchains.
- **Cost**: a recursion guard (increment, compare with the limit, decrement) around a call,
  200 million calls, best of 7, in ns per call:

  | executable / DLL | native | (a) per access | (a) once per function | (b) accessor |
  |---|---|---|---|---|
  | MSVC / MSVC | 1.32 | 1.37 (+3%) | 1.10 (−17%) | 3.67 (+177%) |
  | MSVC / clang | 1.34 | 1.36 (+1%) | 1.28 (−5%) | 3.50 (+161%) |
  | clang / MSVC | 1.40 | 1.38 (−1%) | 1.09 (−22%) | 3.19 (+128%) |
  | clang / clang | 1.29 | 1.34 (+3%) | 1.29 (0%) | 3.01 (+133%) |

  (a) is as fast as the executable's own access within this benchmark's noise. An earlier build
  of the same code gave MSVC's DLL +17% to +21% per access: the figures move with code
  placement by about that much, and the negative ones are that, not a gain. (b) is slower by
  2.3 to 2.8 times on every pair.
- **What the generated code should do**: the compilers do not merge two `__readgsqword` reads
  (the intrinsic is volatile), where they merge two accesses to one `thread_local` of the
  executable. A function of a development DLL takes the block's address once, at its first
  use, and keeps it.
- **Not covered**: Windows on ARM64 (the TEB is reached through `x18`, the slot array at another
  offset), 32-bit x86 (not a target), and the runtime itself: the prototype has the variables'
  shapes, not the runtime's code.

### 8.2 Duplicate descriptors

A template's descriptor and `gc_type` are static data members, so on Windows the executable and
each DLL hold their own for the same instantiation, and type identity breaks. (On Linux, symbols
of default visibility are merged at load.)

- In the development profile, a DLL reaches descriptors through a table of indirections.
- When it is loaded, each entry is pointed at the executable's canonical descriptor, found by
  `Descriptor::id`. An instantiation the executable lacks registers the DLL's as canonical.

### 8.3 Whole-program facts

- **Hashes**: a DLL records the `cpp-interface` hashes it was compiled against. A mismatch at load
  refuses it and names the modules to rebuild (OCaml's "inconsistent assumptions").
- **Devirtualisation**: a new DLL may override a method that the executable calls non-virtually
  (`overridden in` was a whole-program fact). In the development profile, the public methods of
  the classes of modules built as DLLs are called virtually. A DLL whose overrides break a
  recorded fact anyway is refused, with what to rebuild.

### 8.4 Reload

A DLL is unloaded only when nothing of it is left: no object of its classes, no suspended
generator of its code, no `snakehead::fn` into it. As SPEC.md 4.4 has it, the host rebuilds its
state, then reloads. A development build checks, by a walk of the heap, that no `gc::Type` or
descriptor in the DLL's address range is still referenced, and reports instead of unloading.
Replacing code while keeping state (in the manner of Live++) is later.

### 8.5 Scope

Desktop development builds only (Windows, Linux). WebAssembly and iOS load nothing while they run.
The record of section 4 is the same; a DLL is found by `GetProcAddress` / `dlsym` of
`snakehead_module_<name>`.

### 8.6 Compiled modules as DLLs in a release

None are built now: a product is closed when it is built (section 3). If one is ever wanted (a
native plugin of a host, shipped apart from it), **it takes the executable's toolchain**, as a
development DLL does (decision 9): the same toolchain, version, options and runtime headers,
checked by the key of section 7, and rebuilt for each release of the executable, as Unreal
Engine's binary plugins are for each engine version, and as Qt, GHC and Julia's package images
require. The other ways other systems take, and why not now:

- **A C table of the runtime's functions**, versioned, handed to the DLL at load (Godot's
  GDExtension, COM, Erlang's NIFs, CPython's limited API): any toolchain, but every allocation,
  guard and barrier becomes a call (8.1's accessor: 2.3 to 2.8 times per access), generics
  cross only as `Any`, and the layouts of `Any`, `Descriptor` and the object header are frozen
  for good.
- **A runtime per DLL**: any toolchain, but two heaps, two sets of descriptors and no shared
  objects; a library seen through copies is not a Python library.
- **An intermediate representation, compiled by the consumer** (Java and .NET bytecode, Kotlin/
  Native's `.klib`, Swift's `.swiftinterface`): the toolchain question disappears, as it does
  for source. Snakehead's `.py` and `.snki` are already such a form; a typed IR that skips the
  front end is an idea for later, worth it only if checking source proves slow.

Code added to a product after it ships (mods, user scripts) is VM bytecode, not native code
(section 3), and C libraries of any toolchain are reached through `snakehead.ffi`'s C ABI.

## 9. The other direction: compiled code calling the VM

- **A VM function passed as a `Callable`** is wrapped in a `snakehead::fn` that checks the result's
  type. A compiled function taking such a callable is analysed as raising anything and
  allocating (`@noalloc` / `@noraise` and the raise sets).
- **A VM class deriving from a compiled class** is forbidden by default, as in mypyc. A class
  opts in, and gets a generated trampoline subclass whose virtuals call the VM, as host virtuals
  are overridden by scripts.
- **VM writes** to module variables and fields are type-checked. Replacing a compiled function
  from the VM is not supported (a listed difference).
- **Collection**: as SPEC.md 9.3 in Snakehead 0.1: the VM collects only at idle points; when
  compiled code has called into the VM (script depth above 0) it does not. The VM's registers
  are scanned precisely as roots. Snakehead 0.2 (SPEC.md 10) adds safe points inside compiled
  code, its frames' references in a shadow stack; the VM's frames would then be one more kind
  of shadow frame, and the VM could collect at its own safe points too.

## 10. Phases

- **P0, before any VM**: the box and the descriptor of section 5, which are reflection's steps 2
  to 4.
- **P1**: the module record, the static table, signature data, thunks, unknown-caller analysis,
  roots in the reflection configuration. Tested against a mock VM host written in C++, with
  CPython on the same `.py` as the oracle, as `tests/hosts` does.
- **P1b**: development loading (section 8): 8.1 (a) in the runtime (its prototype is done), then
  8.2, 8.3, 8.4.
- **P2**: the VM, frozen bytecode, one `sys.modules`, the one-implementation check, the hashes
  of section 7.
- **P3**: generic dispatch and declared instantiations, callables from the VM, opt-in
  subclassing.

### When to start each

Against SPEC.md 10's order (0.1 released; 0.2, collection while compiled code runs, under way;
0.3, threads on the shared heap; then registration output for hosts, 9.5 S3):

- **Done**: the prototype of 8.1 (a), a small executable and DLL outside the runtime, with MSVC
  and clang (8.1). It settles decision 1 and touches no file 0.2 changes.
- **After 0.2**: P0, together with reflection's steps 2 to 4, which are worth having for hosts
  without any VM. 0.2 changes `any.hpp`, `core.hpp`, `errors.hpp` and the collector, which P0
  touches too.
- **After 0.3**: P1 and P1b. 0.3 adds per-thread state (T4) and regions per thread (T1, T7), so
  8.1's list of per-thread variables and 8.4's check of what a DLL leaves behind are settled only
  then. Development loading does not need the VM: it is useful to a host's loop (SPEC.md 4.4)
  on its own, so it may come before P2.
- **P2 and P3**: once a program needs dynamically typed code (user scripts, mods, a REPL), and
  after the registration output (9.5 S3), which section 6 builds on.

## 11. What SPEC.md would say

- 1: "Python code does not see compiled objects" holds for CPython; the VM sees them, through the
  descriptors.
- 9: the proposed point "descriptors reachable by name through the host API" is decided, and the
  VM is a host.
- 11: development loading is decided as section 8; loading into a shipped product stays open.
- 12: the VM leaves "not in scope" when P2 starts.
- 8.1: the thunk's `TypeError` for an argument CPython would accept; VM writes of the wrong type
  into a compiled container; replacing a compiled function.

## 12. Decisions

All decided by the owner on 2026-12-20; 1 to 8 as recommended.

1. **Development loading on Windows: how a DLL reaches the per-thread state.**
   (a) read the executable's TLS through the TEB; (b) an exported accessor.
   **Decided: (a).** The prototype of 8.1 found it correct with MSVC and clang and as fast as
   native access; (b) costs 2.3 to 2.8 times per access.
2. **Duplicate descriptors in development DLLs.**
   (a) redirect to canonical descriptors at load; (b) compare descriptors by `id` instead of by
   pointer everywhere. **Decided: (a).** (b) costs every type test in every build.
3. **Devirtualisation in development DLLs.**
   (a) public methods of DLL modules' classes called virtually; (b) refuse a DLL that adds an
   override and rebuild the executable. **Decided: (a)**, with (b) as the check behind it.
4. **Generics exposed to the VM.**
   (a) `T = Any` only; (b) dispatch on descriptors with declared instantiations and a
   `TypeError` (section 5 gives the order); (c) slow shared code for every layout, as IL2CPP's
   full generic sharing. **Decided: (b).** (c) fits templates poorly; Swift's unspecialised
   instantiation (section 5) is the later step if the `TypeError` gets in the way.
5. **Where the VM's roots are declared.**
   (a) a new `vm_modules(...)` in snakehead.build; (b) the reflection configuration and the
   registration output, by module. **Decided: (b).**
6. **VM classes deriving from compiled classes.**
   (a) forbidden; (b) opt-in per class, with trampolines; no replacing of functions.
   **Decided: (b)**, as mypyc.
7. **`stdlib/` modules only the VM uses.**
   (a) compiled anyway; (b) frozen bytecode. **Decided: (b).**
8. **The C runtime of a development build with DLLs on Windows.**
   (a) the dynamic C runtime (`/MD`, `-fms-runtime-lib=dll`) for the executable and its DLLs in
   that profile, so they share one heap; (b) keep the static one and route every allocation
   that may cross the boundary through functions of the executable. **Decided: (a).** (b)
   needs every inline allocation of the runtime found and kept so. A product keeps the static C
   runtime.
9. **Compiled modules as DLLs in a release** (8.6). **Decided**: none are built now; one built
   later takes the executable's toolchain, version and options, checked by section 7's key.
   Not taken: a C table of the runtime's functions, a runtime per DLL. Distribution as an
   intermediate representation is kept as an idea.

## Sources

Read for this note: OCaml's manual on Dynlink and `-opaque`
(https://ocaml.org/manual/libdynlink.html, https://ocaml.org/manual/native.html); mypyc's native
classes and differences (https://mypyc.readthedocs.io/en/latest/native_classes.html,
https://mypyc.readthedocs.io/en/latest/differences_from_python.html); IL2CPP's generic sharing
(https://unity.com/blog/engine-platform/il2cpp-full-generic-sharing-in-unity-2022-1-beta,
https://docs.unity3d.com/Manual/ScriptingRestrictions.html); NativeAOT's reflection
(https://github.com/dotnet/runtime/blob/v8.0.0/src/coreclr/nativeaot/docs/reflection-in-aot-mode.md);
MicroPython's native modules, manifests and C modules
(https://docs.micropython.org/en/latest/develop/natmod.html,
https://docs.micropython.org/en/latest/reference/manifest.html,
https://docs.micropython.org/en/latest/develop/cmodules.html); Emscripten's dynamic linking
(https://emscripten.org/docs/compiling/Dynamic-Linking.html).

From memory, not checked for this note: CPython's import and stable ABI pages, Julia's package
images, GHC's recompilation avoidance, Swift's library evolution, Dart, Lua, Erlang, and the
wording of Apple's App Review Guideline 2.5.2.
