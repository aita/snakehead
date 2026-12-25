# Ordinary classes held by value

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-25). For 0.4 (SPEC.md section 10, item 2).

A frozen dataclass whose fields are all values (ints, floats, bools, plain Enum members, fixed widths, other such classes) is a C++
struct held by value. The same class written with an `__init__` is an object on the heap, though nothing may tell the two apart.
`tests/corpus/aobench.py` at 32 2, instructions with clang 18, `--release`:

| `Vec`, `Ray`, `Sphere`, `Plane` | instructions | time at 128 2 |
|---|---|---|
| frozen dataclasses | 86.7M | 0.16 s |
| ordinary, with hints | 171.7M | 0.36 s |
| ordinary, without | 174.6M | 0.41 s |

The compiler shall see that nothing tells them apart, and hold such a class by value.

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
| of a module of the program itself, in a program that the compiler sees whole: a main program, no host API, no `register`, not `@export`ed, no dynamic module, no threads, not the REPL, not an image for the VM | a host, `Any` or an unseen module may store a field, compare by identity or derive a class. `stdlib/`'s objects are in a cache that programs share |
| no base, no subclass, no decorator, no keyword, no type parameters | virtual calls, and an object that is more than its static type says |
| nothing in its body but methods, a docstring and bare annotations | class attributes are objects of the class's own |
| none of `__new__`, `__del__`, `__setattr__`, `__delattr__`, `__getattr__`, `__getattribute__`, `__init_subclass__`, `__slots__`, `__dict__`, `__weakref__`, `__post_init__`, `__match_args__` | each sees the object, or its end |
| an `__init__` of `self.x = x` alone, one for each parameter, with constant defaults | then no `self` escapes, nothing raises half way, and no field is unset. This is the shape a generated `__init__` has |
| no other store to a field of `self` in the class | cheap to see before the walk |
| fields that are values by today's rule | so no recursion, no `Optional`, `str` or list: those are heap objects as frozen dataclasses too |

An `__init__` that computes (`self.r2 = r * r`) or renames (`self._x = x`) is a second step: of 652 ordinary classes without stores
outside `__init__` in the repository's programs 389 only copy, 8 rename and 255 compute. It needs a function that makes the struct.

## What may be done with an object

Allowed: made by its class; held by a local, a parameter, a result, a module variable, a field, an element of a `list` or an item of a
tuple; a field read; a method of the class called (its operators and its own `==` among them); tested for None; `list` display, `append`,
`xs[i]`, `xs[i] = v`, `len(xs)`, `for v in xs`.

Everything else drops the class. What that covers, by name:

- **Stores**: `v.x = 1`, `v.x += 1`, `del v.x`, a field as the target of a `for`, a `with` or an unpacking, `setattr()`, `v.__dict__`, `vars()`.
- **Identity**: `is`, `id()`, `==`, `!=` and `hash()` of a class that defines none, weak references. Also `in`, `index()`, `count()`, `remove()`,
  `==` of two containers and dict keys and set members, **even where the class defines `__eq__`**: CPython asks for identity first, so an
  object is found in a list although its `__eq__` answers False.
- **The address**: `print()`, `str()`, `repr()` and an f-string of a class without a `__repr__`, or of a container of its objects.
- **Losing its type**: into an `Any`, an `object`, a Protocol, a type parameter; `type()`, `getattr()`, the class itself as a value;
  `copy`, `dataclasses`.
- **Unpickling** does not exist yet; `pickle`'s table of classes will have to drop the class.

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

## What does not depend on it

- **Which programs are accepted.** The first check decides. For `@noalloc` making such an object counts as an allocation, although it is none:
  a store added in one module must not make a claim in another fail.
- **Output**, tracebacks included. `__init__` cannot raise, so no traceback has a line for it. The depth at which `RecursionError` comes may differ, as it may
  by inlining (docs/differences.md has it).
- **The VM**, which keeps objects: the walk is not run for an image. `snakehead hir` writes what the first check found.
- **The port** (`compiler/python`) reads the HIR and the C++ tree; it needs nothing.

Memory does: a list of a million references to one object is a million copies.

## How a user sees it

`snakehead check --values app.py` prints a line for each class of the shape, and why the others are objects:

```
app.py:12: Vec is held by value (24 bytes)
app.py:40: Body is an object: a field is assigned outside __init__ (app.py:77)
app.py:60: Key is an object: it is compared by identity, by `in` (app.py:91)
```

`snakehead build --explain` prints the same lines. A class that must stay a value is written `@dataclass(frozen=True)`: then a store
is an error and not a loss of speed. The documentation says so where it tells of speed.

## Cost

A program with a class left after step 2 is checked twice, others are not; to be measured on `compiler/python/print_cpp.py`, with 1.05 times today's
front end as the bound for programs without such classes. An edit in one module can change how a class of another is held, and so recompile its
users, as any change of a class's layout does. In the dev profile the classes are held as in release: what is tested is what ships.

## Tests

- `tests/cases/value_classes.py`: each allowed use; aobench's four classes as ordinary ones.
- `tests/cases/value_classes_kept.py`: one class for each row of the lists above, where a value would print something else than CPython.
- `tests/checks/`: the report, with every reason.
- The corpus with `SNAKEHEAD_VALUE_CLASSES=check`, and with `--stress`.
