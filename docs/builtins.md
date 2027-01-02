# The language: built-in types and functions

The reference for operators, built-in types and built-in functions. It also says how they are built in C++;
you can pass over those parts.

## In short

| Supported | Differs or is missing |
|---|---|
| `int` of any size, `float`, `bool`, `str`, `bytes`, `bytearray` | |
| `list`, `tuple`, `dict` (in the order of insertion), `set` | a set is iterated only as `sorted(s)` |
| comprehensions, f-strings, slices, unpacking | a generator expression only as an argument of `sum`, `max`, `sorted`, `str.join` and the like |
| the common built-in functions | `eval`, `exec`, `globals`; `str.format` of a template that is not a literal |

<!-- from: examples/builtins_tour.py -->
```python
def main() -> None:
    print(2**100)
    words = "the cat sat on the mat".split()
    counts: dict[str, int] = {}
    for word in words:
        counts[word] = counts.get(word, 0) + 1
    print(counts)
    print(sorted(set(words)))
    print(sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[:2])
    print([(i, w.upper()) for i, w in enumerate(words) if w.endswith("at")])
    low, *rest = sorted(len(w) for w in words)
    print(low, rest, f"{sum(rest) / len(rest):.3f}")


if __name__ == "__main__":
    main()
```

<!-- from: examples/builtins_tour.out -->
```
1267650600228229401496703205376
{'the': 2, 'cat': 1, 'sat': 1, 'on': 1, 'mat': 1}
['cat', 'mat', 'on', 'sat', 'the']
[('the', 2), ('cat', 1)]
[(1, 'CAT'), (2, 'SAT'), (5, 'MAT')]
2 [3, 3, 3, 3, 3] 3.000
```

What follows is the detail.

## Operators, assert and comprehensions

- `for ... else` and `while ... else`: the else block runs when the loop ends without a break
  of its own. A loop with no such break is followed by the block; otherwise a hidden flag
  (`Context.Hidden.broke`) is set before each break (not those of a nested loop, but those of a
  nested loop's else block) and tested after the loop. Definite assignment does not follow the
  flag: a variable the loop assigns before its break, read after an else block that returns, is
  "may be used before it is assigned".
  `while True` ends only at a break, so what every break's path assigned counts after it
  (`Defassign.at_breaks`).

- `**`: `int ** n` for a constant `n` (an int for `n >= 0`, a float for a negative one, as
  CPython gives); any power with a float operand. `int ** n` for an `n` known only when the
  program runs is an int, and a negative `n` there is a ValueError fault: CPython gives a float,
  which an int expression cannot hold (SPEC.md 3.1; `0 ** -n` is CPython's own
  ZeroDivisionError). Write `float(a) ** n` for a float. A negative float to a fractional power is a
  complex number in dynamic code, as in CPython, and in typed code a nan, with no error (SPEC.md 4.3 row 5, which the warning
  `cpython-may-diff` points out; `math.pow` and `math.sqrt` keep CPython's ValueError); 0.0 to a negative power a
  ZeroDivisionError; a result beyond double an OverflowError.
- `& | ^ ~ << >>` on ints, and their augmented forms. A negative shift count is a ValueError
  (CPython's); with `int = 64`, `<<` keeps the low 64 bits (`x << 64` is 0), `>>` by 63 or
  more leaves the sign.
- **Ints have arbitrary precision** by default (SPEC.md 3.3; docs/design/integers.md, "What C9a,
  C9c and C9b built"): every operation, conversion and constant gives CPython's value, a result
  past ±2**62 becoming a big integer on the heap (`tests/cases/int_big.py`); a literal or a
  constant expression past that is folded exactly and written into the program's data, once
  (`snakehead::int_constant`), so evaluating it allocates nothing (`tests/cases/int_constants.py`).
  The rest of this item, and the folding below, describe an int of a fixed size, with 64 bits
  (`int = 64`; `tests/expect/no_bigint/`, `tests/int_size_test.py`); with 32 read 32.
- **With `int = 64`, int arithmetic wraps modulo 2**64** (SPEC.md 3.3, 8.1 item 20), as
  `i64`'s does: `+ - *`, unary minus, `abs()`, `<<`, `**`, `sum()`, `round(n, -k)`, and `//`,
  `%`, `divmod()` with the most negative int `// -1` itself and `% -1` 0. Nothing raises
  OverflowError but the conversions (`int()` of a large float, `round()` of a large float);
  `int()` of a str beyond 64 bits is a catchable ValueError. A wrapped value can pass an index check where CPython's would fail (`xs[i * 4]` with
  `i = 2**62 + 1` reads `xs[4]`; CPython raises IndexError). `snakehead::Int` computes `+ - *` on unsigned bits, so no signed C++ overflow
  (undefined behaviour) is evaluated, and the raise sets and `fails` flags list none of it. A
  `range()` loop whose step is not 1 or -1 steps with `snakehead::range_step`, which gives the
  stop where the step would reach or pass it, so a counter near the limit ends the loop instead
  of wrapping (`i += step` only where the stop is a constant far from the limit, or a length and
  the step is negative or below 2**62). `reversed(range(a, z, k))` counts its loop down by the
  number of values (`snakehead::range_count`, on 64 unsigned bits) instead of comparing with
  `a - k`, which would wrap at either end of the span.
  **Constant int expressions fold** (`Types.fold_int`; with big integers on, `Types.const_big`, exactly): int literals, `Final` int constants,
  and `+ - * // % ** & | ^ ~ << >>` and unary minus of those (`0xFFFFFFFF`, `M32 - 1`,
  `(1 << 32) - 1`, `2 ** 10`), wrapped as at run time; a negative shift count or exponent
  is not folded (ValueError at run time; a float for a constant negative exponent). Where a
  constant expression's wrapped value is not CPython's, the outermost operation gets a
  cpython-diff warning (`Types.warn_wrapped`: `1 << 64`, `2**64`, `3 * 2**62`; not
  `2**63 - 1`, which wraps on the way and is exact at the end; tests/warnings/int_wraps.py),
  and the C++ is the wrapped value as a literal (`Types.const_exact`), never a C++ expression
  that overflows. An int module constant (`X: Final = ...`, a `constexpr std::int64_t`) must
  fold.
  A `Final` of constants computed another way is its value (`Semantic.Final_values`, before the checker; not with ints that wrap):
  comparisons, `and`, `or`, `not`, `a if c else b`, `len()`, an index or a slice of strs and of tuples
  (`WIDE: Final = len("name") > 3` is `constexpr bool WIDE = true`). What raises is computed at run time.
  **`(x << n) & mask`** (or `mask & (x << n)`) with a `mask` that folds to a constant that
  is not negative (`0xFFFFFFFF`, `M32`, `(1 << 32) - 1`), the shift itself not a constant, is
  one operation, `snakehead::lshift_masked`, with no overflow check: the mask's bits are among the
  low 63, which are the same whether or not `x << n` fits 64 bits, so the result is CPython's
  for every `x` (`(x << 13) & 0xFFFFFFFF`, how Python code keeps a shift to 32 bits, never
  faults and is a 32-bit shift in the generated code). A negative count is still a ValueError.
  With a mask that is negative or not a constant the shift wraps as any other (the same value
  for a mask that is not negative: the fused form only saves the 64-bit shift).
  `a % b` on ints takes the unsigned remainder where neither operand is negative (no sign to
  put right), and Python's signed one otherwise.
- `%` and `//` on floats, with CPython's signs (`-7.5 % 2.0` is `0.5`).
- `abs()` of an int or a float; with `int = 64`, `abs()` of the most negative int wraps to itself.
- A built-in type called with nothing gives its empty value: `str()`, `int()`, `float()`, `bool()`, `bytes()`, `list()`,
  `dict()`, `set()`, `tuple()`..., and so does one with its type written, `list[int]()`, `dict[str, int]()`
  (`tests/cases/empty_constructors.py`).
- `list[float](xs)`, `dict[K, V](d)`, `set[T](xs)`, `frozenset[T](xs)` and `tuple[T, ...](xs)` in typed code give a new container of the
  type written, its ints converted where that says float; `T = list[int]` can be called as `T()` too. In dynamic code the type in the
  brackets says nothing, as in CPython: `list[float]([0, 0])` is `[0, 0]`, and takes a str later (`tests/cases/typed_container_calls.py`,
  `tests/cases/dyn_called_type_forms.py`).
- `int(s)` and `float(s)` of a str take Python's syntax (surrounding whitespace, a sign,
  underscores between digits); another str is a ValueError with CPython's message, and
  with `int = 64` so is an int beyond 64 bits ("int() result does not fit in 64 bits ..."
  SPEC.md 8.1 item 20; `tests/expect/no_bigint/int_str_too_big.py`). `int(s, base)` takes CPython's bases 2 to 36, and 0 with
  a `0x`/`0o`/`0b` prefix (a prefix of another base is a digit only where that base has it, as
  in CPython): another base is CPython's ValueError at run time, catchable; a constant one is
  also warned of when compiling (`always-raises`, as for a constant zero
  divisor or negative shift count; `tests/cases/int_base.py`, `tests/cases/constant_raises.py`,
  `tests/warnings/int_base_range.py`).
- **A constant that always raises** (`W.always_raises`: a division or modulo by a zero int or
  float, or a shift by a negative int, of literals, signs, `+ - *` and the module's `Final`
  constants of them). A `Final` of one is no constant but a variable the module's
  initialisation computes, so it raises there, as in CPython (it was the misleading "does not
  fold to a 64-bit int"), and so is a `Final` that names it. A def's default value of one is
  evaluated once, where the def runs, as CPython evaluates defaults: `Check.def_time_raises`
  puts it into the module's initialisation as a statement at the def (a top-level def's, or a
  top-level class's methods'), where it raises, so no call follows; before, the program ran
  on and each call that left the argument out raised. A nested def's default already ran where
  the def does. Other defaults are constants, which read the same however often. Known gap: a
  method's default raises in a frame named `<module>`, where CPython names the class body's
  frame by the class. A method's default that reads a name its class body binds (a field, a
  method) is rejected (`Decl.module_shape`, "not supported yet"): CPython reads the class's
  value there, where Snakehead reads module names only
  (`tests/rejects/default_class_name.py`). `tests/expect/raise/final_divide_zero.py`,
  `final_shift_negative.py`, `default_divide_zero.py`.
- `assert cond` and `assert cond, "message"`: a failed assert is an AssertionError fault; the
  message, a str, is made only then.
- **Built-in exceptions** are raised, made and caught as in CPython: any class of CPython's hierarchy
  but the groups, with any positional arguments that an `Any` can hold (not a `list[int]`:
  `tests/rejects/exception_arg_unboxable.py`). A keyword argument is a compile-time error; CPython raises
  TypeError for it, but takes `name=`, `path=` and `obj=` of ImportError, NameError and AttributeError. The design is [design/exceptions.md](design/exceptions.md); `tests/cases/catch_builtin.py`,
  `tests/cases/exception_objects.py`, `tests/expect/raise`.
- An empty list, dict or set (`[]`, `{}`, `set()`, `dict()`) takes its type from where it goes,
  as mypy does: an annotated variable, a parameter, a field, a declared return type, or the other
  branch of a conditional expression (`ys = [n] if n else []`). `x or y` and
  `x and y` of values that are no bools give the operand that decides, as the conditional expression
  that says so does (`x or []` of a `list[int] | None` is a `list[int]`; operands whose types a
  conditional expression does not join are rejected). `any()`,
  `all()`, `len()` and `sum()` of an empty literal without a type give CPython's answer
  (`False`, `True`, `0`, `0`).
- **Refused in `x or y` and `x and y`** (`tests/cases/bool_values.py` has what is taken), each a compile-time error:
  operands with no type in common (`n or s` of an int and a str, `n or b` of an int and a bool, lists of different
  elements); a bool first and another type after it (`b or n`, `(n > 0) and s`); a first operand whose truth
  is not supported (an object of a class without `__bool__` and `__len__`, an `Any`). Write the conditional
  expression, or an `if`.
- A comparison chain `a < b < c`: each operand evaluated once, a later one only if the
  comparisons before it hold. Where a later operand needs statements before it (a raising
  call, a comprehension) or a middle one is read twice and is not stable (`a < f() < g() < c`),
  the chain is a bool set step by step, each step under an `if` on the one before.
- `[elt for x in xs if c]`, `{elt for ...}` and `{k: v for ...}`, with several `for`s, tuple
  targets and conditions, anywhere an expression may appear. It becomes loops adding to a
  hidden list, set or dict (a dict's key before its value, as CPython evaluates them); its
  variables are its own, as in Python 3. As the whole value of an assignment or a return the
  loops come before the statement; elsewhere the HIR holds it as a `Comp` (its statements and
  the hidden local), lowered where it is among the statement's other operands, so Python's
  order of evaluation and short-circuiting (`and`, `or`, `if`-`else`, a `while` condition) hold.
- An assignment expression `x := e` (PEP 572), wherever CPython's grammar takes one. `x` is an
  ordinary local (a module variable under `global`, a cell under `nonlocal`), typed by its first
  binding as any other; the expression has the type of `e`, as mypy gives it. In the HIR it is a
  `Comp` that assigns `x` and gives it, so there is no node of its own.
  - **Order.** Each operand has the value it has when CPython evaluates it: `x + (x := 2) + x` is 5
    where `x` was 1, `x += (x := 5)` adds to the old `x`, and `xs[i] = (i := 2)` stores at 2. The
    reads that a later `:=` of the statement overtakes are found on the syntax tree, in CPython's
    order (`Ast_walk.overtaken`), and each is taken into a temporary where it stands
    (`Narrow.held_read`), so a form the checker rewrites, which may read its operand again or in
    another order, reads the temporary. `o.x op= v`, `o[k] op= v` and `o.x = v` whose `v` binds a name
    the target reads are written out first. A read or a `:=` that a form would still run twice is
    an error, never a wrong value (`semantic/hold.ml`). No other operand gets a temporary, and a program
    without `:=` is as it was.
  - **Scope.** In a comprehension it binds in the function around it, in a lambda in the lambda.
    Rebinding a comprehension's variable, `:=` in a comprehension's iterable or in a comprehension
    of a class body are CPython's SyntaxErrors, with its messages (`syntax/walrus.ml`).
  - **Assigned or not.** The definite assignment follows the operands in their order, with one
    answer where a condition holds and one where it does not: after `if a and (m := f()):`, `m` is
    assigned in the body, not after the statement. A name bound only in a comprehension is not
    assigned after it (the iterable may be empty).
  - **Narrowing.** A test of `(x := e)` tells of `x` what a test of `x` does (`is not None`,
    `isinstance()`, `==` of a Literal or an Enum). What a test before the statement told of `x` is
    dropped where the statement binds it, unless every read of `x` there is in the value of its
    only `:=` (`while (node := node.next) is not None`).
  - Not supported yet: in a class body, a default value, a decorator or a class's bases.
- A generator expression as the one argument of `sum`, `min`, `max`, `sorted`, `list`, `set` and
  `str.join`, which take all its elements before doing anything else, is the list (set)
  comprehension it amounts to. A StopIteration raised inside one (and inside those below) becomes
  `RuntimeError("generator raised StopIteration")`, as in a generator (`Check.genexp_body`; where nothing
  in it may raise one, the code has no trace of it: `Effects.idle_handler`). One that the consumer's
  work raises (a set's `__hash__` and `__eq__`, the `__bool__` that `any()` tests) leaves as it is.
  `any()` and `all()` (of a generator expression, a list or any
  iterable) are a loop that stops at the first true (false) element, as CPython stops taking
  elements; with several `for`s the outer loops stop too. `min()` and `max()` of a generator
  expression with `key=` are rejected: CPython calls the key between the elements.

The runtime functions for these (`ipow`, `lshift`, `rshift`, `mod` and `floordiv` on doubles,
`fpow`) are in `runtime/` (core.hpp, str.hpp).

## Complex numbers

`2j`, `complex(1, 2)`, `complex("1+2j")` and the type `complex` as a hint and in `isinstance()`: `+ - * / **` with a complex number, an
int or a float, `==`, `abs()`, `hash()` (that of the int or the float it equals), `repr()` and `format()`, `real`, `imag`,
`conjugate()`, each with CPython 3.14's results to the last bit, infinities and nans too (C11's Annex G). `cmath` has its functions
([stdlib.md](stdlib.md)).

- It is a class of the standard library written in Python (`stdlib/snakehead_complex.py`): in typed code a value of two floats, with no
  allocation, in an `Any` and on the VM an object. A module that has a literal or the name imports it
  (`compiler/ocaml/src/syntax/complex_forms.ml`); a program without them has nothing of it.
- `x ** y` of dynamic code is a complex number where x is a negative number and y a fractional one. Where the types of a dynamic
  module are inferred, the result of a power of floats is an `Any`, so that it can be one, unless the module's text shows that it
  is a float: y is a whole number, or x a sum of squares, an `abs()`, a constant, or a variable that gets nothing else
  (`Complex_forms.not_negative`).
- A function that only computes, with such a power in a loop, is written twice (`Complex_forms.both`): first it runs with floats for the
  powers, and at the first negative number, as at any exception, it runs again from its start with the powers as they are. Only one
  whose names all have known types, that changes no object and reads no iterator it was given, is (`semantic/real_loops.ml`).
- Not yet: an int or a float given to a parameter or a variable with the hint `complex` (write `complex(x)`), a complex number as a
  match statement's pattern, `complex` as a value that is called (but in `map(complex, xs)`), a class derived from it,
  `complex.from_number`.
- Cases: `tests/cases/complex_values.py`, `std_cmath.py`, `tests/vm/cases/dynamic_complex*.py`, `dynamic_cmath.py`.

## Exception groups

`ExceptionGroup`, `BaseExceptionGroup` and `except*`, with CPython 3.14's results: `message`, `exceptions`, `split()`, `subgroup()`,
`derive()` and its overrides, `add_note()`, `repr()`, the errors of the constructor, and the report of an uncaught one and
`traceback`'s text, the exceptions of a group in their frames.

- They are classes of the standard library, in dynamic code (`stdlib/snakehead_groups.py`), which a module that names one of them or has an
  `except*` imports (`compiler/ocaml/src/syntax/except_star.ml`); a program without them has nothing of it. That an `ExceptionGroup` is
  an `Exception` too is known by its name (`Hir.subclass`); its descriptor has both bases.
- A `try` with `except*` is written as one `except BaseException`, whose clauses ask a `Star` what each takes and which raises what is
  left. A clause's body is an `except` of its own, so that a bare `raise`, `sys.exception()`, `__context__` and a generator's
  `yield` in it are those of any `except`.
- The runtime holds a group's message and its exceptions beside the object's fields, for the report (`snakehead::group_begin`, `report.cpp`).
- Typed code: `except* T as e` gives an `ExceptionGroup`, or a `BaseExceptionGroup` where the module does not show each class of `T` to be
  an `Exception`; `e.exceptions` is a `tuple[BaseException, ...]`; `ExceptionGroup[T]` in a hint is `ExceptionGroup`.
- Not yet: a class derived from a group with its own `__new__` (one with an `__init__` and `derive()` is supported, and may take more
  arguments than two, for which CPython asks for a `__new__`); a second base of its own; `ExceptionGroup[T]` as a value.
- Cases: `tests/cases/exception_groups.py`, `tests/vm/cases/dynamic_except_star.py`, `dynamic_exception_group*.py`,
  `tests/expect/exceptions/group_report.py`.

## Lists

Besides `append`, `xs[i]` and `len`: `pop()`, `pop(i)`, `insert(i, x)` (the index clamped),
`extend(ys)`, `remove(x)` and `index(x)` (ValueError when absent), `count(x)`, `clear()`,
`reverse()`, `copy()`, `sort()` and `sort(reverse=True)` (CPython's sort, below); `xs + ys`, `xs * n`,
and `xs += ys` and `xs *= n`, which change the list itself (other names for it see the
change), as in Python; `del xs[i]`; `list(xs)`; `sorted(xs)`, `min(xs)`, `max(xs)`, `min(a, b,
...)` and `max(a, b, ...)` of one type (CPython returns the argument itself, so int and float
are not mixed). Without `key=`, `sort()`, `sorted()`, `min()` and `max()` of a list order what a
key may give (below), the missing key being the identity: a list of tuples of ints, floats,
strs and bools sorts in CPython's order. `remove`, `index`, `count` and `in` on dataclass elements compare
their fields ([classes.md](classes.md), "Classes").

- **Order**: `<`, `<=`, `>` and `>=` of two lists of one type (chains of them too), as
  CPython's `list_richcompare` orders them: the first position whose items are not equal
  (`py_eq`) decides, by the operator on those items; when one list is a prefix of the other,
  the lengths do (`snakehead::list`'s operators, `runtime/include/snakehead/dict.hpp`). The items
  are what a key may give, or lists of those (below), so a list of lists sorts, and `min()` and
  `max()` take lists (`max([a, b])`, `max(a, b)`). A float item is one of the
  container-comparison warnings (a nan is itself by its bits; "Warnings").
  `tests/cases/list_order.py`.

- Slices: `xs[a:b]`, and with a step `xs[a:b:c]`, `xs[::-1]` (bounds and step as CPython's
  `PySlice_AdjustIndices` takes them; an omitted bound is `nullptr` in the C++, a zero step a
  ValueError); `xs[a:b] = ys` (any length) and `xs[a:b:c] = ys` (as many values as positions,
  CPython's ValueError otherwise; `ys` may be `xs`); `del xs[a:b]` and `del xs[a:b:c]`.
- `key=None` is no key, for `sort()`, `sorted()`, `min()` and `max()`.
- **CPython's sort** (`runtime/include/snakehead/listsort.hpp`, a port of CPython 3.14.0's
  `listsort` in Objects/listobject.c, used under the PSF License Agreement, with the rest of CPython's LICENSE:
  `snakehead/runtime/LICENSE-CPYTHON`): Timsort with
  the powersort merge policy, its runs (a descending one reversed, its equal stretches first),
  binary insertion up to minrun, and the merges with galloping and `min_gallop`. It makes
  CPython's comparisons, the same number, in the same order, with the same operands (the
  runtime test `tests/runtime/listsort_counts.cpp` counts them against CPython's), so a float
  list with a nan, or nan keys, sort in CPython's order: `sort()`, `sorted()`, `key=` and
  `reverse=True`, which reverses the list, sorts it and reverses it again, as CPython does
  (equal elements keep their order). `min()` and `max()` walk the elements as CPython's
  `min_max` does (the first kept, replaced only by one that compares less, or greater), so a
  nan is the result only where it comes first. A tuple holding a nan, as an element or a key,
  is below. This settles SPEC.md 4.3 row 9 (the nan sort).
- `sort(key=f, reverse=...)` and `sorted(xs, key=f, reverse=...)`: the keys computed first, once
  each and in order, while the list is empty (CPython empties it during a sort: a key that looks
  at it sees no elements, one that adds to it is a ValueError), then CPython's sort by them. `f` is
  a lambda, a function, a function value, or `len`, `abs`, `str`, `int`, `float`, `ord`, `repr`
  or `str.lower` and the like (the compiler writes the lambda); a closure is passed as its
  struct, so it is not allocated. Keys are ints, floats, strs, bools, or tuples of them; a nan
  float key sorts in CPython's order (above). A tuple holding a nan, as an element or a key, for
  `min()` and `max()` too, is compared as CPython compares it, the first items that are not the same deciding, and a nan is the
  same as one of its bits (SPEC.md 4.3 row 8; `snakehead::detail::ordered`, `py_lt`; `tests/cases/nan_order.py`,
  `tests/runtime/nan_by_value.cpp`). Tuples with no float compare through `std::pair`'s and `std::tuple`'s own operators.
- `min(xs, key=f)`, `max(xs, key=f)`, `min(a, b, key=f)`, `default=` (of the elements' type, or
  `None` for objects): the key of each element once, in order; elements of any type.
- `sum(xs)` and `sum(xs, start)` of ints and of floats. Floats are added as CPython 3.12 and
  later add them: the start plus the first element, then Neumaier's compensated sum, its
  compensation added at the end when it is finite. `sum()` of floats needs a float start
  (`sum(xs, 0.0)`): without one it is a compile error (SPEC.md 4.3 row 6, option (b)), since of
  an empty list CPython gives back the int start, which a float result cannot hold.

A list of bools keeps its elements in a struct of one bool: `std::vector<bool>` packs them into
bits that no `bool&` can refer to.

**Elements are values** (SPEC.md 5.3 T7): `xs[i]`, `xs.unchecked(i)`, a tuple's `t[i]`, a
dict's `d[k]` (and `getitem_u64`) and a list's iterator give the element by value, never a
reference into the storage, which a resize or a `pop` would leave pointing at a stale slot.
`xs[i] = v` is `xs.set(i, v)` (`set_unchecked(i, v)` for a proven index), which runs the write
barrier itself; `xs[i] op= v` reads, combines and stores back with `set()`, as CPython's
`__getitem__` and `__setitem__` do, the container and the index evaluated once (`Lstmt`,
`AugIndex`); an element that changes in place (a list's `+=`, a set's `|=`) is changed and then
stored back. `d[k] op= v` looks the key up twice, as CPython does, except where the combination
runs no user code and raises nothing (`+ - *` of an int or a float, `& | ^` of an int, `+` of a
str) and `v` is a name or a constant: there `d.update(k, snakehead::aug_add{}, v)` looks it up
once, which is what may run under the dict's lock (SPEC.md 5.3 T7).

**Proven indexes** (`Semantic.Relations`; docs/design/relations.md). `xs[e]` on a list, a str, a
bytes or a bytearray compiles to `xs.unchecked(e)`, without the bounds check and the negative wrap,
where `0 <= e < len(xs)` is proven wherever it runs (a store into a list to `set_unchecked`); every
other index keeps its check, and its IndexError. What is known are linear inequalities between the
values of the function: from the conditions on the branch taken and `assert`, assignments, `//` and
`%` by a constant or a value above 0, `min` and `max`, the loops (`range()`, a loop over a list,
`enumerate()`, and for a `while` what holds at every pass), and what each operation does to a
length. So `lo` is proven after `if 0 <= lo and lo < hi and hi <= len(xs):`, and `mid` in a binary
search. The container may be a local, a field path (`self.items[i]`) or an element (`rows[y][x]`
under `x < len(rows[y])`). A call ends what is known of the lengths and fields it may change
(`Semantic.Touches`: found for each function of the program; a function value, a host function and
an object's `__str__`, `__eq__` or `__hash__` may change anything). An index proven to be inside from
one end or the other (`xs[-1]` of a list that is not empty) keeps the checked form, which then
cannot raise. `snakehead check --report=bounds FILE` lists each list index that keeps its check, with the
inequality that is not proven (`tests/checks`); `--report=relations` prints each proof (`tests/relations`).
In a build with `-X assert-ranges` each proven index, divisor, count and `pop()` is checked where it
runs.

## str

`str()` and `repr()` take what `print` shows, lists, dicts and tuples included, and `None`
(`print(None)` too).

Besides the first slice's methods: `upper`, `lower`, `capitalize`, `title`, `swapcase`,
`casefold`, and `isdigit`, `isdecimal`, `isnumeric`, `isalpha`, `isalnum`, `isupper`,
`islower`, `istitle`, `isprintable`, `isidentifier`, `isspace`, `isascii`, on any text with
CPython's results: full case mappings with the special casings (`'ß'.upper() == 'SS'`,
`'İ'.lower()`, `'ﬃ'.upper()`), the final sigma rule wherever CPython lowers a character
(`lower`, `capitalize`, `title`, `swapcase`), title-case digraphs (`'ǆ'.title() == 'ǅ'`).
`repr()` escapes what `isprintable()` rejects. `zfill`, `center`, `ljust`, `rjust` (a fill of
one character), `rfind`, `index`, `rindex`. `for ch in s` walks the code points.

A str holds UTF-8, and its positions are code points. `s[i]` of an ASCII str reads the byte. A str
of 32 code points or more that is not all ASCII keeps the place of every 16th (4 bytes each,
after its text; on a board, every 64th from 128), so `s[i]` and `s[a:b]` walk 16 at most, wherever `i` is. `s[i] == "c"`, `!=`, and
`s[i] in "abc"` of a literal compare the code point and make no str (`s.code_at(i) == U'c'`,
`snakehead::text_has`); a str compared with any literal, and looked for in one (`c == "("`,
`c in " \t"`), makes none of the literal. So a scanner may read `c = s[i]` and test `c`, or test
`s[i]` itself, which also saves the str `c` is (tests/cases/str_index_compare.py).

`find`, `rfind`, `index`, `rindex`, `count`, `startswith` and `endswith` within `s[start:end]`
(positions in code points, adjusted as CPython adjusts them), `startswith` and `endswith` of a
tuple of strs, `expandtabs`, `removeprefix`, `removesuffix`, `partition` and `rpartition` (an
empty separator is a ValueError), `replace` with a count, `split` and `rsplit` with `maxsplit`
(and `sep=None`: whitespace, the rest's trailing whitespace kept), `splitlines` (CPython's line
boundaries; `keepends`). Keyword arguments of `split`, `rsplit`, `splitlines`, `expandtabs` and
`replace` are taken. Slices with a step (`s[::-1]`) are in code points.

`fmt % args` with a literal `fmt`: each conversion (`d i u x X o e E f F g G s r c`, flags
`- + space # 0`, a width and a precision) becomes the f-string field it amounts to, over a tuple
written out, a tuple value (evaluated once, its items read in order) or one value; a wrong count
or type is CPython's TypeError, an error here. `%(name)s` conversions take a `dict[str, ...]`
(evaluated once; a missing key is a KeyError fault); mixing them with positional ones is
rejected. A `*` width or precision takes an int argument before the value (`"%*.*f" % (w, p,
x)`): the arguments are then evaluated first, in order, and the spec is made when the program
runs (`snakehead::percent_spec`: a negative width left-aligns, a negative precision is 0, as in
CPython). `%a` and `%c` of a str are rejected. `"...".format(args)` with a literal template:
numbered, automatic and named fields, `!r` and `!s`, specs with fields of their own, and lookups
in a field, `{0.x}`, `{p[1]}`, `{d[key]}`, `{0[1].name}` (an index of digits is an int, of a
list, a tuple, a str or a `dict[int, ...]`; another a str key of a `dict[str, ...]`, as CPython
reads it); the arguments are evaluated first, once each, in order (hidden locals where they
could have effects), as CPython evaluates them before formatting. `"...".format_map(d)` of a
`dict[str, ...]`: the template's named fields are `d`'s items (positional ones are CPython's
ValueError, an error here).

`str.maketrans(x, y)` gives a `dict[int, int]`, `str.maketrans(x, y, z)` a `dict[int, int |
None]`, `str.maketrans(d)` of a `dict[str, V]` or `dict[int, V]` a `dict[int, V]`;
`s.translate(table)` takes a `dict[int, V]` with `V` an int, a str, or a union of int, str and
None (`snakehead::str_translate`: an int beyond `range(0x110000)` is CPython's ValueError, a fault).
Unequal lengths and a str key of more than one character are CPython's ValueErrors (an error
here when both are literals).

The Unicode tables are `runtime/src/core_unicode.cpp` (and `snakehead/core/unicode.hpp`), generated by
`python tools/unicode_tables.py` (`--check` to compare) with CPython 3.14, so they match its
Unicode 16.0.0: every property and mapping is CPython's own answer for the character
(Case_Ignorable from where `lower()` puts a final sigma), never read from Unicode data files.
308 distinct records behind a three-level index up to U+E01EF, about 35 KiB in all.
`tests/cases/unicode.py` compares the methods with CPython over words in many scripts and over
whole blocks of code points (those Unicode 15 and 16 agree on, so CPython 3.12 in WSL gives
the same output); a run over all 1,114,112 code points matched CPython 3.14 when the tables
were made.

f-string format specs follow Python's mini-language, `[[fill]align][sign][z][#][0][width]
[,|_][.precision][type]`, for ints (`b c d o x X n` and the float types), floats (`e E f F g G n
%` and none), strs and bools (as ints, as `bool.__format__` does with a spec): `z` (a negative
float that rounds to zero loses its sign), `#` for floats (a point always; `g` keeps its
trailing zeros), and zero padding with a separator (the zeros grouped too, as CPython groups
them). The compiler checks a written spec as CPython would and rejects it with CPython's reason;
the runtime's `format_int`, `format_float`, `format_str` and `format_bool` write it. A spec with
fields of its own (`f"{x:{w}.{p}f}"`) is made when the program runs, after the value, and
checked then (CPython's ValueError and message).

## bytes and bytearray

`bytes` and `bytearray` follow CPython 3.14's behaviour and messages. A `bytes` is an
immutable heap object laid out as a str is (`snakehead::BytesObject`: its length, then its bytes
and a NUL, so a `char *` of snakehead.ffi can point into it; the empty one is a null
handle). A `bytearray` is a growable buffer held by reference (`snakehead::ByteArrayObject`, a
`HeapVec<std::uint8_t>` as a list's typed array holds its elements). Both are in
`runtime/include/snakehead/bytes.hpp` and `runtime/src/bytes.cpp`; the checker's part is
`compiler/ocaml/src/semantic/bytes_check.ml`.

- **Literals**: `b"..."` with every escape the parser takes.
- **Constructors**: `bytes()`, `bytes(n)` (zeros; a negative `n` is CPython's ValueError, a
  fault), `bytes(xs)` of a `list[int]`, a tuple display or a `range()` (a byte outside
  `range(256)` is a ValueError fault), `bytes(b)` of a bytes or a bytearray, `bytes(s, encoding)`
  and `bytes(s, encoding=..., errors="strict")`; `bytearray(...)` alike. `bytes.fromhex(s)` and
  `bytearray.fromhex(s)` (CPython's whitespace rules and messages).
- **`n.to_bytes(length=1, byteorder="big", *, signed=False)`** of an int of any size (or a bool), with
  CPython's errors (`snakehead::int_to_bytes`). `int.from_bytes(b, byteorder="big", *, signed=False)` of a
  bytes, a bytearray or a list or tuple of ints (`Bytes_check.int_from_bytes`). Of a slice
  `b[i : i + n]` of a bytes, `n` 1 to 8 and the order a constant, it is one read of the word where the bytes are all there
  (`Bytes_check.word`; a test that goes where it is proven: design/hir-opt.md), and the call as written elsewhere.
- **Operations**: `len`, indexing (an `int`; IndexError fault), slicing with or without a step
  (the same type), `for x in b` (ints), `in` of an int or of a bytes-like part, `==`, `!=`, `<`,
  `<=`, `>`, `>=` and chains (bytes and bytearray compare with each other, byte by byte), `+` (the
  left operand's type), `*` by an int on either side, truth, `hash` of a bytes (CPython's
  SipHash13 of the bytes, with the process's secret as a str's, below; a bytearray
  is unhashable, an error), `repr`, `str` and `print` (`b'...'`, `bytearray(b'...')`, quotes
  chosen as CPython chooses them), `!r` and `{}` in f-strings, `list(b)`.
- **bytearray changes**: item assignment (`set()`: an int outside `range(256)` is the ValueError
  `byte must be in range(0, 256)`, the index CPython's IndexError), `ba[i] += n` (read as an int,
  written back through the same `set()`: a byte does not wrap), slice assignment with or without a
  step (an extended slice of another length is CPython's ValueError), `del ba[i]`, `del ba[a:b:c]`,
  `append`, `extend` (a bytes, a bytearray or a list of ints), `pop`, `insert` (clamped, as
  CPython clamps it), `remove`, `clear`, `reverse`, `copy`, `+=` and `*=` in place. On a `bytes`
  each of these is an error (CPython's TypeError or AttributeError); `b += x` and `b *= n` of a
  bytes make a new one, as in CPython.
- **Methods** of both: `decode`, `hex`, `find`, `index`, `count`, `startswith`, `endswith` (each
  with `start` and `end`, positions adjusted as CPython adjusts them; a part may be an int),
  `split` (whitespace, or a separator; `maxsplit`), `join` of a `list[bytes]` or
  `list[bytearray]`, `replace` (a count; an empty `old`), `strip`, `lstrip` and `rstrip` (with
  bytes to strip or none), `upper` and `lower` (ASCII only, as CPython),
  `translate` (a table of 256 bytes, or a literal `None`, and the bytes to delete; its table by
  `bytes.maketrans` or `bytearray.maketrans`). `str.encode`.
- **Sizes**: `bytes(n)`, `bytearray(n)`, `b * n`, `ba * n` and `ba *= n` follow SPEC.md 4.3's
  memory rule (`check_request`): `b * n` past 2**63 - 1 bytes is
  CPython's `OverflowError: repeated bytes are too long`, `bytes(n)` within 33 bytes of it
  `OverflowError: byte string is too large`; above 2**60 bytes a `MemoryError`.
- **Codecs**: utf-8, ascii and latin-1, by any of CPython's spellings and aliases, looked up as
  CPython's codec registry looks them up: lower case, `encodings.normalize_encoding`, then
  `encodings.aliases` (the name, then with each `.` a `_`), then the codecs' module names
  (`Bytes_check.codec_of_name`, and `codec_named` in `runtime/src/bytes.cpp` for a name given
  when the program runs). A non-ASCII character in a name counts as a letter, which is dropped
  (CPython takes a non-ASCII character that is not a letter or a digit as punctuation).
- **The codec's name and `errors`**: any str, in `str.encode`,
  `bytes.decode`, `bytearray.decode`, `bytes(s, encoding, errors)` and `bytearray(...)`.
  - A literal name the runtime has, with `errors` "strict" or none, is resolved when compiling:
    the codec's own encoder or decoder is called, with no lookup when it runs.
  - A computed name or errors is looked up when the program runs (`snakehead::encode_named`, `decode_named`), as CPython does: a
    NUL in the name or the errors is its ValueError (`embedded null character`); an unknown
    name its LookupError (`unknown encoding: NAME`); the error handler is looked up only when
    the codec meets an error, and an unsupported one is then the LookupError of an unknown
    handler (`unknown error handler name 'NAME'`), in place of the codec's error. Each is
    catchable.
  - The handlers "strict" (the default), "ignore", "replace", "backslashreplace",
    "surrogateescape" and "surrogatepass" are applied,
    for a literal `errors` too (which is compiled to the named path): "ignore" drops
    the bytes or characters of the error range; "replace" writes one U+FFFD for a decode error,
    and one `?` per character for an encode error; "backslashreplace" writes the `\xNN` of each
    byte of a decode error, or each character's code point of an encode error (`\xNN`,
    `\uNNNN` or `\UNNNNNNNN`). A run of code points is one encode error, as in CPython's message.
  - A literal name the runtime does not have is an error, as is one holding a NUL:
    CPython may have that codec (utf-16), and telling its names
    apart would need their list in the compiler (`tests/rejects/bytes_unknown_encoding.py`).
  - A literal `errors` naming a handler the runtime does not have is an error. A computed
    `errors` gets a `cpython-may-diff` warning ("Warnings" in differences.md):
    `tests/warnings/codec_errors.py`.
  - Differences from CPython: CPython's other codecs (utf-16, cp1252, ...) are unknown here, so
    a computed name of one raises LookupError (`unknown encoding`) where CPython encodes, and
    its non-text codecs (rot13, base64) give CPython's other LookupError text; a computed
    `errors` naming one of CPython's other handlers ("xmlcharrefreplace", "namereplace", ...)
    raises LookupError where the codec meets an error, where CPython applies it
    (`tests/expect/bytes/error_handler_unsupported.py`).
- **Decoding and encoding errors**: decoding errors are CPython's UnicodeDecodeError (`'utf-8'
  codec can't decode byte 0xff in position 1: invalid start byte`, the range of bytes for a
  truncated sequence), encoding errors its UnicodeEncodeError (`characters in position a-b` for a
  run). Both are catchable, as the other built-in errors are (their args are the message alone,
  not CPython's five items yet). Their own attributes are CPython's: `encoding`, `object` (the
  bytes decoded, the str encoded: the whole of it), `start`, `end` (in bytes, in code points) and
  `reason`, which the codec stages with the message and the fault puts into the object
  (`detail::stage_unicode_error`, `UnicodeError`'s fields; print()'s strict stdout too).
  `UnicodeEncodeError(encoding, object, start, end, reason)` made by the script takes them from
  its five arguments; one made otherwise has none, and reading one raises TypeError
  (`tests/cases/unicode_error_attributes.py`). They are read, not assigned.
- **Typing**: `bytes` and `bytearray` in annotations, lists, dict values, dict keys (bytes;
  hashed and compared by content), unions (`str | bytes`, narrowed by `isinstance` and by
  `case bytes():`) and as bounds and constraints of a type parameter (`def join[T: (str, bytes)]`):
  `tests/cases/bytes_unions.py`.

**memoryview** of a `bytes`, a `bytearray`, an `mmap` or a `memoryview`, of one dimension and of ints (`stdlib/snakehead_memoryview.py`;
[design/span.md](design/span.md), section 3).
- Items, stores, slices and their assignment without a copy of the rest, `len`, iteration, `in`, `==` and `!=` also with a `bytes` or a `bytearray`,
  `hash` of a read-only one, `tobytes`, `tolist`, `hex` with a separator, `index`, `count`, `toreadonly`, `release`, `with`, and the attributes.
  Results and messages are CPython 3.14's (`tests/cases/memoryview_bytes.py`).
- Taken where a bytes-like object is: `bytes(v)`, `ba += v`, `ba[a:b] = v`, `b.find(v)`, `int.from_bytes(v)`. That copies the bytes of a
  bytearray's view.
- A view of a bytearray follows it when it is resized, where CPython raises `BufferError` ([differences.md](differences.md)).
- `cast` between bytes and ints of a size (`b B h H i I l L q Q n N`), in one dimension: `v[i]` is an `int`. A view of floats, characters or bools
  raises `NotImplementedError` (`tests/cases/memoryview_cast.py`).
- `struct`'s `unpack`, `unpack_from` and `pack_into`: of a view of a `bytes` in place, of a bytearray's view the format's bytes are copied first
  (`tests/cases/struct_memoryview.py`).
- A file's `write()` and `readinto()`, `os.write`, `os.pwrite`, `Path.write_bytes`, and the data of `hashlib`, `zlib`, `gzip`, `bz2`, `lzma` and
  `binascii`: a `bytearray` or a view is taken where a `bytes` is, and copied at the call (`tests/cases/io_memoryview.py`).
- Not yet: a slice with a step, a view of an `array.array`, `iter_unpack`, and dynamic code.

**Left out** (each an error that says so):
- the buffer protocol (snakehead.ffi's `from_buffer` lends a bytearray's bytes to C without a copy);
- the other error handlers, codecs other than the three (above);
- a union that holds a `bytes` as a dict key or a set element, a tuple key, `sorted`/`min`/`max` of
  bytes values, a job's argument (`submit()`: not sendable yet; a bytes constant may be
  read by a job, as a str one);
- `startswith`/`endswith` of a tuple, `hex(sep)`, `int(b)` of a bytes, `%` formatting of bytes,
  and the other methods (`rfind`, `rindex`, `partition`, `rsplit`, `splitlines`, `center`,
  `isdigit` and the other tests, `title`, `zfill`, ...);
- a bytes or a bytearray where a `list[int]` is expected (they are taken where an argument is
  a bytes-like object; `list(b)` converts).

With snakehead.ffi a `char *` argument takes a `bytes` (a pointer to the object's NUL-terminated
data), and `ffi.from_buffer` lends a bytearray's bytes for C to write ([hosts.md](hosts.md)).

## Tuples

A pair is a `std::pair`, a longer tuple a `std::tuple`. `t[k]` with a constant `k` (negative
from the end) is the item, of its own type (`std::get<k>(t)`); an index known only when the
program runs needs items of one type (`snakehead::tuple_index`: an IndexError fault past either
end).

**Unpacking** (`a, b = t`, `[a, b] = t`) takes a tuple (or a NamedTuple) of as many items. Its
targets may be fields, items and nested tuples as well as names (`self.x, self.y = x, y`,
`xs[i], xs[j] = xs[j], xs[i]`, `a, (b, c) = v`, `for i, (a, b) in ...`, in comprehensions too):
the checker unpacks the value into hidden locals (`Context.Hidden.unpacked`) and then assigns
each target from left to right, its own operands (an object, an index) evaluated when it is
assigned, which is CPython's order. A name given twice (`_, x, _ = f()`) keeps the last value
(`tests/cases/unpack_same_name.py`). In `__init__` a field assigned so is declared as by
`self.x = v`. **Chained assignment** (`a = b = v`) evaluates `v` once into a hidden local
(`Hidden.chained`; a constant is assigned as itself) and assigns the targets from left to
right; an empty container there (`a = b = []`) is rejected, since its type would come from
neither target.

**A value whose length is known only when the program runs** (`w, h = s.split("x")`,
`A, B, C = range(3)`; a list, a `tuple[T, ...]`, a dict, a view, an iterator) is counted before the
first name is assigned (`Check.unpack_counted`), with CPython's ValueErrors (`too many values to
unpack (expected 2, got 3)`; without the count for an iterable that does not tell its length, of
which one item past the names is taken). A str is rejected, as mypy does.
`tests/cases/unpack_counted.py`.

**Starred targets** (`first, *rest = xs`, `*init, last = xs`, `a, *mid, z = t`; in a `for`, a
comprehension and a nested tuple too): the starred name takes the list of the items the other
targets leave (`Check.assign_starred`). The value is held in a hidden local
(`Hidden.unpacked_whole`): a list as it is, a `tuple[T, ...]`, an iterator, a dict (its keys), a
`range()` as the list of all its items, which CPython takes too. Fewer items than the other
targets need are CPython's `ValueError` (`not enough values to unpack (expected at least 2, got
1)`), before anything is assigned. Of a fixed tuple the items are known when compiling: too few
are a compile-time error, and the starred name's list is a list display of its items, so they
need one type, as a display's do (mypy joins others to `object`), and none at all needs the
name's type declared. A str is rejected, as mypy does (`str-unpack`), and a NamedTuple is not
supported yet. Dynamic code unpacks at run time (`unpack:1*2`: one target before the star, two
after). `tests/cases/star_targets.py`, `tests/cases/star_targets_module.py`,
`tests/vm/cases/dynamic_star_targets.py`, `tests/rejects/unpack_starred_*.py`.

**None in a display** (`[1.5, None]`, `{"a": None, "b": 1}`, `[("a", 1.5), ("b", None)]`): where nothing
gives the type of a list or of a dict's values, its items' is the first's (float for ints and
floats, of objects their nearest common base class), and a None written among the items or, for tuples
of one length, in one of their places makes that place `T | None`, `T` the others' type, as mypy
joins them (`Check.optional_items`; `tests/cases/none_in_displays.py`). A place that is None
everywhere still needs a hint.

**Stars in a list display** (`[a, *xs, b]`): a new list of the first items, extended by each part where
it is written (`Check.starred_list`): a list a star names as it is, what any other iterable a `for`
loop takes gives. Without a type expected, every part must fit the element type of one of them (no int
becomes a float: annotate the variable). A star in a set or tuple display is not supported.

`tuple(x)` makes a tuple of a list's items as they are then (`snakehead::to_tuple`, which
copies them: a later change to the list does not reach it), of another iterable's (below), and of
a tuple itself (the same value, as CPython gives it); `tuple()` is `()`.

**`list(x)`, `tuple(x)` and `set(x)` take any iterable** but a set (its order: "Dicts and sets"):
a `range()` and an iterator the checker sees without checking the argument (a generator's call,
`map()`, a local) by the comprehension that takes their items; an iterator any other expression
gives, held in a hidden local first (`Check.items_taken`); a str's code points; a fixed tuple's
items as a list display of them (evaluated once; its items need one type, as the display's).
`sorted()`, `sum()`, `min()`, `max()` and `frozenset()` take a `range()` the same way.
`tests/cases/from_iterables.py`.

`x in t` of a fixed tuple of one item type
compares `x` with each item by `==` (`snakehead::py_contains`); a tuple of several item types
is rejected, and a u64 is not looked up there yet. The order comparisons `<`, `<=`, `>`, `>=`
of two tuples of one type compare the items in turn (`std::pair`'s and `std::tuple`'s
lexicographic order) when the items are ints, floats, strs, bools or such tuples; a float item
is one of the container-comparison warnings (a nan; "Warnings"). Concatenation `t + u` of two
fixed tuples is their items joined in order, of any item types (`snakehead::tuple_concat`: a
`std::tuple_cat`, a two-item result made a `std::pair` as a fixed two-item tuple is).
`len(t)` and `bool(t)` of a fixed tuple are constants (its length is its type's), where `t` is a
name, a field or a literal of such reads (`len((1, 2))`, `bool(())`; another expression is
rejected for now, since its evaluation would be left out; `tests/cases/tuple_len_truth.py`).
`tests/cases/tuple_values.py` and `tuple_concat.py` cover these, `tests/rejects/tuple_*.py` the
rejects.

## Dicts and sets

Keys and elements are ints, floats, strs, bools, Enum members, fixed-width numbers, or tuples of
them (nested too), objects (by a `__hash__` of their own, or by identity: Classes) and frozen dataclasses, and
some unions (Unions).
A dict keeps insertion order, so its hash (`hash_key`) needs only to agree with equality: `-0.0`
and `0.0` are one key, as in CPython. **A set keeps CPython 3.14's table** (`Objects/setobject.c`:
`snakehead::detail::SetTable`, under `set` and `frozenset`), slot for slot: its sizes, probes,
dummies and growth, how each operator builds its result, with `hash()`'s values
(`detail::element_hash`). So `print(s)`, `str(s)`, `repr(s)` and f-strings show a set in CPython's
order, `set()` and `frozenset()` when empty; an element's `__hash__` runs once an operation and
its `__eq__` only against elements of the same hash that are not the same object. A display of
three constants or more is one frozenset constant CPython merges into a new set, another order
than adding them gives (`Check.set_display`, `snakehead::set_constant`). Equal constants of a
module are one object there, the first one compiled (a nested function's before those of the code
around it), so `{1, 9, 17}` can show the order of a `{17, 9, 1}` elsewhere in the file:
`Ast_walk.shared_sets` finds that one. Two are equal when what is left in them is: the first of
equal elements (`{0.0, -0.0, 1.0}` keeps `0.0`), of the same types, constant expressions folded
(`Ast_walk.const_value`). (differences.md: a module CPython loads from a `.pyc`.)
`set(d)` of a dict sizes the table for its keys first (`set_of_keys`), calling each key's
`__hash__` again, where CPython reads the hash the dict keeps. The table costs memory for this
order: a slot is 16 bytes (the hash and the element's index) beside the elements, so a set of
1,000,000 ints peaks at 99 MB, against 73 MB for a dict's table over the same elements. A str hashes with a random
secret, as CPython's (Built-in functions), so a set of strs prints in another order at each run, and printing one warns (`cpython-may-diff`). Under one seed for both it is the order
CPython gives it (but where CPython builds a set constant anew because one of its strs is interned already, whose order can be another:
the same elements collide in another turn). A set of plain Enum
members, IntEnums, Flags or objects is not printed yet: their hashes here are not CPython's. A
program still walks a set through `sorted()` only (SPEC.md 3.1). `tests/cases/set_text.py`,
`set_order.py` (random changes), `set_dunder_calls.py`, `set_constants_shared.py`. A nan key or element (alone
or in a tuple) is found by its bits, as PyPy finds it: CPython finds one only as the same float object, which
compiled code cannot tell (`snakehead::detail::same_float`; `nan_containers.py`, `nan_containers_dynamic.py`).

A dict's methods are `d[k]`, `d[k] = v`, `del d[k]`, `k in d`, `len(d)`, `d.get(k, default)`,
`d.pop(k)`/`d.pop(k, default)`, `d.popitem()`, `d.setdefault(k, v)`, `d.clear()`, iteration over its keys and
`d.items()` in a `for`. Also `d.get(k)`, None when the key is absent (`snakehead::dict::
get_or_none`: the value type's null pointer where it is an object, else a `T | None` union in a
std::variant, so only a value type that `Types.union_ty` admits; of a union value type, that union
with None, `tests/cases/dict_get_union.py`); `d.get(k, None)` is the same, and `d.pop(k, None)` gives that type too (`pop_or_none`), where the
values may not be None themselves (`tests/cases/dict_pop_none.py`), `d.update(other)` (another dict's entries copied in, in its order) and `d.copy()` (a
new dict). A set's are `s.add`, `s.remove`, `s.discard`, `s.clear`, `s | s2`, `s & s2`, `s - s2`
and `sorted(s)`. A list, a set, a frozenset or a `tuple[T, ...]` makes a set (`set(xs)`, a copy
for a set; `snakehead::set_of`), `set()` and `dict()` are empty where their type is annotated,
and `dict(d)` copies a dict. A dict display may unpack another dict (`{**d, "k": v}`): each
unpacked dict is copied where it stands and its entries merged in source order, a later key
winning, as CPython's display does (`snakehead::dict_merged`; `tests/cases/dict_unpack.py`).

**Dict views**. `d.keys()`, `d.values()` and `d.items()` outside a
`for` are values of their own types, typeshed's `dict_keys[K, V]`, `dict_values[K, V]` and
`dict_items[K, V]` (`Hir.TDictView`), as ty and mypy type them: C++ values
`snakehead::dict_keys<K, V>`... (`dict::keys_view()`...) holding the dict's heap object, so they are
live, as CPython's: a key added after the call is in the view. `len()`, truth, iteration (a `for`
over a view value uses the dict's iterator, which faults with CPython's `RuntimeError`,
"dictionary changed size during iteration", when the dict's size changed meanwhile, and "keys
changed" only for an entry found after as many as it had at the start, as CPython's dictiter),
`in`
(a keys view is the dict's lookup; a values or items view searches its elements, a value
compared by `==`), `print`/`str`/`repr`/f-strings (`dict_keys(['a'])`, as CPython's repr), and
`==` as CPython compares them: a keys or items view as a set, with a view of its kind, a `set` or a
`frozenset` (`snakehead::view_eq`), a values view by identity (each call makes a new view with a
serial of its own, so `d.values() == d.values()` is `False` and `vs == vs` is `True`). A keys or
items view takes `&`, `|`, `-` and `^` with a view of the same elements, a set or a frozenset,
giving a new `set` (both operands made sets first; `set ^ set` is supported for it). What takes
all the elements at once (`list()`, `tuple()`, `sorted()`, `set()`, `frozenset()`, `sum()`,
`min()`/`max()`, `str.join()`) takes the view's list (`dict_keys::list()`, one allocation:
`list(d.keys())` makes the one list CPython makes). The lazy consumers, `iter()`, `zip()`, `map()`,
`filter()` and `enumerate()` outside a `for`, take the dict's own iterator
(`snakehead::iter_view`), and `reversed()` walks the entries from the last
(`snakehead::reversed_view`; of the dict itself, `reversed(d)`, its keys), both live with CPython's `RuntimeError` when the dict changes size
between two steps (`for x in enumerate(d.items())` and the other `for` forms loop over the dict
itself, no iterator made). Indexing a view, `append()` and the other list methods are compile-time errors with
mypy's messages; `isdisjoint()`, `.mapping`, `is` between views and `==` with other types (a list:
CPython's `False`) are not supported by Snakehead yet. A view has no name in `typing` (typeshed's
classes are private), so a hint cannot name one: `snakehead annotate` leaves such a variable or
field unwritten (`KeysView[K]` and the other abstract types are not supported yet). `for k in
d.keys()`, `for k, v in d.items()` and `sorted(d)` are what they were: loops over the dict itself,
no view made (`tests/cases/dict_views.py`). A dict itself where its keys are taken at once
(`list(d)`, `tuple(d)`, `set(d)`, `sorted(d)`, `min(d)`, `max(d)`) gives its keys view's list, a
snapshot in the dict's order (`tests/cases/dict_keys_taken.py`).

Dicts and sets cross the host boundary as themselves, without a copy (The host API and the
project file; SPEC.md 5.2 B13–B16).

`==` and `!=` on lists, dicts and tuples compare item by item, on sets by their elements (the
same size, and each element of one in the other), as CPython compares them
(`snakehead::py_eq`). Two items are compared as CPython's identity check and `==` do (`snakehead::item_eq`), a nan
by its bits: `[x] == [x]` is True of a nan `x`, and so is `[float("nan")] == [float("nan")]`, in PyPy too, where CPython has two objects.
`in`, `index()`, `count()` and `remove()` take a nan so too.

## Built-in functions

Besides those of the sections above (`print`, `len`, `abs`, `int`, `float`, `str`, `repr`,
`bool`, `ord`, `chr`, `sorted`, `min`, `max`, `sum`, `any`, `all`, `isinstance`, `next`), with
their facts in `Builtin_facts` (`tests/cases/builtins_more.py`):

- `print(..., sep=s, end=e)`: strs (or None, the default), evaluated after the values in the
  order written (`snakehead::print_with`, `print_stderr_with` with `file=sys.stderr`). Every
  argument is evaluated first, then each value is converted to its text in order (its `__str__`
  where its class has one), as CPython does: where a conversion comes before an argument that
  can have effects, the values are held in hidden locals first
  (`tests/cases/print_argument_order.py`). The text
  goes to the stream as it is, so a line may be written in parts (`end=""`); a line sink
  (`set_line_sink`, a host collecting each thread's lines) gets a line once its newline is
  written. In the browser build without node each write is shown as a line of its own.

- `round(x)` of a float is an int, a half to even (nan a ValueError, an infinity an
  OverflowError, and with `int = 64` a value beyond 64 bits too: a conversion); of an int, the int.
  `round(x, n)` of a float is x correctly
  rounded to n decimal places on its exact binary value, a half to even, as CPython's
  `double_round` gives it (`round(2.675, 2)` is 2.67); the runtime takes the exact decimal
  expansion and reads the rounded digits back (`snk_float_round`, `runtime/src/core_number.cpp`).
  `round(n, k)` of an int rounds to a multiple of `10 ** -k`, a half to even; with `int = 64` a result
  beyond 64 bits wraps modulo 2**64, as int arithmetic does (CPython gives a bigger int; SPEC.md 8.1 item 20). `round(x, None)` is `round(x)`.
- `divmod(a, b)`: `(a // b, a % b)` of ints, or of floats where either is one, by the same
  rules (and faults) as `//` and `%`.
- `pow(a, b)` is `a ** b`; `pow(a, b, m)` of ints is computed modulo m (64-bit products done in
  128 bits, or by doubling where there is no 128-bit division), a negative b through a's
  inverse modulo m as CPython 3.8 does, the result of m's sign; m 0 and a base with no inverse
  are ValueErrors. Floats with a modulus are rejected (CPython's TypeError).
- `id(x)` of a value with an identity of its own, as `is` compares it (SPEC.md 3.6 N9): an
  object of a class (not a value struct or a NamedTuple), a list, a dict, a set or a bytearray,
  whose identity number it gives (`snakehead::id_of`, `snakehead::gc::identity`), the same for
  the object's life, as CPython's. It is not the object's address: the collector numbers an
  object at the first ask (an odd number, from a table of the object's heap with no lock), so
  that a collector that moves objects keeps it; an object in its function's frame, which never
  moves, gives its address (even). `id()` of a value that is no heap object here (an int, a float, a str, a bytes, a
  tuple, a frozenset, a value struct), and of one that may be None, is not supported yet
  (`tests/cases/id_identity.py`, `tests/rejects/id_of_*.py`).
- A bool where CPython takes its int (bool derives from int): `True + True`, `2 * flag`,
  `-flag`, `+flag`, `~flag`, `int(flag)`, `float(flag)`, `abs(flag)`, and a bool compared with
  ints and floats or ordered (`5 > 3 == True`, `False < True`) compute with its int 1 or 0
  (`Builtins.bool_int`) and give an int (a float), as in CPython; `&`, `|` and `^` of two bools
  stay a bool. `~flag` warns (cpython-diff): CPython 3.14 also prints a DeprecationWarning there.
  A bool stored where an int is expected stays rejected (a compiled int cannot keep it a bool,
  SPEC.md 8.1 item 38; `tests/cases/bool_arithmetic.py`).
- `hex(n)`, `bin(n)`, `oct(n)` are `f"{n:#x}"` and so on; `format(x)` and `format(x, spec)` are
  `f"{x}"` and `f"{x:spec}"`, a spec that is not a literal read when the program runs (an
  invalid one CPython's ValueError, a fault).
- `hash(x)` gives CPython 3.14's values on a 64-bit platform: ints modulo the Mersenne prime
  `2 ** 61 - 1` with their sign, floats by their exact value (`hash(2.0) == hash(2)`), infinities
  +-314159, tuples by CPython's xxHash-based combination, frozensets by its shuffled exclusive
  or, a plain Enum member by its name's hash, an IntEnum or StrEnum member by its value's, an
  object by its own `__hash__` (-1 made -2, as CPython makes it). `hash()` of a nan is
  made of its bits (SPEC.md 4.3 row 7): CPython hashes the float object's
  identity, which compiled code has not.
  **A str and a bytes are hashed as CPython hashes them** (SipHash-1-3, of a str's code
  points as CPython stores them, one, two or four bytes each), **with a secret that is random for each process**: a
  program printing a str's hash gives another number each run, here and there. `SNAKEHEAD_HASH_SEED=N` (0 to
  4294967295) gives the values CPython gives under `PYTHONHASHSEED=N`, and `snakehead build --config build.hash-seed=N` builds the
  seed in ([Options](options.md#the-seed-of-the-hashes)). `tests/corpus_test.py` runs both with the seed 0. A microcontroller's and a WebAssembly build have that seed.
  These are the hashes `hash()` gives, and sets; a dict of plain keys keeps its own, of another secret, which no
  program sees ([design/core-tables.md](design/core-tables.md)).
- `issubclass(C, B)` of class names (a class is not a value in compiled code) is answered when
  the program is compiled; `issubclass(C, (B, D))` too. Anything else is rejected.
- **`next(e for x in xs if c)`**, with a default or without: the loops, left at the first element
  (a comprehension of its own kind, `Check.next_of_genexp`), StopIteration or the default where there
  is none. CPython evaluates the first iterable, then the default, then runs the loops. Where the
  default is neither a constant nor a local this function alone assigns, the iterable is held in a
  hidden local first (`Check.hold_iterable`); an iterator made in the expression (a generator's
  call, an object with `__iter__`) cannot be, and is a compile-time error: assign it to a variable.
  Not in a module of dynamic code yet.
- `iter(xs)`, `reversed(xs)`, `map(f, xs, ...)`, `filter(f, xs)`, `zip(xs, ...)` and
  `enumerate(xs, start)` give iterators: script-heap
  objects with a generator's protocol (`snakehead::Iterator<T>`), so they are `Iterator[T]` values
  wherever a generator is one: in a `for` loop, `next()`, as an argument or a field, and in the
  builtins that take every element (`list`, `set`, `frozenset`, `sorted`, `sum`, `min`, `max`,
  `any`, `all`, `str.join`), which take them through the comprehension that collects them. So
  do generators: a generator call, or a generator (any `Iterator[T]`) held in a local or in a
  field of self or of a local (`sorted(g)`, `list(self.items)`); an iterator given by another
  expression (a method's result) is taken by `list()`, `tuple()` and `set()` ("Tuples"); for the
  other builtins assign it to a local first.
  - An Enum's class is the list of its members where one of these takes an iterable (`list(Color)`,
    `sorted(Color, key=...)`, `zip(Color, xs)`, `enumerate(Color)`, `reversed(Color)`, `[*Color]`,
    `itertools.chain(Color, xs)`). `sorted()`, `min()` and `max()` of IntEnum or StrEnum members
    need no key: they go by the values. `xs.extend(Color)`, `xs += Color` and `a, b = Color` are
    not supported yet: write `list(Color)` in the first two.
  - `iter()` of a list follows CPython's list iterator (it sees appends, and stays at its end
    once it got there); of a str, its code points; of a generator, the generator. `for x in
    iter(xs)` is `for x in xs`.
  - `reversed()` of a list follows CPython's reverse iterator (it stops where its index is no
    longer in a list that shrank); of a str, its code points backwards. `reversed(range(...))`
    is supported only in a `for` loop (or a comprehension's), where it counts down from the
    range's last value (`snakehead::range_last`), its start read once.
  - `map()` takes a function value, a lambda, or a built-in of one argument (`map(str, xs)`,
    `map(str.upper, words)`, as the lambda calling it), whose parameter types are the
    sources' element types; several sources stop at the shortest, taken in order as CPython
    takes them. `filter(None, xs)` keeps the elements that are true; a function's result is
    tested as a condition is. What the function raises comes out of the loop or `next()`
    (Effects: resuming a map's iterator may raise what its function's type may).
  - `zip()` (`snakehead::zip_iter`) gives tuples of its sources' elements, taken in order, and
    stops at the first source that ends (an element taken before it from an earlier source is
    dropped, as in CPython); `strict=` is for dynamic code
    alone yet. `enumerate()`
    (`snakehead::enumerate_iter`) gives `(count, element)` pairs, its `start` (positional or
    `start=`) an int. **`for t in enumerate(xs, start)`**, in a loop or a comprehension, makes no
    iterator: it is a loop over `xs` itself (any `for` source: a range, a dict's view, a
    generator...) with a hidden count (`Context.Hidden.count`) assigned with each element and
    increased before the body runs; a `start` that runs code (other than a constant or a name)
    keeps the iterator, which evaluates it after `xs` as CPython does. `dict(it)` of an iterator
    of pairs (`dict(zip(keys, values))`, `dict(enumerate(xs))`) is the dict comprehension taking
    them.
  - Sources are lists, strs and iterators (a dict and a set are rejected: loop over a dict, sort
    a set). A loop that lets go of a map or filter closes the generators it made itself
    (`map(f, gen())`), so their `finally` runs as CPython runs it when the map is dropped; one
    held elsewhere (`map(f, g)` with `g` a local or a field) is borrowed (`snakehead::borrow`) and
    stays open. A loop over an iterator that owns no generator (a list's, a map of lists) has
    no closing guard.
- `frozenset[T]` (`snakehead::frozenset<T>`, the set's table behind a handle no method changes) is
  hashable, so a dict key or a set's element (its key hash is an exclusive or of its
  elements', which no order changes). `frozenset()` (of a type annotated), `frozenset(xs)` of a
  list, a set, a str, a generator expression or an iterator; `len`, `in`, truth, `==`, `!=`,
  `<=`, `<`, `>=`, `>` (subsets), `| & - ^`, `union`, `intersection`, `difference`,
  `symmetric_difference`, `issubset`, `issuperset`, `isdisjoint` of one other frozenset, and
  `sorted()`. Like a set it is not iterated in its own order; it prints as a set does
  (`frozenset({1, 2})`), in a KeyError's message too.

## Fixed-width types

`from snakehead.types import i8, i16, i32, i64, u8, u16, u32, u64, f32, f64` (SPEC.md 3.3; `from snakehead
import` gives the same). In CPython
they derive from `int` and `float` (`cpython-compat/snakehead`), so the program runs unchanged and mypy
checks it. A value of one is stored in its width:

- fields (of classes and dataclasses, frozen value ones too), list elements, locals,
  parameters and results, constants, and host API parameters and results (`counter.scale`);
- **the integer types wrap**: `+ - * // % & | ^`, unary `- + ~` and
  `<< >>` of one keep its type and wrap modulo its width, with nothing to check
  (`Check.fixed_binop`, lowered to `snakehead::fixed_add<T>` and the rest in `core.hpp`). The
  other operand is the same type or an int, on either side; a shift takes the type of its left
  operand and an int count (`int << u8` is an int). `/`, `**` and a float operand give what the
  int they read as gives. Two widths do not mix (rejected: convert one). `x += 1` on an `i32`
  target keeps the `i32`;
- storing an `int` is explicit, as mypy requires: `i32(x)` keeps `x` modulo the width, the same
  as `wrap_i32(x)` (`WrapFixed`; a constant is wrapped by the compiler). A literal above
  2**63 - 1, up to 2**64 - 1, is accepted as the argument of `u64(...)` (bitboard masks:
  `u64(0xFF00000000000000)`); `u64(1 << 63)` and `u64(2**63)` give the same (with
  `int = 64` the int wraps, and `u64()` takes its 64 bits);
- a tuple literal (`(u8(255), u8(1))` is a `tuple[u8, u8]`, so its items and an unpacking of
  it keep the type), a conditional expression whose branches are of one fixed type, and
  `max()`/`min()` of arguments of one fixed type keep it, as CPython keeps the object. A
  fixed-width branch or argument beside an int (or another width) is rejected: convert one;
- a `u64` holds 0 to 2**64 - 1. Comparisons of one (with an int, a u64 or a float, exactly:
  `snakehead::cmp_lt` and the rest), its truth (a condition and `bool()`), `print`, `str()`, `repr()`, f-strings and format
  specs (`snakehead::format_u64`), `float()` and a float operand (one rounding of the u64), `/`
  (`snakehead::truediv_u64` and the two mixed forms: the exact quotient rounded once) and
  `hash()` (`snakehead::hash_u64`) take the whole range. `%d`, `%x` and `%o` read a
  fixed-width item of a tuple as an int (`"%d %x" % (u8(250), u8(3))`);
- a fixed-width integer where an `int` is expected (a parameter, a return, a typed variable or
  field, an element or key stored) is rejected with "write int(x)": CPython would keep the
  object there, and its arithmetic would wrap where compiled code's would not. Where it is only
  compared or taken as an index (`n in xs`, `xs.pop(n)`, `xs.insert(n, v)`, `xs.remove(n)`,
  `d[n]`, `d.get(n, v)`, `s.discard(n)`, `s.zfill(n)`: `Check.expect_read`) nothing keeps it,
  and CPython's `==` and `__index__` give an int's result, so it is accepted. A `u64` is
  compared there by its value (`snakehead::contains_u64`, `getitem_u64`, `get_u64`,
  `pop_u64`, `count_u64`, `index_u64`, `remove_u64`, `discard_u64`): above 2**63 - 1 no int
  of a list, set or dict equals it, so `m in xs` is False, `d.get(m, v)` is v and `d[m]` a
  KeyError, as in CPython. `d[m]` stays an `Index` in the HIR, so `d[m] op= v` and `del d[m]`
  take a u64 key too (`Lexpr.u64_key` lowers it to `getitem_u64`, the store of `d[m] op= v` to `setitem_u64`, `del` to `delitem_u64`);
  `d[m] = v` stores the key and asks for `int(m)`. Taken as an index (`xs.pop(m)`, `xs.insert(m, v)`, `xs[m]`,
  `s.zfill(m)`), one above 2**63 - 1 is an OverflowError fault, where CPython raises
  IndexError or OverflowError;
- `int(x)` gives a plain int, and so do `round()`, `abs()`, `divmod()`, `**` and `pow(m, e, mod)`,
  with CPython's value. With `int = 64` each of them of a `u64` above 2**63 - 1, which no 64-bit int
  holds, is an OverflowError (`tests/expect/no_bigint/u64_above_int.py`), and `abs(i64(-2**63))` and
  `divmod(i64(-2**63), -1)` wrap as `abs(-2**63)` of an int does (`-2**63`; SPEC.md 8.1 item 20);
- `f32(x)` rounds to the nearest float (OverflowError for a finite value beyond its range), and
  arithmetic on an `f32` gives a plain `float`, so `x += 1.0` on an `f32` target is rejected;
- a local, field or constant first assigned `i32(...)` is an `i32`, and so is a list, set, dict
  or tuple literal of them, as mypy infers;
- dict keys and set elements of a fixed-width type are stored in the width; printed in
  containers too;
- `reflect.set` of a fixed-width integer field keeps the int modulo the width, on both sides;
- a module constant `f32(...)` of a constant float expression (`f32(1.0 / 3.0)`) is folded by
  the compiler, as double arithmetic gives it, then rounded; one of another value (`f32(math.pi
  / 2)`) would need a check when it is made, and is rejected.

An `i32` is a `std::int32_t`, an `f32` a `float`. `f32(x)` checks where it is (OverflowError past a
float's range).

A traceback's lines are constants the compiler wrote; only a fatal error's report reads the native
stack, whose return addresses clang's tail merging would share between lines, so a build with debug
information passes `-mllvm -enable-tail-merge=false` to clang and em++. `tests/corpus_test.py` checks the
line: the innermost traceback frame in the program's file must be CPython's.

An exception raised in a cleanup (`finally`, `__exit__`) on the way out of another replaces it, and
the report shows the first as its context, as CPython does: the first traceback, then "During
handling of the above exception, another exception occurred:", then the second (decided
`tests/cases/cleanups.py`).
