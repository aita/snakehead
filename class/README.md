# snakehead::class

The identity and the ancestry of a class, which Snakehead's runtime and an engine share: one
header, `snakehead::Class`, in plain C++20 on the standard library alone. No exceptions, no RTTI,
every function `noexcept` (`docs/design/snakehead-layout.md` in the engine's repository, section
4a).

| Path | What |
|---|---|
| `include/snakehead/class/class.hpp` | `Class`, `is_a()`, `class_id()`, `display_length()`, `fill_display()`, `well_formed()` |
| `CMakeLists.txt` | the header-only target `snakehead::class` (the library `snakehead_class`), installable |
| `tests/` | its C++ tests: `python class/tests/build.py` from `snakehead/` |

```cmake
add_subdirectory(snakehead/class)       # or, installed: find_package(snakehead_class)
target_link_libraries(app PRIVATE snakehead::class)
```

```cpp
#include "snakehead/class/class.hpp"
```

Snakehead's driver does not use the CMake file. It puts `include/` on the include path of every
build, beside the collector's.

## What a class holds

| Field | What |
|---|---|
| `name` | as the class's owner names it |
| `id` | `class_id(module, name)`: FNV-1a (64 bits) of `module.name`, the function Snakehead's type ids use; 0 for none. Stable across processes as long as the name given is: a maker whose class names carry something per process gives the stable part for the id |
| `base` | the primary (layout) base; null for a root |
| `depth`, `display` | the primary chain: `display[i]` is the ancestor of depth `i`, and `display[depth]` is the class itself |
| `secondary`, `secondary_count` | the ancestors not on the primary chain, transitively; empty under single inheritance |
| `flags` | `ClassFlags::FINAL` |

Names of modules, the MRO, members and anything else a language or an engine knows of a class
are not here. Snakehead's `Descriptor` refers to a `Class`; an engine derives its own class type
from it (the engine's `engine::core::Class`).

## The contract

1. **A class's ancestry never changes while anything refers to it.** `is_a()` reads it with no
   lock. A class made at run time gets its display before it is published, and its owner keeps
   the display while instances or other classes point to the class.
2. **The ancestry is well formed** (`well_formed()`): the display is the base's display followed
   by the class, the depth is the base's plus one, no ancestor is `FINAL`, and a secondary count
   comes with its list. `is_a()` trusts it; whoever makes classes at run time checks it before publishing one
   (the engine's registry does, in `Registry::add()`).
3. **One class, one object.** A subtype test compares addresses, so every user of a class (the
   engine and every script binding) must name the same `Class` object. That is why a script class
   derived from an engine class has the engine's class as its `Class`.
4. **Single inheritance costs one load and one compare.** `is_a(c, b)` reads `b.depth` and
   `c.display[b.depth]`. The secondary list is read only when that fails, and is empty for every
   class of single inheritance. Speed-ups for long lists wait for a need.
5. **A class holds no heap object.** The collector (`snakehead::gc`) never reads a `Class`: its
   `gc::Type::cls` names one by a forward declaration only, so neither library depends on the
   other.

What a language allows is its own decision: Snakehead's specification has no multiple inheritance
today. `Class` only keeps the door open.
