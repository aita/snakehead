# Compile-time decorators and hints

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (checked 2026-12-25). For Snakehead 0.4; nothing is built.

What is said of mypy was tried with mypy `--strict`. Today's compiler refuses a metaclass and `__init_subclass__`,
and calls an unmarked class decorator after the class statement (decorators.md, section 4).

**Goal.** Library code that works on classes when the program is compiled: it reads a class's
fields, writes methods for it with the loops over the fields unrolled, applies hints, and reports
its own compile errors. Under CPython the same function runs when the class is created and gives
the same result (SPEC.md 3.1). `Record`'s methods ([records.md](records.md)) are to be such code,
and a program can write its own. Beside it, hints that combine under one name.

## 1. The rules

- **C1. Explicit, and a promise.** A function the program marks is run by the compiler for each
  class it applies to. What it does is done when compiling or is a compile error; nothing of it is
  left for the program's start. Unmarked decorators stay what they are (decorators.md).
- **C1a. Two entries.** `@comptime.decorator`: a finished class gets methods.
  `@comptime.base(build)`: `build` runs **before** each subclass is made and decides its fields.
  Under CPython that needs a metaclass: the support package has the one, a program writes none.
- **C2. One function, two readings.** The decorator's own statements are the **plan**: the
  compiler runs them. The functions it defines inside are **templates**: the compiler specialises
  each with the plan's values. CPython runs the plan at class creation and the templates as
  closures. No second language, no quoting, no syntax trees.
- **C3. It implements, it does not invent.** A decorator gives a class methods that are already
  declared: by a base class, by `object` (`__eq__`, `__repr__`, `__hash__`, the comparisons), or
  by `dataclass_transform` (`__init__`). It adds no field, removes nothing, and returns the class.
- **C4. The plan is pure**: no printing, no files, no module variable written, no clock.
- **C5. Names mean what they mean where the decorator is written.** A generated method is a
  function of the decorator's module, compiled once for each class.
- **C6. Errors are the decorator's own**, reported at the class or the field of the program.
- **C7. A hint never changes a result; a claim is checked.** ([profiles.md](profiles.md), section 4, proposes that a library can add both.)

## 2. What a program writes

```python
from snakehead import comptime, pragma

class Jsonable:                                   # what the decorator promises, typed for mypy
    def to_json(self) -> str: raise NotImplementedError

@comptime.decorator
def jsonable[T: Jsonable](cls: type[T]) -> type[T]:
    fs = comptime.fields(cls)                     # the plan starts here
    for f in fs:
        if f.type not in (int, float, str, bool):
            comptime.error(f"@jsonable: {f.name} is a {f.type_name}", at=f)

    def to_json(self: T) -> str:                  # a template
        parts: list[str] = []
        for f in fs:                              # unrolled: one append for each field
            v = getattr(self, f.name)             # self.x, of x's own type
            if f.type is str:                     # decided when compiling
                parts.append(f'"{f.name}": {quote(v)}')
            else:
                parts.append(f'"{f.name}": {v}')
        return "{" + ", ".join(parts) + "}"

    comptime.method(cls, to_json, pragma.noraise)
    return cls
```

Tried: with `@jsonable class Point(Jsonable)` of `x: int` and `label: str` this passes mypy
`--strict` and runs under CPython 3.14; a `list[int]` field raises the error at the class
statement. The compiler compiles a `to_json(self: Point)` of two `append`s, in `jsonable`'s module.

**The interface** (`snakehead.comptime`, plain Python in the support package):

| | When compiling | Under CPython |
|---|---|---|
| `fields(cls)` | the fields in order: `name`, `type`, `type_name`, `has_default`, `default`, the `Annotated` extras (read with `reflect.tag`), the line | from the annotations, the same list |
| `method(cls, fn, *pragmas)` | `fn`, specialised, is `cls`'s method of `fn`'s name | `setattr` |
| `constructor(cls, fs)` | the dataclass constructor over `fs` | builds `__init__` from a signature |
| `defines(cls, name)` | whether the class's own body has the method | looks in the class's `__dict__` |
| `apply(cls, *pragmas)` | hints and claims on the class | nothing |
| `error(text, at=...)` | a compile error at the class, or at a field or method of it | `raise comptime.Error(text)`, a `TypeError`, at class creation |

A decorator's own keyword arguments (`@jsonable(indent=2)`) are constants of its plan.

**Before the class is made.** A decorator comes too late for what a class's attributes *are*.
Measured under CPython 3.14, in `__init_subclass__` or a decorator: `__slots__` set there does
nothing, a default written in the class body already sits where the field's descriptor must go,
and storage cannot be chosen. A metaclass's `__new__` can do all three from the namespace (the
annotations through `annotationlib.get_annotate_from_class_namespace`, the defaults popped). So:

```python
def build(c: comptime.Class) -> None:            # an ordinary function: plan and templates
    for f in c.fields:                           # name, type, default, extras, line
        if f.type not in (int, float):
            c.error(f"{c.name}.{f.name}: only numbers", at=f)
    ...
    c.method(total)                              # as comptime.method; C3 holds

@dataclass_transform()
@comptime.base(build)
class Numbers:
    def __init_subclass__(cls, *, strict: bool = False) -> None: ...   # the keywords, for mypy
    def total(self) -> float: raise NotImplementedError
```

`comptime.Class` has `name`, `fields`, `options` (the class keywords), `field(f, get=, set=)` to
give a field the base's own accessors, `method`, `constructor`, `apply` and `error`. Tried with
`class V(Numbers, strict=True)` of `x: int` and `y: float = 2.5`: mypy `--strict` passes,
`V(1).total()` is 3.5, `V.y` is a slot. `__init_subclass__` stays only as the typed signature of
the keywords, with an empty body; it is not an entry.

- **No attribute but the fields.** `comptime.base` gives the base class and every class built
  from it `__slots__`, so `v.zz = 1` is an `AttributeError` under CPython and a compile error.
  It is not an option: a base whose classes took any attribute would not have a known shape.
- **A class derived from a built class is refused in 0.4** (`class W(V)`). The metaclass sees
  only `W`'s own namespace (tried: `W` got no fields and its total was 0.0), and what a second
  `build` means is open: the fields again, the base's first, an offset for storage, which
  constructor. Lifting it needs `Class.inherited` and a rule for each of those.
- **Other bases.** The metaclass derives from `Protocol`'s (itself `ABCMeta`'s), so a built
  class may also name Protocols, `ABC` (abstract methods enforced) and `Generic[T]`: all tried.
  `Enum` has a metaclass of its own (`metaclass conflict`), and `@dataclass` over a built class
  replaces its constructor and misses the defaults (tried: a broken object): both refused.

**Hints** (`snakehead.pragma`): parts joined with `&` under a name the program chooses, as in
`fast: Final = pragma.inline & pragma.noalloc & pragma.noraise`, then `@fast` on a `def`.
The parts: `inline`, `noinline`, `cold` (hints); `noalloc`, `noraise` (the claims of SPEC.md 4.5,
whose present names stay); proposed, `section("name")` for small machines. A joined name is a
constant of its module, importable, a decorator of a function, a method or a class and an argument
of `method` and `apply`; `inline & noinline` is a compile error. Each part returns what it
decorates (tried: mypy keeps the type through `@fast`), so a hint changes no result. What
changes a result is not a hint: a record's `pack=` is a class keyword.

## 3. Expand what is written, or have an explicit API?

| | Worked out by the compiler | Marked (`@comptime.decorator`) |
|---|---|---|
| When it cannot be done | falls back to running at start, silently slower or, with reflection, larger | a compile error that names the statement |
| What it may change | nothing a program can see: speed only | what the class is to the checker: the types of generated code |
| How its body is checked | once, as any function | each template after it is specialised, as a C++ template |
| What a change of its body rebuilds | its own module | every class it decorates: a visible, short list |

**Explicit, as a promise**: C++'s `consteval` beside `constexpr`. The automatic part is an
optimisation and must stay invisible: transparent function wrappers and the standard library's own
decorators, as today. The marked part is a language feature: `getattr(self, f.name)` has a type
only because the loop is unrolled, and a decorator that could quietly fall back to run time would
have none. A registering decorator (`REGISTRY.append(cls)`) is unmarked and runs at the program's
start, as CPython runs it. What follows:

- **The mark is on the definition, never at the use**: `@jsonable` reads as any decorator.
- **One engine serves both**, and the automatic part gains at once: the expansion of a
  transparent wrapper is "a plan that returns one template", and C5's rule is what decorators.md
  still lacks for a `ParamSpec` decorator of another module (its "left", 1).
- **`__init_subclass__` is not an entry**: it runs after the class exists (section 2). One that
  only registers can be supported unmarked, as a call after the class statement.
- **Metaclasses of the program stay refused in typed code** (SPEC.md 3.4): one may replace the
  namespace, what calling the class does and how attributes are found, none of it visible from the
  class statement. The need behind them is `@comptime.base`, which can do only what `Class` offers.
- **No macros over syntax trees**, section 6.

## 4. Decisions, with reasons

**What runs the plan: a partial evaluator in the front end.** Three candidates:

| | For | Against |
|---|---|---|
| CPython | the whole language at once | the compiler must work with no Python installed; another version would give another program; arbitrary code runs in every build |
| The register VM | the whole typed subset | a VM for the build machine in every compiler install, cross builds included; a decorator's module must be compiled and run before its users are even declared, so none could be in the module it is used in; values must come back as trees (decorators.md, section 3, "not chosen"); the self-hosted compiler would carry a VM |
| **An evaluator over the syntax tree** | no dependency; deterministic; a pass like `Syntax.Decorate` and `Syntax.Memo`, portable to `compiler/python/` in the same way | a small language |

The plan's language: assignments of compile-time values (numbers, strs, bools, None, tuples and
lists of them, types, fields, functions), `for` over such a list, `if`, comparisons, f-strings,
calls of other plan functions and of `comptime`'s. Anything else is the error "not computable when
compiling". It can grow by need, and it never needs the checker to have finished.

**Templates.** A name of the plan is a constant in a template. Before the checker sees it, a
`for` over a compile-time list is unrolled; an `if` on a compile-time condition keeps one branch
and the other is not checked (Zig's rule, C++'s `if constexpr`); `getattr`, `setattr` and `hasattr`
with a name now constant are the attribute (static already, SPEC.md 8.1 item 22). The result is
checked as an ordinary method. mypy reads the source once, where `getattr` gives `Any`; the rule
that an `Any` is narrowed before use does not apply inside a template, since none is left after it.

**The closure trap.** CPython binds a loop's variable late: templates defined in a plan's loop
would all see the last field, where unrolling gives each its own. So a template that reads a plan
loop's variable is a compile error; a helper called once per field binds afresh in both worlds.

**Declared methods only (C3).** Tried: a decorator typed `type[T] -> type[T]` that adds `to_json`
leaves mypy saying `"J" has no attribute "to_json"`; with a base class that declares it, the call
passes. Section 8 has the other doors. The cost is the one base class a class has; explicit
Protocol bases (not supported yet: types.md, "Protocols") would lift it.

**The constructor is given, not written.** A `def` cannot have one parameter per field without
`exec` (how `dataclasses` does it). `comptime.constructor` is the one primitive: parameters in
field order, defaults, then the assignments, through a conversion the decorator may name.

**Hygiene (C5).** The specialised template is compiled as a function of the decorator's module
with the class as its first parameter's type: `quote` above is that module's, private or not, and
no name of the user's module can capture it. Locals the unrolling makes are hidden names.

**Errors (C6).** `comptime.error(text, at=f)` is reported at the field's line in the program. A
type error inside a specialised template is reported in the decorator's file at the template's
line, followed by `in @jsonable of Point (app.py:41), field label`. Under CPython the first is a
`TypeError` when the class is created; the second is a compile-time diagnostic (SPEC.md 8.1 item 8).

**Incremental builds.** An expansion's key is a digest of the decorator's text (with the plan
functions and templates it uses), the class's fields with types and extras, and the options. A
using module depends on that text, as on a generic function's body (build-speed.md, S2).

## 5. Can what exists become a client?

| | |
|---|---|
| `Record` (`@comptime.base`): slots, field kinds, `__eq__`, `__repr__`, `copy`, constructor | yes: the first client; layout and views stay the compiler's (a library cannot express them, and under CPython they are ctypes') |
| `functools.total_ordering` | yes, and a good first test: its methods are `object`'s, its plan asks which of the four comparisons the class defines |
| `@dataclass` | not now. Its behaviour is pinned by a large corpus and woven through the checker (value structs, `InitVar`, `KW_ONLY`, inheritance, `replace`). Rewriting it gains a user nothing. Its `__repr__`, `__eq__` and order could move later, to shrink the checker |

## 6. Refused

- **Macros over syntax trees, quoting, generated source text.** A tree has no types, so the
  macro's author checks nothing; under CPython it would need an import hook, and the program
  would no longer be the Python its file shows; mypy sees neither side of it.
- A decorator that returns another class, adds or removes fields, adds undeclared names, or makes
  names from field names (`get_x`). State in a plan, files, the environment: a build is a
  function of its sources. Metaclasses in typed code (section 3).

## 7. Lessons taken

- **Zig comptime**: one language for both stages, `inline for` over fields, untaken branches
  unchecked; errors without context, hence reports that name the class and the field.
- **Rust derive** implements a declared trait and **Swift macros** declare the names they
  introduce (C3). **C# source generators** and **D's string mixins** produce text: errors in
  generated strings, and a second design for incremental builds. Hence no text, and the digest.

## 8. A mypy plugin: optional, later

**Nothing depends on one.** Only mypy has plugins (pyright and the others do not), its plugin
interface changes between releases, and each user must name the plugin in a configuration file.
So C3 and the base form stand: a program is typed with standard typing alone.

A plugin is still easy (tried, 20 lines on mypy 2.5: `get_class_decorator_hook_2` gave a
decorated class a `to_json`, `get_base_class_hook` gave a subclass a method), and it could add
what the standard cannot say:

- constants and floats converted into `f32` and `u8` fields in constructors, element stores and
  class-body defaults (`get_method_signature_hook`, `get_attribute_hook`); `u8(300)` as an error;
- the `@record` spelling with `copy()` and `array()` typed; methods added without a declaring base.

It must ask the compiler and not repeat its rules: `snakehead check --classes-json` would write,
for each class a `build` or a decorator touched, its methods' signatures and its fields' store
types, for the plugin to read. The same could be written as stubs, which every checker reads, at
the price of a step before checking. Editors want a language server, later. Not in 0.4.

## 9. Steps, in order, and what is open

| | Step | Rough size |
|---|---|---|
| 1 | `snakehead.pragma`: the parts, `&`, the checker reading a joined constant | 150 lines of Python, 300 of OCaml |
| 2 | `snakehead.comptime` in the support package, with tests under CPython | 300 lines of Python |
| 3 | The evaluator of plans; `fields`, `error`, `options` | 900 lines of OCaml |
| 4 | Templates: substitution, unrolling, decided branches, constant `getattr`; methods as functions of the decorator's module; the reports; the digest in the build's keys | 1300 lines |
| 5 | `constructor`, `dataclass_transform` read by the checker | 400 lines |
| 6 | `@comptime.base`: `Class`, `build` before the class, class keywords; the metaclass in the support package; the refusals (`Enum`, `@dataclass`) | 300 lines of Python, 500 of OCaml |
| 7 | Clients: `total_ordering`, then `Record`'s methods; as a test, a small library of checked models (records.md, section 9) | 400 lines of Python |
| 8 | The port of 3 and 4 to `compiler/python/`, compared tree for tree with the OCaml | as `decorate.py` was |

Open, for the owner:

1. **Is C3 too strict?** It keeps mypy and editors right with no plugin, at the cost of the one
   base class; explicit Protocol bases would lift that.
2. **Function decorators as plans** (parameters as `fields` are for a class): in 0.4, or later?
3. **The names**: `comptime.decorator` and `comptime.base(build)`, or `methods` and `shape`?
4. **A small plan language** (no dicts, no classes of its own, bounded recursion) as the price of
   no VM; and the narrowing rule of SPEC.md 3.2 lifted inside templates, to be stated there.
5. `section("name")` in `snakehead.pragma` or per board? Is the plugin of section 8 wanted at all?
