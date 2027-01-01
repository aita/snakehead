# Ordinary classes held by value

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-25), but for an `__init__` that computes; a base of methods alone and generic code since 2026-12-31. For 0.4 (SPEC.md section 10, item 2).
The compiler's part is `compiler/ocaml/src/semantic/value_classes.ml`.

A frozen dataclass whose fields are all values (ints, floats, bools, plain Enum members, fixed widths, other such classes) is a C++
struct held by value. The same class written with an `__init__` is an object on the heap, though nothing may tell the two apart.
`tests/corpus/aobench.py` at 32 2, instructions with clang 18, `--release`:

| `Vec`, `Ray`, `Sphere`, `Plane` | instructions | time at 128 2 |
|---|---|---|
| frozen dataclasses | 86.7M | 0.16 s |
| ordinary, with hints | 171.7M | 0.36 s |
| ordinary, without | 174.6M | 0.41 s |

The compiler sees that nothing tells them apart, and holds such a class by value: all three rows then take 86.7M.

## How it is decided

Three steps, on the whole program:

1. **The program is checked as now**, each such class an object. Its errors, warnings and verdicts are therefore today's.
2. **A walk over the checked program** (typed HIR) takes every class of the right shape and drops those whose objects are used in a
   way that is not on a list of allowed ones (below).
3. If any are left, their classes are written as `@dataclass(frozen=True, eq=False, repr=False, match_args=False)` in the tree, and
   the program is checked a second time. Everything after that, the C++ included, is what a frozen dataclass has today.

**Why a list of what is allowed.** A list of what disqualifies would have to be complete, and a gap in it is a silent difference.
With a list of what is allowed a gap costs speed.

**A second net.** The checker refuses `is`, `==`, `hash()` and more of a value without an `__eq__`. If the second check fails for
any reason, the program is taken as the first check left it, and the report says so. `SNAKEHEAD_VALUE_CLASSES=check`, which the
tests set, makes that an error of the compiler.

Rejected: disqualifying at each place of the checker that asks for identity (some 60 places, and a new one is forgotten); and trying
values first and repairing after errors (an error would have to say which class is to blame, and a program with a real error would
be checked again and again).

## The class

| Asked of the class | Because |
|---|---|
| of a module of the program itself, in a program that the compiler sees whole: a main program, no host API, no `register`, not `@export`ed, no dynamic module, not the REPL, not an image for the VM | a host, `Any` or an unseen module may store a field, compare by identity or derive a class. `stdlib/`'s objects are in a cache that programs share |
| no base but one of methods alone (below), no subclass, no decorator, no keyword, no type parameters | virtual calls, and an object that is more than its static type says |
| nothing in its body but methods, a docstring and bare annotations | class attributes are objects of the class's own |
| none of `__new__`, `__del__`, `__setattr__`, `__delattr__`, `__getattr__`, `__getattribute__`, `__init_subclass__`, `__slots__`, `__dict__`, `__weakref__`, `__post_init__`, `__match_args__` | each sees the object, or its end |
| an `__init__` of `self.x = x` or `self._x = x` alone, one for each parameter, with constant defaults; where a field has another name than its parameter, no call gives a parameter by name | then no `self` escapes, nothing raises half way, and no field is unset. This is the shape a generated `__init__` has |
| no other store to a field of `self` in the class | cheap to see before the walk |
| fields that are values by today's rule | so no recursion, no `Optional`, `str` or list: those are heap objects as frozen dataclasses too |

An `__init__` that computes (`self.r2 = r * r`) is a second step: of 652 ordinary classes without stores
outside `__init__` in the repository's programs 389 only copy, 8 rename and 255 compute. It needs a function that makes the struct.

## What may be done with an object

Allowed: made by its class; held by a local, a parameter, a result, a module variable, a field, an element of a `list`, an item of a
tuple or a value of a dict; a field read; a method of the class called (its operators and its own `==` among them); tested for None,
and read again after that test; lists and dicts of them built, indexed, stored into, sliced, copied, grown, shrunk, reversed, joined
and iterated (`enumerate`, `zip`, `reversed`, `map`, `filter`); `sort`, `sorted`, `min` and `max` with a `key=`; shown, where the class has a `__repr__`.

Everything else drops the class. What that covers, by name:

- **Stores**: `v.x = 1`, `v.x += 1`, `del v.x`, a field as the target of a `for`, a `with` or an unpacking, `setattr()`, `v.__dict__`, `vars()`.
- **Identity**: `is`, `id()`, `==`, `!=` and `hash()` of a class that defines none, weak references. Also `in`, `index()`, `count()`, `remove()`,
  `==` of two containers and dict keys and set members, **even where the class defines `__eq__`**: CPython asks for identity first, so an
  object is found in a list although its `__eq__` answers False.
- **In what holds it**: a dataclass's or a NamedTuple's `==`, `hash()` and text ask those of its fields, so what would drop the class
  drops it where such a one with it in a field is compared, looked for, a key or shown.
- **The address**: `print()`, `str()`, `repr()` and an f-string of a class without a `__repr__`, or of a container of its objects.
- **Losing its type**: into an `Any`, an `object`, a Protocol; `type()`, `getattr()`, the class itself as a value;
  `copy`, `dataclasses`.
- **Unpickling** does not exist yet; `pickle`'s table of classes will have to drop the class.

**A frozen dataclass that holds one.** `@dataclass(frozen=True) class B: v: V` is an object while `V` is one, and would be a value with
it, its own `is`, `in` and keys with it. So each such class goes through the walk and the limit of size as `V` does, and is in the
report; where it must stay an object, `V` does.

**An `__eq__` that may say that an object is not equal to itself.** CPython's containers ask whether two items are the same object
before they ask `==`, so `n` in `[n]` is True whatever `n`'s `__eq__` answers. A value has no identity to ask for: a class is held by value, a
frozen dataclass and a NamedTuple too, only if its own `__eq__` is sure of an object and itself (`compiler/ocaml/src/semantic/own_eq.ml`): `isinstance()`
of the class and `==` of the same fields of both that are no floats, in a tuple too, or of the same sum of int fields. With any other
`__eq__` it is an object. (Comparing the fields' bits first was tried: it finds `K(1) in [K(1)]`, two objects of which CPython says no.)

A property that is stored to, and an `__eq__` or `__ne__` whose other operand stays an `object` (it would be boxed), drop the class as well.

## Given to generic code

`Vector[Point]`, `Box(p)`, `least(p, q)`. The body of generic code is walked as any other, and what it does with a value of a type parameter counts for
that parameter: `x in xs` of a `list[T]` spoils `T`, and with it each class given for it, also through another generic class or function that passes it on.
A parameter with a bound takes the class the bound names, or a class with that base (next). For a Protocol, constraints or another bound the class stays an object.
A class that is given for a type parameter counts as held by a field and by a container.

## A base of methods alone

`class Point(Ordered)`, where `Ordered` has methods and nothing else, and `Point` overrides each of them. Nothing of a `Point` is its base's then, and it is
held by value as if it had none, if no variable, field, parameter or result of the program is an `Ordered`, and no expression names `Ordered`
(`isinstance(x, Ordered)`). Two places name the base where a `Point` comes all the same, and are written for it before the second check:

- **A parameter of an overriding method** (`def compare_to(self, other: Ordered)`) is a `Point`, and `isinstance(other, Point)` of it is true.
- **Generic code whose type parameter has the bound** (`class Tree[K: Ordered, V]`, `def least[K: Ordered](...)`) gets a copy for the class, in which `K` is
  `Point`: `Tree$9001[V]`. The calls and the annotations that give `Point` for `K` name the copy, in the copies too. The rest use the generic code as it is.
  A traceback and a message show the name without the number. There is no copy of a class that has a base, a subclass or a decorator, whose text or type the program asks for, or of another
  module than `Point`'s, and of no generic method; at most 100 in a program.

Both change types alone, and the second check says whether they are right: a `Point` where another class's method asks for an `Ordered` is an error there, and
the program is checked once more with the other classes as values, without those that have a base.

are-we-fast-yet's CD with hints, whose tree of aircraft and voxels is such code, in instructions of one iteration: 37.1M to 23.9M.

## Objects taken apart

An object of any fields, lists and other objects among them, need not be made at all where it is only read (`split_objects.ml`; built 2026-12-31). Two places:

- **A result.** Every `return` of a function makes an object of one class, `return Result(True, node)`, and each call of it in the program is
  `x = f(...)` with a local `x` that is only read by its fields, or drops the result. The function gives a tuple of the fields, and `x` is a local for each.
- **A local.** `x = C(...)` with such an `x` is a local for each field.

The class has an `__init__` that only copies its parameters, or is a plain `@dataclass`; it has no base, no subclass and none of the methods in the table
above, and is defined in the function's module. For a local it is not generic. `x` is bound once in its function, before its reads and in their block or one around it; no nested function or
lambda names it, and no field of it is stored. The function has no decorator, is no generator, overrides nothing and is not overridden, and is never used as a value. Anything else leaves the object as it is.

**`==` of two of them.** A `@dataclass` with its own `==`, whose fields are `int`, `str`, `bool`, `bytes` or `float`: `a == b` of two such locals is `a.x == b.x and a.y == b.y`.
Where one is made in the comparison, `Item(i) == Item(3)`, it is `(i, "x") == (3, "x")`, which computes all the arguments first, as CPython does. That form is not for a class with a
`float`: a tuple finds a NaN equal to itself by its identity, and the class does not. The library benchmark "dataclass new+eq" takes 2.0 ns a turn, and took 7.0.

This too is written into the tree for the second check, and left out first where that check fails. `SNAKEHEAD_SPLIT_OBJECTS=off` turns it off, `=show` prints what is taken apart.

CD with hints makes a `_InsertResult` for each insertion. With integers and collections as on `claude/05-typed-speed` and `claude/05-gc-speed`, the mean of ten iterations:
18.6M instructions with values alone, 16.7M with this too, 1.6 times the C++ program's 10.3M. Its time was 1.05 to 1.5 times C++'s on a shared machine.

## Size

Same programs, ordinary class against frozen dataclass, `float` fields of 8 bytes; milliseconds, the best of 5 runs:

| fields | 3 | 4 | 5 | 6 | 8 | 12 |
|---|---|---|---|---|---|---|
| exchanged between two places of a list | 72, 71 | 73, 71 | 72, 111 | 74, 126 | 75, 163 | 72, 247 |
| stored in another object's field, read back | 155, 152 | 160, 159 | 148, 174 | 149, 173 | 148, 182 | 146, 203 |
| given back by a function that picks one of two | 351, 555 | 352, 641 | 371, 850 | 358, 827 | 346, 1000 | 370, 1315 |

Made in a loop (`acc = acc.add(step)`) the object takes 24 to 71 ms and the value 3 to 4, at any size up to 24 fields; passed down
a recursion they are within 15% of each other.

So: **up to 32 bytes** a class is a value. **From 33 to 64 bytes** only if its objects are nowhere but in locals and parameters: no container,
field, module variable or result has its type (`Ray` and `Plane`, 48 bytes, are such). **Above**, never. The loss that is accepted: a function that
only gives back objects it was given takes 1.6 to 1.8 times as long.

**In a program with threads** a value of several words in a place that threads share takes more care than a reference (threads-gc.md section 16). There a class past 8 bytes is a value if its objects are
in locals and parameters alone, or if it has 16 bytes and they are in fields and results besides; not where a container, a module variable or a closure's cell holds them.

**On whole programs**, each program of the corpus and of `bench/` that has such a class, 60 of them, built with `--release` with and
without this, instructions with cachegrind (starting takes 2.05M of each): none takes more than 300 instructions more. The largest gains are
`bench/vm_jit/typed.py` 10.8% (339.7M to 303.0M), `dataclass_key_object_field` 9.1% and `for_place_bound_again` 7.3%. So no rule was
added for functions that only give objects back.

## What does not depend on it

- **Which programs are accepted.** The first check decides. For `@noalloc` making such an object counts as an allocation, although it is none:
  a store added in one module must not make a claim in another fail.
- **Errors**. `v.x` of a `C | None` that is None again since its test was a TypeError where C is held by value; it is CPython's
  AttributeError now, for a frozen dataclass too.
- **Output**, tracebacks included. `__init__` cannot raise, so no traceback has a line for it. The depth at which `RecursionError` comes may differ, as it may
  by inlining (docs/differences.md has it).
- **The VM**, which keeps objects: the walk is not run for an image. Only `build` and `run` hold a class so; `check`, `hir` and `cpp`,
  which do not know whether a host will use the program, show and write what the first check found (`emit cpp -X value-classes`: what `build` compiles).
- **The port** (`compiler/python`) reads the HIR, in which the classes are objects, and the C++ tree, in which they are values:
  `selfhost_test.py` compares the trees of `snakehead emit cpp --values`, which writes what `build` compiles.

Memory does: a list of a million references to one object is a million copies.

## How a user sees it

`snakehead check --report=values app.py` prints a line for each class of the shape, and why the others are objects:

```
app.py:12: Vec is held by value (24 bytes)
app.py:40: Body is an object: a field is assigned outside __init__ (app.py:77)
app.py:60: Key is an object: a built-in that may show its identity takes it (app.py:91)
```

`snakehead build --explain` prints the same lines. Where the compiler does not look, a line says why (`import copy` alone brings in dynamic code):
`no ordinary class is held by value: the program has dynamic code (copy)`. A class that must stay a value is written `@dataclass(frozen=True)`: then a store
is an error and not a loss of speed ([classes.md](../classes.md) says so).

## Cost

A program with a class left after step 2 is checked twice: aobench's front end takes 0.12 s for 0.08. Others are not: the walk over
`compiler/python/print_cpp.py`, which keeps none, is not to be seen in 0.66 s. An edit in one module can change how a class of another is held, and so recompile its
users, as any change of a class's layout does. In the dev profile the classes are held as in release: what is tested is what ships.

## Tests

- `tests/cases/value_classes.py`: the allowed uses, and what an expression read before a call in it changed the list, field or variable.
- `tests/cases/value_classes_kept.py`: a class for each use that needs an object. Each was forced to be a value, with a compiler changed
  for that: the stores, `is`, `in` and keys of a class without an `__eq__`, a Protocol, `isinstance()` of an `Any` and a subclass are then refused
  by the checker, so a gap in the walk there ends in the first check's program. The silent ones were the containers of a class with an
  `__eq__` of its own (`in`, `index()`, `count()`, `remove()`, a key, a member, `==` of two lists or tuples): each printed another line or
  raised. No class with such an `__eq__` is a value now (below), so none is left. `tests/formal_test.py` does this at each run
  (`snakehead-formal interp --hold CLASS`). `Typed` (`type(v)`), `Holds` and `Text` show nothing: the first is kept without need, the others have a field that is no value.
- `tests/cases/value_classes_held.py`: what holds one.
- `tests/formal_test.py --corpus`: the verified checks and the interpreter on each program with its classes held by value
  (`snakehead-formal check --values`, `interp --values`).
- `tests/checks/values`: the report of the three. Their golden files are written with `-X value-classes`.
- `corpus_test.py` and `expect_test.py` build with `SNAKEHEAD_VALUE_CLASSES=check`: 85 classes of the test programs are values.
