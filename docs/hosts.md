# Hosts and C libraries

For a program in C++ that runs Python code inside it. To call a C library from Python, see
[Calling C](ffi.md) instead.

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
| `arena.stubgen.py` | you | what the C++ does not say: which functions allocate, which methods are properties |
| `arena.pyi`, `arena_trace.cpp` | `snakehead stubgen` | the API as Python sees it, and the collector's tables; checked in, not edited |
| `arena.py` | you | the same API in Python, so that a script also runs under CPython |
| `snakehead.toml` | you | how the program is built |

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
  needs `allocates=True` in the stub file ("The stub" below), under the name `ns::Class::init`. One that never reports an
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
  (the stub file below says so). Each read makes a new `Vec`, so `node.pos.x = 1.0` changes a copy; a script writes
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
  stub file it is Python's `*nodes`, and the parameters after it are keyword-only: `scene.place(a, b, layer=1)`. Without
  `args=` it is `T | list[T]`, one value or a list of them. The span is valid during the call only.
- The method is `place`, not `add`, because the class has the marker, so `add` would have to be `+`. Stubgen says so:
  "in a class with snakehead_operators this is `__add__` ... give a method that is something else another name".

### The stub

```python
# arena.stubgen.py
from snakehead.stubs import function, stubgen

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

`snakehead stubgen arena.stubgen.py` writes the stub (it needs clang), and so does `python arena.stubgen.py`, which runs that command. The
compiler reads the file and does not run it: it has one call of `stubgen`, whose arguments are literals and `function(...)`. No `import` finds a
file of such a name, so it may stand beside the host's own modules. For `Scene`:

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

// The program's main: the script's, then the frames (runner in [host] of snakehead.toml).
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
`acts.Juggler`, and the host makes one. `modules` in `[exports]` in the project file has the compiler write a record of the
program's functions and classes, which the host reads (`tests/hosts/troupe` and `tests/hosts/roster` are such hosts):

```toml
# snakehead.toml

[exports]
modules = true

[host]
main = "troupe_run.cpp"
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

- **What is listed.** `modules = true`: every module of the program; `modules = ["acts", "kit.tools"]`: those, by their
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
  from and to a `list[Any]`), so what the function appends to it the host does not see; a `dict[str, int]` or a `set[str]` is the program's own, by reference. A frozen dataclass or a
  `NamedTuple` of values goes in a box: `call_method` and `get` take the `Any` itself. Nothing holds a result: keep an
  object in a `Handle` across a collection.
- **What cannot be called by name yet is listed, with the reason** in `refused` (a function's, a class's) or
  `method_refused`, `field_refused` and `property_refused` (by the member's index): a generic function or class, a
  coroutine function, more than 16 parameters, a type an `Any` does not carry (a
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
- The C++ path only: the VM refuses `modules` in `[exports]`. A program without it is generated as before, and a host that
  calls `snakehead::program()` does not link then (`snakehead_program`).

### Building it, and the CPython twin

```toml
# snakehead.toml

[host]
runner = "arena::run_program"
stubs = ["arena.stubgen.py"]
```

```
snakehead stubgen arena.stubgen.py
snakehead run bounce.py
```

`runner` names the host's function that the generated `main` calls. A host with a `main` of its own uses `main`, and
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

**`SNAKEHEAD_HASH_SEED`** ([Options](options.md#the-seed-of-the-hashes)) is read under a host too. A bad value does not end the host's process: the sink above, or stderr where there is none, is told
once, and a random secret is taken. A host that wants one seed whatever the environment says builds with `hash-seed = N` in `[build]`.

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
- **On macOS** Xcode's clang does not compile C++20 modules, so a host that is a module needs LLVM's own clang there
  (`brew install llvm`, and `CXX` with its `clang++`); one that is a header does not.
- **Which build form a host allows.** A `__cpp_module__` host needs the module form
  (`cxx-modules = true`). A `__cpp_header__` host that includes only `snakehead/host.h` builds in both
  forms; one that includes the runtime's C++ headers (`snakehead/snakehead.hpp`, for classes
  deriving `snakehead::Object`, as `tests/vm/hosts/gauge/gauge.hpp`) needs the header form: the
  module form imports the runtime as the module `snakehead`, and the header would declare its
  entities again outside it. With clang 19 and 20 the runtime module's entities are attached to the
  global module (`runtime/modules/snakehead.cppm`: a linkage specification in its purview), so
  the header's declarations are the same entities, which the compiler merges, and such a program
  builds in the module form. With clang 18 (which fails to merge a class with inline virtual
  members), clang 21 and later (which with libstdc++ 15 fails to merge the standard headers'
  functions) and MSVC (not measured), `snakehead build --config build.cxx-modules=true` builds it in the header form,
  with a note, as it does for `--cc gcc`; `snakehead emit cpp --config build.cxx-modules=true` reports it
  (`tests/corpus_test.py`, RUNTIME_HEADER_HOSTS). A program whose host has `main` (`runner` or `main` in `[host]`) is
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
  calls `snakehead::begin_sharing()` first, on the thread that ran it until then; both take `shares = true` in `[host]`, below), and calls a function it kept later inside a host entry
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
  functions={"ns::Controls::button": function(args="keys", allocates=True)}      # the stub file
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
    (`Check_operators.reflected_binop`), and as mypy chooses. So a class of the script's with an `__rmul__(self, v: Vec)` is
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
  all three with `attributes=True` in the stub file: the public fields of those types, the
  constructor with the most parameters (noexcept, with a method `init` of the same parameters)
  as `__init__`, the API namespace's variables holding a pointer to one of its classes, and
  parameters' default values (numbers, bools, `nullptr` as None, which makes the type `T |
  None`, and a plain string literal for a `std::string_view`, as a str), of methods as of
  functions. Without it the stub is as before.
- **Host classes' properties and nullable results** (G4, for the Python API's
  `node.children`, `node.parent`, `node.find(name)`, and with setters `node.x`, `node.scale`,
  `node.z_index`). A method named in the stub file with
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
  a hidden local first when obj is not a name: `Check_assign.assign_field`); for `obj.x op= v`, obj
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
  made (`Lexpr_calls.host_make`; `Tag` in tests/hosts/attrs), unless the stub claims `@noraise` on
  `__init__`: `functions={"ns::Vec::Vec": function(noraise=True)}` (or of `ns::Vec::init`), or
  `[[clang::annotate("snakehead::noraise")]]` before either. The claim is of both, and saves a test and a root where
  an object is made; a claimed one that reports an error is the fatal error (`tests/expect/noraise_init`). What else the
  stub file says of a constructor is said of `ns::Vec::init`. An `int` argument past 64 bits is an `OverflowError` of the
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
  definitions into the file the stub file names with `trace_output=`, checked in beside the
  stub and compared by `stubgen --check` like it; the build compiles it after the host's
  module interfaces, as a module implementation unit (`module tree;`) or, for a header, as a
  source that includes it. A script class deriving from a host class traces the host part
  through `snakehead::trace_base` (a no-op when the host class has no `trace_fields`). Stubgen
  leaves out a class with any other script-heap field (a `snakehead::list`, `dict`, `set`, `str`,
  `fn` or `Handle`, a raw pointer to a heap class, a `member` of a class of another API), one
  that defines `trace_fields` itself, and one with traced fields that does not declare it;
  the reason is in the stub's closing comment (`tree::Cache`, `tree::Loose`, `tasks::Holder`).
  With `descriptors=True` in the stub file, **stubgen also defines each class's `gc_type` and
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
  `clang++ -Xclang -ast-dump=json`, as a stub file `NAME.stubgen.py` directs (one Python module per file;
  several may share a directory). clang is needed for this alone: a program built with MSVC or GCC has its stubs from
  `--cc clang` too, and Xcode's clang will do. A module interface is read as plain C++, with `SNAKEHEAD_NO_MODULES`
  defined and the runtime's header in place of `import snakehead;`, so that no clang has to build C++ modules;
  only one that imports another module of yours is read as a module, with what `clang_args=` says of where that one is
  (`-fmodule-file=...`). That takes the runtime's own module, which clang 20 does not build with MSVC's headers and
  Xcode's clang cannot read, so stubgen is not expected to read such an interface on Windows or macOS (not tried):

  ```python
  # host.stubgen.py
  from snakehead.stubs import function, stubgen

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
- **The project file `snakehead.toml`**, found upward from the source, says how a program is
  built:

  ```toml
  # or entry = "game::main" in [host]

  [host]
  main = "reentry_run.cpp"
  sources = ["host.cppm"]
  stubs = ["host.stubgen.py"]
  # the host's notices, appended to the program's
  notices = ["THIRD-PARTY-NOTICES.txt"]

  [ffi]
  # snakehead.ffi's cffi build files (below)
  build-files = ["tiny_build.py"]

  [ffi.libraries]
  # the library their libraries=["tiny"] names
  tiny = { windows = "tiny.dll", linux = "libtiny.so" }
  ```

  `[build]` also takes the C++ options of a host that is more than a few sources (all lists
  of strings; paths are relative to the project file):

  ```toml
  # linked after the objects (MSVC, clang, gcc, em++)

  [host]
  main = "core_run.cpp"
  include-dirs = ["../../.."]
  defines = ["HOST_USES_GC", "LEVEL=2"]
  libraries = ["../../build/host_core.a"]
  ```

  `c-libs = "system"` in `[build]` is another matter: where the C libraries of standard modules (`zlib`, `sqlite3`) come from
  ([build.md](build.md#build-profiles)).

  `threads = true` in `[host]` (`-X host-threads`) says that threads of the host's run the program's code, so
  the compiler proves nothing of an object another thread may change (an index into a list in a field
  or a parameter keeps its bounds check; docs/design/relations.md, section 3). It is for
  the proofs only and does not make the runtime safe for threads: that takes one thread at a time
  (SPEC.md 9.3 rule 1) in a program that does not import `threading`.

  `shares = true` in `[host]` (`-X host-shares`) says that the host shares objects of a program with threads with
  threads of its own: it calls `snakehead::Handle::share()` or `snakehead::begin_sharing()` (SPEC.md 9.3 rule 1). Without it the
  compiler keeps the objects that the program itself gives to no thread out of what sharing costs, and refuses
  the two: `share()` of such an object does not compile, and `begin_sharing()` is a fatal error, each with a text that names
  this option. `threads = true` includes it. A program that starts threads itself needs neither: the compiler sees what it gives them.
  tests/hosts/shares is an example.
  A library of the host's that includes the runtime's headers is compiled with the same macros as the program (`snakehead
  build` gives them to each source that it compiles itself): one compiled for another `--threads`, for a program without `threading`, or for
  another `host_shares` does not link, and the name that the linker misses says which (`snakehead_option_threads_racy`,
  `snakehead_build_with_host_shares`).

  `enters = true` in `[host]` (`-X host-enters`) says that the host uses the objects of a program with threads only inside its entries
  (`guarded_call`, `enter`) and by Handles, on its main thread too: no call of the program's functions, and no look into a list or an object, between
  two entries. Lists that threads share then cost about as much as others, as long as their length stays (docs/design/threads-gc.md, section 17): a frame of
  `bench/host_frames`' `tiles` takes less than half the time. Without it nothing changes, and the main thread may use the objects outside its entries as before. Two things to know:

  - Another thread that changes the length of such a list waits until this one comes to a safe point or leaves its entry. So an entry is no place to wait for
    that thread, nor for the screen.
  - A host that breaks its word is stopped with a fatal error that names the option where the runtime notices, which is not at every use. tests/hosts/enters is an example.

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

  `modules = true` in `[exports]`, or a list of modules, writes a record of the program's public functions and classes, which
  a host finds by name ("A host that finds its script classes by name").

  `opt = false` in `[build]` turns off the compiler's rewrites of the checked program, `opt = ["fuse"]` in `[build]` all
  but those named ([usage.md](usage.md)).

  `runner = "ns::run_program"` in `[host]` makes a host own main (SPEC.md 9.3 rule 2): the generated
  main returns `ns::run_program(entry, argc, argv, program)` instead of `snakehead::run_main(entry,
  argc, argv)`; the function comes from a host module the first module imports. `program` is
  `nullptr`, or with `source-path = true` (a development build) the first module's source file
  (absolute, forward slashes), where the host finds the program's files as CPython finds them next
  to the script: a build without it keeps no path of the build machine in the executable. The
  host runs the entry (with `snakehead::run_main`), then its own loop at script depth 0, where the
  collector may run (tests/hosts/attrs is a small runner; `runner` with `main`, and
  `source-path` without `runner`, are rejected).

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

  **`snakehead stubgen` with explicit files reads no project**: `snakehead stubgen
  host.stubgen.py` takes the files' own `stubgen(...)` calls and none of a `snakehead.toml`'s
  `include_dirs`, so a header the C++ includes by a path relative to a directory such as the
  checkout's root is not found. Such a host is generated with `snakehead stubgen --manifest-path FILE`,
  or with no file named, from the `snakehead.toml` found upward (its `stubs` in `[host]` and
  `include-dirs` in `[host]`).

  Linking a host's C++ library is the use this was made for: build it as a static library (with
  MSVC or clang on Windows with the static C runtime, `-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded`
  in CMake, which Snakehead's toolchains link), and write `include-dirs` its headers' root,
  its `defines` and `libraries` that file. `snakehead_gc` is not listed: the collector is
  in Snakehead's runtime. A library that uses the collector is a release build, without `SNAKEHEAD_GC_DEBUG` (Snakehead's dev builds, and `debug-checks = true`, define it with
  `SNAKEHEAD_DEBUG`) and, with MSVC, without `/D_HAS_EXCEPTIONS=0`; neither changes what the
  headers declare.

## Calling C

A program that calls a C library uses `snakehead.ffi`: [Calling C](ffi.md).
