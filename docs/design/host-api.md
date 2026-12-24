# The host API: containers, operators, parameters

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). A design for 0.3.
Built: the three steps of section 8; what is built is described in docs/hosts.md. What a host can describe today is [docs/hosts.md](../hosts.md).

Goal: a host's C++ class can be a container and have operators, and a host's function can take `*args`,
keyword-only parameters and "one or a list of them":

```python
for pad in pads: ...
if len(pads) > 1: p2 = pads[1]
pos = pos + stick * speed * dt
x, y = mouse.pos
jump = controls.button("space", "w", pad="a")
fire = controls.button("x", pad=["b", "r2"], mouse="left")
```

Such code runs every frame: an operator costs what the method's call costs, a loop over a host's container
allocates nothing, and passing strs as a span allocates nothing on the script heap.

## 1. How the C++ says it

**Containers and operators: fixed names, in a class that asks for them.**

```cpp
struct Pads : snakehead::Object {
    static constexpr bool snakehead_operators = true;
    std::int64_t len() noexcept;
    Pad* at(std::int64_t i) noexcept;            // 0 <= i < len(): the caller has tested it
};
struct Vec : snakehead::Object {
    static constexpr bool snakehead_operators = true;
    Vec* add(Vec* o) noexcept;   Vec* sub(Vec* o) noexcept;   Vec* neg() noexcept;
    Vec* mul(double k) noexcept; Vec* rmul(double k) noexcept;
    bool eq(Vec* o) noexcept;
    std::int64_t len() noexcept { return 2; }    // with at(): x, y = v
    double at(std::int64_t i) noexcept;
};
```

| C++ | Python | shape |
|---|---|---|
| `len` | `__len__` | `std::int64_t ()` |
| `at` | `__getitem__` | `T (std::int64_t)`, with `len` |
| `eq` | `__eq__` | `bool (C*)`, C the class itself |
| `hash` | `__hash__` | `std::int64_t ()`, with `eq` |
| `add` `sub` `mul` | `__add__` `__sub__` `__mul__` | `R (T)` |
| `radd` `rsub` `rmul` | `__radd__` `__rsub__` `__rmul__` | `R (T)` |
| `neg` | `__neg__` | `R ()` |

- **Why a marker.** By the names alone, an old header's `Node* add(Node* child)` would become `+`. Without the
  marker a header means what it means today. With it, a method of the table is the operator only, not also a
  method of that name.
- **Why a static member**, and not an attribute: the runtime's templates have to see it too (`v in xs`,
  `xs == ys` and a dict's keys compare inside the runtime), clang gives it in its AST dump, and GCC has no
  warning for it. It joins `gc_type`, `descriptor` and `trace_fields`, which a class declares already. A class
  derived from a marked one is marked.
- A marked class whose method has a table's name and another shape (`double len()`, a virtual `add`, a static
  one, one not `noexcept`, two overloads of `mul`) stops stubgen with an error that names the method.

**Parameters: `std::span<const T>` in the C++, the kinds in the `.snkstub`**, where the other facts of a
function are (`property=`, `optional=`):

```cpp
Button* button(std::span<const std::string_view> keys, std::span<const std::string_view> pad = {},
               std::span<const std::string_view> mouse = {}) noexcept;
```
```python
functions={"ns::Controls::button": function(args="keys", allocates=True)}
```

- `args="keys"`: `keys` is `*keys`. In Python every parameter after `*args` is keyword-only, so `pad` and
  `mouse` need no word of their own.
- `keyword_only="pad"`: `pad` and those after it are keyword-only, in a function without `args`.
- A span that is not `args` is `T | list[T]`. (Such a function is left out of the stub today, so no stub
  changes its meaning.) T is `std::string_view`, `std::int64_t`, `double`, `bool`, a fixed-width number (as
  `*args` only: a union takes none yet) or a pointer to a class of the API (`std::span<Pad* const>`). A `std::span<T>` that is not const is left out.
- The kinds of a constructor's parameters are given on its `init`.

**What others do.** pybind11 and nanobind say all of this in the binding, apart from the class:

| | pybind11 | nanobind | here |
|---|---|---|---|
| container | `.def("__len__", ...)`, `.def("__getitem__", ...)`; the author tests the index and throws | the same | the names; the index is tested for the author |
| iteration | `py::make_iterator`, an object | `nb::make_iterator`, an object | a loop over `len` and `at`, no object |
| operators | `.def(py::self + py::self)`, or `.def("__add__", f, py::is_operator())` | the same, `nb::is_operator()` | the names |
| wrong operand | `NotImplemented` when it runs | the same | a compile error |
| keyword-only | `py::kw_only()` among the arguments | `nb::kw_only()` | `keyword_only=`, or by `args=` |
| `*args` | `py::args`, an untyped tuple | `nb::args` | `args=`, a typed span |

They need the dunder names because a binding may name any function. Here the header is the description, and
a list of eleven names is shorter than a `.snkstub` entry for each method.

## 2. The stub, and what mypy sees

```python
@cpp("ns::Pads")
class Pads:
    @cpp("ns::Pads::len")
    def __len__(self) -> int: ...

    @cpp("ns::Pads::at")
    def __getitem__(self, index: int) -> Pad: ...

    def __iter__(self) -> Iterator[Pad]: ...


@cpp("ns::Vec")
class Vec:
    @cpp("ns::Vec::add")
    @allocates
    def __add__(self, other: Vec) -> Vec: ...

    @cpp("ns::Vec::rmul")
    @allocates
    def __rmul__(self, other: float) -> Vec: ...

    @cpp("ns::Vec::eq")
    @noraise
    def __eq__(self, other: object) -> bool: ...


def button(self, *keys: str, pad: str | list[str] = [], mouse: str | list[str] = []) -> Button: ...
```

- `@cpp` on a method gives its C++ name, as a property's setter has it already. A special method without
  `@cpp` in an old hand-written stub is not called by the operators, as today.
- `__iter__` has no `@cpp`: it means "made from `__len__` and `__getitem__`". It is written because mypy does
  not iterate a class that has only those two ("has no attribute `__iter__` (not iterable)"), which CPython
  does. One with a `@cpp` is an error until a host's own iterators are supported.
- `__eq__` takes `object`, which mypy asks of every `__eq__`; the C++ takes the class. (typeshed's
  `__hash__: ClassVar[None]` for an unhashable class is not written: mypy passes such a key either way, and the
  compiler refuses it by the class having no `__hash__`.)
- A span's `{}` default is `[]`. An argument left out passes an empty span; no list is made.

Checked with mypy `--strict` on such a stub: `for`, `pads[1]`, `p in pads`, `v + 2 * v * 0.5`, `w += -v`,
`x, y = w` (floats) and the calls of `button` pass. `pad=("a", "b")` is refused, until `tuple[str, ...]` below.

## 3. What each operation means

- **`o[i]`** is one host call: `len()`, the index put in range (a negative one from the end), then `at(i)`.
  Out of range is `IndexError: list index out of range`, and an int past 64 bits is a list's `IndexError` too.
  The text is a list's because a CPython twin is `return self._pads[i]`. A slice, `o[i] = v` and `del o[i]` are
  compile errors.
- **`for x in o`** holds o in a hidden local and, for k = 0, 1, ..., reads `len()` again and calls `at(k)`: what
  CPython does with a class that has no `__iter__` (a container that shrinks under the loop ends it, one that
  grows goes on). There is no iterator object. Comprehensions, `for i, x in enumerate(o)`, `any`, `all`, and the
  functions that take every item first (`list`, `sorted`, `sum`, `min`, `max`) are written as loops by the checker
  already and take it from there. What wants an iterator object (`zip`, `map`, `filter`, `iter`, an `Iterable[T]`
  parameter) is a compile error that says to write `list(o)`.
- **`x in o`** is that loop with `x is e or x == e`. **`if o:`** is `len() != 0`; `len(o)` of a negative length is
  CPython's `ValueError`.
- **`x, y = o`** reads `len()`, then the items: `ValueError: not enough values to unpack (expected 2, got 1)`,
  `too many values to unpack (expected 2)`. A `len()` that is a constant in the header folds away.
- **`a + b`** is `a.add(b)` where a's class has it and its parameter takes b (an int where a float is
  wanted, as in any call). Otherwise it is `b.radd(a)`, with a still evaluated first. Otherwise it is a compile
  error. mypy chooses the same way; CPython does when the twin gives `NotImplemented`. (CPython asks b first
  where b's class derives from a's and has a reflected method of its own: see "Refused" below.) Reflected
  operators are new to the checker: the program's own classes do not have them yet (docs/classes.md), and this
  work adds them for host classes only.
- **`a += b`** is `a = a + b`, for a name, a field and a property with a setter (`node.pos += v` reads, adds, and
  calls the setter once). A header's `iadd` is an error: other names of the object would see it change.
- **`a == b`** is `eq`, of an object and itself too, as CPython calls `__eq__`; `!=` is its negation. `in`, `==` of
  lists and tuples, `index()` and `count()` find the same object first, in the runtime (`py_eq` asks for the marker). `v == 3` is a compile
  error, as it is for the program's own classes.
- **Dict keys and `hash(v)`** need `hash`. With `eq` alone the class is unhashable, as in CPython, and a key of
  it is a compile error that says so. With neither, it stays refused as today (SPEC.md 5.2 B14 changes to say this).

## 4. Raises, effects, roots

- **Raising.** All are `noexcept` and report through `snakehead_host_fault` (B4, B6); the exception is raised at
  the operator's line. **`eq` and `hash` may not raise**: they run inside a dict's search, where nobody tests for an
  exception. stubgen writes `@noraise` on them, and one that raises is the fatal error "a host broke its contract",
  as a claimed method is today.
- **`@allocates`.** `add` ... `neg` that return a pointer to a class of the API are written `@allocates` without being
  asked, since a new object is what they are for. `len`, `eq` and `hash` never allocate. `at` allocates when the
  `.snkstub` says so (a wrapper made on demand).
- **`@noalloc` code** may loop over a container, index it and compare; `a + b` breaks the claim, with the
  message of any `@allocates` method. An `at` that returns text copies it into a `str`, which allocates.
- **Roots of temporaries.** Nothing new is needed, because an operator is a call of the method in the HIR (as an
  operator of the program's own classes is: `Dunders`, `Check.dunder_of`). The lowering gives each host call a
  statement of its own, and where the function may allocate it keeps the result in a slot of the shadow stack while
  it is needed and puts a safe point after the call. So `a + b * c` is `mul_1 = b.mul(c)`, rooted; a safe point;
  `add_1 = a.add(mul_1)`. (Seen in today's output for nested calls of host functions, and for the operators of a
  class of the program's.) The operators are never virtual, so none lands in script code. The tests run with
  `--stress` too, a collection at every safe point.
- **Where nothing allocates** there is no slot and no safe point: today's `for` calling a non-allocating host
  method has neither, and a loop over a container will be the same.
- **Spans** are valid for the call and are not kept (B8). One argument or several written out are an array in the
  caller's C++ frame. A list of floats, fixed-width numbers or objects is seen in place; a list of strs or ints
  is converted into a buffer of 16 in the frame, or one of `malloc` if longer, freed after the call. Neither is on
  the script heap, so the host function need not be `@allocates` for it. An int past 64 bits is an `OverflowError`
  and the function is not entered.
- A str is one item, never its characters, whether the type is known when compiling or is a `str | list[str]`.
  `button(*names)` passes a list as `*keys`.

## 5. Cost

| | host calls | besides the method |
|---|---|---|
| `a + b`, `-a`, `a == b` | 1 | nothing |
| `o[i]` | 1 | `len()` and two compares |
| a loop's step | 2 | `len()` and one compare |
| `x, y = o` | 3 | a compare |
| `button("a", "b")` | 1 | two views stored in the frame |

A host call is a counter up and down, a compare of the allocation count, and a test for an exception, inlined.
`bench/` gets a loop of each against the method calls written out, by instructions.

## 6. CPython, the VM, the HIR

- **CPython** runs the same program against the host's twin, a Python module (B10). The twin writes ordinary special
  methods: `__getitem__` over a list, and `NotImplemented` for an operand it does not take. It needs no `__iter__`.
- **The VM** calls hosts through glue made by the same lowering as the C++ (docs/design/microcontroller.md, 9.13), so
  indexing, loops and operators come with it. A span parameter gets a list there, made for the call. `eq` and
  `hash` inside the VM's own lists, dicts and sets are refused by `snakehead vm` with a message, not run by identity.
- **The HIR** gets no new node: operators, indexing, loops and unpacking become calls, tests and loops it has. A
  host method's record gains one key (the `at` a loop calls without testing the index), and parameters of a host
  function gain kinds they could not have before, so the JSON's version is raised once.

## 7. Refused, with a message

- An operator of the table in a script class whose host base has that operator or its reflected form: the C++ is not
  virtual, so a call through the base's type would miss it. The same in a host class derived from another.
- Two overloads of one operator (`mul(double)` and `mul(Vec*)`): `@overload` in a stub is for later.
- A function with `*args` or keyword-only parameters taken as a value (as for the program's own functions).
- `args=` on a parameter that is not a span or not followed only by parameters with a name; a default stubgen
  cannot write, on a keyword-only parameter too.

## 8. Order

1. Containers: the marker, `len`, `at`, indexing, loops, `in` by identity or value, truth. `tests/hosts/pads`, a header
   host, so that both build forms, GCC and the VM run it.
2. Operators: `add` ... `hash`, `+=`, unpacking, `in` and `==` through `eq`, keys. `tests/hosts/vectors`.
3. Parameters: `args=`, `keyword_only=`, spans. `tests/hosts/controls`.

Each has its rejects, its golden files, mypy on its stub, and the corpus with `--stress`.

Later, if they fall out of it: `std::optional<std::pair<...>>` as `tuple[A, B] | None`, `tuple[T, ...]` beside `list[T]`
for a span, `/` and `<` as rows of the table, `__iter__` of a host's own, `o[k]` by a str.

## 9. Decided in the review

- The marker is a static member. A method of the table in a marked class is the operator only (docs/hosts.md says
  so when it is built), and one of another shape is an error.
- The `IndexError` has a list's text.
- The first version may refuse `eq` in a dict's search on the VM, with a message.
- Tests besides those above, with `--stress`: a loop whose `at` makes a new wrapper at each step while the body
  allocates; `a + b * c` in a condition, in an argument and in a comprehension. And a script class deriving from a marked
  host class with no operators of its own.
- `at(i)` serves every 0 <= i < `len()`; an error from it is an error, where CPython would end a loop at an `IndexError`.
- `eq` and `hash` through a base class: virtual there, or refused by stubgen.
- `node.pos += v` stores through the setter only, whose C++ field has the write barrier; the caller stores nothing itself.
