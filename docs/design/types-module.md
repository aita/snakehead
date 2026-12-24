# Ready-made types: `snakehead.types`, and what Rust's traits have that Python lacks

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

Which types belong in `snakehead.types` so that a program need not write them, which of CPython's own should work first, and which
parts of a trait system earn a place. A proposal: of what follows only `Ordered` and the module itself are built. The operators
under a bound are [operator-protocols.md](operator-protocols.md).

The rules for every name here: the program runs under CPython 3.14 with the support package and passes `mypy --strict` and
pyright without a plugin; no new syntax; no cost at run time against a function written for the type by hand; no second name for
what CPython has. "Tried" below means a small program through both checkers and CPython; "today" is what the compiler answers.

## 1. CPython's own types come first

All but the marked ones are refused at the import with one text, `from collections.abc import Sequence is not supported (a host API needs
its stub in snakehead.build)`; it should name what to write instead until the type works.

| Type | Today | Worth it | What it takes (estimates) |
|---|---|---|---|
| `Iterator`, `Generator`, `Coroutine`, `Callable` | work | | |
| `Iterable[T]` | the standard modules only | **0.3** | open the standard modules' form to programs: a parameter that takes a list, a set, a dict, a str, a range or a generator. Small |
| `Sequence[T]` | refused | **0.3** | as a parameter: a list or a `tuple[T, ...]`, read only (`len`, index, slice, `in`, `for`). One instance for each. Medium |
| `Mapping[K, V]` | refused | 0.3 | as a parameter: a dict, read only: mostly a check that nothing writes. Small |
| `Hashable` | refused | 0.3 | a bound; T without a bound is a key today, so it adds the name and `hash(x)`. Small |
| `Sized`, `Container`, `Collection`, `Reversible` | refused | 0.4 | bounds with one or two operations each. Small, rarely written |
| `MutableSequence`, `MutableMapping`, `Set` | refused | no | the concrete type says more; the refusal should say `list[T]`, `dict[K, V]`, `set[T]` |
| `SupportsInt`, `SupportsFloat`, `SupportsIndex`, `SupportsAbs` | refused | 0.4 | bounds by one special method, on the operators' work |
| `io.Reader[T]`, `io.Writer[T]` (3.14) | the module `io` is refused | with files | generic Protocols of `str` and `bytes`: section 2 |
| `typing.IO`, `TextIO`, `BinaryIO` | refused | with files | as names of the io classes' common face; `Reader` and `Writer` fit new code better |
| `os.PathLike`, `Buffer` | refused | with files | `str \| PathLike[str]` as `open()`'s parameter; `Buffer` as `bytes \| bytearray` |
| `contextlib.AbstractContextManager[T]` | refused | 0.4 | a bound or a stored value; `with` on a T |

## 2. Types of ours

Seven names, beside the fixed-width types and `narrow`. "Bound" is `def f[T: X]`, one instance per type; "value" is a parameter or a field
declared as X, for a Protocol of plain methods.

| Name | Members | Met by | Use | When |
|---|---|---|---|---|
| `Ordered` | `< <= > >=` with `Self` | int, float, str, bool, the fixed widths, tuples of them, classes with the four methods | bound | built |
| `Numeric` | `+ - *` with `Self \| int` on either side, unary `-`, `< <= > >=` with `Self \| int` | int, float, `i8` ... `u64`, `Fraction`, `Decimal` | bound | **0.3** |
| `Additive` | `__add__(Self) -> Self` | int, float, str, lists, a program's `Vec` | bound | 0.4 |
| `Seekable` | `seek(pos, whence=0) -> int`, `tell() -> int` | files, `StringIO`, `BytesIO` | both | with files |
| `Closable` | `close() -> None` | files, sockets, a program's class | both | with files |
| `LineReader[T]` | `readline() -> T`, `__iter__() -> Iterator[T]` | text and binary files, `StringIO`, `BytesIO` | both | with files |
| `ReadSeeker[T]` | `io.Reader[T]` and `Seekable` | a file one reads and seeks in | both | with files |

**`Numeric` is the numbers, closed.** What people write first is `2 * x + 1`, so the operators must take an `int`. Tried: with
`Self | int` as the operand, both checkers accept `x * x + 2 * x + 1` in the body, and int, float, Fraction, Decimal and `i32` as T; they refuse bool
(`True + True` is an int), str and complex. A `Vec` does not add an `int`, so it does not meet it, rightly: that is `Additive`. `f32` does not
either: its arithmetic gives a float.

- **`abs(x)` is out of the members.** With `__abs__(self) -> Self` mypy types `abs(x)` as `Numeric`, not T, and refuses to return it.
- **The compiler has most of it.** `def poly[T: (int, float)](x: T)` with that body works today: a body is checked once per
  type of the list and each is a C++ function of its own type. `Numeric` can be that list, with an instance made only for the types that calls
  give. That is less work than operators on an open T, and exact in what each type does (a fixed width wraps).
- **No zero.** T does not exist at run time under CPython. `total(xs, start)` takes it, as `sum` does; `xs[0] - xs[0]` is one.
- `Integer` (adds `// % & | ^ << >>`) and `Real` (adds `/`) are left out: `T: (int, i64)` and `T: (float, f64)` say it today.

**File-likes** follow Go's `io`, where one-method interfaces and their combinations proved enough, and leave out what CPython 3.14 has:
`io.Reader[T]` and `io.Writer[T]`. Tried: `StringIO`, `BytesIO` and `open()`'s files meet them and a `SeekableReader` as expected, and `StringIO` is refused
where bytes are read. A program combines further by itself: `class Log(io.Writer[str], Closable, Protocol)`. They need generic
Protocols, Protocols with several bases and defaults in a Protocol's method, all refused today (section 4).

## 3. Rust's traits, one by one

| Trait | In Python today | Verdict |
|---|---|---|
| `Ord`, `PartialOrd` | `__lt__` and the others | `Ordered`, built |
| `Eq` + `Hash` | every class has both; `Hashable` | CPython's name, 0.3 |
| `Add`, `Sub`, `Mul`, `Neg` | special methods, no names for them | `Numeric` 0.3, `Additive` 0.4; one name per operator: no |
| `Sum`, `Product` | `sum(xs, start)`, `math.prod` | no: `Additive` and a start |
| `Zero`, `One` | nothing | no: pass the value |
| `Default` | a class is a function of no arguments: `fill(int, 3)`, `make: Callable[[], T]` | no type: works today |
| `FromStr`, `TryFrom` | a classmethod `parse(cls, s)`, given as a value: `read_all(Color.parse, text)` | no type: works today, except that `int` and `float` cannot be given for a `Callable[[str], T]`: **0.3** |
| `From`, `Into` | a constructor or a classmethod | no: implicit conversion is what types prevent |
| `Display`, `Debug` | `__str__`, `__repr__`, always there | no; printing a T without a bound is refused today: allow it, 0.4 |
| `Clone` | `copy.copy`, `dataclasses.replace` | no: both work today |
| `Iterator`, `IntoIterator` | `Iterator`, `Iterable` | CPython's, 0.3 |
| `FromIterator`, `Extend` | `list(xs)`, `xs.extend(ys)` | no |
| `Read`, `Write` | `io.Reader`, `io.Writer` | CPython's, with files |
| `Seek`, `BufRead` | nothing | `Seekable`, `ReadSeeker`, `LineReader`, with files |
| `Error` | `Exception` | no |
| `Drop` | `with`; `close()` has no name | `Closable`, with files |
| `Borrow`, `AsRef`, `Deref` | nothing | no: every object is a reference |
| `Fn`, `FnMut`, `FnOnce` | `Callable` | no |

## 4. The language side of traits

| Feature | Today | Verdict and cost (estimates) |
|---|---|---|
| Default methods | an ABC with a body works, as a base and as a bound. In a Protocol: `a Protocol's method has no body here: write ...` | the ABC is the way: a class names it as its base. A Protocol's body, taken by a class that names it: 0.4, small |
| Several bounds | `class Key(Ordered, Hashable, Protocol)`: `multiple inheritance is not supported`; both checkers accept it (tried) | **0.3**, small: the members of all bases. File-likes need it |
| Associated types, generic Protocols | `a generic Protocol is not supported yet` | with files, at least for a Protocol given its argument where it is written (`io.Reader[str]`); inference of the argument 0.4 |
| Defaults in a Protocol's method | `a default value in a Protocol's method is not supported yet` | with files (`read(size=...)`) |
| `T.parse(s)` | Python has no T at run time. `cls: type[T]` with a base class as the bound: `type[T] has no method parse` | 0.4. `parse: Callable[[str], T]` does it today |
| A trait for a type one does not own | no form: neither checker lets a program add a method to `int` | no. The best form is an object of functions, below; it works today. `functools.singledispatch` finds the function at run time: 0.4 |
| Derive | `@dataclass` (`==`, `repr`, `order=True`, `frozen` for the hash) | `functools.total_ordering` **0.3**, small: with it a class meets `Ordered` by one method. More decorators: no |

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
| **0.3** | `Ordered` (built); `total_ordering`; `int` and `float` as `Callable[[str], T]`; Protocols with several bases; `Hashable`, `Iterable`, `Mapping`, `Sequence` as parameters and bounds; `Numeric` as a closed list |
| **with files** | `io.Reader`, `io.Writer`, `Seekable`, `Closable`, `LineReader`, `ReadSeeker`; generic Protocols, defaults in them |
| **0.4** | operators on an open T and `Additive`; `Sized` and its kin; `SupportsInt` and its kin; a body in a Protocol's method; `cls: type[T]`; `singledispatch` |
| **no** | everything marked so above |

Each line of 0.3 is a step of its own. `Sequence` is the largest: the instances for a list and for a tuple meet everywhere an index is read.

To decide:

1. **`Numeric` closed**, as proposed, or open to a program's classes: open needs the operators of [operator-protocols.md](operator-protocols.md) first, and a class that
   means to be a number must then take an `int` beside its own type.
2. **`Closable`, `LineReader`, `ReadSeeker`** as names: CPython has none for them. The alternative is to leave them to the program, one Protocol of
   two lines each.
3. **The order of 0.3**: which of its steps must not wait for the next release.
