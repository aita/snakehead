# snakehead::gc

Snakehead's collector, which its runtime and a host's C++ may share (the engine's core
does): an incremental, non-moving,
tri-colour mark-and-sweep collector over heaps of typed objects. It is a static library in plain
C++20 on the standard library alone: no exceptions, no RTTI, every function `noexcept`, failures
returned as a `Status` (`docs/design/snakehead-layout.md` in the engine's repository, section 4).

| Path | What |
|---|---|
| `include/snakehead/gc/gc.hpp` | heaps, types, allocation, roots, the write barrier, `collect_step()`, `collect()`, `collect_until()` |
| `include/snakehead/gc/ref.hpp` | `Ref<T>`: a reference field whose assignment is the write barrier |
| `include/snakehead/gc/shared.hpp`, `src/shared.inc` | the shared heap and promotion of execution model v4, kept as they are until v5 replaces them |
| `src/gc.cpp` (with `src/space.inc`) | the implementation, one translation unit |
| `CMakeLists.txt` | the target `snakehead::gc` (the library `snakehead_gc`), with installable headers |
| `tests/` | the collector's own C++ tests: `python gc/tests/build.py` from `snakehead/` |
| `bench/`, `models/` | benchmarks and the promotion model, built by hand (see each file) |

```cmake
add_subdirectory(snakehead/gc)          # or, installed: find_package(snakehead_gc 0.1)
target_link_libraries(app PRIVATE snakehead::gc)
```

```cpp
#include "snakehead/gc/gc.hpp"
```

The install rules (`cmake --install`: the library, the headers and the package
`snakehead_gc-config.cmake` with its version file) are there when `snakehead/gc` is the top-level
project, and when another project sets `SNAKEHEAD_GC_INSTALL=ON`. The package's version is the
library's (0.1.0); while it is 0.x, `find_package(snakehead_gc 0.1)` takes 0.1.* alone.

Snakehead's driver does not use the CMake file. It compiles `src/gc.cpp` itself, beside the runtime
and with the program's flags. The collector's debug checks are on with `SNAKEHEAD_GC_DEBUG`. It
changes nothing the headers declare. `SNAKEHEAD_DEBUG` implies it, in `gc.cpp` as in the runtime's
headers: Snakehead's builds with debug information (the default in both profiles, off with
`--no-debug`) have the checks and the poisoning. So a `--release` build poisons too unless it is also given
`--no-debug`, the same as it has always had the checks; benchmarks such as xm1 pass both.

| Macro | What |
|---|---|
| `SNAKEHEAD_GC_DEBUG` | the debug checks (a heap destroyed while current, allocating in a finalizer, ...), and the poisoning of freed cells below. Implied by `SNAKEHEAD_DEBUG` |
| `SNAKEHEAD_GC_POISON` | freed cells filled with `0xdb` (the contract, rule 5). On with `SNAKEHEAD_GC_DEBUG`; `=0` turns it off there, `=1` on in a release build; defined as nothing, it is an error. Off, none of it is compiled |
| `SNAKEHEAD_GC_MUTANTS` | tests only: parts of the design that a test can leave out, to show that it fails without them (`tests/test_gc_promotion.cpp`) |

## The contract

The collector is exact without being told where the C++ stack's references are, because its
users keep to these rules. Breaking one is a use after free, not a leak.

1. **The collector never scans the C++ stack, nor registers, nor any memory it was not given.** It
   finds live objects only from roots: a `Root` (one holder, linked into its heap while it lives)
   or a root tracer (`add_root_tracer()`: a function that marks many), and from there through the
   types' trace functions.
2. **It runs only at idle points, which the host chooses.** Nothing collects behind the caller's
   back. Allocation never collects. Only these free objects: `collect_step()`, `collect()` and
   `collect_until()` on the current heap; `shared_collect_until()` on the shared heap (`shared.hpp`,
   a unit of the frame's boundary); and a heap's destruction, which runs the finalizers of what is
   left in it and frees it all. The three on the current heap refuse with `Status::not_idle` while
   `unrooted_frames()` is not 0, that is, while a frame that may hold a reference in no root is
   under way. Snakehead's runtime counts script depth there, and the
   engine runs its boxes at the frame's boundary. How long a box is, and what a frame is, is the
   host's business. The engine's pacer is `the engine's region/pacer.hpp`.
3. **A reference held across an idle point must be a `Root` or be reachable from a root tracer.**
   Between idle points, raw pointers (`T*`, `Object*`) are fine. Nothing moves and nothing is freed
   in between. A pointer kept in a C++ local, a static or a container outside the heap across a
   `collect_*()` call may point at freed memory after it.
4. **References stored into heap objects go through the write barrier** (`Ref<T>`'s assignment,
   or `shade()`) while a mark may be under way. That is what keeps an incremental mark from missing
   an object moved behind it. New objects start grey, so a freshly made object is safe.
5. **Debug builds poison freed cells**, so that a broken rule shows at once instead of reading a
   dead object's stale bytes.
   With `SNAKEHEAD_GC_POISON` (on with `SNAKEHEAD_GC_DEBUG`), every free fills with `0xdb`:
   - the sweep, a freed cell past its free-list link;
   - a freed large object, as it becomes a spare;
   - the shared cycle's sweep, its cells and its runs;
   - a heap's destruction, what was left in it, and the release of an ended region's pages
     (execution model v4), the region's own objects.

   Allocation zeroes the bytes it hands out; the rest of the cell, past the object's size, keeps
   the pattern. A stale header read through a freed cell names the free list or the pattern,
   never the dead object's type. Under AddressSanitizer a freed large object is also poisoned
   while it waits as a spare, so a read of it is reported. A build without the debug checks
   compiles none of it.

   A freed cell is the collector's again, whatever its user poisoned in it under
   AddressSanitizer while the object died (the core's test runtime poisons a finalized object's
   payload until the collection frees it). In any build, with or without the pattern, the collector
   unpoisons a freed cell before it writes the free-list link or the pattern there, and pages and
   runs as they go back to the range.

These rules are what make the collector work in WebAssembly, where the stack cannot be scanned.
They also keep it from retaining garbage conservatively, because no word of the stack is ever
taken for a pointer.

Other rules a user keeps:
- A heap is used by one thread at a time, and its collector runs on that thread (`Heap::Scope`
  sets a thread's current heap). This is the model of Snakehead's jobs; threads on one shared
  heap are specified in Snakehead's SPEC.md 5.3 and not built (`gc.hpp`, the comment at
  the top).
- An object's `Type` is in its header before its constructor runs (`set_constructing()`).
- A finalizer may only free what its object owns outside the heap: no allocating, no linking
  roots, no running script code (`in_finalizer()`).
- A type whose objects need work by their user before they are freed (a Snakehead generator
  suspended where a cleanup waits) sets `Type::keep` (read for types that rescan): at a mark's
  finish an unreached object it answers true for is kept, with what it reaches, and handed over
  (`take_kept()`; a root until taken). The test only reads the object; the user's work runs after
  the collector returns, where the user chooses, and the object is freed by a later mark once the
  test answers false.
- An object of one heap must not refer to an unshared object of another. Test mode checks it
  (`Status::cross_heap`).
