# The language: types and functions

The reference for types and functions: what is supported, and the rules. It also says how much of it is
built in C++; you can pass over those parts. To start with Snakehead, read the [tutorial](tutorial.md).

## In short

| Supported | Not yet, among others |
|---|---|
| inference of the hints you leave out; `T \| None` and unions, narrowed by tests and `match` | a generic Protocol whose argument is not written |
| generics (`def f[T]`, `class Box[T]`), type aliases (`type Name = ...`) | type parameters of an alias, or with a default |
| closures, lambdas, `*args`, `**kwargs` of one type, many decorators | decorators on generators and `async def` |
| `Enum`, `NamedTuple`, `TypedDict`, `Literal`, `NewType`, `Protocol`, `overload` | generic protocols, `runtime_checkable`, overloads of `__init__` |
| `Any`, narrowed before use | a `Literal` in a union with other types |

<!-- from: examples/types_tour.py -->
```python
from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2


@dataclass
class Circle:
    radius: float


@dataclass
class Square:
    side: float


type Shape = Circle | Square


def area(shape: Shape) -> float:
    match shape:
        case Circle(radius=r):
            return 3.0 * r * r
        case Square(side=s):
            return s * s


def last[T](items: list[T]) -> T | None:
    return items[-1] if items else None


def main() -> None:
    shapes: list[Shape] = [Circle(1.0), Square(2.0)]
    areas = [area(s) for s in shapes]
    print(areas)
    end = last(areas)
    if end is not None:
        print(f"last {end:.1f}")
    print(Color.GREEN.name, Color(1) == Color.RED)


if __name__ == "__main__":
    main()
```

<!-- from: examples/types_tour.out -->
```
[3.0, 4.0]
last 4.0
GREEN True
```

What follows is the full rules.

## Effects and the claims `@noalloc` and `@noraise`

`snakehead check --report=effects FILE` prints, for each function and method, what the two claims of
SPEC.md 4.5 would find: `noraise`, or the exception classes it may raise (the errors of its
operations among them; `RecursionError` left out), and `noalloc`, or
`may allocate:` with the first site that does (`f: may raise KeyError; noalloc`). The golden
tests keep this report for every case (`tests/golden/*.effects`).

`@noalloc` code does not
allocate, so it never triggers collector work (SPEC.md 5), and calls no host function marked
`@reenters` (the script code it runs may allocate). What a path that raises allocates does not
count: neither an operation that can raise nor a `raise` (its exception and arguments) breaks
the claim. An `int` operation whose result is not proven to fit a machine integer does break it: it
may make a big integer (SPEC.md 3.3; `tests/rejects/noalloc_big_int.py`). These count as allocating:

- list, dict and set literals and comprehensions; f-strings, `%` formatting and
  `str.format()`; `str()`, `repr()`, `chr()`; str concatenation, repetition, indexing and
  slicing; str methods returning a str, a list or a tuple; list slices; set `| & -`;
- `list.append`, `d[k] = v`, `dict.setdefault`, `set.add`, `sorted()`, `sort(key=...)` (the
  keys), assigning to a list slice;
- constructing an object other than a value dataclass, unless it lives in its function's frame
  (below), and calling a generator (its frame); a dataclass's `default_factory` (where a call
  leaves the argument out, and in the constructor for a field outside `__init__`, even of an
  object in the frame).

`any()` and `all()` of a generator expression do not allocate (a loop); `sum`, `min`, `max`
and the others of a generator expression build its list first. `min`, `max` and `sorted` with
`key=` say they call a function value.

`print` and the dict views do not count, and neither do other host calls: those are the host's
own C++. A host function marked `@allocates` in its stub does count (it allocates on the script
heap), and so does one returning a `str`, which is copied into a new `snakehead::str`.

`from snakehead.pragma import noalloc, noraise` and `@noalloc` / `@noraise` on a function or method
claim it (either, or both, in any order). The build fails at the first site that breaks a claim,
naming the call path down to the cause (`total is claimed @noraise (line 9), but this calls
lookup, which may raise KeyError (line 6)`). Every override of a claimed method, and theirs, must
keep the claim, because a call can dispatch to them. A generator cannot be claimed `@noalloc`; a
`@noraise` generator claims it of its body.

`@noraise` reads the raise sets (`Effects.raises_and_fails`): no class but `RecursionError` may
leave the function, nor what `print()` raises for a str with a lone surrogate, which stdout does not
take (`Effects.unwritten`); the ValueError of an int's text past 4300 digits has a check of its own
(`Effects.check_noraise_texts`). `RecursionError` is not covered (the reading that
SPEC.md 4.5 proposes, not yet decided): every call of the program's code can raise it, as the
interrupt checks are not covered either. The site search (`Effects.block_raise_site`)
walks the body in source order with the classes still uncaught: a `try` takes out of its body's
search the classes its handlers catch; a call names its callee and searches the callee's body for
the classes the call lets through. Int arithmetic raises nothing. What the raise sets prove cannot raise, and so what `@noraise` accepts without a `try`:

- arithmetic: `+ - *` of ints and floats, unary minus, comparisons, `/ // %` by a non-zero
  constant, a shift by a non-negative constant, `int ** n` with a constant `n >= 0`, a constant
  expression (folded), `(x << n) & mask` with a constant non-negative `n`;
- field reads the definite-assignment pass proves set; a local narrowed by a test (`n =
  p.name; if n is not None: len(n)`);
- calls of functions and methods whose raise sets are empty (but for `RecursionError`), and of
  the built-ins whose facts say they cannot fail (`len`, `abs` and `max` of floats, ...);
- a loop over a list; `in` on a dict or set;
- what relations between values prove (docs/design/relations.md): an index inside its container
  (`xs[i]` under `for i in range(len(xs))`, after `if 0 <= i < len(xs):`, in a binary search), `//`,
  `/` and `%` by a value that is not 0, a shift by a count that is not negative, `xs.pop()` of a list
  that is not empty.

Not proven, so under `@noraise` they need a `try`: an index or a division relations do not prove
(`snakehead check --report=bounds` says which inequality is missing), a dict lookup after `k in d`, a field
narrowed by a test (read through a check, `TypeError`, SPEC.md 4.3 row 10: read it into a local), any call of a host function or method
(the host may report an error), resuming a generator, and a call of a function value whose type's
values may raise.

A loop over a dict may fault when its body writes a dict or calls user code: a dict that gains
or loses a key during the loop faults, as CPython raises RuntimeError.

The whole-program analyses (the raise sets and fault flags, the recursive functions, the
escaping parameters, the unsafe sites, the side-effect levels) run on
`compiler/ocaml/src/semantic/callgraph.ml`, which keeps them linear in the program:

- The edges are collected once per function: what its body calls, or what its effects read
  of other functions. A method call is a node of its own, a virtual call, whose edges go to
  the method and its overrides, so a base method with many overrides called from as many
  functions costs their sum, not their product.
- The recursive functions are those on a cycle: one pass of Tarjan's strongly connected
  components (without recursion, so a deep call chain does not grow the stack). The graph has
  every call the runtime can make: a virtual call goes to every override, directly or
  not; a `with` calls `__enter__` and `__exit__`; what the runtime prints, formats, compares
  or hashes calls the classes' `__str__`, `__repr__`, `__format__`, `__eq__` and `__hash__` (a
  default `__str__` its `__repr__`, a default `__format__` its `__str__`). A callee that is not
  one function is a synthetic node (`Callgraph.S`): a call of a function value, or one passed
  to a built-in (a key function, map()'s), goes to the node of its type, whose edges go to
  every function value of a matching type; next() or send() of a generator known only by its
  type goes to every generator, whatever it yields (the one resumed may be behind a zip() or a
  map(), so its own type is not the one the call sees); a host function that re-enters script
  code goes to every override of a host class's method and every function value passed to the
  host. A loop or
  `yield from` over an iterator known only by its type goes to the functions of map() and
  filter() iterators, but not to the generators, as CPython 3.14 does not count a generator
  resumed that way as a call. The depth does count each such resumption (SPEC.md 4.3): 5,000 or
  1,000,000 generators nested through `for` loops or `yield from` raise RecursionError, where
  CPython 3.14 runs them, a listed difference (SPEC.md 8.1 item 3).
- The fixed points evaluate again only the functions whose inputs changed (their callees'
  results, or the program's shared sets of what generators and function values raise), in
  the order rounds over every function would. They therefore find exactly what those rounds
  found, in the same order: a raise set keeps the order its exceptions were found in, which
  the error checks after a call and the diagnostics follow.
- The components, in callee-first order (`Callgraph.sccs`), are for a fact that is a union
  over the callees, such as what a call may resize: final for a component once the
  ones it calls are. The side-effect levels (`Levels.compute`) are such a fact: their fixed
  point evaluates the bodies in that order, again only where a level they read rose,
  so a call chain takes one pass whatever order its functions are written in.

## Enums

`class State(Enum):` (from `enum import Enum, auto`) with members `NAME = value`. The values are
int literals, str literals or `auto()` (the previous int plus one, starting at 1). Supported:

- `State.IDLE`, and `s.name` and `s.value`;
- `==`, `!=`, `is` and `is not` between members of one Enum;
- `for s in State`, in definition order, and `len(State)`;
- `State(value)`: a value no member has is a ValueError fault, as CPython raises;
- `State["NAME"]`: a literal name is checked when compiling; another str is looked up when the
  program runs, and a name no member has is a KeyError fault, as CPython raises;
- methods taking `self` first (not generators). A method becomes the function
  `State_name(State self, ...)`, emitted after the module's other definitions, so it may use
  any of them. `@staticmethod` and `@classmethod` ones are functions without the member, called
  `State.make(...)` (or through a member); in a class method `cls` is the Enum (`cls.IDLE`,
  `cls(1)`, `for s in cls`, `len(cls)`). A `@property` is read as `s.label`. `__str__` and
  `__repr__` of one's own (`def __str__(self) -> str`) are what `print`, `str()`, f-strings,
  `repr()` and containers show (the functions `State_str_`, `State_repr_`); other dunder
  methods are rejected.
- aliases: a name with an earlier member's value is that member (`State.OFF is State.IDLE`),
  not counted by `len()` or iterated, and found by `State["OFF"]`.
- members as dict keys and set elements;
- members as fields, including in frozen value dataclasses, and as parameter defaults and
  `Final` constants;
- `print`, `str()`, `repr()` and f-strings, with CPython's text (`State.IDLE`, `<State.IDLE: 1>`).

`class Level(IntEnum):` and `class Color(StrEnum):` (int values, and str values) work the same
way, and their members are also their values where an int or a str is expected: as arguments,
in arithmetic, unary `-`, `+` and `~`, and comparisons (`Level.HIGH + 1`, `Level.LOW < Level.HIGH`,
`Color.RED == "red"`),
for the value's methods (`Color.RED.upper()`), for `len()`, `int()`, `abs()` and the like, and
with format specs. `str()`, `print` and f-strings show the value, as CPython 3.11 and later do;
`repr()` shows `<Level.MID: 2>`. In a StrEnum `auto()` is the member's name in lower case.

`class Perm(Flag):` and `class Mode(IntFlag):`: `auto()` is the next power of two, and a member
may combine earlier ones (`RW = R | W`). Values combine with `|`, `&`, `^` and `~` into values of
the Flag that need not be members; `a in b` tests the bits, a value is false when it has none
(`if flags:`, `bool()`); `for p in Perm` and `len(Perm)` go over the members of one bit, and
`for p in value` over the value's members of one bit in definition order (`enum_value_members_`),
as CPython 3.11 and later iterate it; `len(value)` counts its bits (`enum_bit_count_`; an
IntFlag's bits no member has too, as CPython counts them). A value's
`.name` (a `str | None`, as typeshed has it) is a member's name, or its members' joined by `|` in
bit order (`R|X`), None for 0; `str()` and `repr()` show what CPython 3.12 does (`Perm.R|X`,
`<Perm.R|X: 5>`, `Perm(0)`). `Perm(v)` faults with ValueError for bits no member has. An IntFlag's
values are ints too, as an IntEnum's, `| & ^` with an int give the IntFlag (keeping bits no member
has: `<Mode.A|4: 5>`), `~` flips the bits up to its highest, and `str()` shows the int. Members
are value patterns of a `match` (`case Color.RED | Color.GREEN:`), and a match over every member
needs no `case _` (see match statements).

An Enum becomes a C++ `enum class` of its members, emitted before everything else in the module.
Next to it come:

- the helpers generated code calls: `enum_members_`, `enum_name_`, `enum_value_`, `enum_index_`,
  `enum_missing_` and `enum_name_index_`. They take the enum type, so `State{}` picks the
  overload. (`State["x"]` of no member raises KeyError("x") itself.)
- the functions the runtime finds by argument-dependent lookup: `to_text`, `repr_text`,
  `hash_key` and `key_equal`.

`State(value)` and `State[name]` check at the call site, so a fault is reported at that Python
line. A Flag's enum class has the flags themselves as its values (`enum class Perm :
std::int64_t { R = 1, W = 2, X = 4, RW = 3 }`), with `operator|`, `&`, `^`, `enum_invert_`,
`enum_contains_` and `enum_flag_name_` beside it (names through the runtime's
`snakehead::flag_name`).

## Parameters and calls

A call's arguments are bound to the parameters by the checker (`Check.bind_args`): by position,
then by keyword, then defaults; the HIR call carries every parameter's value, in parameter
order, with the order Python evaluates them in.

- `*args: T` collects the positional arguments past the parameters taken by position as a
  `tuple[T, ...]`, homogeneous: in C++ one parameter `snakehead::tuple_of<T>`, a `snakehead::list<T>`
  no code changes, so the list's functions read it. A call builds it in place
  (`snakehead::tuple_of<snakehead::Int>{1, 2}`, `snakehead::tuple_of<snakehead::Int>()` for none).
- A `tuple[T, ...]` (written, or a `*args`) is read as a list is: an index (`tuple index out of
  range`), a slice (a `tuple[T, ...]` again), `in`, `len()`, a loop or comprehension, a
  condition, `count()` and `index()`, `list()`, `sorted()`, `sum()`, `min()`, `max()`; printed
  as CPython prints a tuple (`()`, `(1,)`, `(1, 2)`). `t + u`, `t * n` and `n * t` make a new
  `tuple[T, ...]` (`t += u` and `t *= n` store a new one: another name for the old tuple keeps
  it), and `==`, `!=`, `<`, `<=`, `>`, `>=` compare item by item as a list's do (above); the
  other operand may be a fixed tuple of `T`s of any length, converted, as mypy types it
  (`tests/cases/tuple_of_ops.py`). It cannot be changed (no store, no method that writes,
  rejected). It is a dict key where its items are ints, strs, bools, Enum members, fixed-width
  integers, frozen dataclasses hashed by their fields, or tuples and unions of those; not of floats, bytes, frozensets or
  other objects, though a bytes and a frozenset are keys themselves.
  A written tuple of `T`s, `(1, 2)`, converts where a `tuple[int, ...]` is expected.
- A tuple whose items are of narrower types than the tuple expected has them, as mypy types it, is given as a new tuple
  of the converted items (`Types.tuple_fits`): a `tuple[int, str]` where a `tuple[object, ...]` or a `tuple[Any, ...]` is
  expected, a `tuple[Dog, Dog]` or a `tuple[Dog, ...]` for a `tuple[Animal, ...]`, a `tuple[int, int]` for a
  `tuple[int | None, int]`. No program sees the copy: a tuple does not change, and `is` and `id()` do not take one.
  Not an int as a float (CPython keeps the int), nor an item that no `Any` holds (a `list[int]`).
  `tests/cases/tuple_wider_items.py`.
- `f(*xs)`: a list, a `tuple[T, ...]` or a tuple of `T`s spreads into `*args`
  (`snakehead::tuple_of<T>::of(1, snakehead::spread(xs))`), its elements of the item type, or of a class below it (`spreads_as`): they are read into the call's own tuple.
  `*t` of a `tuple[T, ...]` alone is `t` itself, as in CPython (a tuple is never changed); a
  literal spread out, `f(*(1, 2))`, is its items given one by one. A tuple variable of known
  length also fills parameters taken by position (`point(*xy)` is
  `point(std::get<0>(xy), std::get<1>(xy))`); a list there is rejected (its length is known only
  when the program runs), as is a tuple that is not a variable.
- Parameters after `*` or `*args` are keyword-only, those before `/` positional-only, with
  CPython's errors at compile time (a missing keyword-only argument, a positional-only one
  passed by keyword, too many positional arguments). C++ default arguments are written only
  where every later parameter has one too.
- Functions, methods (an override keeps its base's kinds and keyword-only names; its default
  values are its own, SPEC.md 3.4), constructors, generators and generator methods, nested functions and generic functions take
  them (a generic call infers its type parameters from the items of `*args` too; a spread
  there goes only to `*args`). A function with `*args` or keyword-only parameters is not a
  value yet (a `Callable[[...], R]` takes every parameter by position): call it, or wrap it in
  a lambda. A lambda takes plain parameters only. A host function's `*args` is a `std::span<const T>` in
  its C++ (hosts.md); one with `/` or `**kwargs` is left out with why.
- In typed code `**kwargs` and `f(**d)` are out (SPEC.md 3.4) but in the wrapper of a `ParamSpec` decorator ("Decorators"); dynamic
  code has both (`tests/vm/cases/dynamic_spread.py`); the calls of `snakehead.log` that take `**values` are the compiler's own (stdlib.md, "The
  log library").
- `xs.append` of a list is a function value (`Callable[[T], None]`), as a bound method of a class of the program is: the list is read
  where it is written. A list's other methods are not yet: write a lambda.
- An override's defaults: a call that leaves an argument out takes the
  default of the receiver's class. Where the methods of an override family (the top method and
  every override below it, in one module) disagree on a default, another value or none, each
  method gets a trampoline `snk_h_dflt_<name>(mask, params...)` (a hidden name), virtual as the method is
  (`Decl.add_default_trampolines`): it fills the parameters the mask names with its own class's
  defaults, raises CPython's `TypeError` for those it has none for (positional ones reported
  first, as `missing_arguments` in Python/ceval.c does), and calls its method. A call through a
  method that leaves out a parameter whose default an override below gives otherwise calls the
  trampoline with that mask (`Check.object_method_call`); any other call is the method's own, so
  a family that agrees costs nothing. The trampoline's frame is hidden from tracebacks (a library
  frame, `Decls.with_frame ~hidden`): CPython's `TypeError` comes from the call's frame. An
  override in another module than the family's top that changes a default is rejected (that
  module's calls were checked without the trampoline), as are unannotated methods and host
  virtuals with other defaults (`tests/cases/override_defaults.py`,
  `tests/cases/override_default_dropped.py`).

## Closures

Nested `def`s and `lambda`s, and module functions used as values (SPEC.md 3.4: read-only
closures). Their type is `Callable[[A, B], R]` (from `collections.abc` or `typing`): parameters,
results, locals, fields and list elements may hold one, and calling it calls the function.

- A closure reads the outer variables it uses. One assigned once in its function (a parameter,
  or one assignment outside loops) is copied when the closure is made: that is the value
  CPython reads when it runs.
- A variable a closure assigns (`nonlocal`), or one its function assigns again after the
  closure is made, is shared: it lives in a heap cell (`snakehead::Cell<T>`) made when the function
  starts (one per call, as CPython's cell), which the function and its closures both read and
  write, so a closure sees the variable as it is when it runs. A loop variable, a with or
  except target and an unpacking target take their value through a hidden local
  (`for (std::int64_t i_value = 0; ...) { i->value = i_value; ... }`), so every closure made in
  the loop reads the one cell, as CPython's do (`[lambda: i for ...]`-style lists see the last
  value). A parameter that is shared is passed as `<name>_arg` and put in its cell when the
  function starts. The `nonlocal` names the nested functions declare are found in a pre-pass
  over the body before it is checked, so a read written before the nested `def` in source
  order is through the cell too (and a narrowed read there is checked). An except
  clause's `as` name is one of the function's bindings for that pre-pass too, so a nested
  function's `nonlocal` of it makes it a cell from the handler's start. A generator's
  variables are shared the same way (`tests/cases/generator_closures.py`), but not yet a parameter that
  the generator changes. `nonlocal` is part of the subset (SPEC.md 3.4).
- A nested function may call itself: its name is declared before its body and shared (its cell
  is set once the function is made).
- A nested function may have default values. CPython evaluates them once, when the `def` runs:
  a constant is written at each call; any other default goes into a hidden local
  (`g_m_default`) assigned just before the closure is made, and a call by the function's name
  that leaves the argument out passes that local (a closure making the call captures it). A
  call by its name takes keywords in any order; the arguments are evaluated as written, then
  passed by parameter.
- A function of a module's top, or a method, may have any default value too, evaluated once where
  the `def` or the `class` statement runs and shared by the calls (`def f(w: int = W)`,
  `def f(xs: list[int] = [])`): one that is no constant goes into a module variable of a hidden
  name, assigned just before the statement (`Semantic.Def_defaults`). Of a parameter without a hint, one made
  of the module's variables and operators (`def f(w=W)`): the variable's type is found, and so the parameter's.
  Not yet: one of a parameter whose type names a type parameter, and a method's that reads a name of its
  own class body.
- A lambda takes its parameter types from where it goes: an annotated variable, a parameter, a
  result.
- Closures in `__init__` (the class's struct then follows the closure's) and in methods of frozen
  value dataclasses (a closure keeps a copy of the object; its struct follows the class, whose
  methods are defined after it).
- `obj.method` as a value: the object read then, the method called through its pointer (so a
  subclass's override runs, as in Python): `snakehead::bind_method`, a frozen value dataclass by copy.
- What a call of a function value may raise flows through its type: each function type the
  program makes values of (closures, functions, generic functions and bound methods of that
  type) has the user exceptions those values may raise, a fixed point with the other effects,
  and a call of a value of type `t` may raise what any value of `t` may (the type is all the
  call knows); a type parameter matches any type. The call is checked after, as any raising call.
  Faulting is allowed. Making a function value counts as allocating for `@noalloc`, and calling
  one breaks `@noalloc`, since it may do anything.

A closure becomes a C++ struct of the captured values whose `operator()` is the body, emitted
before the function it is in. A `Callable` is a `snakehead::fn`: one pointer to a heap object
holding the closure's struct or the function's address, with no destructor, so the jump of a
fatal error may skip a local holding one; making one allocates, unless it captured nothing (one
static object) or does not outlive the function making it (`snakehead::in_frame`, SPEC.md 5.1). In a method a closure may read
`self` (and assign its fields): it captures the object as the field `self_`. The class and the
closure need each other there, so the struct comes before the class with `operator()` declared,
and its body after the class.

## Decorators

A function takes the program's own decorators (`@d`, `@d(1)`, `@m.d`, several of them; the design is
[design/decorators.md](design/decorators.md)). `Syntax.Decorate` rewrites them right after the
module is parsed, into one of two forms with the same behaviour:

- **As values**, any decorator that takes and gives a `Callable` of known types (or a generic one,
  `def d[R](f: Callable[[int], R]) -> Callable[[int], R]`): the function is `_decorated_f`, and `f` a
  module variable (a local, for a nested `def`) assigned what the decorators give, where the
  `def` is: evaluated from the top down, applied from the bottom up, once, each at its own line.
  A cache or a counter in the decorator lives in its closure. Calls of `f` are calls of a function
  value (positional arguments only, as mypy says of a `Callable`).
- **Expanded**, a function at the module's top whose decorators all only wrap: each is a function
  of the same module that defines one function and returns it (one level more for a decorator
  with arguments, which must be constants), and the wrapper
  has the parameters and the result its annotation gives, and binds none of the names written in
  (the function's, the arguments') again in a nested function, a lambda, a comprehension or an
  `except`. The arguments are module variables of the parameters' own types, so a test of one is
  neither decided nor warned of when compiling. Then `f` is the wrapper, a plain function
  whose calls of the decorated one are direct calls. The application is still type-checked
  (`Check.check_stmt_`, `Decorate.checked_name`).

A `ParamSpec` decorator (`def d[**P, R](f: Callable[P, R]) -> Callable[P, R]`, `*args: P.args, **kwargs:
P.kwargs` passed on as `f(*args, **kwargs)`) has the expanded form only: the wrapper takes the
decorated function's own parameters, names and defaults. It may keep something for each function it
decorates (a counter, a lock, the last result): before the wrapper it sets variables (`n = 0`, `seen: list[R] =
[]`) or calls something (`names.append(f.__name__)`), without a lambda or a comprehension there. Each application
runs those statements after the function's def, with a module variable for each of the decorator's, which the wrapper reads and
assigns (`nonlocal`). An exception there shows the decorator's line in a traceback, and not the frame
of its body; and a test of such a variable (`if last is None`) holds until the next call, as with any module variable,
where mypy keeps it. One that does more (a loop or a branch before the wrapper), uses `args` alone (a cache keyed by the
arguments: `functools.cache`), or is imported is a compile-time error that says so. On a function that returns
None, so is one whose variable for the result is bound to something else too (an `except ... as`, a
nested function's parameter), or read by a
nested function whose def comes before the call.

A wrapper written into several functions is as many copies of its code, whose places in the file are
told apart (`Ast.copied`): the compiler knows a closure, or a local whose type its first use gives,
by its place. Messages and comments give the place as written.

`@functools.wraps(f)` on the wrapper is accepted and does nothing in typed code: a function value's `__name__`
cannot be read there (in dynamic code it can, and `wraps` is `stdlib/_dyn_functools.py`'s); `f.__name__` in an expanded wrapper is the name CPython gives. A traceback shows the
wrapper's frame and the function's by their own names, as CPython does
(`Syntax.Ctxmgr.source_names`). In a dynamic module a decorator may be unannotated; elsewhere it is
mypy's untyped decorator, an error.

**A class** takes decorators that give it back, as registering ones do (`def register[T: Base](cls:
type[T]) -> type[T]`, or `type[Base]`): the decorator is called with the class where the `class`
statement is, and the class keeps its type, as mypy has it. The decorator's code must show that it
gives the class back (every `return` is its parameter: `Decorate.gives_back`); one that may give
another is a compile-time error, since CPython would bind the name to that. `type[T]` of a type
parameter is a parameter's or a result's type for this (its `__name__`, a store where a `type[Base]` is
expected by `T`'s bound); a decorator with arguments writes `type[Base]`, since its call has no `T` to
infer.

**A method** of a class at the module's top takes the decorators that have the expanded form
(`ParamSpec` ones, and `Callable[[C, int], int]` ones, whose first parameter is `self`), what they keep being one
for all the objects of the class, as in CPython. The def is a
method of its own, `_decorated_<file>_C_m`, and `m` the wrapper, which calls it as `self._decorated_...(x)`:
the name is the class's own, so an override of `m`, decorated or not, and `super().m(x)` run what CPython
runs. `@property` and `@abstractmethod` go above such decorators, `@override` and `@final` anywhere.
The application is checked after the class, of a lambda that calls the method
(`Decorate.decorated_method`). Rejected, each by name: one that does more than set variables and wrap (its value would
be a class attribute that binds), one of another module, `@staticmethod` and `@classmethod` with a
decorator, `__init__`, generic, generator and async methods, classes inside functions.

**`__exit__`'s parameters** are hinted `type[BaseException] | None`, `BaseException | None` and
`TracebackType | None`, or `object`: an object made of what the `with` gives. `super().__exit__(...)`
gives a base's `object` parameter None, an exception's class, an exception or a traceback, or, in an
`__exit__`, its own parameter if it does not assign it; any other object is rejected.

**`functools.cache` and `lru_cache`** (`maxsize`, an int written there or None; `@lru_cache` alone keeps
128) on a function of the module's top: `Syntax.Memo` writes the lookup into the module, in a dict
keyed by the arguments and by how the call gives them, as CPython's key is (`f(1)` and `f(x=1)` are
two entries); the checker makes each call of `f` one of that lookup (`Check.memo_call`), which has
no frame in a traceback and counts no recursion depth. Hints may be left out: the types are found from the calls. The parameters are of types a dict's key can
have. `f.cache_info()` and `f.cache_clear()` work, from another module too. **On a method** of a class at the
module's top `self` is the first of the arguments, as in CPython: the class needs a `__hash__`, or no
`__eq__` either (then an object is known by its identity), the cache is one for all the objects and keeps them alive, and
`C.m.cache_info()` reads it. A bound method as a value, and a call through a Protocol, are calls that
give every argument by position, with a frame of their own. Rejected, each by name:
`typed=True`, `__wrapped__`, `cache_parameters()`, `*args`, an override of or by a cached method,
`super().m()` of one, methods of generic classes, nested, generic, generator and
async functions, another decorator beside it, `cache(f)` as a call. `tests/cases/functools_cache*.py`,
`tests/modules/cachemain`.

In a program that imports `threading` each step of a lookup is one operation of the dict
(`Syntax.Memo.for_threads`): a key another thread drops between the test and the read is a miss, a use
moves its key to the end without taking it out, and a value is stored before the oldest is dropped, so that
for a moment a cache may hold as many too many as there are threads storing. Hits and misses are counted
without a loss. A function called with one key by two threads at once may run twice, as in CPython.

Not yet: decorators of generator and async functions (which are not function values),
of generic functions with a `ParamSpec`, on overloaded functions;
the other decorators of the standard library.

`tests/cases/decorat*.py`, `tests/modules/decorated`, `tests/modules/methmain`, `tests/vm/cases/dynamic_decorators.py`,
`tests/rejects/decorator_*.py`.

## Generics

Generic functions, methods and classes in PEP 695's syntax, `def first[T](xs: list[T]) -> T`,
`class Box[T]:` (SPEC.md 3.2: generics as templates). In a generic function a type parameter's
values can be stored, passed, returned and put in lists, dicts, sets, tuples and `Callable`s;
nothing else is assumed of them, so operators, printing and comparisons on an unbounded one
are rejected.

- Each call infers the type parameters from the arguments, in source order (keywords too). A
  lambda argument takes its parameter types from the arguments before it:
  `map_list(xs, lambda x: x * 2)`; one whose parameter types only later arguments give is
  checked after them (`takewhile(lambda x: x < 5, xs)`), as is a generic function given as a
  value. Parameters whose type has no type parameter may have default values, and an `X | None`
  one may default to None.
- Every type parameter must appear in a parameter's type, so that a call can infer it.
- A type parameter used as a dict key or set element must be hashable where it is called.
- Bounds and constraints: with `T: Shape` (a class, or `int`, `float`, `str`, `bool`, `bytes`) a value of
  `T` is used as the bound (its methods and fields, an int's operators), and a call must bind
  `T` to a subclass of the bound (to exactly `int` for `T: int`: a bool would be a C++ bool where
  the body computes with ints). With `T: (int, str)` a call must bind one of them, and two values
  of `T` take `+`, `-`, `*` (when each type keeps its type under the operator), comparisons
  (when each type is ordered) and printing. Where the constraints are `int` and `float`, two
  values of `T` also take `/` (a float: `snakehead::param_truediv`, an overload for each), `//` and
  `%` (a `T`, with CPython's floor semantics for each type), and one takes unary `-`. Where the constraints
  are `int` and `bool`, two values also take `&`, `|` and `^`.
- On a cycle of calls a type parameter may be passed on, swapped with another or replaced by a type
  that does not name it, but not made larger: `def f[T](x: T): f([x])` needs `f<Int>`,
  `f<list<Int>>` and so on with no end, where CPython, which has no instances, runs it
  (`instances.ml`, `tests/rejects/generic_no_end.py`). A generic function nothing calls is not
  instantiated, so it may. An unannotated function on such a cycle is rejected while its instances are
  inferred (`tests/rejects/infer_no_end.py`).
- A function whose type parameters are all constrained and whose body does not check with them
  left as they are (an operator with a constant, `x * 2` on `T: (int, float)`; a built-in or
  method of each type) is checked once per combination of its constraints, as mypy checks it:
  each combination is a function of those concrete types
  (`Hir.func.mono`), written as an explicit specialisation of the declared function template
  (`template <> inline snakehead::Int double_<snakehead::Int>(snakehead::Int x)`), so that calls and
  references name their type arguments as for any generic function. The passes after the
  checker see the instances' bodies in turn. A body that checks with the type parameters as they
  are stays one template. A method of a non-generic class works the same way: its
  combinations are explicit specialisations of the member template
  (`template <> inline snakehead::Int Calc::twice<snakehead::Int>(snakehead::Int x)`,
  `Hir.meth.mmono`). A generator or an async def works the same way when all its type
  parameters are constrained: each combination is an explicit specialisation of the
  generator's class template (`template <> struct doubles<snakehead::Int>`, with its own
  `gc_type` and `descriptor`), and calls are as for any generic generator
  (`snakehead::make<doubles<snakehead::Int>>`); a generator method of a non-generic class is
  the generator function the checker makes of it (Decl.generator_method_functions). A closure
  inside such a function or method (a lambda, or a nested def) is checked per
  combination too, and each combination's closure struct has its own name
  (`tests/cases/generic_constrained_closure.py`, `tests/cases/generic_constrained_generator.py`).
  In such a body `if isinstance(x, str)` (a str, a bytes or a bytearray, or a tuple of them) of a
  local of one of those types or a number is known, and only the branch that runs is checked, as
  mypy checks it: `if isinstance(s, str): return s` and then `return s.decode()`
  (`Check.static_test`, `tests/cases/generic_constrained_branches.py`).
  An unannotated lambda whose type the constrained parameter changes needs a hint
  (`f: Callable[[T], T] = lambda ...`): inference cannot write one signature for both
  combinations (`tests/rejects/constrained_mono_closure_hint.py`).
- A generic class whose own type parameters are all constrained works the same way: a
  method or constructor that needs an operator of a class parameter with a constant
  (`self.x = x * 2`) is checked once per combination of the class's constraints, each
  combination an explicit specialisation of the member template with the class's type
  arguments (`template <> inline snakehead::Int Box<snakehead::Int>::twice()`; in the module
  form declared in the interface and defined once, without `inline`, in the implementation unit,
  as a method of a class that is not a template: MSVC emits no definition of such a
  specialisation defined inline in a module interface, and the link failed); the class
  template's fields, written in its type parameters, give each instantiation its own field
  layout and its own `gc_type` and `descriptor`, so `type(Box(3))` is
  `Box<snakehead::Int>`'s descriptor and `type(Box(1.5))` `Box<double>`'s: two combinations
  are different classes to `type()` and `is` (CPython's generic class is one class at run
  time; recorded). The class's fields are found with the type parameters
  as they are (an operator of a constrained one with a constant keeps it there), and a body
  that needs no such operator stays one template. A method that calls a specialised one
  instantiates it for the combination's types
  (`tests/cases/generic_class_constrained.py`).
- With only some type parameters constrained the function is written as overloads, one
  per combination of the constrained ones, with the unconstrained ones still template
  parameters (`template <class U> snakehead::Int snk_h_twice_mono(snakehead::Int x, U y)`);
  the function template forwards to the overload the constrained types pick
  (`template <class T, class U> T twice(T x, U y) { return snk_h_twice_mono(x, y); }`), so
  calls and function values still name all the type arguments. A body that checks with the
  type parameters as they are stays one template
  (`tests/cases/generic_partial_constrained.py`).
- The shapes that leave template parameters in a combination, where C++ has no partial
  specialisation of a function or member template; calls stay as they are (no extra type
  arguments) in each:
  - A method's own constrained type parameters on a generic class none of whose parameters is
    constrained (`class Holder[A]` with `def twice[U: (int, float)]`), or a method with only
    some of its own constrained (on such a class or a non-generic one): each combination is an
    overload of a hidden member, the constrained types concrete and the rest still template
    parameters, declared in the class and defined after it
    (`template <class A> inline snakehead::Int Holder<A>::snk_h_twice_mono(snakehead::Int x)`);
    the method is a member template defined in the class that forwards to it
    (`template <class U> U twice(U x) { return snk_h_twice_mono(x); }`).
  - A plain generic method on a class whose type parameters are all constrained
    (`class Box[T: (int, float)]` with `def bump[U]`): each combination of the class's is an
    overload of a hidden member template, told apart by a first argument that names the
    class's type arguments
    (`template <class T> template <class U> inline snakehead::Int Box<T>::snk_h_bump_mono(snakehead::type_args<snakehead::Int>, U u)`),
    and the method, defined in the struct, passes its class's
    (`template <class U> T bump(U u) { return snk_h_bump_mono(snakehead::type_args<T>{}, u); }`).
    It was an explicit specialisation of the member template for that class
    (`template <> template <class U> inline snakehead::Int Box<snakehead::Int>::bump(U u)`),
    which MSVC (19.43) does not instantiate when it is defined in a module interface, for an
    importer or for the module's own implementation unit: the module form did not link (
    clang and the header form did).
    A method with only some of its own parameters constrained on such a class is not supported
    yet (it would need both).
  - A generator or async def with only some type parameters constrained: each combination is a
    partial specialisation of the generator's class template
    (`template <class U> struct doubles<snakehead::Int, U>`), with its `gc_type` and
    `descriptor` templates of the kept parameters; calls are as for any generic generator
    (`snakehead::make<doubles<snakehead::Int, snakehead::str>>`).

  A generic class with only some of its own parameters constrained stays one template
  (`tests/cases/generic_constrained_shapes.py`).
- A generic function as a value where a function type is expected
  (`f: Callable[[list[int]], int] = first`): its type arguments from that type.
- Closures in a generic function: their structs are templates of its type parameters; in one
  checked once per constraint, each combination's is an ordinary struct of that combination's
  types.
- Generic methods (`def tag[T](self, x: T)`): C++ member templates, which cannot be virtual, so
  one cannot be overridden.
- Generic classes: the type parameters are in scope in the fields and methods; an instance is
  written `Box[int]` or inferred from the constructor's arguments (`Box(3)`; or the type
  expected, `b: Box[float] = Box(1.5)`), and its fields and methods are the class's in its type
  arguments. A generic dataclass prints as CPython does, and `==` compares its fields (its
  template's `eq_`, a field of a type parameter through `snakehead::py_eq`). A class's type
  parameters may have bounds and constraints, as a function's: its methods use a value of `T` as
  the bound, and `Box[X]` (written, or inferred from the constructor) must meet them. A frozen
  generic dataclass is a heap object, as is any frozen dataclass that cannot be a value struct
  (reference fields, a base class): the checker rejects assignments to its fields. A closure
  in a method of a generic class, or in a generic method, is a struct template whose
  `operator()` is defined after the class (`template <class T> T same_closure<T>::operator()()`).
  A class may derive from an instance (below).
- **Deriving from an instance of a generic class** (`tests/cases/generic_base.py`,
  `generic_base_match.py`, `generic_base_members.py`, `tests/modules/genericbase`): `class IntBox(Box[int])`,
  `class Pairs[K, V](Box[tuple[K, V]])`, a class below either. In C++ the base is the instance
  (`struct IntBox : Box<Int>`). The class's base in the HIR is that instance (`cls.base`,
  `Decl.generic_base`; an instance of a generic class has its base's in its own arguments,
  `Types.instance_base`), and `Types.member_ty` reads an inherited member's type through the
  instances of the chain. An `IntBox` is a `Box[int]`; an override has the base's signature with
  `int` for `T` and is virtual in the template, so a method of `Box` calls it; `super()`, constants,
  static and class methods, properties, generators, `isinstance` and `match` work as below an
  ordinary class. An `IntBox` passed for a `Box[T]` of a generic function gives `int` for `T`.
  Not yet: a dataclass deriving from a generic dataclass (an ordinary class may), `==` on objects of
  a class below a generic dataclass, a type parameter that has the name of a base's and stands for
  another type (`class Lists[T](Box[list[T]])`: name it U), `isinstance` or a class pattern of
  a `Box[T]` with `IntBox` inside generic code, and reflection that needs the inherited fields (`vars()`,
  `getattr` with a computed name): an instance has no table, so it is the TypeError of row 18.
- **Objects behind a type parameter** (`semantic/type_args.ml`). `x in xs`, `xs.index(x)`,
  `xs.count(x)`, `xs.remove(x)` and `==` on a `list[T]` compare by the `__eq__` of the class T
  stands for (they compared addresses before), and a generic class's `__repr__` may show values
  of its type parameters (`f"Box({self.xs!r})"`), which is checked where an instance is printed
  (`tests/cases/object_default_text.py`). A generic body is checked once, so its effects
  count the methods of every class the program gives as a type argument. A dataclass one of
  whose fields cannot be compared is compared as the same object there, with a
  `cpython-may-diff` warning at the class.
- A class where a `Callable` is expected (`f: Callable[[], list[int]] = list`, `defaultdict(int)`):
  the lambda that calls it, for `int`, `float`, `str`, `bool`, `list`, `dict`, `set` and the program's
  classes.

A generic function becomes a C++ function template; a call names its type arguments
(`first<snakehead::Int>(xs)`), since deduction would take an int literal as `int`. A generic class
becomes a class template, `template <class T> struct Box : snakehead::Object`, its descriptor a
templated static member, and an instance `Box<snakehead::Int>*`; a field of a type parameter is a
plain `T`, stored through `snakehead::shaded` (the write barrier) like the other fields.

## Unions

`A | B | ...` in annotations (SPEC.md 3.2). `T | None` of an object type stays a pointer
that may be null; any other union, `int | str`, `int | None`, `list[int] | None`, becomes a
`std::variant` of its members in a canonical order (by name, None last), so `int | str` and
`str | int` are one type.

At a host function's boundary `X | None` of a value type is `std::optional<X>` in the host's C++
instead, converted at the call ("The host API and the project file").

`Optional[T]` and `Union[A, B]` (from typing) are other spellings of `T | None` and `A | B`.

- A value of a member's type (or of a subclass of a member) is stored as that member; a union
  of some of the members converts to a larger one.
- `isinstance(x, T)` with a member `T`, and `x is None` / `x is not None`, test which member it
  holds. For a local they narrow it, as mypy does: in an `if` and its `else`, in a `while` and after one that no `break` leaves, after
  `and`, after `or` (where the earlier operands were false: `x is None or x.n > 0`), and after
  an `if` whose body returns, raises, breaks or continues. Narrowed to one
  member, the local reads as that member; narrowed to several, it is still the union, and later
  tests narrow further.
- A call of a function or a method whose result is a `TypeIs[T]`, with a name or a path of names as its first argument,
  narrows that one, as mypy does: a T where it holds, none where it does not (`Check.told`, `tests/cases/type_is.py`). The
  function is not believed alone, since what it says is how the value is read. Where the body of a module's function is one `return` of the test for
  just that type (`isinstance(x, T)`, `x is None`, an `or` of them), the call is that test. Otherwise the call is followed by the test, and where
  the two differ it raises `TypeError` (`is_short() gave False for a value of its TypeIs[str]`). A call that narrows nothing
  (`b = is_short(x)`) is a call of a function that gives a bool. Dynamic code is narrowed only by a body that is the test, unless its program compiles as typed code alone (then it has typed code's rules). `T` is
  what `isinstance` can show: a class, an Enum, a built-in type, None, `list[Any]`, `dict[str, Any]` or a union of them;
  `TypeIs[list[str]]` is refused, since no test shows it.
  Not yet: a function defined in another, and a function given as a value, whose result is a bool there; an `object` tested for an Enum.
- A `T | None` as a condition (`if x:`, `not x`, `x and x.n`): not None, and then the T's own truth
  (an object without `__bool__` and `__len__` is true). Where it holds `x` is a T, as mypy narrows
  it; where it does not, it is still a `T | None`. A union with more members is no condition yet.
- An assignment to a local of a union (or a `T | None`) narrows it to the value's type, as mypy
  does: after `n = n or 10` of an `int | None`, `n` is an int.
- A field (of self or of a local) narrows as a local does, `if self.next is not None:
  self.next.name`; so does a field path through more objects, `if self.mid.leaf is not None:
  self.mid.leaf.v`, `isinstance(m.body.shape, Circle)`. An assignment to a field
  of any name on the path (of any object: `m.leaf = None` may be `self.mid.leaf`, `self.mid =
  m` changes what `self.mid.leaf` is), or to the local it starts from, ends it. A call in
  between may change the field without Python's typing seeing it, so each read of a narrowed
  field checks it again (the whole path read again), as SPEC.md 4.3 rows 10 and 11 decide: None
  by then is CPython's AttributeError where an attribute or a method of it is read
  (`snakehead::not_none_attr`; `not_none_store` with CPython's text for a store), and a TypeError
  where it is only passed on or stored (`snakehead::not_none`: `field 'n' of 'C': expected T, got
  NoneType`); another member is a TypeError (`snakehead::narrowed_member`: `field 'n' of 'C':
  expected int, got str`). The HIR's `NotNone` carries the use (`Hir.none_use`), which
  `Check.attribute_read` sets where an attribute is read; the lowering writes the field's name,
  its class and the members' names (CPython's `__name__`) into the call, and the runtime picks
  the member held (an object's own class), the text built by one cold function
  (`detail::narrowed_type_fault`) at the caller's line.
- `if x is None: x = N()` leaves x an `N` after the if, for a local, a module variable and a class
  attribute: where paths meet, an assignment of a narrower value stands for the other path's test
  (`Narrow.meet`).
- An assignment narrows a local, as mypy does: after `node = Node(1)` a `node: Node | None` is a
  Node, and a `v: int | str` an int after `v = 5`, until the next assignment (a loop's body that
  assigns it starts without the narrowing). Its declaration does not (`x: int | None = 5` is an
  int | None). What is asked of it afterwards may still be for another member: `if p:`, `p == None`,
  isinstance() and a match take the declared type. The side of a test that never runs (`v = 5`, then
  the body of `if isinstance(v, str):`) is checked with what the test says of the declared type,
  where mypy does not look at it, and where paths meet it counts for nothing (`Narrow.never`).
  An object of a subclass is read as one (`p = Sub()` of a `p: Base | None`), and an int given to a
  `float | None` as the float it becomes. A variable that functions share (a module
  variable one rebinds, a `nonlocal`) is not narrowed so, which mypy accepts and Snakehead rejects:
  a call may have set it to None since, and a checked read would raise where CPython goes on.
  A program that 0.2 accepted may be refused for it, as mypy refuses it: after `v = 5` of a
  `v: int | str`, `y = v` makes `y` an int and `xs = [v]` a `list[int]`, so `y = "s"` and
  `xs.append("b")` are errors. Declare the wider type: `y: int | str = v`, `xs: list[int | str] = [v]`.
- A module variable read in a function (any function, whether or not one rebinds it), a class attribute the program assigns and a local a nested
  function assigns are read again with the same check. For an optional reference (`N | None`) the
  check is left out where only forms known to run no code of the program stand between the test and the
  read (`Narrow.silent`, `Narrow.silent_unit`: names, constants, plain fields, the operators and
  comparisons of int, float, bool and str, `len()` and the truth of built-in containers, list and tuple
  literals, `str()`, `int()`, `min()`, `max()`, `print()` and f-strings of such values, and loops over
  `range()` or a list whose body holds nothing else); any other form counts as running code
  (`tests/cases/global_narrowed_dunders.py`). A field, and a member of a union, is always checked.
  In a generator or a coroutine the module's top may assign the variable between two steps, so a read after a
  `yield` or an `await` is checked too (`tests/cases/module_var_narrowed_steps.py`).
- An assignment to a field narrows it to the value's type, as mypy does: after `self.kids = []`
  (a `list[Node] | None` field) or `if self.kids is None: self.kids = []`, `self.kids.append(k)`
  is accepted, each read checked again as above. The narrowing ends where a test's would: at an
  assignment to a field of that name, of the local, or in a loop over its back edge. Where paths
  meet (after an `if`, a `try`), what every path that runs on ends with holds on; an `except`
  handler and a `finally` start with only what the `try` body cannot have undone.
- A value narrowed already may be tested again (`a.next = b`, then `if a.next is not None`).
- An assignment to a field reads its value under what holds before it, so `self.head =
  self.head.next` after `if self.head is not None` is accepted. An augmented assignment to a
  narrowed field, `self.count += 1` after `if self.count is None: self.count = 0`, is
  `self.count = self.count + 1` (the object is a local or self, read once either way), which
  narrows the field to the result's member; a list narrowed from a union is rejected, since
  `+=` extends it in place.
- `==` and `!=` on a union before narrowing, for the unions that may be dict keys (int, str,
  bool, None and plain Enum members): the other operand converts to the union, and the
  variants compare the member first, then its value, as CPython finds values of those types
  equal (`k == 0 or k == "zero"`). A union with members whose values compare equal across
  types (int and float; a NamedTuple and a tuple; two NamedTuples; a set and a frozenset; bytes
  and a bytearray) is rejected.
- `r.line` of a union whose members all have the attribute, a field or a property (of those a test
  left, where it is narrowed): read of the member it holds, one `isinstance` test after another;
  its type is the attributes', or their union where they differ. A method call (`r.close()`), of
  classes and built-in types alike, a store (`r.line = 1`) and `r.line += 1` are of the member held
  too (`Check.of_each_member`, `union_store`; `tests/cases/union_methods.py`): the arguments are
  checked against each member's method and evaluated once. A union with a member that has none, None
  among them, wants a narrowed `r`.
- A list display added to a list, `xs + [x]` and `xs += [x]`, is a list of its type, as mypy types
  it from the context: `[A(1)]` beside a `list[A | B]`, `[]` beside any.
- A tuple display where a tuple is expected gives each item its own type there: None and a
  member's value for an item of a union or a `T | None` (`("a", None)` as a
  `tuple[str, int | None]`), an object of a subclass for one of a base class. `None if c else x`
  of an `x` that may be None already, or of a union, is that type with None.
- `==` and `!=` with a union that holds objects or containers, a recursive one too
  (`Ty = TInt | TList | TFun`, `T | None` of a dataclass): the member first, then the two values
  as `==` on that member compares them (`snakehead::py_eq`: a dataclass by its fields, a list
  item by item, an object without `__eq__` by identity). Each side may be the union, a member,
  None or a union of some of the members; both convert to the union of all
  (`Builtins.union_operands`). Where a member's class has an `__eq__` of its own, which CPython calls with a value of
  another member, the two are compared member by member (`Check.eq_of_members`).
- `==`, `!=` and `x in xs` of an object and a value of another type (`Decimal(1) == 1`, `1 == v`): the `__eq__(self, other: object)` of
  the left one, then of the right one where that gives NotImplemented, then False. A class whose `__eq__` may answer for a value not
  of its class has it a second time, for an `other` of any type (`Semantic.Eq_object`), kept where a comparison asks it.
  Dynamic code's `==` asks that one too, in containers as well (`tests/modules/eqdynmain`); where it does not check for any type, it
  raises a TypeError there that says why.
  Not yet: a class with an `__ne__` of its own under `!=`, dict keys that are equal across types. Tests:
  `tests/cases/eq_asked.py`, `eq_asked_more.py`, `tests/rejects/union_eq_own_eq.py`.
- Objects of a union are compared at once where the members are all classes below one with an `__eq__` (or None): they are compared as
  objects of that class (`Types.union_family`, tests/cases/union_family_equal.py).
  An int or a bool equals a float member of the same value, and bytes a bytearray's
  (`tests/cases/union_equal_numbers.py`); so do they in a list's `in`, `index()`, `count()` and
  `remove()`. A union of an int and an IntEnum, a str and a StrEnum, a set and a frozenset, or a
  tuple and a NamedTuple is refused in all of these.
- A local narrowed to some of its members converts to the union of those where it is expected
  (`snakehead::union_cast`): `x: int | str | None`, after `if x is not None:`, passed as an
  `int | str`. A field so narrowed is checked again there: another member by then is a TypeError
  (`field 'v' of 'Box': expected int | str, got NoneType`).
- `isinstance(x, A)` of a union whose members lie below `A` (`Dog | Cat | None`, asked for `Animal`) holds of each of those, and narrows to them.
- `isinstance(x, (A, B))` tests each type and narrows to those members. A str, a bytes or a
  bytearray in the tuple that is no member of the union, beside one that is, is never held (a body
  checked for `T = str` may ask `isinstance(x, (str, bytes))` of a `T | Callable[...]`).
- A `Callable` may be a member (`str | Callable[[Match[str]], str]`): a lambda, a function's name, a
  method or a class given where the union is expected is taken as it. One `Callable` alone, which
  `isinstance` with the other members tells apart; such a union is not printed or compared
  (`tests/cases/callable_unions.py`).
- A constrained type parameter may stand beside instances of generic classes and Callables
  (`def compiled[S: (str, bytes)](p: S | Pattern[S]) -> Pattern[S]`): a call gives S from either
  member (`Check.unify_members`). For each constraint the union must have as many members, in the
  same canonical order, since the template's `std::variant` is written once
  (`tests/cases/generic_param_unions.py`, `tests/rejects/union_param_and_constraint.py`).
- In dynamic code an `int | float` is a number, whether a hint says it or the inference: `+ - * / // % **`, `-x`, `+x`, `abs()`, the comparisons (`0 < x < 10`), `x += 1`, a condition, `int(x)`,
  `float(x)` and `bool(x)`, beside another or an int or a float. An int stays an int, as in CPython: the result is a `float` where one
  operand is one or for `/`, else an `int | float` (`tests/cases/union_numbers.py`; `snakehead::num`, dynamic.hpp). In typed code
  its arithmetic is an error (SPEC.md 8.1, item 23): narrow it first.
- `print`, `str()`, `repr()` and f-strings show the member it holds, as CPython does; so do
  containers of unions (`[1, 'two']`).
- Unions of ints, strs, bools, plain Enum members, None and frozen dataclasses (those with the
  `__hash__` and `__eq__` @dataclass generates) are dict keys and set elements, and so are tuples
  of them, `tuple[T, ...]` included. A frozen dataclass may hold such unions and tuples in its
  fields, itself among them (tests/cases/union_classes.py).
  So are unions of classes below one with an `__eq__`, each with a `__hash__`.
  Members whose values compare equal across types (an int and a float, an IntEnum member and an
  int) are rejected: the runtime compares the member first.
- A conditional expression whose branches have different types is a union where one is
  expected: `n - 1 if n > 0 else None`.
- Members isinstance could not tell apart are rejected: a class and its subclass, `int` and
  `bool`, two list types.

## Type aliases

A module-level `Name: TypeAlias = T` (from typing), or an unannotated `Name = T` whose value
reads as a type by its spelling, names the type `T` in annotations, as mypy reads it
(`Decl.type_alias`): a subscript of a typing form (`Vec = tuple[float, float]`,
`Mode = Literal["a", "b"]`, `MaybeShip = Optional[Ship]`) or of a generic class of the module, a
union of such types, None and names of the builtin types and of the module's classes and
aliases, or one such name alone (`Target = Ship`). A union may name other modules' classes and
aliases too (`P = Dot | shapes.Circle`: `Front.imported_aliases`, `tests/modules/unionalias`).
Anything else is a module variable; to make an alias of a class another module defines, alone,
annotate it with `TypeAlias`. An alias is not a
value: `Target()` is a compile-time error (call the class itself). Another module imports one
as any name (`from shapes import Vec`).

`type Name = T` (Python 3.12, PEP 695) is the same alias, whose `T` may name classes and aliases below it, as CPython
reads it only where it is asked for. It stands at the top of a module, in typed and in dynamic code and at the REPL. The tree holds it as
`Name: TypeAlias = T` with a place of its own (`Ast.type_statement`). Not yet: type parameters (`type Pair[T] = ...`), a recursive
one, one inside a function, a class or a block. Tests: `tests/cases/type_statement.py`, `tests/modules/typestmt`,
`tests/rejects/type_statement_*.py`.

## match statements

`match` (PEP 634) is checked as the if statements it is, so it narrows as mypy narrows and the
C++ is an `if` chain. `match` and `case` stay ordinary names elsewhere (soft keywords: the lexer
makes them keywords only where they head a match statement or a case clause); the parser takes
the whole grammar (tests/parser/cases/match_syntax.py and CPython's own test_patma.py give the
same tree as CPython's `ast`).

- The subject is evaluated once: a local not bound by any pattern is used as it is (and is what
  the cases narrow), anything else goes into a hidden local (`snk_h_subject_12_4`). Of a field
  (`match x.e:`) the cases narrow the field too, read again in an arm, until what ends the narrowing
  of `isinstance(x.e, A)` ends it (`Narrow.note_subject`). `match a, b:`
  evaluates each element once and matches the sequence patterns element by element; a tuple
  subject is taken apart once where a case matches its elements.
- Patterns, each as its test: a literal (`==`, with `isinstance` first on a union: `case 0` of an
  `int | str` is `isinstance(v, int) and v == 0`, and an int literal matches a float member as
  CPython's `==` does); None, True and False (`is`: True and False only of a bool); a capture and
  the wildcard; a value (`Color.RED`, `module.CONST`); a class pattern (`isinstance` where the
  subject's type does not decide it, then its fields: positional sub-patterns through a
  dataclass's `__match_args__`, its fields with its bases' first, or a NamedTuple's, its fields,
  and keyword ones by field name;
  `int(x)`, `str()`, `Color(c)` and the other built-in types match the subject itself); a sequence
  pattern over a list (`len(xs) == n`, or `>= n - 1` with `*rest`, which is a slice) or a tuple
  (its length is its type's: another length never matches and is rejected); a mapping pattern
  over a dict (`k in d` for each key, then `d[k]`; `**rest` is a dict comprehension of the other
  items, in order); `|` alternatives (names bound in them take the value of the first alternative
  that matched); `as`.
- A sequence pattern over a `tuple[T, ...]` tests its length as a list's; `*rest` is a list.
- A sequence pattern over an `object` or an `Any` of typed code matches a list or a tuple (a NamedTuple
  is one), its items as a `list[Any]`; a mapping pattern a dict, as a `dict[str, Any]`. A program with a
  module of its own of dynamic code, whose deque or range CPython matches too, is refused one
  (`tests/cases/match_object_sequences.py`).
- Alternatives that take parts out, captures in them or not (`case TList(TInt()) | TFun(_, TInt())`),
  are tried in turn: a flag (`_matched_alt_37_13`) is set by the first that matches, each later one
  is inside `if (!_matched_alt)`, and what a name binds is held in a hidden local
  (`_part_capture_x_...`) until the whole pattern has matched, as CPython binds it only then. So is
  an alternative that binds a name and has several tests, `A(x) | B("k", x)` (`tests/cases/match_or_tested.py`).
  A subject of a union type is narrowed to the members the alternatives name.
- A case whose tests need a part of the subject as a local (a nested class pattern, an element
  tested further) takes it into a hidden one first, named after it (`_start_92_18`).
- Captures are bound once every test passed, and before the guard runs (CPython binds them
  first: a name stays bound where the guard then fails). Cases made of tests alone are an
  `if`/`else if` chain; a case that binds names and has a guard, or takes parts out before
  testing them, sets a flag (`_matched_12_4`) that the cases after it test (`if (!_matched)`).
  Where no case before has matched, the subject is narrowed by what the cases before took in
  full. Definite assignment follows the flag through the paths, so a match whose every case
  returns needs nothing after it (the C++ gets `snakehead::unreachable()` there).
- A match whose last case covers what the cases before left of the subject's type (the members
  of an Enum or a union, True and False) makes that case the chain's `else`, as mypy's
  exhaustiveness check finds it: no `case _` is needed.
- Rejected, each with its own message: an irrefutable pattern before other cases, a name bound
  twice, alternatives binding different names, a pattern that can never match the subject's
  type (a sequence pattern of a str or of a tuple of another length, True of an int, a value of
  another type), positional sub-patterns of a class with no `__match_args__` (only dataclasses
  and NamedTuples have one here), more of them than it has, an unknown field, two starred names, a built-in
  type other than those `isinstance` narrows an `Any` to (`tuple()` of an `Any`).
- A class pattern of a subclass where the subject's type is its base class (`case Circle():` of
  a `Shape`) is the descriptor's subtype test of "Runtime type information", as `isinstance`;
  of an `Any` (`tests/cases/match_classes.py`), each class pattern tests the box's tag as
  `isinstance` does and narrows the subject the same way: `int()` (a bool matches it too, as in
  CPython, but reading one as an int is a TypeError fault, see Any), `float()`, `bool()`,
  `str()`, `list()` (a `list[Any]`), `dict()` (a `dict[str, Any]`) and a class; `None`, `True`
  and `False` test it by identity. Value patterns of an `Any` (`case 0:`) are rejected as `==`
  on it is: narrow it first.

## Any

In dynamic code the compiler looks for what a name with the hint `Any` holds, as for one without a hint, and makes typed code
of it where it finds that; results and errors are the same (docs/design/flow-types.md, 14).

`Any` only where it is written (SPEC.md 3.2): `x: Any`, `list[Any]`, `dict[str, Any]`,
`-> Any`, a field or a parameter of type `Any`. `Any | None` is `Any` (a box holds None too);
a union of `Any` with one other type is a `T | Any` (below); with more it is rejected. It holds None, a bool,
an int, a float, a str, a bytes, a bytearray (the same one: what changes it is seen), a tuple of those, a
`list[Any]`, a `dict[str, Any]` or an object of a class, which `isinstance()` and `snakehead.types.narrow()` read back.

- **The box.** An `Any` is a `snakehead::Any` (`runtime/include/snakehead/any.hpp`), a value of 16
  bytes: a tag and a payload. The tag is a `snakehead::Descriptor`, the type identity the collector
  and `isinstance` already use: null for None, `snakehead::int_type`, `float_type` or `bool_type`
  for a number (the descriptors `type(x)` gives for one, which no object has), or the heap
  object's own: `StrObject`'s for a str, `ListObject<Any>`'s for a `list[Any]`,
  `DictObject<str, Any>`'s for a `dict[str, Any]`, the class's for an object (a subclass's where
  it is one): the boxed value's own descriptor. The payload is the int64, the double, the bool
  or the object pointer. The box has
  a `trace_fields`, so a field, a container element or a cell of type `Any` is traced like any
  other value; the write barrier shades it as it shades a pointer.
- **Storing** a value where an `Any` is expected boxes it (`snakehead::box`): None, a bool, an int,
  a float, a str, a bytes, a bytearray, a tuple of values that can be stored (a tuple of their boxes,
  which is a copy: a tuple does not change), a `list[Any]`, a `dict[str, Any]`, an object of a script class (not generic,
  not a value struct), `T | None` of one, a union of those (the member it holds), a value of a
  Literal type of ints, strs or bools (as its type's value). A dataclass, a heap NamedTuple and
  an exception are objects of their class. Other types are rejected, since `isinstance` could
  not give them back: a `list[int]` (isinstance narrows to `list[Any]`; build the list as a
  `list[Any]`), a set, an Enum member, a function, a generator, an
  instance of a generic class, a host class's object, a value struct (a frozen dataclass or a
  NamedTuple whose fields are all values: a C++ value with no header; its type's descriptor
  exists, and in a program with dynamic code a copy goes in, in a `snakehead::ValueBox`), a Protocol value (an
  erased `P_of<T>` wrapper, whose descriptor is not the object's class) and a TypedDict (a dict
  in CPython, where `isinstance(x, dict)` holds, but an object of its own type here). A list or dict
  literal where an `Any` is expected is a `list[Any]` or `dict[str, Any]`. Boxing allocates
  nothing: the box is a value, so `@noalloc` code may box, and an object in its function's frame
  stays there unless the box escapes (the escape analysis follows the object through it).
- **Narrowing.** `isinstance(x, T)` of an `Any` tests the tag (`snakehead::any_is_int` ...: of a
  built-in type, the tag's `kind`, so `isinstance(x, list)` holds for a box of any list, as in
  CPython; `any_is_object<C>` is the descriptor subtype test of "Runtime type information",
  through the tag's display of ancestors, so a subclass's object narrows to its base) and
  narrows a local,
  or a field of a local or self, to `T` where it holds, as for a union: `int`, `float`, `bool`,
  `str`, `bytes`, `bytearray`, `list` (to `list[Any]`), `tuple` (to `tuple[Any, ...]`), `dict` (to
  `dict[str, Any]`) or a class (`tests/cases/any_bytes_tuples.py`). A Protocol or a
  TypedDict as `T` is rejected, as for any value, and an `Any` where one is expected is
  rejected too (narrow it to a class first). Where the test fails the value stays an `Any`. A
  narrowed `Any` reads as its `T` (`snakehead::unbox_int` ...), the tag itself checked again (a
  `list[Any]` only, by `ListObject<Any>`'s descriptor): a field may
  have changed since its test (a TypeError, as for unions: `field 'v' of 'Box': expected int,
  got str`, SPEC.md 4.3 row 10), and `isinstance(True, int)`
  holds, as in CPython, but a bool read as an int would print as 1 where CPython prints True,
  so it is a TypeError fault (`tests/expect/any`); test `isinstance(x, bool)` first.
  `isinstance(x, (A, B))` of an `Any` tests without narrowing.
- **Using** an `Any` that is not narrowed is an error saying to narrow it: arithmetic,
  attributes, methods, indexing, calls, iteration, unpacking, truth, `print`, `str()`, f-strings,
  `==` and `<`, `in`, builtins such as `len()`, `type()`, `hasattr()`, `getattr()` and
  `setattr()`; and passing it where a concrete type is expected
  (an argument, a return, an annotated variable, a field): `Any` never flows into a typed place
  unchecked. mypy accepts all of these; Snakehead is stricter here by design, as if the value were an
  `object`. Allowed without narrowing: storing it (in a variable, a field, a `list[Any]`, a
  `dict[str, Any]`), passing it where an `Any` is expected, returning it as `Any`, `x is None`,
  and `x is obj` with an object (whether the box holds that very object; `is` between two `Any`
  values is rejected, since CPython's answer for ints and strs depends on its caches).
- Containers of `Any`: a `list[Any]` appends, indexes, pops, iterates and slices as any list,
  and a `dict[str, Any]` as any dict; what compares elements (`in`, `index()`, `count()`,
  `remove()`, `sort()`, `==`) or prints them is rejected until they are narrowed. A
  `list[int]` is not a `list[Any]` (mypy accepts it there): the elements of a `list[Any]` are
  boxes.
- **Overloads.** An implementation may return `Any` under overloads that give an `int`, a
  `float`, a `bool`, a `str`, a `list[Any]`, a `dict[str, Any]`, a class or `Any`: a call reads
  the box as the overload's type (`snakehead::unbox_int` ...), its tag checked, so an implementation
  returning another type than its overload says is a TypeError, as for a union result (with
  row 10's text here, `expected int, got str`).
  An overload giving another type (a tuple, `None`...) under an `Any` result is rejected.
  An `Any` argument picks no overload until it is narrowed: it fits no concrete parameter.

### T | Any

typeshed types what is a `T` or `None`, but which a program seldom has to test for None, `T | Any`
(`Match.group()`), and mypy lets it be used as a `T`. Snakehead reads such an annotation as "a T
that may be None" (`Hir.TMaybe`), in a standard module or in the program; it holds nothing else.

- It is held as a `T | None` and is one wherever None may go: printed, compared with `==`, tested
  (`x is None`, `if x:`, `match`), which narrows it, stored in a `T | None` or in another
  `T | Any`. A variable, a list's items, a dict's values without an annotation keep the type.
- Where a `T` is needed, it is read as one, and None there raises (`Types.settle`, which wraps it
  in a `NotNone` with its use, `Hir.none_use`). What it raises is what CPython does, with its text:
  an attribute or a method is AttributeError (`'NoneType' object has no attribute 'upper'`);
  arithmetic, an order, an index, `len()`, `int()`, a loop, a call and the like are TypeError
  (`Check.none_operands`, `none_ordered`, `none_argument`); a key looked up in a dict of `T`s is
  KeyError, and None is `in` no container of `T`s.
- Passed to a parameter, returned, or assigned to a variable of type `T`, None is a TypeError of
  Snakehead's own (`expected str, got NoneType`): a `T` cannot hold it, while CPython goes on until
  it is used. An operand is tested as it is evaluated, before the operands after it.
- A `list[T | Any]` is not held as a `list[T]` is, though mypy takes one for the other. Where the
  other is expected, a new value (a call's result, a display) becomes a new list of its items, each
  read as a `T`, and so does a dict; a tuple, which cannot change, always does. One that a variable
  holds is an error, which says to annotate it where it is made
  (`tests/rejects/maybe_list_passed.py`).

`tests/cases/maybe_none.py`, `maybe_none_kinds.py` and `maybe_none_places.py`.

## Containers with the types of their items

Three functions of `snakehead.types` know what `isinstance()` does not say, the types in a container. They run under CPython too, and pass `mypy --strict`:

```python
from snakehead.types import is_type, make, narrow

xs = make(list[float], [0, 1])      # [0.0, 1.0]: a new list[float]
if is_type(x, list[int]):           # x is a list[int] here
    print(sum(x))
ys = narrow(list[int], x)           # x as a list[int], or TypeError("expected list[int], got list")
```

### make

`make(T)` and `make(T, x)` give a new container of the type `T` with what `x` holds.

- **`T`** is a `list`, a `dict`, a `set`, a `frozenset`, a `tuple` or a `deque` with the types of its items, in one another as deep as you like; or a generic class with its
  types: `make(Box[float], a, n=b)` is `Box[float](a, n=b)`. A plain type is an error that says what to write (`int(x)`, `C(...)`).
- **Numbers are converted**, in the containers inside too: an int where `T` has a float, and a bool where it has an int (or a float, where it has no int). In a union a value
  whose type is there stays as it is. Any other value is a `TypeError`, or an error when the program is compiled if its type is known then.
- **`x`** is any iterable (a mapping or pairs for a dict). The result is always a new container, and so are those in it.
- **In python mode the container has its type for good**: `xs.append("a")` is a `TypeError`, where CPython appends. `make(list[int], x, fixed_type=False)` gives a list as
  python mode makes its own, with the numbers converted. In snakehead mode each container has its type always, and `fixed_type=False` is an error.

Not yet: in python mode a `deque` in another container; `*args` and `**kwargs`.

### is_type and narrow

`is_type(x, T)` says whether `x` could be given where a `T` is expected, and `narrow(T, x)` gives `x` itself if so. Neither copies or converts anything, and no list takes another type by being asked.

- **`T`** is a container's type or a generic class's with its types. For `int`, `str` and plain classes use `isinstance()`; `narrow()` takes those too, as before.
- **The type counts, not what `x` holds at that moment**: a list of python mode is a `list[int]` where all that it ever held are ints, and an empty one that never held
  anything is a list of any type. A `list[int]` of snakehead mode is no `list[int | None]`, as it could not be given as one. An int is no float and a bool no int: `[1, True]` is no `list[int]`.
- **In snakehead mode** `x` is a `T` where the answer is `True`, and has what an argument of that type has until the function returns: a value of another type that other code puts in
  meanwhile is a `TypeError` there. Where the static type of `x` says that the answer is always `False`, the call is an error.
- **Under CPython** a container does not know its type: the support package looks at every item. [Differences](differences.md) lists where the answers differ.

Not yet: a `deque`; the objects of a generic class of python mode, which do not have their types.

## mypy --strict

Every program Snakehead accepts passes `mypy --strict` (SPEC.md 3.1; `tests/mypy_test.py` checks
every test program), but for one that leaves it to a use whether an int literal is a float ([below](#an-int-literal-without-a-hint)): mypy
takes it as an int at once. What strict mypy rejects for implicit `Any`, Snakehead rejects too:

- unannotated functions and parameters are not rejected: inference fills their hints
  (Inference, below), and what it cannot decide is rejected (`tests/rejects/infer_*.py`,
  `missing_annotation.py`: a function a host may call);
- bare generic types, `list`, `dict`, `set`, `tuple`, `Callable`, `Iterator`, `Generator`,
  `Coroutine` and a generic class without arguments (`strict_bare_*.py`). Dynamic code takes `list`, `dict`, `set`,
  `tuple`, `frozenset`, `deque` and a generic class so: ones of `Any`, or of the type every use agrees on
  (`tests/cases/dynamic_bare_hints.py`, `dynamic_bare_hints_inferred.py`);
- unannotated decorators (`strict_untyped_decorator.py`);
- names from modules without types: only the program's own modules, the standard modules Snakehead
  types and host API stubs can be imported (`strict_untyped_import.py`, `bad_import.py`).

Two gaps were closed with it:

- `# type: ignore` and type comments are rejected in typed code (in dynamic code, `# snakehead: mode=python`, they are comments): mypy reports an ignore it does not need
  (`warn_unused_ignores`) and checks a type comment Snakehead never reads (`strict_type_ignore.py`,
  `strict_type_comment.py`);
- no implicit re-export (`no_implicit_reexport`): a name a module imports is another module's
  only when imported as itself (`from m import x as x`, `import m as m`), by `from m import *`,
  or listed in `__all__` (`tests/rejects/modules/implicit_reexport*.py`).

One more after runtime type information: Snakehead types `getattr(x, "a")` by the attribute, where
mypy's `getattr` gives `Any`, so returning it (or arithmetic, an attribute, an index or a method
call on it) from a function whose result is not `Any` is rejected, as `warn_return_any` does
(`strict_return_getattr.py`); assign it to an annotated variable first.

## Inference

Code written without hints is compiled as if the hints were written (SPEC.md 3.5,
revision 2). `Infer` runs the checker in an *inference run* (`Implicit.active`), then writes
the hints it found into the syntax tree, and the checker checks that tree as usual.

- **Implicit templates.** In an inference run an unannotated parameter is a placeholder type and
  an unannotated function is a template: each call checks its body once for the call's
  argument types (`Check.template_instance`, memoised on `function(types)`), with a placeholder
  result that its returns bind (`Types.expect_placeholder`: `T | None` and a nominal base join;
  int and float do not). Methods (with their override family), constructors (an implicit
  `__init__` declares the fields), `super().__init__`, function values (a placeholder type per
  function, a lambda or a nested `def`, each call an instance) and generators (their yields)
  go the same way. The roots are the templates whose parameters are all written (`main`).
  A root that reads a field of a class nothing has made yet (its `__init__`'s parameters, and so
  the field's type, are filled by a call in a module checked later, or in `main`) is put off to the end
  of the run (`Implicit.postponed`); it is an error only where no call of the program makes the class.
  A call is typed by its instance's own result, narrower than the signature that joins every
  call's (`to_base(Sub())` is a `Sub` where `to_base(None)` makes the result `Sub | None`), so
  an inference run does not reject `x is None` of a value that is never None: the final check,
  on the written hints, does.
- **Runs start over.** What a run cannot settle at once it records in `Implicit` and starts
  again: a recursive call before any return is known (`Implicit.Pending`: the statement is left
  out, and the next run uses the returns that did not wait, or the part of one that did not: an arm of a
  conditional expression, an operand of `+`, `or` or `max()`, `Check.known_part`; a function with no `return x`
  gives None at once), a partial type settled by its first
  use (`xs = [None] * n`: a list of `T | None`; `x = None`, `xs = []`, `{}`, `set()`, a parameter whose default is None, an empty container
  passed where another call gives the type, or to a function that calls itself, whose body does). While a partial type is unsettled, a statement
  that fails is left out (and its blocks still checked); the first such error is reported if
  the run ends without settling it.
- **Hints.** Each function's distinct instances become its forms, tried in order where the final
  check rejects one inside the function: the join; bare type parameters where the body never
  inspects the values (`Infer.parametric`); a union where the body narrows the parameter
  (`isinstance`); constraints, which the checker checks once per constraint (Generics). A
  function parameter's `Callable` is written in the others' type parameters. Positions share a
  type parameter only where the body links them (`Infer.linked`).
- **Aliases in hints**. A type with brackets or `|` (`tuple[float, float]`,
  `list[...]`, `Ship | None`, `Box[int]`) that one of the module's type aliases stands for
  exactly is written as the alias, at every level (`list[Vec]`), the first such alias in
  source order (`Infer.aliases_in`, `Infer.spelled_compound`). Only the aliases the program
  reaches are declared, so an alias that only a stripped hint used is not written. A type
  named by one word (`int`, a class, an Enum) is written as that word even where an alias
  stands for it (`Score: TypeAlias = int`, `Target = Ship`): that alias would otherwise rename
  every hint of that type in the module.
- **Before the run**, hints that need no inference are filled: `__eq__(self, other: object) -> bool`,
  `__str__ -> str`, `__init__ -> None`, and an override's parameters and result from the written
  (or host stub) method it overrides.
- **Not compiled:** an unannotated function never called (a warning, `never-called`: differences.md, "Warnings"). An error instead for
  one in a module without a main guard, which a host may call.
- `snakehead check --report=types` prints each filled signature and hint; `-X emit-annotated` prints
  the source with them written in as text (a test aid);
  `-X write-record=FILE` writes the record of them and `-X record=FILE` reads it (a recorded
  hint unchanged in the source is inferred again). `tests/infer_test.py` checks the programs of
  `tests/infer` (written without hints): the `--report=types` lines, mypy `--strict` over the
  annotated source, the same C++ for P and annotated(P) (comments and place-named temporaries
  aside), the record and the warning; `corpus_test.py` runs them against CPython.
- A program that leaves no hint out has no inference run: it is checked exactly as before.
- **`snakehead annotate FILE...`** (`compiler/ocaml/src/driver/annotate.ml`) writes the hints: for each def whose
  header gets one it prints the filled header with the formatter (`Pyfmt.def_header`, the
  defaults and written hints quoted from the source) in place of the header's lines, and each
  assignment that gets one with `Pyfmt.simple_stmt`; a comment inside such a header (which the
  printer would move) makes it insert the hints as text instead. The imports the hints need go
  after the docstring and the `__future__` imports; where a parameter's, a result's or a type
  parameter bound's hint names a class of the module's top before that class statement ends
  (`Infer.needs_future`), `from __future__ import annotations` goes right after the docstring,
  and the name stays unquoted (CPython before 3.14 evaluates a def's annotations with it); no
  other line changes. It then writes
  `snakehead.hints` (the record, beside the project file, else beside the program: the entries of
  the program's modules made anew, keyed `file::qualname(param)` / `->` / `[]` / `::target`
  from the record's directory). A second annotate changes nothing: the recorded hints are taken
  out before the run, inferred again and printed the same. `tests/annotate_test.py`: the round
  trip on `tests/infer` (mypy `--strict`, the same C++, a second annotate, only hint lines
  changed), `--check` and `--diff`, and the record (a new call re-infers an unedited recorded
  hint; an edited hint is fixed).
- **The build cache.** A module without hints is keyed on the signatures inferred for it, which
  its callers decide: they are in its C++ and its interface summary, so a call with a new type
  recompiles it and its importers, and an edit that infers the same signature recompiles it
  alone (`tests/cache_test.py`). `snakehead.hints` is one of the build's inputs.
- **Instances reused across runs**. A run is a
  deterministic function of the records, so run n+1 does what run n did until it first reads a
  record run n wrote (it diverges there). Each instance records the records it read (the
  `Implicit.find_*` accessors; with those of the instances checked or reused inside it) and what
  it left for the code after it: the instances it made, the functions it called, the fields it
  declared, the classes it finished, and the checker's counters (`Check.record_instance`). Run
  n+1 replays such an instance instead of checking its body (`Check.reuse_instance`), unless it
  read a record run n wrote or the run has diverged; its types are carried over by name, as each
  run declares the classes again. An instance that changed anything else (a generic class's
  instance, a closure, a function value, a class's flags: `Implicit.touch`, `Check.reuse_mark`)
  is not recorded. A run that reused anything and ends, or stops at an error, runs once more
  reusing nothing: the hints and the errors come from a run that checked every instance.
  `SNAKEHEAD_INFER_RESTART=1` checks the whole program in every run (the mode before), and
  `tests/reuse_test.py` compares the two over `tests/infer` (with annotate and the record), the
  hint-stripped corpus and `tests/cases`, and generated programs.
- **Bodies left out of a run**. What a run makes of a function whose types are written is thrown away: the check that counts comes after
  the last run. So a body is checked in one run and in none after it, of this load of the program or of a later one, where its module and
  those it imports leave no hint out and are no dynamic modules, and where that check left nothing behind but numbers: no warning,
  no record read, no instance of a generic class (`Check.checked_once`, `Unchanged`). In practice those are the standard library's.
  The check of the start's order (`Check.check_init_order`) follows calls into such a body, and has it checked then. The check that counts leaves nothing out. `SNAKEHEAD_CHECK_AGAIN=1` checks every body in every run, and `tests/check_again_test.py` compares the two, by the whole
  checked program (`snakehead emit hir`); `=verify` checks them too and tells of one that was not as before.
- **Trees kept from load to load**. A program of dynamic code is loaded several times. A standard module that is no part of an
  import cycle, and imports only such modules, is rewritten once: the next load takes its tree and the names it binds (`Front.kept`), where the
  modules it imports are those of that load and nothing that its rewriting goes by has changed (`Front.key_now`: the attributes that the
  program assigns to its classes, the defaults found to be variables, the typed functions asked for). What the rewriting tells the other
  modules is told again. The two settings above are for this too.
- **... and from one run of the compiler to the next** (`Semantic.Library_store`; [design/check-cache.md](design/check-cache.md), 13). The trees of the standard
  modules, what their rewriting told and which of their bodies pass are in files, so that a program neither parses a standard module nor
  checks its bodies while types are inferred. `SNAKEHEAD_LIBRARY_STORE=0` is without them, `=verify` makes each module and compares;
  `tests/library_store_test.py` compares the two.
- **Records settled within a run**. A record that a run settles was read before, when it was not
  known: by the function whose local it is, or by those that read the field. A run knows who read each
  (`Implicit.readers`) and who called whom (`inst.callers`), so it does not start over: what read
  it and is done, and what called that, is forgotten, and of the functions under way the outermost
  that read it is checked again from its start (`Implicit.changed`, the exception `Again`); a field's
  declared type is put right in place. What an abandoned check made goes with it (`start_again`): the functions
  it defined, the fields whose first `__init__` it called, the instances in which a statement was left out. The rest stays in the checker's
  state, so a run that settled anything so is followed by one that checks the whole program with the
  records, and that run's instances are the result. The program is declared once a run, so its
  declarations are done twice, not once a record. What a check that was given up read counts no longer, and the
  one in its place gives its unknown types the same names (`Implicit.kept`): its calls would be
  other instances each time else, and the run would not end. A run that settles many more records than
  the program's functions have (`Implicit.Endless`) is given up for the runs that start over at each. `tests/infer_random_test.py`
  compares the two over random programs (`SNAKEHEAD_INFER_RESTART=records` is the mode before). Starting over
  has bounds of its own, past which the error is "type inference did not settle": the calls checked (`Implicit.checks_one`), a type
  nested fifty deep in a record, a call thirty deep in itself for types that differ only in what is unknown (`Check.endless`). A module's top is checked again as a function is (`Check.module_init`), and a field that gets the join of two
  types from two calls has the join put in place, with those that read the field checked again (`Implicit.field_key`). Still a run
  each: a guessed result that waits for another record, and one settled after a statement elsewhere was left out for an error (starting over tells whether it is one). Modules whose names may be
  `Any`s (`Anys`) go on past what they settle instead, as before.
- **Cost** (`SNAKEHEAD_INFER_STATS=1` prints the runs, the instances reused and the records settled
  within a run). `check` of the generated programs without hints of `bench/compile_time` (a Xeon at 2.1 GHz):

  | lines | runs before | seconds before | runs | seconds |
  |---:|---:|---:|---:|---:|
  | 2,500 | 122 | 0.63 | 2 | 0.27 |
  | 5,000 | 242 | 2.61 | 2 | 0.49 |
  | 10,000 | 442 | 8.64 | 2 | 0.93 |
  | 20,000 | given up at 500 | 26 | 2 | 2.1 |
  | 50,000 | given up at 500 | 190 | 2 | 5.2 |

  Where the time went before: at 10,000 lines four fifths of it in the runs, and of that two thirds
  in declaring the program again (the classes' methods and their overrides) and one third in bodies. At
  20,000 the runs came to their bound, and the program was loaded three times more as dynamic
  code, with the solver's hints (`Flow.hints`, quadratic there).

### An int literal without a hint

In typed code an int literal is an int or a float by where it goes. A hint says it at once (`x: float = 0` is `0.0`,
`xs: list[float] = [0, 0]` holds floats). A name without one is taken to hold ints, until something that is asked of it needs floats:

```python
def mean(xs: list[float]) -> float:
    return sum(xs, 0.0) / len(xs)

ys = []
ys.append(0)
mean(ys)              # ys is a list[float]: [0.0]
total = 0
for y in ys:
    total += y        # total is a float
```

- It holds for a name whose int literals are all that it is given: `0`, `-1`, `2 * 3`, in a list, a dict's keys and values, a set, a tuple, a
  comprehension, and in what is appended or stored later. With an int that is no literal (`ys.append(n)`) the name holds ints, and the use is
  an error; so is one that needs ints and another that needs floats, which says where the other is. Write the hint then.
- It is decided within the function, or within the module for what is written at its top. What a function without hints returns, and a
  field, have the types that they have there: `return [0, 0]` is a `list[int]`. At the prompt it is decided in each input.
- A literal that nothing needs as a float is an int, and so is `n` in `n = 0; f(n)` where `f` takes a float: the value is converted.
- Each such literal has the warning `cpython-diff`, as CPython keeps the int; not where the name is read beside a float only
  (`low = 0`, then `x < low` or `x - low`), which shows no int.
- A literal that no float is (`9007199254740993`, or `2**53 + 1`) is an error where a float is expected.

In dynamic code an int literal is an int, always.

## Structural types

Protocols, NamedTuples, TypedDicts, Literal types and overloads (SPEC.md 3.2).
Each type-checks as mypy does (`tests/mypy_test.py`) and gives CPython's results
(`tests/cases/protocols.py`, `named_tuples.py`, `typed_dicts.py`, `literals.py`,
`overloads.py`). The class kinds are `Hir.ckind`; their C++ is `lower/structural.ml` and
`lower/protocol_cpp.ml`.

### Protocols

`class Shape(Protocol)` declares attributes (`name: str`) and methods (bodies `...`). A class
conforms by its members alone, with no inheritance: every attribute is one of its fields of
the same type (invariant, as mypy has it), every method one of its methods with the same
parameter types and the same result (or a subclass of a class result). Conformance is checked
at each use (`Types.conform_error`), and an error names what differs (`its method area is ()
-> int, where Shape's is () -> float`).

`class File(ReadSeeker, Closable, Protocol)` has the members of every Protocol it names and its own
(`Decl.protocol_members`, `tests/cases/protocol_bases.py`); a member that two of them have must be of one type.

A Protocol's method may have default values (`def seek(self, pos: int, whence: int = 0) -> int: ...`), which a call through the
Protocol gives, and the class's method must have one there. CPython gives the default of the object's class, and reads the names of
its parameters: a call that leaves an argument out, or gives one by keyword, is an error where a class it may reach, or one below it, has
another there (`Decl.check_protocol_calls`).

Two C++ shapes, by where the value is:

- **A parameter of a module function** makes the function a template: `def describe(s:
  Shape)` is declared as if it were `def describe[Shape_s: Shape](s: Shape_s)` (`Decl.
  protocol_params`), and the C++ is `template <Shape_protocol Shape_s> snakehead::str
  describe(Shape_s s)`. A call instantiates it with the argument's class (`describe<Square*>`):
  `s->area()` calls `Square::area` directly, with no allocation and no virtual call, which the
  C++ compiler can inline. The concept `Shape_protocol` (`requires(T x, double a1) {
  x->area(); x->scale(a1); x->name; }`) documents the members and gives a readable C++ error
  if the checker and the C++ ever disagree. Cost: one instance per class the function is
  called with (code size), as for any generic function.
- **A stored value** (a local or a field declared as the Protocol, a list element, a return
  value, a method's parameter, a parameter with a default, a generator's) is type-erased: the
  Protocol is an abstract struct `Shape : snakehead::Object` with a pure virtual function per
  method and a reference per attribute; `Shape_of<T> final : Shape` holds the object (`T
  obj`, traced) and forwards each function (`double area() override { return obj->area();
  }`), its attribute references bound to the object's own fields in its constructor, so a
  read or an assignment through the Protocol reads or writes the object's field. Converting
  to the Protocol is `snakehead::make<Shape_of<Square*>>(sq)` (`Types.erase`), an ordinary
  constructor call to the analyses: an allocation (the effects report and `@noalloc` see
  it), and an allocation site the escape analysis may put in the frame when the wrapper does
  not leave its function (the object it holds is taken as escaping, conservatively). Cost:
  one small heap object per conversion (8 bytes of vtable, 8 per attribute, 8 for the object)
  and a virtual call per method call.

A template's parameter stored as the Protocol is wrapped too (`Shape_of<Shape_s>`); an erased
value passed to a template instantiates it with `Shape*`. A Protocol whose members another
has conforms to it (an erased value converts by wrapping again). Every class a conformance
check accepts becomes an implementation of the Protocol's methods (`moverrides`), so a call
through the Protocol may raise what any of them raises, may fault where one may, may
allocate where one may, and its arguments escape where one keeps them; an implementation
may raise what the Protocol method does not declare (a Protocol declares nothing).

**A property in a Protocol** (`tests/cases/protocol_property.py`) is one of its methods that is read without a call. A property of
the class gives it, or a field that every path of `__init__` sets, of its type or, since it is only read, of a class below it. In C++ the function
`Shape_name_(x)`, a template beside the Protocol, calls the one or reads the other (`Protocol_cpp.property_fn`); a stored
value's wrapper has a virtual function for it. On the VM it is found by name (`attr.get`). An attribute of a Protocol can be
assigned, so a property of the class does not give one.

**A generic Protocol, given its argument** (`tests/cases/protocol_generic.py`, `protocol_generic_forms.py`,
`tests/modules/genericprotocols`): `Source[int]` is a Protocol of its own, whose members are those of `class Source[T](Protocol)` with `int` in the
place of `T` (`Types.protocol_instance`); all that is said of Protocols here holds of it. It is made where a hint first names it, once
in the program, and is `Source_int_` in the C++. It belongs to the Protocol's module, or, where an argument is a class of another, to the
module that first names it. A `Source[Dog]` is given where a `Source[Animal]` is expected as another conforming object is, in a new wrapper; a
`list[Source[Dog]]` is no `list[Source[Animal]]`. A Protocol may name an instance among its bases.

**A class that names Protocols among its bases** (`class File(Base, Reader, Source[int])`, `tests/cases/protocol_among_bases.py`): the methods
of a Protocol have no body here, so a class has nothing from it; its one other base is its base. A method that the class leaves out is an
abstract one of its own (`Decl.leave_out`): its other methods may call it, a class below may have it, and to make an object of the class is an
error, as in mypy, where CPython makes one whose method gives None (`tests/cases/protocol_left_out.py`, `tests/rejects/protocol_left_out*.py`).
One that returns None is there as CPython has it (mypy takes it for left out too). An attribute that is left out is an error where an object is
made. What the class has in another form than the Protocol asks is an error at its statement. `super().m()` of a method that has no body is an
error, of a Protocol's or of an abstract class's (`...` alone), unless it returns None.

Not yet: a Protocol given a type parameter of a function or a class (`def first[T](s: Source[T]) -> T`), None as the argument, Protocol dunder methods,
a property's setter, or a value of the class (`name = "a"` in its body) as a property; a value struct (a frozen dataclass or NamedTuple of
values) or a host class as a conformer; an attribute of a Protocol read through a class that leaves it out; a value held as a
Protocol where a union that also has a class conforming to it is expected (it is a wrapper, whose
object `isinstance(x, C)` of the union would not see). `isinstance(s, C)` of a value held as a
Protocol asks the object the wrapper holds (`snk_object_()`, `snakehead::proto_object`) and narrows
to C, as a class pattern does; a parameter the body asks so keeps the Protocol type, a wrapper
(`Decl.protocol_params`; `tests/cases/protocol_isinstance.py`). `isinstance(x,
P)` and `@runtime_checkable` are rejected: conformance is static. A closed-world runtime check
(the classes that conform to P, which `conform_error` decides, as a membership on
`snakehead::Descriptor`) is the hook the RTTI work can fill.

### NamedTuple

`class Point(NamedTuple)` is a frozen dataclass (`cls.dataclass`, `frozen`): a value struct
when every field is a value, an immutable heap object otherwise. It adds a tuple's behaviour:

- `p[0]`, `p[-1]` by a constant index read the field; `a, b = p` and `for a, b in points`
  unpack it through `as_tuple_(p)`, a free function next to it giving a `std::pair` or
  `std::tuple`; `len(p)` is its number of fields.
- `==` is the dataclass `eq_`; `<`, `<=`, `>`, `>=` are the methods `lt_`, `le_`, `gt_`,
  `ge_` (generated only where used): the first field that differs decides, as in tuple
  comparison. For fields of ints, floats, strs and bools: a nan is the same as one of its bits (SPEC.md 4.3
  row 8).
- It is a dict key and a set element when its fields are ints, strs, bools or Enums:
  `hash_key` and `key_equal` of its `as_tuple_`.
- Its repr is the dataclass's, `Point(x=1, y=2)`, which is CPython's; `p._replace(y=3)` makes
  a new one of `p`'s other fields.
- Of the @dataclass options it keeps the defaults (`eq`, `repr`), never `order` or the
  generated `__hash__` (`dorder`, `dhash` false): its tuple order and tuple hash above stand
  in for them, also where it is a field of an ordered or hashed dataclass. A field takes a
  plain default only (no `field()`, `InitVar`, `KW_ONLY` or `ClassVar`), and
  `dataclasses.replace()` and the other module functions reject it, as CPython does.

A NamedTuple where a plain tuple is expected is rejected although mypy allows it: CPython
keeps the object a NamedTuple, which prints as one, where a compiled `std::pair` would print
as `(1, 2)`. Not yet: `_asdict`, `_make`, `_fields`, iteration, slicing, sorting a list of
them, inheritance. `Point = NamedTuple("Point", [("x", int)])` is written as the class (`Syntax.Typing_forms`).

### TypedDict

`class Movie(TypedDict)` with `total=False`, `Required[T]` and `NotRequired[T]` is a heap
object (a dict is shared: `alias = m; alias["k"] = v` changes `m`), its keys fields, plus
`snakehead::KeyOrder<N> keys_`: the keys it has, in the order they were added, which is what
CPython's dict keeps and prints.

- It is made from a dict literal where a `Movie` is expected (`m: Movie = {"title": "x"}`, an
  argument, a return value, a `==` operand) or from keyword arguments, every required key
  given: `snakehead::make<Movie>(snakehead::KeyOrder<2>{0}, title, snakehead::Int{})`, the keys in the
  order the literal evaluates them, a missing key's field empty.
- `d["k"]` of a required key is the field; of a key that is not required it is
  `snakehead::key_check(d, 1, "'year'")->year`, a KeyError fault where the key is missing (at the
  caller's line). `d["k"] = v` adds a missing key last (`snakehead::key_add`); `"k" in d`,
  `d.get("k")`, `d.get("k", default)`, `len(d)` and `del d["k"]` (a key that is not required)
  as CPython's. Keys are str literals: each has its own type.
- Printing shows the dict, `{'title': 'x', 'year': 1}`, in the order of its keys; `==`
  compares as dicts (the same keys, equal values).

Not yet: other dict methods (`keys()`, `items()`, `update()`...), iteration, a TypedDict where
a `dict` or `Mapping` is expected (mypy rejects the first).

`Movie = TypedDict("Movie", {"title": str}, total=False)` is written as the class, and so is a TypedDict below others of
its module, `class More(Movie, total=False)`, with the keys of all of them in CPython's order, each as required as where it
was written (`Syntax.Typing_forms`). Not yet: a key that is no name, one below a TypedDict of another module, and a `More`
where a `Movie` is expected.

### Literal

`Literal["a", "b"]`, `Literal[1, 2]`, `Literal[True]`, `Literal[Color.RED]` (one type each)
are storage types, as fixed-width types are (`TLiteral`): C++ holds the underlying type, and a
value of a Literal type reads as it (`Widen`). A constant, or a value of a Literal type of some
of the values, fits; `Literal['a'] | Literal['b']` is one Literal; `Mode = Literal[...]` is a
type alias.

A local of a Literal type, or of an Enum type (an Enum is the Literal of its members, as mypy
reads it), narrows by `x == v`, `x is Member`, `x in (a, b)` (a tuple of constants, which
compiles as `x == a or x == b`) and, where it does not hold, `x not in (a, b)`. `assert_never(x)`
accepts a value with nothing left and is an AssertionError fault if it ever runs; the
definite-return check takes it as the end of the path. So has a union, a `T | None` or an object
nothing left once `isinstance()`, `is None` or the cases of a `match` have tested each type it may be of
(`Narrow.nothing_left`); a case counts where its pattern takes every object of the class: `case Rect(w, h):`, `case
Rect(h=height):`, not `case Rect(1.0, h):` nor one with a guard (`tests/cases/exhausted_cases.py`). Not yet: the
names of `match a, b:`.

An `if` with its `elif`s, or one `if` after another, that leaves nothing needs no `else`: the path past the last test is
dead, as mypy finds it (`Check.check_if` notes the test in `Defassign.covering`). So the function need not return after it,
and what every branch assigns, a name or a field of `__init__`, is assigned (`tests/cases/if_covers_every_value.py`). Only
a function that is refused without this is changed (`Passes.close_ifs`): there the last test becomes the chain's `else`
where nothing can have changed the value since the first one, and otherwise gets an `else` that raises `AssertionError`
(SPEC.md 4.3 row 10a). A `Flag` is never covered: its values are more than its members.

A field (or a field path, `self.cfg.mode`) of a Literal or Enum type narrows by `==`, `!=`
and `in` a tuple of constants (with its `else`), as a local does; `not in`
narrows only in its `else`, as for a local. Nothing reads such a field again: it is held as
its value, so the narrowing holds only while no code of the program's may have run between the
test and the read, as decided for the item ("no assignment or call between the test
and the use"). Two rules give that (`Narrow`):

- **Between units.** A unit is a simple statement, or the head of a compound one (an `if`'s
  or `while`'s test, a `with`'s manager, a `for`'s iterable, a `match`'s subject). Once a
  unit is checked, its whole HIR is searched (through `Hir.children`, whatever wraps a node)
  for what may run code of the program's: a call of a function, a method or a function value;
  a built-in that writes shared state (`xs.append(n)`) or is given an object (`print(obj)` runs
  `__str__`, `d[k]` runs `__hash__`); an operator, comparison, truth test, index or f-string
  on an object; a comprehension; a `yield`, `await`, `raise`, `super().__init__`. If it holds
  any, `Narrow.code_ran` counts one. Every statement kind is named too (`stmt_own_code`):
  `v += h` with a written `__add__` has no operator node, but its statement counts. A
  narrowing remembers the count when it is made, and a read finds it only while the count is
  still that. In a test `a and b`, a narrowing from `a` does not hold past a later operand that
  may run code.
- **Along paths.** The count only goes up along a path of execution, and where paths meet it
  is the largest of theirs. A compound statement's blocks are met after its head; an `if`'s
  else branch starts from the count before its body; after the `if`, the count is the
  branch's that runs on (the larger, if both do). That is sound because an exit is an edge to
  its targets, not a dead end: each enclosing `try` (and `with`, whose `__exit__` may swallow an
  exception) keeps the largest count that reached its handlers and its `finally`, each enclosing
  loop the largest that reached its exit and its next pass (`Narrow.frames`). A `raise`, and
  any code that may raise (whatever counts), reaches every enclosing `try`'s handlers and
  `finally`; a `return` every `finally`; a `break` or `continue` the `finally` clauses up to its
  loop, then the loop. A handler starts from the largest of the `try` body's start, its end and
  what reached the handlers; a `finally` from everything that reaches it; the code after a `try`
  from the paths that fall out of it (after a `finally`, from the `finally`'s end, which is
  checked once for every way in). A `with` counts once before its body (`__enter__`), joins
  what left the body, and counts once after it (`__exit__`). A loop's body, and a `while`'s
  test, start from "anything may have run" (a count above any before), and after the loop the
  count joins its exits and next passes.
- **Within the read's own unit.** The checker does not take a unit in the order it runs (a
  binary operator's right operand first, an assignment's target before its value), so a read is
  narrowed only if nothing in its unit's source may run code, except an operation the read is
  an operand of whose own code runs after its operands: a call of a function or method, an
  operator, an index, one comparison, a display, a formatted value, a built-in whose other
  arguments are plain values (`print(label(t.mode))`). This looks at the source, so the order
  the checker takes it in does not matter. Plain values are those whose operations run no code
  of the program's: ints, floats, bools, strs, Literals, Enum members, containers of them, and
  what a built-in makes of them (`len(xs)`, `str(n)`).

So `print("text")` and `n = len(xs)` (a list of ints) end nothing. A loop ends these
narrowings: its body starts without those from outside it (a call in one pass runs before the
next pass's reads), and none from before the loop holds after it, even if the loop runs no
code. An assignment to a field of that name ends them as for any field.

Why nothing else can run code between the test and the read: code runs only where the HIR
has a node for it (the expression constructors `runs_code` names, one by one) or where a
statement runs it by itself (the statement constructors `stmt_own_code` names: `__enter__`
and `__exit__`, a generator resumed by a `for`, an augmented assignment's operator, a raise,
a yield); `__del__` is not supported, and a finalizer runs only host code. Between units the
count sees every such node, and carries it along every path, exits included, to wherever
execution may continue; within a unit the source rule refuses every node that may run before
the read.

Not yet: a Literal in a union with other types (`Literal["a"] | None`), `Literal[None]`,
mixed types, a `match` on a field (its subject is a hidden local, which narrows; the field does
not), a read after an `if`/`elif` chain whose branches that leave narrow it to one value (a
local's narrowing does not get there either).

### NewType

`UserId = NewType("UserId", int)` is a type of its own, over int, float, str or bytes, and its base when the program runs: no
wrapper, `type(u)` is `int`, `repr()` the base's. An int is no `UserId` (`UserId(3)` is), a `UserId` is an int, and what
arithmetic gives is an int, as mypy has it. The compiler holds it as a Literal type of the base whose one value stands for the
name (`Hir.is_new_type`, `Syntax.New_types`), so the back ends see the base alone. Not yet: over a class or a container, over
another NewType, given as a function (`map(UserId, xs)`), in a union with its base. Tests: `tests/cases/new_types.py`.

### Generics as before Python 3.12

`T = TypeVar("T")` (with `bound=` or a list of types), `P = ParamSpec("P")`, `Generic[T]` and `AnyStr` are written as the type
parameters `def f[T]` and `class C[T]` before the module is checked (`Syntax.Old_generics`). A TypeVar is of its own module: one
imported from another is an error. Not yet: `default=`, `TypeVarTuple`, `Protocol[T]`. Tests: `tests/cases/typevar_generics.py`.

### Smaller names of typing and types

`List`, `Dict`, `Set`, `FrozenSet`, `Tuple`, `Type` and `Text` are the built-in types; a `LiteralString` is a str; `NoneType` is
None's, in an annotation and in `isinstance()`, which takes a union too (`isinstance(x, int | None)`). A function whose result is
`Never` or `NoReturn` ends the block that calls it, as `raise` does, called by its name or as `self.fail(...)`. Such a function may not
return nor reach its end. `assert_type(x, T)` is `x`, and an error where `x` is of another type (`Types.same_to_a_checker`); what a
type checker tells apart and the compiler does not passes: an `Any` and an `object`, a `Literal` or an Enum's member and its base; and
a test of `sys.version_info` narrows nothing here. A `ReadOnly[T]` key is a `T` that no `d[k] = v` or `del d[k]` may name. `Generator[Y]` is `Generator[Y, None, None]`. Tests:
`tests/cases/typing_names.py`, `typing_checker_rules.py`.

What mypy refuses and CPython runs is refused here too: another assignment of a `Final` name (`Syntax.Final_names`), a TypedDict's key
with another type than in a TypedDict above, a single `@overload`, `f(__x=1)` of a parameter named `__x` before any other. And what
CPython refuses as the module runs: `Generic[T, T]`, a TypeVar of one constraint, with constraints and a bound, or of both variances, a
NamedTuple's field `_y`.

A parameter of `SupportsInt` or `SupportsFloat` is one of a type parameter `T: Numeric` (typed modules; not of `__init__` and
other special methods, and without a default), so a call gives it an int, a float, a fixed-width number, a Decimal or a Fraction, and no
object of a class with an `__int__` or a `__float__`. `SupportsIndex` is an int, `SupportsAbs[int]` an int and
`SupportsAbs[float]` a float. Tests: `tests/cases/typing_forms.py`.

### What there is of typing, by name

Of CPython 3.14's `typing`, `types` and `collections.abc` and the syntax for types. A name that is refused is an error when
compiling, which says what to write where there is something; none is accepted and then ignored where that would change what a
program prints.

| | works | refused |
|---|---|---|
| Special types | `Any`, `Annotated`, `Optional`, `Union`, `A \| B`, `Literal`, `LiteralString`, `Never`, `NoReturn`, `Self`, `Text`, `AnyStr`, `None`, `NoneType`, `TracebackType` | `EllipsisType` |
| Old names | `List`, `Dict`, `Set`, `FrozenSet`, `Tuple`, `Type` | `Deque`, `DefaultDict`, `OrderedDict`, `Counter`, `ChainMap` (`collections` has them) |
| Declarations | `Final`, `ClassVar`, `final`, `override`, `overload`, `TypeAlias`, `type X = ...`, `NewType` over int, float, str and bytes | `type X[T] = ...`, a recursive alias, `NewType` over a class or a container, `no_type_check`, `dataclass_transform` |
| Type parameters | `def f[T]`, `class C[T]`, bounds, lists of types, `[**P]`, `TypeVar`, `ParamSpec`, `Generic` | a default (PEP 696), `*Ts`, `TypeVarTuple`, `Unpack`, `Concatenate`, an `R[int]` where an `R[float]` is expected, a call of a `type[T]` |
| Callables, iterables | `Callable[[A], B]`, `Iterator`, `Iterable`, `Sequence`, `Mapping` (of a parameter), `Generator`, `Coroutine`, `Hashable` (a bound) | `Callable[..., R]`, `Sized`, `Buffer`, `Awaitable`, `AbstractContextManager`, `tuple[int, *tuple[str, ...]]`, `**kw: T` |
| Protocols | methods, several bases, one as a bound, a parameter or a stored value, properties without a setter, generic ones with their argument written | `__call__`, `runtime_checkable`, `get_protocol_members`, `is_protocol` |
| Numbers | `SupportsInt`, `SupportsFloat`, `SupportsAbs`, `SupportsIndex` (above) | |
| Structures | `NamedTuple` and `TypedDict` as a class and as a call, `total=`, `Required`, `NotRequired`, `ReadOnly`, a TypedDict below others of its module | a generic `NamedTuple`, `is_typeddict` |
| Files, patterns | `IO`, `TextIO`, `BinaryIO`, `re.Pattern`, `re.Match` | |
| Narrowing | `isinstance` (a class, a tuple, a union), `is None`, `match`, `assert_never`, `assert_type`, `cast` to what the value is already, `TypeIs` | `TypeGuard`, a `cast` that nothing shows to hold, `reveal_type` |
| Types as values | `type[C]` of a class, `get_type_hints` of a dataclass | `get_origin`, `get_args`, `FunctionType`, `ModuleType`, `GenericAlias`, `UnionType`, `new_class`; `SimpleNamespace`, `MappingProxyType`, `FunctionType` and `GeneratorType` in typed code alone (dynamic code has them) |

`assert_never(x)` is accepted where the tests before leave nothing of `x`: of a union, a `T | None`, a Literal, an Enum and a
bool. After a `match a, b:` it is refused, as mypy refuses it but where the cases tell one of the two alone.

### Overloads

`@overload` defs before an implementation (`Context.overloads`, by the implementation's key).
Each overload's parameters are the implementation's by name, of types it accepts (an overload's
`...` default means the implementation's default), and its result is the implementation's or
part of it. A call checks its arguments once, then takes the first overload that accepts them,
as mypy does, which gives the call's type. The call is the implementation's: the arguments are
converted to its parameters (`int` to `int | str`), and the result from its type to the
overload's: `snakehead::overload_member<0>(double_(...))` for a member of its union,
`snakehead::overload_not_none(find(...))` for an object that may be None, `snakehead::union_cast` for a
smaller union, after `snakehead::union_holds`, each given the function's name and the types' names. An implementation returning
another member than its overload says is a TypeError, which CPython would not notice (SPEC.md 4.3
row 12): `pick() returned str, but the overload chosen for this call gives int`.

A method's overloads (a special one's too: `date - date` and `date - timedelta`) are taken out of
the class body before the checker (`Syntax.Overloads`) and checked where the method is declared
(`Decl.declare_method_overloads`); a call by name, through `super()` or of an operator picks one the
same way (`Check.overload_pick`), and the method called is the object's own class's
(`tests/cases/overload_methods.py`).

Overloads of which one is generic (`def choice[T](seq: list[T]) -> T` beside `def choice(seq: str) -> str`),
a function's or a method's, are a def each (`Syntax.Overloads.variants`): the overload's signature
and the implementation's body, in which `isinstance()` and `is None` of a parameter the body does not
assign are known from the overload's types, so that the code they rule out is left out (a type variable in
the implementation's union, `str | list[T]`, needs no form of its own). A call takes the first def that
takes its arguments (`Check.variant_call`); a traceback shows the name as it is written. The parameters
of each overload are named as the implementation's, all of them (`tests/modules/genericoverloads`).

Not yet: overloads of `__init__`, of static and class methods and properties, an overloaded function as a value, an argument
that needs the type expected to be checked (a lambda, an empty literal).
