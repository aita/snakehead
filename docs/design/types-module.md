# Ready-made types: `snakehead.types`, and what Rust's traits have that Python lacks

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). The part for 0.3 is built. What is for 0.4 (generic Protocols and what needs
them, `Additive`, a body in a Protocol's method and others) is decided and listed in section 6.

Which types belong in `snakehead.types` so that a program need not write them, which of CPython's own should work first, and which
parts of a trait system earn a place. What is built is marked so. The operators
under a bound are [operator-protocols.md](operator-protocols.md).

The rules for every name here: the program runs under CPython 3.14 with the support package and passes `mypy --strict` and
pyright without a plugin; no new syntax; no cost at run time against a function written for the type by hand; no second name for
what CPython has. "Tried" below means a small program through both checkers and CPython; "today" is what the compiler answers.

**The types are made for bounds.** `def largest[T: Ordered](xs: list[T]) -> T` is the way each is meant to be written: T stays the caller's
type, so what comes back is an `i32` or a `Version` and not "something ordered", two parameters of T are of one type, and each type given has a
function of its own with no call through a table. Whether a type may *also* be the type of a plain parameter, `def shut(x: Closable)`,
is said for each below. The rule: yes where every member makes sense on one object alone (`close()`, `read()`); no where a
member takes another value of the same type (`Self`), since two parameters may then hold different types. Tried, with `less(1, "a")`, a
TypeError under CPython:

| | mypy, pyright | The compiler |
|---|---|---|
| `def less(a: Ordered, b: Ordered)` | both pass | refuses the declaration: `Ordered is a bound, not a type of its own: write def f[T: Ordered](x: T)` |
| `def less[T: Ordered](a: T, b: T)` | both pass: T becomes `Ordered` itself, or `int \| str` | refuses the call: `expected int, got str` |

So neither checker finds this mistake in either form; the compiler finds it in the bound's, because T is one type there. What the bound gives in the checkers is
the result's type.

## 1. CPython's own types come first

What is refused is refused at the import, most with what to write instead: `from collections.abc import Sized is not supported yet: write
the type the values have (list[T], dict[K, V], set[T], str)`. All of `typing` by name is in [types.md](../types.md).

| Type | Today | Worth it | As a bound | As a plain parameter's type | What it takes (estimates) |
|---|---|---|---|---|---|
| `Iterator`, `Generator`, `Coroutine`, `Callable` | work | | no need | yes, works | |
| `Iterable[T]` | works | 0.3 | `C: Iterable[int]`, where C comes back | yes, the usual form: only the elements matter | built: one function each for a list, a `tuple[T, ...]` and an iterator. A dict, a str, a range or a view is given as an iterator where the body reads the parameter once; a set is not, for its order |
| `Sequence[T]` | works | 0.3 | `S: Sequence[int]`, where S comes back (`xs[1:]` does not: it is a `Sequence`) | yes, the usual form | built: one function each for a list and a `tuple[T, ...]`, read only (`len`, index, slice, `in`, `for`). No str, bytes or range |
| `Mapping[K, V]` | works | 0.3 | rarely | yes, the usual form | built: a dict, read only |
| `Hashable` | works | 0.3 | yes, the only use | no: `==` and a dict's keys want one type | built: what a call gives must be a key; `hash(x)` of any `T`; a base of a Protocol, beside `Ordered` too |
| `Sized`, `Container`, `Collection`, `Reversible` | refused | 0.4 | yes | yes, `len(x)` and `in` ask one object | bounds with one or two operations each. Small, rarely written |
| `MutableSequence`, `MutableMapping`, `Set` | refused | no | | | the concrete type says more; the refusal says `list[T]`, `dict[K, V]`, `set[T]` |
| `SupportsInt`, `SupportsFloat`, `SupportsIndex`, `SupportsAbs` | work, of a parameter | 0.3 | no | yes, one instance per type | built: the first two take the types of `Numeric`, `SupportsIndex` is an int, `SupportsAbs` is of int or float. A class with an `__int__` of its own is not taken |
| `io.Reader[T]`, `io.Writer[T]` (3.14) | refused | 0.4 | yes | yes | generic Protocols of `str` and `bytes`: section 2 |
| `typing.IO`, `TextIO`, `BinaryIO` | work | 0.3 | no | yes | built: names of the io classes' common face; `Reader` and `Writer` fit new code better |
| `os.PathLike[str]` | works | 0.3 | no | yes | built: `str \| PathLike[str]` as `open()`'s parameter |
| `Buffer` | refused | open | no | yes | as `bytes \| bytearray` |
| `contextlib.AbstractContextManager[T]` | refused | 0.4 | yes | yes | a bound or a stored value; `with` on a T |

## 2. Types of ours

Seven names, beside the fixed-width types and `narrow`. All seven are bounds. "Also plain" is a parameter, a field or a list's element
declared as X itself (`xs: list[Closable]`), which a Protocol of plain methods allows today, for a program's own Protocols too.

| Name | Members | Met by | Also plain | When |
|---|---|---|---|---|
| `Ordered` | `< <= > >=` with `Self` | int, float, str, bool, the fixed widths, tuples of them, classes with the four methods | no: `<` is between two of one type | built |
| `Numeric` | `+ - *` with `Self \| int` on either side, unary `-`, `< <= > >=` with `Self \| int` | int, float, `i8` ... `u64`, `Decimal`, `Fraction` | no: the same, and the result's type would be lost | built |
| `Additive` | `__add__(Self) -> Self` | int, float, str, lists, a program's `Vec` | no: the same | 0.4 |
| `Seekable` | `seek(pos, whence=0) -> int`, `tell() -> int` | files, `StringIO`, `BytesIO` | yes | built |
| `Closable` | `close() -> None` | files, sockets, a program's class | yes; a list of things to close needs it | built |
| `LineReader[T]` | `readline() -> T`, `__iter__() -> Iterator[T]` | text and binary files, `StringIO`, `BytesIO` | yes | 0.4, with generic Protocols |
| `ReadSeeker[T]` | `io.Reader[T]` and `Seekable` | a file one reads and seeks in | yes | 0.4, with generic Protocols |

**`Numeric` is the numbers, closed.** What people write first is `2 * x + 1`, so the operators must take an `int`. Tried: with
`Self | int` as the operand, both checkers accept `x * x + 2 * x + 1` in the body, and int, float, Fraction, Decimal and `i32` as T; they refuse bool
(`True + True` is an int), str and complex. A `Vec` does not add an `int`, so it does not meet it, rightly: that is `Additive`. `f32` does not
either: its arithmetic gives a float.

- **`abs(x)` is out of the members.** With `__abs__(self) -> Self` mypy types `abs(x)` as `Numeric`, not T, and refuses to return it.
- **The compiler has most of it.** `def poly[T: (int, float)](x: T)` with that body works today: a body is checked once per
  type of the list and each is a C++ function of its own type. `Numeric` is that list, with an instance made only for the types that calls
  give (built: `Numeric_args`). That is less work than operators on an open T, and exact in what each type does (a fixed width wraps).
- **No zero.** T does not exist at run time under CPython. `total(xs, start)` takes it, as `sum` does; `xs[0] - xs[0]` is one.
- `Integer` (adds `// % & | ^ << >>`) and `Real` (adds `/`) are left out: `T: (int, i64)` and `T: (float, f64)` say it today.

**File-likes** follow Go's `io`, where one-method interfaces and their combinations proved enough, and leave out what CPython 3.14 has:
`io.Reader[T]` and `io.Writer[T]`. Tried: `StringIO`, `BytesIO` and `open()`'s files meet them and a `SeekableReader` as expected, and `StringIO` is refused
where bytes are read. A program combines further by itself: `class Log(io.Writer[str], Closable, Protocol)`. They need generic
Protocols, refused today (section 4).

## 3. Rust's traits, one by one

| Trait | In Python today | Verdict |
|---|---|---|
| `Ord`, `PartialOrd` | `__lt__` and the others | `Ordered`, built |
| `Eq` + `Hash` | every class has both; `Hashable` | CPython's name, built |
| `Add`, `Sub`, `Mul`, `Neg` | special methods, no names for them | `Numeric`, built, `Additive` 0.4; one name per operator: no |
| `Sum`, `Product` | `sum(xs, start)`, `math.prod` | no: `Additive` and a start |
| `Zero`, `One` | nothing | no: pass the value |
| `Default` | a class is a function of no arguments: `fill(int, 3)`, `make: Callable[[], T]` | no type: works today |
| `FromStr`, `TryFrom` | a classmethod `parse(cls, s)`, given as a value: `read_all(Color.parse, text)` | no type: works, `int` and `float` given for a `Callable[[str], T]` too |
| `From`, `Into` | a constructor or a classmethod | no: implicit conversion is what types prevent |
| `Display`, `Debug` | `__str__`, `__repr__`, always there | no; printing a T without a bound is refused today: allow it, 0.4 |
| `Clone` | `copy.copy`, `dataclasses.replace` | no: both work today |
| `Iterator`, `IntoIterator` | `Iterator`, `Iterable` | CPython's, built |
| `FromIterator`, `Extend` | `list(xs)`, `xs.extend(ys)` | no |
| `Read`, `Write` | `io.Reader`, `io.Writer` | CPython's, 0.4 with generic Protocols |
| `Seek`, `BufRead` | nothing | `Seekable`, built; `ReadSeeker`, `LineReader`, 0.4 |
| `Error` | `Exception` | no |
| `Drop` | `with`; `close()` has no name | `Closable`, built |
| `Borrow`, `AsRef`, `Deref` | nothing | no: every object is a reference |
| `Fn`, `FnMut`, `FnOnce` | `Callable` | no |

## 4. The language side of traits

| Feature | Today | Verdict and cost (estimates) |
|---|---|---|
| Default methods | an ABC with a body works, as a base and as a bound. In a Protocol: `a Protocol's method has no body here: write ...` | the ABC is the way: a class names it as its base. A Protocol's body, taken by a class that names it: 0.4, small |
| Several bounds | works: the members of all bases; `class Key(Ordered, Hashable, Protocol)` is both bounds. `Ordered` beside members of its own not yet | `Ordered` with members: 0.4 |
| Associated types, generic Protocols | `a generic Protocol is not supported yet` | 0.4: a Protocol given its argument where it is written (`io.Reader[str]`), and inference of the argument |
| Defaults in a Protocol's method | works: a call through it gives them, and the class's method must have the same | built. `...` as the value (`read(size=...)`): 0.4 |
| `T.parse(s)` | Python has no T at run time. `cls: type[T]` with a base class as the bound: `type[T] has no method parse` | 0.4. `parse: Callable[[str], T]` does it today |
| A trait for a type one does not own | no form: neither checker lets a program add a method to `int` | no. The best form is an object of functions, below; it works today. `functools.singledispatch` finds the function at run time: 0.4 |
| Derive | `@dataclass` (`==`, `repr`, `order=True`, `frozen` for the hash) | `functools.total_ordering`, built: with it a class meets `Ordered` by one method. More decorators: no |

A trait for a type one does not own, as Python has it, and it compiles today:

```python
@dataclass
class Monoid[T]:
    zero: T
    add: Callable[[T, T], T]

def total[T](m: Monoid[T], xs: list[T]) -> T: ...

total(Monoid(0, lambda a, b: a + b), [1, 2])
```

## 5. What gets shorter

- `Ordered`: `largest`, `clamp`, a sorted container: one function where there was one per type, or a `key=` at every call.
- `Numeric`: `def poly[T: Numeric](x: T)`: no list of types to repeat at each function, and `i32` and `Fraction` are not forgotten.
- `total_ordering`: 3 methods of 2 lines less for each ordered class.
- `Iterable`, `Sequence`: a function for a list and a tuple is written once; today the caller writes `list(t)`.
- `Key`: `def ranks[T: Key](xs: list[T]) -> dict[T, int]` over sorted keys, with the reason in the bound.
- `ReadSeeker[bytes]`: a parser of a binary format, tested on `BytesIO` and run on a file, without a class of its own.

## 6. In order

| | Items |
|---|---|
| **0.3** | `Ordered` (built); `total_ordering` (built); `int` and `float` as `Callable[[str], T]` (built); Protocols with several bases (built); `Hashable`, `Iterable`, `Mapping`, `Sequence` (built); `Numeric` as a closed list (built); `Seekable`, `Closable`, defaults in a Protocol (built); `SupportsInt` and its kin, of a parameter (built) |
| **0.4** | generic Protocols, and with them `io.Reader`, `io.Writer`, `LineReader`, `ReadSeeker`; operators on an open T and `Additive`; `Sized` and its kin; a body in a Protocol's method; `cls: type[T]`; `singledispatch` |
| **no** | everything marked so above |

What `Iterable`, `Sequence`, `Mapping`, `Numeric` and `Hashable` take, and what they do not yet, is in [stdlib.md](../stdlib.md);
`SupportsInt` and its kin are in [types.md](../types.md).

Decided:

1. **`Numeric` is closed in 0.3**: the numbers of section 2, no class of a program. It may open with the operators on an open T of 0.4
   ([operator-protocols.md](operator-protocols.md)).
2. **`Seekable`, `Closable`, `LineReader` and `ReadSeeker` are the names**; the first two are built, the last two come with the generic Protocols they need; `Additive` comes in 0.4. `Ordered` keeps its name.
3. **The order of 0.3**: `total_ordering`; `int` and `float` as `Callable[[str], T]`; Protocols with several bases; `Hashable`, `Iterable`, `Mapping`,
   `Sequence`; `Numeric`.
