# Protocols of special methods as bounds of type parameters

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Built is form (b) of section 6, `snakehead.types.Ordered` for classes with the four
order methods (docs/stdlib.md says what it takes). The Protocols a program writes itself, below, are not built.

A generic function over anything that has `<`, or `+`, or can be a dict key: an `int`, a `str`, or a class of the
program with the method.

```python
class Less(Protocol):
    def __lt__(self, other: Self, /) -> bool: ...

def largest[T: Less](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if best < x:
            best = x
    return best

largest([1, 3]), largest(["a", "b"]), largest([Version(1), Version(3)])
```

## 1. What is refused today

| Program | Text |
|---|---|
| `Less` above, at its `def __lt__` (`__add__`, `__hash__`... alike) | `a Protocol's __lt__ is not supported yet (plain methods are)` |
| `def largest[T: Ordered]` called with a `list[V]`, V with a `__lt__` alone | `T would be V, which does not meet its bound Ordered (int, float, str, ..., and classes with __lt__, __le__, __gt__ and __ge__)` |
| `a + b` of two `T`, `T: Ordered` or without a bound | `operators on a value of a type parameter are not supported (give it a bound: def f[T: int])` |
| `a == b` of two `T` without a bound | `comparing values of the type parameter T is not supported (give it constraints: def f[T: (int, str)])` |

What works: `snakehead.types.Ordered` for the built-in types and classes with all four orders; `snakehead.types.Numeric`
for the numbers, with `+ - *` and unary `-` too; constraints (`T: (int, str)`), whose list is closed; a base class
as the bound (`T: Base`, its operators included), which leaves out `int` and `str`; `dict[T, int]` of a `T` without a bound,
checked where the function is called. `heapq` and `bisect` take objects by a second function each (`_heappush_objects`: 11
functions with a `less` parameter), which the checker picks: a program cannot do that for its own functions.

## 2. What mypy and pyright say

Tried with `mypy --strict` and pyright 1.1.414.

- `Less` with `Self` or with `Any` as `other`, and `Adds` (`__add__(self, other: Self, /) -> Self`), are met by `int`, `float`, `str`
  and by a class whose method takes its own class, a base of it or `object`. Where the two differ, it says so.
- `a > b` is accepted under a `T` with `__lt__` alone (the reflected method).
- `a + 1` of a `T: Adds` is an error in mypy, `1` being no `T`; pyright accepts it.
- Refused as arguments: a class without the method; one with `__gt__` alone; `None`; `bool` for `Adds` (`True + True` is an
  `int`, not a `bool`); a class that inherits `__add__(self, other: P) -> P` from P (the result is no `Self`).
- A Protocol with `__hash__` refuses `list[int]`, by typeshed's `__hash__: None`.
- **Lists, sets and tuples meet `Less`** (a set's `<` is "proper subset").
- **`least(1, "a")` is accepted**: T is joined (mypy: `Less`; pyright: `int | str`), and CPython raises TypeError.
  `least(1, 2.5)` has T = `float`.

## 3. The checker

- **Declaration.** `Decl.declare_method` lets a Protocol have `__lt__`, `__le__`, `__gt__`, `__ge__`, `__add__`, `__sub__`, `__mul__`, `__eq__`,
  `__hash__`, with `other` a `Self` (or `object` for `__eq__`). Such a Protocol is a bound only: as the type of a
  parameter, a field or a list's item it stays an error, since a stored value could be an `int` beside a `V`.
- **Conformance** (`Types.satisfies`, `conform_error`). A class by its methods, as today's Protocols, with `Self` its own class. A
  built-in by a table: int, float, str: all three groups that apply to them; the types of `Ordered` for the orders; `Types.hashable` for
  `__hash__`. Lists and sets are left out at first, against mypy, with a message that says so.
- **The body.** Checked once, with T as it is: `a < b` of two `T` where the bound has the method or its mirror, `a + b` a T,
  `hash(a)`, a dict or set of T. T is bound to one type, as now: `f(1, "a")` stays an error, which is sounder than mypy.
- **The rules of objects' operators hold at each instance**, not in the body: which operand is asked first where a class
  has subclasses, and what a method that may return `NotImplemented` leads to (`Dunders.check_order`,
  `check_reflected_first`). The type arguments are known once every module is checked, so this is a check of
  `Closed_world` per type argument, reported at the call.
- **Effects.** `a < b` may do what the `__lt__` of any class given for T does (`moverrides`, as for a Protocol's methods now). So
  `@noraise` on `largest` fails if one class's `__lt__` raises, for `largest([1, 3])` too.

`Ordered` is this Protocol with four members. CPython's `list.sort` needs only `__lt__`, so
a class with `__lt__` alone would meet `Less` and not `Ordered`.

## 4. C++ and the VM

**C++.** One template, as for `Ordered`. That one writes `a < b`, which for two object pointers would compare addresses, so an
operator under such a bound calls a function template instead: `snakehead::param_lt(a, b)` (built for the orders and `==`), inline and equal to `a < b` for
`Int`, `double` and `str`; for a pointer, the call `a->lt_(b)` with the order of operands that the compiler writes for objects
today (`snakehead::reflected_first` where the class has subclasses). A method that raises leaves its exception
pending, so the statement needs the check that calls of methods have (`SNK_CHECK`); an instance for `int` has it too, one
load and a branch the C++ compiler cannot always remove. `==` and dict keys have their overloads already (`py_eq`, `hash_key`).

**The VM** compiles generic functions per instance, with T replaced: the operator is then the one of the actual type, by
the code there is. No opcode and no change of the image. The Python port (`compiler/python/`) needs the same few lines in
`effects.py`, and in `vmgen.py` as far as it follows generics.

## 5. Cost and size

- At run time: none for a class (a direct or virtual call, as written by hand); the check above for `int`, `float` and `str`. Code size: one
  instance per type argument, as any generic function.
- Compile time: a check per operator and type argument; not measured.
- Work, estimated: 400 to 600 lines of OCaml (declaration, conformance, body, instance checks, effects, lowering), 100 of
  C++, some 10 cases and 10 rejects. The instance checks and the effects are the uncertain part. The verified
  checker (`formal/`) would take these functions as outside its slice at first.
- What it could remove: the 11 `_objects` functions of `heapq` and `bisect`, and the checker's choice between them.

## 6. Open, and what stays out

To decide:

1. **Whether (a) at all.** Operators on an open T are for 0.4, with `Additive` ([types-module.md](types-module.md), section 6);
   whether a program's own Protocols may name them is open. Without that a program writes the function per type, or takes a `less: Callable[[T, T], bool]`.
2. **Which form.** (a) Protocols the program writes, as above. (b) Only `Ordered` widened to classes with the four orders, without
   `+`: built.
3. **Lists and sets under `Less`**: refused (proposed), or as mypy has them.

Out, in either form:

- Mixed operands: `T * int`, `T + 1`, a `__mul__(self, k: float) -> Self`. A later step if a program needs it.
- A result of another type than `Self` or `bool` (`__sub__` of two dates), and generic Protocols (`SupportsAdd[T, R]`).
- A start value from nothing (`sum` of a `T`): the caller passes one, as `total(xs, start)`.
- Values stored as such a Protocol, `isinstance` with it, host classes, and frozen dataclasses held by value.
- Dynamic code, which needs no bounds.
