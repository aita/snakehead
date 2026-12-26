# Hosts and C libraries

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## Writing a host

A host is a C++ program that runs scripts: it describes some of its classes and functions to them, and the
script's module is compiled into it. This section builds a small one from end to end. Its files are
`tests/hosts/arena`, a test that is built and run as shown, so everything here compiles. The sections after
this one are the reference.

The host has a vector `Vec`, a `Node` with a position, and a `Scene` of nodes that it updates every frame. The
script writes nodes of its own:

```python
# bounce.py
from arena import Node, Scene, Vec, show

class Ball(Node):
    def __init__(self, name: str, pos: Vec, vel: Vec) -> None:
        super().__init__(pos.x, pos.y)
        self.name = name
        self.vel = vel

    def update(self, dt: float) -> None:
        self.pos += self.vel * dt
        x, y = self.pos
        if y < 0.0:
            self.pos = Vec(x, -y)
            self.vel = Vec(self.vel.x, -self.vel.y)
            print(self.name, "bounced at", x)
```

| File | Written by | What it is |
|---|---|---|
| `arena.hpp` | you | the host's classes and functions |
| `arena.snkstub` | you | what the C++ does not say: which functions allocate, which methods are properties |
| `arena.pyi`, `arena_trace.cpp` | `snakehead stubgen` | the API as Python sees it, and the collector's tables; checked in, not edited |
| `arena.py` | you | the same API in Python, so that a script also runs under CPython |
| `snakehead.build` | you | how the program is built |

### A class with operators

```cpp
#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

struct Vec : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    double x = 0.0;
    double y = 0.0;

    Vec(double x = 0.0, double y = 0.0) noexcept : x(x), y(y) {}
    void init(double x_, double y_) noexcept
    {
        x = x_;
        y = y_;
    }

    Vec* add(Vec* o) const noexcept { return snakehead::make<Vec>(x + o->x, y + o->y); }
    Vec* sub(Vec* o) const noexcept { return snakehead::make<Vec>(x - o->x, y - o->y); }
    Vec* mul(double k) const noexcept { return snakehead::make<Vec>(x * k, y * k); }
    Vec* rmul(double k) const noexcept { return mul(k); }
    Vec* neg() const noexcept { return snakehead::make<Vec>(-x, -y); }
    bool eq(Vec* o) const noexcept { return x == o->x && y == o->y; }

    std::int64_t len() const noexcept { return 2; }
    double at(std::int64_t i) const noexcept { return i == 0 ? x : y; }
};
```

- A class scripts see derives from `snakehead::Object` and is made with `snakehead::make`. Its objects live on the script
  heap and nobody deletes them. It declares `gc_type` and `descriptor`; stubgen defines both.
- Everything a script may call is `noexcept`. Stubgen leaves out what is not, and says so at the end of the stub.
- The constructor is the script's `Vec(1.0, 2.0)`, and `init`, with the same parameters, is what a script subclass's
  `super().__init__(...)` calls. Give the constructor's parameters defaults: a script class with an `__init__` of its own
  is made with none, then initialised. An `init` that makes script objects
  needs `allocates=True` in the `.snkstub` ("The stub" below), under the name `ns::Class::init`. One that never reports an
  error may be claimed `noraise=True`, which makes `Vec(x, y)` cheaper in a hot loop.
- **`snakehead_operators = true` makes methods with these names operators**, and only that: a script writes
  `a + b`, and `a.add(b)` does not exist.

  | C++ | Python |
  |---|---|
  | `add`, `sub`, `mul`, `neg` | `a + b`, `a - b`, `a * b`, `-a`; `a += b` is `a = a + b` |
  | `radd`, `rsub`, `rmul` | `2.0 * v`, where the left operand's class does not know `Vec` |
  | `eq` | `==`, `!=`, `in`, and `==` of lists that hold it |
  | `hash` (with `eq`) | a dict's key, a set's element. Without it the class is unhashable, as in Python |
  | `len` | `len(v)`, `if v:` |
  | `at` (with `len`) | `v[i]`, `for x in v`, `x, y = v` |

  `eq` and `hash` may neither raise nor allocate, since they run inside a list's or a dict's own search.

### A class that scripts derive from

```cpp
struct Node : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::Int layer = 0;

    Node(double x = 0.0, double y = 0.0) noexcept : x_(x), y_(y) {}
    void init(double x, double y) noexcept
    {
        x_ = x;
        y_ = y;
    }

    Vec* pos() const noexcept { return snakehead::make<Vec>(x_, y_); }
    void set_pos(Vec* v) noexcept { init(v->x, v->y); }
    virtual void update(double dt) { static_cast<void>(dt); }

private:
    double x_ = 0.0;
    double y_ = 0.0;
};
```

- `layer` is a public field, which a script reads and writes directly. `pos` and `set_pos` become the property `node.pos`
  (the `.snkstub` below says so). Each read makes a new `Vec`, so `node.pos.x = 1.0` changes a copy; a script writes
  `node.pos = Vec(1.0, node.pos.y)`.
- A script class overrides **virtual** methods, and the host calls them as any virtual: `node->update(dt)`. An override may
  raise, so call one through a host entry ("The frame loop" below).

### A container, and `*args`

```cpp
struct Scene : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    std::int64_t len() const noexcept { return static_cast<std::int64_t>(nodes_.size()); }
    Node* at(std::int64_t i) const noexcept { return nodes_[static_cast<std::size_t>(i)]; }

    void place(std::span<Node* const> nodes, std::int64_t layer = 0) noexcept
    {
        for (Node* n : nodes) {
            n->layer = layer;
            nodes_.push_back(n);
        }
    }

    void trace_fields(snakehead::Tracer& t) const;   // generated by snakehead stubgen

private:
    snakehead::member_vec<Node> nodes_;
};
```

- `len` and `at` make it a container: `len(scene)`, `scene[0]`, `scene[-1]`, `for node in scene`, `node in scene`. The
  compiler tests the index first, and an index out of range is an `IndexError`, so `at(i)` is only asked for
  0 <= i < `len()` and must serve every one of those. A loop asks `len()` again at each step, so the scene may
  change inside it. There is no slice, `scene[i] = node` or `del scene[i]`; write methods for those.
- A class holds other script objects in `snakehead::member<T>` (one) or `snakehead::member_vec<T>` (many) and declares
  `trace_fields`, which stubgen defines. That is what keeps the nodes alive. Stubgen leaves out a class with a raw pointer to
  a script object in a field, because the collector would not see it.
- A `std::span<const T>` parameter takes several values (for objects, `std::span<Node* const>`). Named with `args=` in the
  `.snkstub` it is Python's `*nodes`, and the parameters after it are keyword-only: `scene.place(a, b, layer=1)`. Without
  `args=` it is `T | list[T]`, one value or a list of them. The span is valid during the call only.
- The method is `place`, not `add`, because the class has the marker, so `add` would have to be `+`. Stubgen says so:
  "in a class with snakehead_operators this is `__add__` ... give a method that is something else another name".

### The stub

```python
# arena.snkstub
stubgen(
    header="arena.hpp",
    namespace="arena",
    output="arena.pyi",
    trace_output="arena_trace.cpp",
    descriptors=True,
    attributes=True,
    module="arena",
    exclude=["arena::shown", "arena::run_frames", "arena::run_program"],
    functions={
        "arena::Node::pos": function(property=True, setter="set_pos", allocates=True),
        "arena::Scene::place": function(args="nodes", allocates=True),
    },
)
```

`snakehead stubgen arena.snkstub` writes the stub (it needs clang). For `Scene`:

```python
@cpp("arena::Scene")
class Scene:
    @cpp("arena::Scene::len")
    def __len__(self) -> int: ...

    @cpp("arena::Scene::at")
    def __getitem__(self, index: int) -> Node: ...

    def __iter__(self) -> Iterator[Node]: ...

    @allocates
    def place(self, *nodes: Node, layer: int = 0) -> None: ...
```

- `attributes=True` gives scripts the constructors, public fields and default values; `descriptors=True` defines
  `gc_type` and `descriptor`.
- **A function that makes a script object, or grows a `member_vec`, needs `allocates=True`.** An operator that returns an
  object has it without being asked. One that is missing stops the program at the first call that allocates, with "a host function
  allocated on the script heap but its stub does not mark it @allocates".
- Read the end of the stub after a change: a comment there lists what was left out, and why.
- `snakehead stubgen --check` fails where the header and the stub no longer agree. Run it in CI.

mypy and editors read the same stub, so a script is checked against the host's real API.

### A script's object, to the host and back

```python
def main() -> None:
    scene = Scene()
    start = Vec(0.0, 4.0)
    right = Vec(1.0, 0.0)
    scene.place(Ball("red", start, Vec(0.5, -2.0)), Ball("blue", start + 2.0 * right, Vec(0.5, -4.0)))
    scene.place(Fuse(100), Node(0.0, -4.0), layer=1)
    for node in scene:
        if isinstance(node, Ball):
            print(node.name, "at", list(node.pos))   # the script's own object, as it gave it
        else:
            print("on layer", node.layer, node.pos == start)
    print(len(scene), "nodes, the last at", list(scene[-1].pos))
    show(scene)
```

The host sees each `Ball` as a `Node*`. What it gives back is the same object, with the script's fields: the stub's type is
`Node`, and `isinstance` narrows it to `Ball`. A list is spread into `*nodes` too,
a `list[Ball]` as well: its items are read, and the list stays the script's. A parameter that takes the list itself,
`T | list[T]` or `list[Node]`, takes no `list[Ball]`, as mypy has it.

### The frame loop

```cpp
// The scene on show, which the script gives the host: a Handle keeps it alive outside the heap.
inline snakehead::Handle<Scene*>& shown() noexcept
{
    static snakehead::Handle<Scene*> scene(nullptr);
    return scene;
}
inline void show(Scene* scene) noexcept { shown() = scene; }

// The host's frame loop: every node's update(), which may be a script's. One that raises is reported,
// and the loop goes on with the next node.
inline void run_frames(int frames)
{
    for (int frame = 0; frame < frames; frame++) {
        Scene* scene = shown().get();
        if (scene == nullptr)
            return;
        snakehead::enter_each(
            scene->len(), [&](std::int64_t i) { scene->at(i)->update(1.0 / 64.0); },
            [&](std::int64_t i, snakehead::BaseException*) {
                snakehead::print("node", snakehead::Int(i), "in frame", snakehead::Int(frame), snakehead::str(snakehead::fault_name()));
            });
        snakehead::collect_step();
    }
}

// The program's main: the script's, then the frames (snakehead.build: runner=).
inline int run_program(void (*entry)(), int argc, char** argv, const char*) noexcept
{
    const int status = snakehead::run_main(entry, argc, argv);
    if (status == 0)
        run_frames(300);
    return status;
}
```

- **The host keeps a script object in a `snakehead::Handle`**, or in a `member` of another object. The collector does not see a
  plain pointer in a C++ variable. One is safe until the next collection, so take it from the handle again each frame.
- **The host runs script code through an entry**: `snakehead::enter(f)` for one call (false where it raised),
  `snakehead::enter_each(n, body, on_raised)` for a loop. The script has a node whose `update` raises once; the host prints
  "node 2 in frame 99 RuntimeError" and the others go on.
- **The host collects between frames**, with `snakehead::collect_step()`, and never while script code runs. It calls it on the
  thread that runs the program: called on another thread alone, it never collects the heap that threads share, which then grows. With a time to
  give, what is left of the frame: `snakehead::collect_within(ns)` (C: `snakehead_collect_within`). It is a goal, not a
  guarantee: some pieces are not cut, such as the end of a mark. `snakehead::memory_figures()` (C: `snakehead_heap_info`)
  tells the bytes live and in use, the collections, and the last and the longest pause: one uninterrupted piece of the
  collector's work on this thread, not a whole collection. A script reads the same with `heap_info()`; its own
  `collect_for(us)` does nothing under a host and returns False (docs/stdlib.md).
- A host function reports an error of its own with `snakehead_host_fault("ValueError", text, size)` and returns; the
  script gets the exception at the line of the call.

### A host that finds its script classes by name

An application that loads whatever scripts its user wrote knows none of their classes: a scene file says
`acts.Juggler`, and the host makes one. `register=` in the project file has the compiler write a record of the
program's functions and classes, which the host reads (`tests/hosts/troupe` and `tests/hosts/roster` are such hosts):

```python
# snakehead.build
build(main="troupe_run.cpp", register=True)
```

```cpp
#include "snakehead/program.hpp"
namespace registry = snakehead::registry;

const registry::Program& p = snakehead::program();

void run()
{
    if (!registry::start(p))   // the modules' tops, once: before anything is called by name
        return;
    registry::Result r = registry::make(*p.find_class("acts.Juggler"),
                                        {snakehead::box(snakehead::str("Ann"))},                    // by position
                                        {{"balls", snakehead::box(snakehead::Int(4))}});            // by name
    if (!r)
        return;   // r.outcome.raised is the script's exception, or the TypeError of a wrong call
    snakehead::Handle<circus::Act*> act(static_cast<circus::Act*>(r.value.object()));
    snakehead::enter([&] { act.get()->update(0.5); });                    // the host's own virtual method
    const registry::Result club = registry::make(*p.find_class("acts.Prop"), {snakehead::box(snakehead::str("club"))});
    r = registry::call_method(p, act.get(), "give", {club.value});        // a method only the script knows
    r = registry::get(p, act.get(), "balls");
    registry::set(p, act.get(), "balls", snakehead::box(snakehead::Int(5)));
    r = registry::call(*p.find_function("troupe.names"));
}
```

- **What is listed.** `register=True`: every module of the program; `register=["acts", "kit.tools"]`: those, by their
  Python names (a name that is no module of the program is an error). Of a module, its public functions and classes:
  those of its `__all__`, or without one those whose name has no leading underscore. Of a class, its own public
  fields, methods (`__str__` and the like too) and properties; `call_method`, `get` and `set` look in the classes
  above it too. The standard library, enums and type aliases are not listed. What is listed is compiled though nothing
  in the program calls it, so it needs written hints: a function whose types would come from its callers is an error.
- **To list them**: `p.modules`, in the order they start, each with its `functions` and `classes` in the order of the
  source; a function's `params` have names, kinds and whether each has a default. A class has its `type` (the
  descriptor: base class, module, size), `table` (fields, methods and properties by name) and `overrides`: the virtual
  methods of the host's class that the script's class overrides. An engine asks `c.overrides_method("update")` once
  and leaves a call out for each class that has none. `p.class_of(object)` is an object's class.
- **Values cross as `snakehead::Any`**: `snakehead::box(v)` makes one, `unbox_int`, `unbox_str` and the others of
  `snakehead/any.hpp` read it, `v.object()` is an object's pointer. An argument is converted to the parameter's type,
  with CPython's `TypeError` where a call does not fit the parameters. A typed list is a copy on the way (`list[int]`
  from and to a `list[Any]`), so what the function appends to it the host does not see. A frozen dataclass or a
  `NamedTuple` of values goes in a box: `call_method` and `get` take the `Any` itself. Nothing holds a result: keep an
  object in a `Handle` across a collection.
- **What cannot be called by name yet is listed, with the reason** in `refused` (a function's, a class's) or
  `method_refused`, `field_refused` and `property_refused` (by the member's index): a generic function or class, a
  coroutine function, more than 16 parameters, a type an `Any` does not carry (`dict[str, int]`, `set[str]`, a
  function, an enum as a parameter). A call of one is a `TypeError` that says so. `print` of an `Any` that holds a
  dataclass shows CPython's default text, `<acts.Prop object at 0x...>`: its generated `__repr__` is the typed code's
  only.
- **Every call goes through `snakehead::enter`**, so an exception ends in the result, as in the frame loop above, and
  never jumps over the host's frames. A call from inside a script's call of the host (a `@reenters` function) counts
  as one of the script's calls.
- **A main guard's call is not run**; `start` runs the tops alone. A main guard whose body is more than that call is
  part of the top here, and an error.
- **A record of another version.** `p.misfit()` is empty, or says why this host cannot read the record: its version,
  or the size of one of its structs, is not the host's. Ask it first where the program is not built together with the
  host.
- The C++ path only: `snakehead vm` refuses `register=`. A program without it is generated as before, and a host that
  calls `snakehead::program()` does not link then (`snakehead_program`).

### Building it, and the CPython twin

```python
# snakehead.build
build(runner="arena::run_program")
stubgen_files("arena.snkstub")
```

```
snakehead stubgen arena.snkstub
snakehead run bounce.py
```

`runner=` names the host's function that the generated `main` calls. A host with a `main` of its own uses `main=`, and
one that is a library links it with `libraries=` (below).

`arena.py` is the same API as ordinary Python classes, with `__add__`, `__len__` and the rest written out. Under CPython
`from arena import Vec` finds it, so a script can be run and debugged without the C++, and the two outputs
compared: `tests/hosts/arena/run.py` does that for this example. The twin must raise and round as the C++ does.

### A host's log

A program writes its records with `snakehead.log` (stdlib.md), to stderr where it names no sink. A host takes them into its own log:

```cpp
void to_log(const snakehead::log::HostRecord& r, void* data)
{
    char line[1024];
    const std::size_t n = snakehead::log::to_json(r, line, sizeof line);   // or to_text(), or r's own fields
    static_cast<Log*>(data)->append(r.level, std::string_view(line, std::min(n, sizeof line)));
}

snakehead::log::set_host_sink(&to_log, &host_log);
snakehead::log::apply(settings.log);                     // "info,app.db=debug": over what the program configures
snakehead::log::emit(snakehead::log::level_warning, "engine", "slow frame", keys, values);   // the host's own
```

- **The sink takes the place of `stderr()`**, for every thread and job. A program that names a sink of its own with `configure(sink=)`
  means it: its records go there.
- **It runs inside the script's call**, on the thread that logs, with no lock held. It must not run script code, enter the runtime or
  collect; the record's views are valid during the call only. While it waits (a socket, a full pipe) the other threads' collections wait too,
  so copy the record to a queue and return.
- **`SNAKEHEAD_LOG` is not read under a host** (one that has used any of these functions before the first record, or that has no `run_main`). A host
  that wants it calls `apply(std::getenv("SNAKEHEAD_LOG"))`. `set_level("app.db", 10)` is one entry of `configure(levels=)`, which the
  program may change.
- **`emit()`** writes a record of the host's through the program's levels and sinks, so that one file holds both. It may reach a function of
  the program's, so it is called as script code is: inside a host entry, on the thread that runs script code, and never from a finalizer, a
  root tracer, the interrupt poll or a signal handler. In the VM such records reach the built-in sinks alone. Its record has no file, line
  or function.
- **Run the program's top level first** (`snk::app::snk_h_start()`, inside a host entry), as for any program with module variables: a script's
  `configure()` and the way to a sink of the program's need it. The levels, the built-in sinks and the host's sink do not.
- `snakehead/host.h` has the same in C: `snakehead_log_set_sink`, `snakehead_log_set_level`, `snakehead_log_apply`, and
  `snakehead_log_json` and `snakehead_log_line`, which write a record's line. `tests/hosts/log` uses all of it.

Under CPython the host's twin gives `log.configure(sink=...)` a function of a record.

### What the host prints

What a script prints and what the runtime reports is written by the runtime, from a buffer of its own that is no part of C's
`stdout` or of `std::cout`. On a terminal each line goes out at once; into a file or a pipe the texts of the two come in the order in which
the buffers are written, as with CPython and a C extension that calls `printf`. A host that prints beside its scripts has two ways to keep the order:

- print by the runtime: `snakehead::print(...)`, or `snakehead::write_text(snakehead::Stream::out, text)`;
- flush before the other side writes: `snakehead::flush_stream(snakehead::Stream::out)` before the host prints, and `std::fflush(stdout)` before it calls a script.

The same holds for a C function called by `snakehead.ffi`: `print(..., flush=True)` before the call, and `fflush(stdout)` in C. What is still in the runtime's buffer
goes out when the process exits, also in a process that is not the runtime's own. A host that ends with `_Exit` flushes first.

A host may take the lines itself: `snakehead::set_stream_sink(sink, data)`, or `set_line_sink`, whose sink gets a `std::FILE*`, `stdout` or `stderr`, for the stream.

**`SNAKEHEAD_HASH_SEED`** ([usage.md](usage.md)) is read under a host too. A bad value does not end the host's process: the sink above, or stderr where there is none, is told
once, and a random secret is taken. A host that wants one seed whatever the environment says builds with `--hash-seed N`.

## The host API and the project file

Script code meets the host (an application's C++, or a mock of it) only through the host's API. The rules
are the specification's (SPEC.md 5.2, the host boundary); this section is how they are
implemented and tested.

- **C++ to Python: stub files.** The host's API is described to Snakehead, and to mypy, by an
  ordinary Python stub (`host.pyi`): functions and classes with Python types, `@cpp("host::emit")`
  for the C++ name and `@reenters` for a host call that can re-enter script code; the module
  says where the C++ comes from with `__cpp_header__` or `__cpp_module__`. Plain values are
  Python's `int`, `float`, `bool`, `str`; values whose width the C++ fixes are `snakehead.types.i32`,
  `snakehead.types.u8`, `snakehead.types.f32`... (SPEC.md 3.3).
- **The size of `int`.** A file that includes the runtime's C++ headers and is compiled apart from the program
  takes the program's `SNAKEHEAD_INT_BITS` (0 for an int of any size, 64 or 32) and
  `SNAKEHEAD_NO_MODULES`: with both, one of another size does not link; without the second, nothing notices.
- **Which build form a host allows.** A `__cpp_module__` host needs the module form
  (`--modules`). A `__cpp_header__` host that includes only `snakehead/host.h` builds in both
  forms; one that includes the runtime's C++ headers (`snakehead/snakehead.hpp`, for classes
  deriving `snakehead::Object`, as `tests/vm/hosts/gauge/gauge.hpp`) needs the header form: the
  module form imports the runtime as the module `snakehead`, and the header would declare its
  entities again outside it. With clang 19 and 20 the runtime module's entities are attached to the
  global module (`runtime/modules/snakehead.cppm`: a linkage specification in its purview), so
  the header's declarations are the same entities, which the compiler merges, and such a program
  builds in the module form. With clang 18 (which fails to merge a class with inline virtual
  members), clang 21 and later (which with libstdc++ 15 fails to merge the standard headers'
  functions) and MSVC (not measured), `snakehead build --modules` builds it in the header form,
  with a note, as it does for `--cc gcc`; `snakehead cpp --modules` reports it
  (`tests/corpus_test.py`, RUNTIME_HEADER_HOSTS). A program whose host has `main` (`runner=` or `main=`) is
  built so with every compiler: its `main` is in no module, where clang 19 does not merge the two (`tests/hosts/arena`).
- **An `int` at the boundary** is the host's `std::int64_t`. An argument is converted where the
  call stands, after every argument is evaluated and before the host function is entered
  (`snakehead::host_int`): an int past 64 bits is `OverflowError: int too big to convert`
  (the CPython binding's `PyLong_AsLongLong` text), raised as the host's own error at the call,
  and the function is not called (`host_call`; docs/design/integers.md section 6;
  `tests/hosts/counter/tally.py`). A result is a machine integer, made an int after the call.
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
  (`snakehead::Optional<X>`, which is `std::variant<X, std::monostate>`, "Unions" in types.md) and converts at the call:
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
  tracer or a traced field (below; in a program with threads a Handle is read on the thread that made
  it, or on any after its `share()`: SPEC.md 5.3 T6; a host whose own second thread is to run script code
  calls `snakehead::begin_sharing()` first, on the thread that ran it until then; both take `build(host_shares=True)`, below), and calls a function it kept later inside a host entry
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
  are, so stubgen leaves out a virtual method whose types are not generated code's spelling,
  but for `std::int64_t`, which it spells `i64` there (a script override declares `i64` too,
  and converts with `int()`; `grow` in tests/hosts/tables). A host class with virtual methods
  in a C++ module (`__cpp_module__`) has no key function with clang 18: every virtual method
  defined in the class or marked `inline` (`Shelf::audit`). Clang 18 emits such a class's
  vtable neither in the module's object nor in an importer's, and the link fails (seen with
  clang 18.1: `undefined symbol: vtable for tables::Shelf`). Clang 19.1 emits it in the
  module's own object: `tests/hosts/tables` with `Shelf::audit` defined out of the class (a key
  function) links and runs with it (measured December 2026); the rule stays for clang 18.
  Stubgen also leaves out a static method, one that is not `noexcept` (non-virtual) and one
  marked `@reenters`; the stub reader rejects `@reenters` on a method of a hand-written stub.
  (A host method never re-enters script code, B19: what a host call causes a script to be
  told, such as a callback after an object is removed, the host queues and delivers from its
  own loop, at script depth 0.)
  `@noalloc` reports a call of an `@allocates` method, or of a non-virtual one returning `str`.
  `tests/hosts/tables` has a method reporting a ValueError, the host's own virtual `audit`
  reporting one, a script override of it called through the host type, str both ways, and a
  method changing a script dict in place; `tests/expect/allocating_method` a method that
  allocates without `@allocates`.
- **Several values: `*args`, one or a list, keyword-only parameters** (SPEC.md 5.2 B22; `tests/hosts/controls`).
  A parameter `std::span<const T>` takes several values. T is `std::string_view`, `std::int64_t`, `double`, `bool`, a
  fixed-width number, or `T* const` of a class of the API; its default `{}` is `[]` in the stub, and no list is made.

  ```cpp
  Button* button(std::span<const std::string_view> keys, std::span<const std::string_view> pad = {}) noexcept;
  ```
  ```python
  functions={"ns::Controls::button": function(args="keys", allocates=True)}      # the .snkstub
  def button(self, *keys: str, pad: str | list[str] = []) -> Button: ...         # the stub
  controls.button("space", "w", pad="a")        controls.button(*names, pad=["b", "r2"])
  ```

  - `args="keys"` makes the parameter `*keys`, and every one after it keyword-only, as Python's grammar has it.
    `keyword_only="pad"` makes `pad` and those after it keyword-only in a function without `args`. What is said of a
    class's `init` holds for its constructor. A span that is no `*args` is `T | list[T]`: one value is a span of
    one, and a str is one value, never its characters.
  - The values a call writes out are an array in the caller's frame, in the order they are written: neither a tuple
    nor a list is made, and the call may stand in `@noalloc` code. A list of floats, fixed-width numbers or objects is seen
    in place, unless it is spread before an argument that may change it (`f(*xs, g(xs))`), where its items are taken
    first; one of strs, ints or bools, or of a class below T's, is converted into a buffer (16 in the frame, more by
    `malloc`) that is freed after the call (`snakehead::host_items`). In a program with threads, the items of a list
    that another thread can reach are always taken first, all at one moment. An int past 64 bits is an
    `OverflowError`, and the function is not
    entered. The span is valid for the call only, as a string's view is.
  - Not supported, with an error or a line in the stub's closing comment: a fixed-width `T | list[T]` (a union takes none
    yet; `*args` does), a span the host writes, of a fixed extent, or returned, one of a `@reenters` function (script code
    could change the list it sees), a tuple for a `T | list[T]`, and a function with `*args` or keyword-only parameters
    taken as a value (one with `T | list[T]` parameters may be).
    `tests/rejects/host/host_args_*.py`, `tests/stubgen_test.py`.
- **Host classes with operators** (SPEC.md 5.2 B21; `tests/hosts/vectors`). In a class with the marker of
  the next item:

  | C++ | the stub | what a script writes |
  |---|---|---|
  | `R add(T other) noexcept`, `sub`, `mul` | `__add__`, `__sub__`, `__mul__` | `a + b`, `a - b`, `a * b`, `a += b` |
  | `R radd(T other) noexcept`, `rsub`, `rmul` | `__radd__`, `__rsub__`, `__rmul__` | `b + a` where b's class does not take a |
  | `R neg() noexcept` | `__neg__` | `-a` |
  | `bool eq(C* other) noexcept`, C the class | `__eq__` | `a == b`, `a != b`, `a in xs`, `xs == ys` |
  | `std::int64_t hash() noexcept` (with `eq`) | `__hash__` | `d[a]`, `{a}`, `hash(a)` |

  - An operator is a call of the method (`host_call`), so it costs, raises and is rooted as one. What gives an object
    is written `@allocates` without being asked.
  - `a + b` is the left operand's method where it takes b's type, otherwise the right one's reflected method with a
    still evaluated first, otherwise an error that says what each takes: the rule of the program's own classes
    (`Check.reflected_binop`), and as mypy chooses. So a class of the script's with an `__rmul__(self, v: Vec)` is
    `v * m` for a host's `Vec` that knows nothing of it. A host's operator is taken to answer `NotImplemented` for a type
    its C++ does not take, and its CPython twin must: `return Vec(...) if isinstance(other, Vec) else NotImplemented`.
  - `a += b` is `a = a + b`, on a name, a field, an item and a property with a setter (the getter, then b, then the
    setter, whose C++ field has the write barrier). An `iadd` in the class stops stubgen: `a += b` does not change
    an object other names hold.
  - `==` calls `eq` (`__eq__(self, other: object)` in the stub, as mypy asks); lists, tuples, dicts and sets find the
    same object first and then ask it, as CPython's do (`snakehead::py_eq`, `hash_key`). `eq` and `hash` may neither raise nor
    allocate: they are `@noraise`, and one that does is the fatal error "a host broke its contract".
    A class's own eq() is found by its static type, so a class of the API with `eq` or `hash` whose base in the API
    has none stops stubgen (a list of the base would compare by identity). Declare both virtual in the base, in a class
    with the marker, and override them: `virtual bool eq(Shape* o) const noexcept`, `bool eq(Shape* o) const noexcept
    override`. The left operand's eq() is asked, so they should answer alike from both sides. A script class
    overrides neither.
    `==` of a `T | None` is an error, as for a class of the program's with an `__eq__`: test it for None first.
  - With `eq` and no `hash` the class is unhashable, as in CPython: a key or an element of it is an error.
  - `x, y = a` of a class with `len` and `at` reads the length (CPython's `ValueError` for another), then the items,
    then assigns.
  - A script class deriving from the host's may have methods and fields of the C++ names (`eq`, `at`): they are its
    own, and the operations go on asking the host's. Two overloads of one operator, and in such a script class an
    operator the host's has, or its reflected or in-place form, are errors (`tests/rejects/host/host_operator_*.py`).
  - The VM calls the operators and `==` as methods; a host's `eq` inside its own lists, dicts and sets is refused with a
    message (`tests/hosts/vectors/cells.py`).
- **Host classes as containers** (SPEC.md 5.2 B20; docs/design/host-api.md; `tests/hosts/pads`). A class that
  declares `static constexpr bool snakehead_operators = true;` (or derives from one that does; `= false` is
  refused) has special
  methods by the names of its C++ methods, and those methods are nothing else: the stub has no `len`
  beside `__len__`.

  | C++ | the stub | what a script writes |
  |---|---|---|
  | `std::int64_t len() noexcept` | `__len__` | `len(o)`, `if o:` |
  | `T at(std::int64_t i) noexcept` (with `len`) | `__getitem__`, `__iter__` | `o[i]`, `for x in o`, `x in o` |

  Without the marker they are methods as any others, so a header keeps its meaning. A method of a marked class
  with one of these names and another shape (another type, virtual, static, not `noexcept`, overloaded, one a
  marked base has already) stops stubgen with an error that names it. The stub gives each its C++ name,
  `@cpp("ns::Pads::len")`; a hand-written stub's special method without `@cpp` is called by no operation, as before.
  `at` returns anything a method may (`optional=True` and `allocates=True` as for a method).
  - `o[i]` is one host call: `len()`, the index put in range (a negative one from the end), then `at(i)` with
    0 <= i < len(). Out of range is a list's `IndexError`, raised in the caller; `at` is not called. (With
    `at` claimed `noraise=True` too: the claim is of `at` alone.)
  - `at(i)` serves every i with 0 <= i < `len()`. An error from it, an `IndexError` too, is an error, which a loop and `in`
    let out; CPython ends a loop at an `IndexError` of `__getitem__`, so a twin's must not raise one there.
  - `for x in o` reads `len()` again and calls `at(k)` at each step, as CPython walks a class by its `__getitem__`:
    a container that shrinks ends the loop, one that grows goes on. No iterator is made, and a loop whose body and
    `at` allocate nothing is allowed in `@noalloc` code and has no shadow stack frame. The loop holds the container
    and its item in roots of its own where the body may collect. Comprehensions, `enumerate(o)` in a loop, `list`,
    `tuple`, `sorted`, `sum`, `min`, `max`, `any` and `all` go by the same loop.
  - `x in o` compares the items in turn: by `==`, objects of a class without an `__eq__` by identity.
  - `__iter__` is written because mypy iterates a class by nothing else; it has no `@cpp`, and one that has is
    rejected.
  - Not supported, with an error: `iter(o)`, `zip`, `map`, `filter` (give them `list(o)`), a slice, `o[i] = v`,
    `del o[i]`, and in a script class deriving from the container a `__len__`, `__getitem__`, `__iter__` or
    `__contains__` of its own (the C++ is not virtual). `tests/rejects/host/host_container_*.py`.
- **Host classes' fields, constructors and variables** (G2, for a host API whose names
  are the Python package's; tested by `tests/hosts/attrs` against its CPython twin, with its
  stub checked by `stubgen --check`, and by `tests/rejects/host/host_field_reference.py`). A stub class may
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
  refuses is the exception it reports, at the line of the assignment (a property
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
  and by `tests/rejects/host/host_setter_*.py`. `function(optional=True)` writes the
  result, a pointer to a class of the API, as `T | None`: the host returns null for None. A property that may be
  None may have a setter too, which takes None: with `optional=True` and `setter=` the setter gets a null pointer
  for it, and `std::optional<X> x()` with `set_x(std::optional<X>)` is `X | None` both ways without `optional=`
  (`tests/hosts/attrs/nullable.py`). So a setter of an `optional=True` property must take a null pointer. `obj.x op= v`
  of such a property is an error: read it into a local and test it. A
  property read is not narrowed (each read calls the method again, so `if n.parent is not None:
  n.parent.x` is rejected): read it into a local first. A script subclass's field may not hide
  a host property or method (`self.parent = ...` in `__init__`; CPython would set the host's
  attribute or raise AttributeError). `function(no_override="why")` writes
  `@not_overridable("why")`: a script class overriding that (non-virtual) method is rejected
  with the reason (for a hook the host does not call yet).
  stubgen stops with an error when one of these options does not fit the method. All are
  tested by `tests/rejects/host/host_property_*.py`, `host_method_shadowed.py`,
  `host_no_override.py`. Both
  are tested by `tests/hosts/attrs` (`Point.area`, `Labeled.label`).
- **Host entries.** The host runs script code under `snakehead::guarded_call` or
  `snakehead::guarded_loop`, which say whether an exception left it; `snakehead::fault_name()` then
  gives its class and `snakehead::fault_exception()` the object. Nothing stays pending for later script
  code: the entry takes it (tests/hosts/entries).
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
  "a host broke its contract", `tests/expect/noraise_host`) but for an int argument past 64 bits, which is
  the call's `OverflowError` (`Effects.claimed_raises_overflow`; `tests/hosts/attrs/claimed_ints.py`), and every script override, through
  any script or host classes between, is checked as an override of a claimed script method is
  (`Effects.claims_and_rules`; `tests/rejects/host/override_host_raises.py`,
  `override_host_noraise_call.py`; a host function claimed `@noraise` in a stub is rejected,
  `host_noraise_function.py`). The effects count what a host function or method may raise
  as `Exception` and the host's own classes under `BaseException` (its stubs'). A host class's
  constructor and its `init()` are such methods too: what they report is raised where the object is
  made (`Lexpr.host_make`; `Tag` in tests/hosts/attrs), unless the stub claims `@noraise` on
  `__init__`: `functions={"ns::Vec::Vec": function(noraise=True)}` (or of `ns::Vec::init`), or
  `[[clang::annotate("snakehead::noraise")]]` before either. The claim is of both, and saves a test and a root where
  an object is made; a claimed one that reports an error is the fatal error (`tests/expect/noraise_init`). What else the
  `.snkstub` says of a constructor is said of `ns::Vec::init`. An `int` argument past 64 bits is an `OverflowError` of the
  call, claimed or not (`Effects.claimed_raises_overflow`): a `@noraise` function of the script's may pass one whose form
  or range shows that it fits (a constant, `len()`, `n` after `if 0 <= n < 1000:`), or in a `try`; any other is an error that names
  the argument (`Effects.converted`; `tests/rejects/host/host_noraise_int*.py`). A class whose stub has no `__init__` is made with its default constructor, which must
  report nothing.
- **Host code never jumps** (SPEC.md 5.2 B4, B6, B7). **A host function raises any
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
  the exception on lets it go on from the calling frame, and one that hands nothing on lets the
  exception that left its host entry go on, `snakehead::reentry_failed`). A host entry keeps an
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
  hand-written descriptor, or a plain `snakehead::gc::Type` with no extension pointer. The descriptor has no
  table of a host class's members yet (`Descriptor::members`).
  tests/hosts/tree uses it for `TreeNode`.
  tests/hosts/tree holds script objects through a host tree's links alone while the script
  re-links them under the collector's test mode; with the barrier in `member_vec::push_back`
  removed, the test mode's check stops the program.
- **Host calls are counted.** Generated code calls a host function (or a host class's
  non-virtual method, above) through
  `snakehead::host_call(host::f, args)`, which counts the host functions under way; each host
  entry keeps the count it was opened at. An exception raised inside a host function with no host entry
  of its own (one that calls script code without being marked `@reenters`) stops the program with "an
  exception (IndexError) was raised where nothing can test for it", in release builds too (SPEC.md 5.2 I3; `tests/expect/crossing`). Host entries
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

  `function(...)` takes `reenters`, `allocates`, `noraise`, `name` (the Python name of a function),
  `property`, `setter`, `optional`, `no_override`, `args` and `keyword_only` (above).

  `reenters`, `allocates` and `noraise` can be said in the C++ instead:
  `[[clang::annotate("snakehead::allocates")]]` before the declaration, or a macro for it. Clang's JSON
  dump leaves the text of an annotation out (clang 17 to 20), so stubgen takes it from a second, plain
  dump, and stops with an error where it cannot (`tests/stubgen_test.py`).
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
        defines=["HOST_USES_GC", "LEVEL=2"],     # -D (/D): NAME or NAME=VALUE
        libraries=["../../build/host_core.a"])   # linked after the objects (MSVC, clang, gcc, em++)
  ```

  `build(libs="system")` is another matter: where the C libraries of standard modules (`zlib`, `sqlite3`) come from
  (usage.md, "Build profiles").

  `build(host_threads=True)` (`--host-threads`) says that threads of the host's run the program's code, so
  the compiler proves nothing of an object another thread may change (an index into a list in a field
  or a parameter keeps its bounds check; docs/design/relations.md, section 3). It is for
  the proofs only and does not make the runtime safe for threads: that takes one thread at a time
  (SPEC.md 9.3 rule 1) in a program that does not import `threading`.

  `build(host_shares=True)` (`--host-shares`) says that the host shares objects of a program with threads with
  threads of its own: it calls `snakehead::Handle::share()` or `snakehead::begin_sharing()` (SPEC.md 9.3 rule 1). Without it the
  compiler keeps the objects that the program itself gives to no thread out of what sharing costs, and refuses
  the two: `share()` of such an object does not compile, and `begin_sharing()` is a fatal error, each with a text that names
  this option. `host_threads=True` includes it. A program that starts threads itself needs neither: the compiler sees what it gives them.
  tests/hosts/shares is an example.
  A library of the host's that includes the runtime's headers is compiled with the same macros as the program (`snakehead
  build` gives them to each source that it compiles itself): one compiled for another `--threads`, for a program without `threading`, or for
  another `host_shares` does not link, and the name that the linker misses says which (`snakehead_option_threads_racy`,
  `snakehead_build_with_host_shares`).

  With threads, three rules more:

  - **While the host draws, waits for the screen or sleeps**, outside every entry, it may say so: `{ const snakehead::HostWaits waits; present(); }`. In
    that scope this thread touches nothing of the program's, no Handle either, and the heap that threads share is
    collected without it. Without the scope the program's threads run on all the same, but that heap is collected
    by the host's `collect_step()` alone (tests/hosts/waits).
  - **A thread that the host made** touches the program's objects only inside an entry (`guarded_call`, `enter`), or by a shared Handle, and keeps what it
    needs between two entries in a Handle. It has a heap of its own from its first entry to its end, collected as it enters
    (tests/hosts/own_threads). While any host thread is inside an entry the shared heap is not collected: one that never leaves its entry
    lets it grow.
  - **After a fatal error** the thread's entry returns with `stopped()` set and the other threads go on, also those that wait for a
    `Lock` that it held: they take it over, and find what it guarded as the stopped thread left it. A fatal error in a thread that the program started ends
    the process. Nothing waits for the program's threads when a host's `main` returns: a host that needs their work has the program join them.

  `build(register=True)`, or a list of modules, writes a record of the program's public functions and classes, which
  a host finds by name ("A host that finds its script classes by name").

  `build(opt=False)` turns off the compiler's rewrites of the checked program, `build(opt=["fuse"])` all
  but those named ([usage.md](usage.md)).

  `build(runner="ns::run_program")` makes a host own main (SPEC.md 9.3 rule 2): the generated
  main returns `ns::run_program(entry, argc, argv, program)` instead of `snakehead::run_main(entry,
  argc, argv)`; the function comes from a host module the first module imports. `program` is
  `nullptr`, or with `source_path=True` (a development build) the first module's source file
  (absolute, forward slashes), where the host finds the program's files as CPython finds them next
  to the script: a build without it keeps no path of the build machine in the executable. The
  host runs the entry (with `snakehead::run_main`), then its own loop at script depth 0, where the
  collector may run (tests/hosts/attrs is a small runner; runner= with main=, and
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
  does not build it: a project that builds with several is generated for each.

  **`snakehead stubgen` with explicit `.snkstub` files reads no project**: `snakehead stubgen
  host.snkstub` takes the files' own `stubgen(...)` calls and none of a `snakehead.build`'s
  `include_dirs`, so a header the C++ includes by a path relative to a directory such as the
  checkout's root is not found. Such a host is generated with `snakehead stubgen --project FILE`,
  or with no file named, from the `snakehead.build` found upward (its `stubgen_files(...)` and
  `build(include_dirs=...)`).

  Linking a host's C++ library is the use this was made for: build it as a static library (with
  MSVC or clang on Windows with the static C runtime, `-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded`
  in CMake, which Snakehead's toolchains link), and write `include_dirs=` its headers' root,
  its `defines=` and `libraries=` that file. `snakehead_gc` is not listed: the collector is
  in Snakehead's runtime. A library that uses the collector is a release build, without `SNAKEHEAD_GC_DEBUG` (Snakehead's dev builds, and `--debug-checks`, define it with
  `SNAKEHEAD_DEBUG`) and, with MSVC, without `/D_HAS_EXCEPTIONS=0`; neither changes what the
  headers declare.

## snakehead.ffi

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
  does). `library_dirs` are CPython's linker's; the compiler finds a library by its key. For
  a shared library outside the system's folders CPython also needs to be told where it is when
  the program runs (else `LD_LIBRARY_PATH`): `runtime_library_dirs=["/opt/tiny/lib"]`, or
  `extra_link_args=["-Wl,-rpath,/opt/tiny/lib"]` (`$ORIGIN` for the extension's own folder).
  Both are accepted and not read here, where `ffi_library` says where the library is; any
  other `extra_link_args` is an error. A
  `cdef(open(...).read())` file, `sources=`, `define_macros=` and the other options of
  `set_source` are errors that say they come later.
- **The cdef** (`compiler/ocaml/src/semantic/cdef.ml`): cffi's grammar without a C compiler or a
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
  an int of a fixed size (`--int`) one that does not fit is an OverflowError at the call.
- **cdata** (`compiler/ocaml/src/semantic/cdata_check.ml`, `runtime/include/snakehead/ffi.hpp`): a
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
  - *How*: a `snakehead::ffi::Library` holds the system's handle and a cdata for each function read. The
    generated C++ has the table of the cdef's functions and one wrapper for each type of function,
    which takes the function first and tests that its library is open. The C translation unit has the
    cdef's structs alone, for their layout and for calls that pass one by value.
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
  - *How*: the C translation unit defines the C function, which calls the program's through a
    pointer that the generated C++ sets before `main` (`ffi_python_..._`): under cffi C may call
    it once the module ran the `def`. It runs as script code a host entered
    (`snakehead::ffi::callback`, `enter`), so an exception never crosses C's frames, and a
    program that imports a module with callbacks is analysed as one that a call of any C function,
    of its other generated modules too (they may be given the pointer), may re-enter (`Effects`). A fatal error there goes on outward after the C function returned
    (`called_back`).
  - *The collector* takes no step on a thread while C's frames are on its stack, since they may hold
    references it does not see: a program that spends its life inside one C call (a C library's
    event loop) frees nothing until it returns.
  - A callback comes on the thread that called C; one from another thread of C's is not
    supported.
- **Rejected, each with what is missing**: in a program (`tests/rejects/ffi/`), `import
  ctypes` and `from ctypes import ...` (`Stdmods`: they point here; `ctypes` itself waits for
  the register VM), `from cffi import ...` and `import cffi` (a build file's; ABI mode,
  `ffi.dlopen`, is not supported), `from snakehead.ffi import ...` and `from snakehead import
  ffi`, `import _mod`, names other than `ffi` and `lib`, an import inside a function, a C
  function called with keywords or `*args` or the wrong number of arguments, used as a value,
  or not in the cdef, `lib` as a value, what "cdata" above lists, and a key `snakehead.build` lacks; in
  a build file and a cdef (`compiler/ocaml/tests/cdef`, a dune test), what the two lists above give.
- **Planned** (order): global variables,
  `ffi.errno`, calls of a
  function pointer; a library chosen while the program runs (`ffi.dlopen`, decided, for 0.4:
  [design/loading.md](design/loading.md)); a cdef file;
  `sources=` and the other `set_source` options; the binding generator and its typed stubs.
  `snakehead vm` refuses a program that calls a C function or makes a cdata ([design/ffi.md](design/ffi.md)), and an image that a program
  loads will not have them unless the host allows it (design/loading.md, section 8).
- **PyPy**: the tests' programs were run once with PyPy 7.3.15 (Python 3.9) and its cffi: the build
  files, the values and the order of evaluation agree. Several errors have other words there
  (`does not fit 'int8_t'` for `'8-bit int'`), and PyPy lets a bytearray that `ffi.from_buffer` lends
  be resized, where CPython and Snakehead raise BufferError: a program that must run there too
  does not rely on the error. CPython is the reference.
- **Tests**: `tests/ffi_test.py` builds `tests/ffi/tiny.c` as a shared library (and, for
  `--cc wasm`, a static one), builds CPython's modules with the real cffi when it is installed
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
