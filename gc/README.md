# snakehead::gc

The collector Snakehead's runtime and the engine's core share: an incremental, non-moving,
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
add_subdirectory(snakehead/gc)          # or, installed: find_package(snakehead_gc)
target_link_libraries(app PRIVATE snakehead::gc)
```

```cpp
#include "snakehead/gc/gc.hpp"
```

Snakehead's driver does not use the CMake file. It compiles `src/gc.cpp` itself, beside the runtime
and with the program's flags. The collector's debug checks are on with `SNAKEHEAD_GC_DEBUG`, which
Snakehead's debug builds define. It changes nothing the headers declare.

## The contract

The collector is exact without being told where the C++ stack's references are, because its
users keep to these rules. Breaking one is a use after free, not a leak.

1. **The collector never scans the C++ stack, nor registers, nor any memory it was not given.** It
   finds live objects only from roots: a `Root` (one holder, linked into its heap while it lives)
   or a root tracer (`add_root_tracer()`: a function that marks many), and from there through the
   types' trace functions.
2. **It runs only at idle points, which the host chooses.** Nothing collects behind the caller's
   back. Allocation never collects; only `collect_step()`, `collect()` and `collect_until()` do. They
   refuse with `Status::not_idle` while `unrooted_frames()` is not 0, that is, while a frame that may
   hold a reference in no root is under way. Snakehead's runtime counts script depth there, and the
   engine runs its boxes at the frame's boundary. How long a box is, and what a frame is, is the
   host's business. The engine's pacer is `the engine's region/pacer.hpp`.
3. **A reference held across an idle point must be a `Root` or be reachable from a root tracer.**
   Between idle points, raw pointers (`T*`, `Object*`) are fine. Nothing moves and nothing is freed
   in between. A pointer kept in a C++ local, a static or a container outside the heap across a
   `collect_*()` call may point at freed memory after it.
4. **References stored into heap objects go through the write barrier** (`Ref<T>`'s assignment,
   or `shade()`) while a mark may be under way. That is what keeps an incremental mark from missing
   an object moved behind it. New objects start grey, so a freshly made object is safe.
5. **Debug builds should poison freed cells**, so that a broken rule shows at once instead of
   reading a dead object's stale bytes. **Not done yet:**.
   Today a freed cell keeps
   its bytes, past a free-list link, until it is reused and zeroed. Under AddressSanitizer a freed
   large object is poisoned while it waits as a spare.

These rules are what make the collector work in WebAssembly, where the stack cannot be scanned.
They also keep it from retaining garbage conservatively, because no word of the stack is ever
taken for a pointer.

Other rules a user keeps:
- A heap is used by one thread at a time, and its collector runs on that thread (`Heap::Scope`
  sets a thread's current heap).
- An object's `Type` is in its header before its constructor runs (`set_constructing()`).
- A finalizer may only free what its object owns outside the heap: no allocating, no linking
  roots, no running script code (`in_finalizer()`).
- An object of one heap must not refer to an unshared object of another. Test mode checks it
  (`Status::cross_heap`).
