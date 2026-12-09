# Snakehead specification

**Python at native speed.**

Specification of **Snakehead** (`snakehead` for short), which compiles a typed subset of Python to readable C++20, so that the same `.py` file runs under CPython and builds into a native or WebAssembly program.

**Tagline:** **[Decided]** `Python at native speed.` for now; once `snakehead.ffi` and kernels exist, `Python, all the way down. At native speed.` What works today and what is only planned is listed at the top of `README.md`. Section 1 below still states the scope Snakehead started with (the engine's user game code); the wider purpose is in the design and is not yet folded into it.


A change to the specification is a pull request that edits this file.

---

## 1. Purpose and scope

- **[Decided]** It compiles **user game code**: the hot node classes and functions a game writes in Python. The engine's own code is written in C++ by hand.
- **[Decided]** **Snakehead is how a game ships outside the desktop.** CPython runs games on the desktop only; on the web, Android, and later iOS and consoles, the **whole game** is compiled and linked with the C++ engine, with no CPython in the product. A game that uses code outside the subset, or third-party Python libraries, ships on the desktop only.
- **[Decided]** The output is **readable C++**: names, structure and order stay close to the `.py`.
- **[Decided]** The generated code and its runtime **do not depend on CPython**: no `Python.h`, no libpython. CPython runs the compiler's test oracle and stays the engine's development interpreter.
- **[Decided]** **Python code does not see compiled objects.** Compiled code and the engine meet through the host API. If Python access is needed later, a meta-object mechanism like Qt's is added (section 9).
- **[Decided]** **Compiling from inside a running game is a development feature only:** the editor starts the compiler as a separate process; a console development kit gets the result over the network. A shipped game contains no compiler. Players' code mods run in a bytecode VM inside the shipped game, on the desktop only; the compiler stays outside the product (section 9.1).
- **Why:** after the engine's 0.2 C++ core removes the engine's own per-node work, the user's Python `update` body is what remains. Step 0 measured a C++ frame loop calling a Python `update` on C++ node fields (what the 0.2 core does) at 3.5–4.2 ms per frame for 10,000 nodes, slower than plain CPython (1.7–1.8 ms); the compiled form took 0.04–0.07 ms.

```mermaid
flowchart LR
    py["game code<br/>(typed Python, .py)"] --> snakehead["snakehead compiler<br/>(OCaml)"]
    snakehead --> cppm["one C++20 module<br/>per Python module (.cppm)"]
    cppm --> cxx["C++ compiler<br/>MSVC / Clang / GCC / Emscripten"]
    rt["runtime module snakehead<br/>(headers + libsnakehead)"] --> cxx
    cxx --> native["Windows / Linux<br/>executable or engine plugin"]
    cxx --> wasm["WebAssembly<br/>(stand-alone)"]
    py -. same file, unchanged .-> cpy["CPython<br/>(development, test oracle)"]
```

## 2. Placement

- **[Decided]** It lives in `snakehead/` at the repository root as its own distribution: not part of an engine release (the engine wheel and sdist leave it out), and no dependency on the engine in either direction until the engine binding (section 9). It left `experimental/snakehead/`, where it started, when the maintainer decided that the engine's objects are managed by Snakehead's collector.
- **[Decided]** The work is on branch `0.2`, into which the long-lived branch `snakehead` (draft) was merged; before that, the compiler was developed on branches based on `snakehead`.

```
snakehead/
  dune-project, snakehead.opam, bin/, lib/   the compiler (OCaml)
  runtime/include/snakehead/, runtime/src/   the runtime, written as headers and sources
  runtime/modules/                       snakehead.cppm, snakehead_impl.cpp: the runtime as the module `snakehead`
  corpus/                                Python programs: compiler input and test oracle
  python/snakehead/                          the small Python support package user programs import
```

## 3. The language

### 3.1 The rule

- **[Decided]** (replaces "or stops with a documented fault") A program the compiler accepts is a valid Python program, and compiled it **gives the same result as under CPython, or stops with a fatal error (4.4), or differs only in the ways section 8.1 lists**. That list is closed: adding to it is a change of this specification. The compiler only rejects; it never gives a construct a meaning CPython does not, except in the listed differences of 8.1 (4.3's table has rows where compiled code computes by value or raises where CPython answers otherwise: 8.1 item 13).
- **[Decided]** (rows 1, 7, 13 and 19) **An exception's class, its `args` and its message are results of the program**, as its output is: `str(e)` and `e.args` are compared with CPython's.
- **[Decided]** (row 19) **The reference is CPython 3.14 alone**: results, exception classes, `args`, messages, the report of an uncaught exception and the `traceback` module's text are compared with it. This replaces N8 (every CPython version in use is the oracle): a construct whose answer differs between 3.12 and 3.14 has 3.14's answer. **[Proposed]** Meant is CPython 3.14 on a 64-bit platform, run with default flags (no `-O`, no `-X` options, the default hash seed handling of 3.4).
- **[Decided]** **The baseline is mypy `--strict`**: every program the compiler accepts passes `mypy --strict`, and the compiler rejects what strict mypy rejects for implicit `Any`: bare generic types (`list`, `dict`, `Callable` without arguments), untyped decorators, names from untyped imports, and also what would let mypy see another program than the compiler (`# type:` comments, names a module imports without re-exporting them). The compiler is stricter than mypy in places, never laxer; where it is stricter by design (an `Any` used before it is narrowed, 3.2) it says so. **[Decided]** Unannotated functions and parameters are **inferred** (3.5): the program with the inferred hints written in is what passes mypy `--strict`; what inference cannot decide is rejected, with the hint that settles it. Every *reached* function is compiled: an unannotated function never called is a warning and is not compiled (D7).
- Rules that follow from it: iterating a `set` only through `sorted()` (CPython's order depends on the hash seed); an error is the exception CPython raises, and the few errors that are Snakehead's own are each a row of 4.3's table (4.1); `int` does not overflow (3.3). **[Decided]** (replaces "a negative exponent known only when the program runs is a fault") `int ** int` with a negative exponent gives a float, as in CPython, whether the exponent is a constant or not. **[Proposed]** (decides the value, not the type) Its type is an int for an exponent proven not negative and a float for a negative constant. **[Open]** For an exponent whose sign is not known when compiling, typeshed gives `Any`, an `Any` nobody wrote, which 3.2 ("`Any` only where it is written ... never implicit") does not allow, and which type inference (3.5) would write as a result type. The options: (a) amend 3.2 so that an `Any` may also come from typeshed's signature of a listed built-in (this one and `BaseException.args`, 4.2), still narrowed before use; (b) keep 3.2 as it is and reject `x ** n` where the sign of `n` is not proven, with an error that says to test the sign (`if n >= 0:` makes each branch an int or a float). Proposed: (b). (review: for now an int with a run-time `ValueError`, 8.1 item 18, until the range rules can prove the sign.)
- **[Decided]** **A C function of `snakehead.ffi` is typed by the compiler**: mypy sees the module cffi generates as untyped (an `Any` nobody wrote), and the compiler types each call from the C declarations of the build file's `cdef` instead (its arguments, its result; later the fields of cdata) (COMPILER.md, snakehead.ffi). This is the one place where the compiler knows a type mypy does not; the binding generator will also write typed stubs, which mypy reads.

### 3.2 Types

- **[Decided]** Types come from annotations, with inference.
- **[Decided]** (replaces "No `Any` in v1") **`Any` only where it is written** (`x: Any`, `list[Any]`, `-> Any`); never implicit (3.1). One exception: an exception's `args`, `tuple[Any, ...]` as typeshed has it (4.2), whose items are narrowed before use like any `Any`. **Narrow before use**: an `Any` may be stored, passed, returned and compared with `is` / `is None`; any other use (arithmetic, attributes, methods, indexing, calls, iteration, truth, printing, `==`) needs `isinstance` (or a `match` class pattern) first, as for `object`, and so does passing it where a concrete type is expected: `Any` never flows into a typed place unchecked. Using an un-narrowed `Any` is a compile error that says to narrow it. This is stricter than mypy, by design. Compiled, an `Any` is a tagged box (None, an int, a float, a bool or a heap object, with its type), a value of 16 bytes the collector traces; what a box can hold and what isinstance narrows it to are in COMPILER.md (Any).
- **Written or inferred** (3.5): every parameter and return; empty containers (`xs: list[int] = []`) and variables or fields that start as `None`. **Written:** dataclass fields and class-body annotations; module variables that are rebound.
- **Inferred:** locals from their first assignment, one type per variable; fields assigned in `__init__`; module constants; comprehension element types.
- **Unions** only where written. The first slice has `T | None`; written unions with narrowing by `isinstance` come later (as `std::variant` or a checked class test). Generics come later, as templates.
- **[Decided]** **Structural types, `Literal` and overloads are in the type system;** each type-checks as mypy does and gives CPython's results (COMPILER.md, "Structural types"):
  - `typing.Protocol`: a class conforms by its members, with no inheritance, checked at each use. A module function with a Protocol parameter is a template constrained by a C++20 concept (static dispatch, no allocation); a Protocol value that is stored (a local, a field, an element, a result) is a small wrapper object over the class's object (type erasure: an allocation, which the effects and escape analyses see). Generic Protocols, value structs as conformers, and `isinstance()` with a Protocol (`@runtime_checkable`) are not supported yet.
  - `typing.NamedTuple` (class syntax): a frozen dataclass that is also a tuple (constant indexing, unpacking, `len`, `==`, tuple order, hashing, its repr, `_replace`). Where a plain tuple is expected it is rejected, although mypy allows it: CPython keeps it a NamedTuple, which prints differently.
  - `typing.TypedDict` (class syntax, `total=`, `Required`, `NotRequired`): a struct with dict syntax, made from a dict literal where one is expected; a missing key that is not required raises `KeyError`; it prints and compares as CPython's dict, its keys in insertion order.
  - `typing.Literal[...]` of ints, strs, bools and Enum members: held as the underlying type, narrowed by `==`, `is` and `in` a tuple of constants (an Enum is the Literal of its members), exhaustive for `assert_never`. `match` is not in the subset yet.
  - `@typing.overload` on module functions: a call takes the first overload that fits and its result type; the implementation is compiled once with its own signature and calls convert to it. Overloaded methods and generic overloads are not supported yet.
- **[Decided]** `ParamSpec` stays out of the type system.
- **Annotations are read as CPython 3.14 evaluates them, lazily** (PEP 649): a parameter, return, variable or field annotation may name a class defined below it, quoted (`"Tree | None"`) or not. **`from __future__ import annotations`** is accepted, only as the module's first statements after its docstring, as CPython requires (elsewhere: CPython's error, `from __future__ imports must occur at the beginning of the file`); it postpones every annotation (PEP 563), which changes nothing in what Snakehead accepts or compiles. The features always on in Python 3 (`generator_stop`, `division`, `print_function`...) are accepted as no-ops, as CPython accepts them; one CPython does not define is its error (`future feature braces is not defined`), and `barry_as_FLUFL`, which changes the grammar, is a compile-time error that says it is not supported. What CPython evaluates at run time stays checked as such with or without the import: a class's bases, decorators and default values (and type aliases' right-hand sides, `cast` and `TypeVar` arguments, where supported) naming a definition below them are CPython's `NameError`, rejected when compiling. Compiled code has no `__annotations__`; `snakehead.reflect` under CPython reads fields through `typing.get_type_hints`, which resolves the strings PEP 563 leaves. **Style**: a module whose annotations name a class defined below (a forward reference, the class's own name in its methods included) starts with `from __future__ import annotations` after its docstring and writes the names unquoted, so that it also runs on CPython before 3.14 (the corpus oracle is 3.12); a module without forward references does not need the import. `snakehead annotate` follows this (3.5).

### 3.3 Numbers

- **[Decided]** **In Snakehead 0.1 `int` is a 64-bit integer whose arithmetic wraps modulo 2\*\*64**, as `i64`'s does (two's complement), and never raises `OverflowError` (8.1 item 20): `+ - *` and their augmented forms, unary minus, `abs()`, `<<`, `**` with an int result, `sum()` of ints, `//`, `%` and `divmod()` (the most negative int `// -1` is itself, `% -1` is `0`), and `round(n, -k)`. A shift's negative count stays CPython's `ValueError` (it is not an overflow); a count of 64 or more gives the wrapped value (`x << 64` is `0`, `x >> 64` is `0` or `-1`). A conversion that cannot give the value still raises, as today: `int()` of a float out of range, an infinity or a nan, `int()` of a str too large, `round()`, `math.floor`, `math.ceil` and `math.trunc` of a float out of range; a literal too long for 64 bits stays a compile-time error; `ZeroDivisionError` and the `ValueError` of a str that is no number are CPython's. A constant expression is folded the same way, wrapped, with a `cpython-diff` warning where its value is not CPython's (Warnings, item 20). (Replaces the same day's "an operation whose result does not fit raises `OverflowError`", merged.) Arbitrary precision (I1, I2, I4, C9), described in the next item and its sub-items, comes **after Snakehead 0.1**.
- **[Decided; after Snakehead 0.1]** (row 3, replaces "64 bits, an overflow is a fault" and settles the question left open here) **`int` has arbitrary precision**, as in CPython: a result that no longer fits is promoted to a big integer. An overflow as a catchable `OverflowError` would run an `except` path CPython never takes (4.1), and as a stop it would end programs CPython runs.
  - **Representation:** `snakehead::Int` is tagged: values in a certain range are held in the word itself, and larger ones are a pointer to an object of the collector's heap (5), which the collector traces: an `int` field and a `list[int]` element are traced as maybe-pointers. The range held in the word is the implementation's; no program can tell where it ends. The tag has values for `True` and `False`, so a bool held where an int is expected (out of an `Any`, 3.2) behaves as in CPython.
  - **Machine integers where a range is proven:** the compiler holds a value in a machine integer, with no tag and no promotion, where the rules below give it a range that fits. **The rules are part of the language**, because `@noalloc` (4.5) accepts or rejects by them: a compiler may prove neither more nor less.
    1. A range comes from: a constant, a fixed-width type, `range()`, `len()`, and an operation that narrows (`&`, `%`, `min`, `max`, a comparison on the branch taken).
    2. **[Proposed]** (not among rules, but nothing has a range without it) Arithmetic on ranges gives the exact interval of its result, for `+`, `-`, `*`, `//`, `%`, `<<`, `>>`, `&`, `|`, `^`, unary minus and `abs()`; `**` only with a constant exponent; any other operation gives no range.
    3. In a `for` loop whose number of iterations has a known bound, a variable updated only by `v += e` or `v -= e`, where the range of `e` does not depend on `v`, has its range before the loop widened by the bound times the range of `e`.
    4. Anything else has no range: a `while` loop's variable, accumulation by multiplying (`v *= e` in a loop), a parameter or field of plain `int`.
  - **Proofs go up to 128 bits:** a value whose range fits in 128 bits is a machine integer and not an allocation. So `total = 0`, then `for i in range(100): total += i`, is a machine integer and allowed under `@noalloc`; `self.score += 1` on a plain `int` field, called every frame, is not (the field has no range: give it a fixed-width type).
  - **Temporaries:** a big integer that escape analysis (5.1) shows is kept nowhere (an intermediate result, the old value of a local that is overwritten) is freed at once. The collector does not run inside a call (5), so a long calculation whose big integers are stored and dropped can still exhaust the heap where CPython would not: a listed difference (8.1).
  - CPython's limit on converting between `int` and `str` (4300 digits, a `ValueError`) is matched.
  - A big integer passed to a host function that takes an `int` raises `OverflowError` at the call, with the class and message the desktop CPython binding gives.
  - **[Decided]** Freeing one at once is a new entry of `gc/` (give one cell back outside a sweep): small, generic, with no knowledge of Snakehead. **[Proposed]** A big integer is an ordinary object of the one heap, with a collector type of its own and no finalizer. Engine C++ never sees a tagged word: a host function's `int` parameters and results, and a host class's integer fields, are machine integers, converted at the call (the `OverflowError` above).
- **[Decided]** **The fixed-width integers wrap.** `i8`…`i64` and `u8`…`u64` keep their type through arithmetic and wrap modulo their width, as C's unsigned arithmetic does, and never raise `OverflowError`: `+ - * // % & | ^`, unary `- + ~` and `<< >>` of one give the same type (`bb << 8` of a `u64` is a `u64`, `~u64(0)` is `2**64 - 1`). The other operand is the same type or an `int`, on either side, converted to the type; a shift's count is an `int` (negative: `ValueError`), and `int << u8` is an `int`; `/` and `**` give what the `int` they read as gives, and a `float` operand a `float`. Two widths do not mix (a compile-time error: convert one). `i32(x)` of any int keeps it modulo the width (`u64(-1)` is `2**64 - 1`); a literal above `2**63 - 1`, up to `2**64 - 1`, is written `u64(0x...)` (`u64(1 << 63)` and `u64(2**63)` compute a 64-bit int first: write the literal). A tuple literal, an unpacking of it, a conditional expression of one fixed type and `max()`/`min()` of one fixed type keep the type, as CPython keeps the object; beside an int or another width it is a compile-time error (convert one). A `u64` holds and reads `0` to `2**64 - 1`: comparisons (with an int, a u64 or a float, exactly), printing and format specs, truth and `bool()`, `float()`, `/` (the exact quotient rounded once) and `hash()` take the whole range. **[Decided]** (proposed by me) A fixed-width integer where an `int` is expected (a parameter, a return, a typed variable or field, an element) is a compile-time error that asks for `int(x)`: CPython would keep the object, whose arithmetic wraps, where compiled code would keep an int. Where it is only compared or taken as an index (`n in xs`, `xs.pop(n)`, `d[n]`) nothing keeps it, and it is accepted; a `u64` is compared there by its value (above `2**63 - 1` no int equals it: `m in xs` is `False`, `d[m]` a `KeyError`), and as an index one above `2**63 - 1` is an `OverflowError` fault. `round(x)` of a fixed-width integer is a plain `int`, as CPython gives. `int(x)` of a `u64` above `2**63 - 1` is an `OverflowError` fault until `int` has arbitrary precision (the rule above). On the Python side the types derive from `int` and override the operators (`python/snakehead`), so a program gives the same results under CPython; mypy accepts it. `wrap_i32(x)` … `wrap_u64(x)` stay, the same as `i32(x)` … `u64(x)`. `f32` and `f64` stay storage types: arithmetic gives a plain `float`, storing is explicit, `f32(a + b)`, which rounds (`OverflowError` for a finite value beyond its range).
- (kept for the record) **[Decided]** Fixed-width types (`i8`…`i64`, `u8`…`u64`, `f32`, `f64`) are **storage types**: fields, arrays and host data have the width, arithmetic gives a plain `int` or `float`, and storing checks the range (integers) or rounds (`f32`). Wrap-around only through explicit functions (`wrap_u32(x)`) defined identically in the Python support package. **[Decided]** On the Python side `i32` ... `u64` derive from `int` and `f32`, `f64` from `float`: arithmetic gives a plain `int` or `float`, so mypy accepts ordinary arithmetic, and storing back is explicit, `i32(a + b)`, which checks the range and raises `OverflowError`, compiled as under CPython. Storing into a fixed-width field checks the width also where the value's range was proven up to 128 bits, and reading a `u64` above `2**63 - 1` gives that integer.
- `float` is `double`, evaluated in source order with no FMA and no fast-math (`-ffp-contract=off`, `/fp:precise`). `math` functions use the platform's libm (step 0 found them bit-identical to CPython on Windows and in WebAssembly), except `gamma` and `lgamma`, for which CPython uses its own `m_tgamma` and `m_lgamma`: they differ from it on every platform (by an ulp: `gamma(0.5)` is 1.772453850905516 where CPython gives 1.7724538509055159; 8.1 item 11).
- Division and modulo by zero (int and float) raise `ZeroDivisionError` (4.3); `//` and `%` use Python's floor semantics.

### 3.4 Constructs

| Stage | Constructs |
|---|---|
| **First slice** | functions with defaults and keyword arguments; `int`, `float`, `bool`; `if`, `while`, `for` over `range` and lists; `break`, `continue`; classes with single inheritance and dataclasses (frozen ones with value fields become value structs; `field()` options and factories, `InitVar`, `ClassVar` constants, `KW_ONLY`, `eq`/`order`/`unsafe_hash`/`kw_only`/`slots` on the decorator, dataclass inheritance, hashing by fields, `replace()` and `astuple()`; `asdict()` only of fields of one type; `fields()` with reflection, 3.6); `list[T]`; `T \| None`; `print` and f-strings; exceptions with `raise` / `try` / `except` / `else` / `finally`, of user and built-in classes (4.2); `with`; generators |
| Next | `dict`, `set`, `str` methods; `enum`; `Protocol`, `NamedTuple`, `TypedDict`, `Literal`, `@overload` (3.2) |
| Later | written unions and narrowing; generics; closures and lambdas, including `nonlocal` (the variable lives in a cell shared by the function and its closures); `match` (capture, wildcard, value, class, sequence and mapping patterns, `\|`, `as` and guards, narrowing as mypy does, an if chain in C++, COMPILER.md); fixed-width storage types; `*args: T` (homogeneous: a `tuple[T, ...]`), with keyword-only and positional-only parameters and `f(*xs)` |
| Reflection (delivered in steps, 3.6) | `getattr`/`setattr`/`hasattr` with computed names (constant names are supported already: 6), `dataclasses.fields()` with `field(metadata=...)`, `typing.Annotated` extras, `vars()` iterated at once, and `snakehead.reflect` (fields, then properties, methods and construction by name). Until its step a construct is a compile-time rejection, as today |
| Out | `eval`, `exec`, metaclasses, multiple inheritance, `__del__` and `weakref` (5.2), monkey-patching, attributes added outside `__init__`, `**kwargs`, `global` in functions (3.4 below); `return` / `break` / `continue` that leave a `finally` (4.2), frame and bytecode introspection and `sys.setrecursionlimit` (4.2, 4.3), a `typing.cast` the compiler cannot prove (below); later: `ExceptionGroup` and `except*`, `contextlib.ExitStack`, the async forms of `contextlib` (with `async with`) |

- Standard library allowlist: `math`, `random` (CPython's MT19937 and its algorithms, so seeded output matches), `dataclasses`, `enum`, `typing`, `abc`, `time`'s clocks (`perf_counter`, `monotonic`, `time` and their `_ns` forms) and `time.sleep` (blocking, with CPython's errors), `sys.argv`, `sys.exit` (which raises `SystemExit`, 4.2), and `contextlib` (`contextmanager`, `closing`, `nullcontext`, `suppress`) and `traceback` (4.2). **[Decided]** the supported modules and their tiers, no OS, file, network, asyncio or threading modules (an import of one is an error saying what to use instead: what Snakehead offers, or a host API (a stub), naming no host (Snakehead depends on no host); threads on a shared heap are specified in 5.3, and `threading` stays rejected until they are built), and modules written in Snakehead where possible, shipped with the compiler (`stdlib/`) and compiled like user code (COMPILER.md, Standard modules).
- Built-in functions: besides the containers' and `print`, `len`, `sorted`, `min`, `max`, `sum`, `any`, `all`, `isinstance`, `next` and the conversions, `round`, `divmod`, `pow` (with a modulus), `hash`, `hex`, `bin`, `oct`, `format`, `issubclass` (of class names), the iterators of `iter`, `reversed`, `map` and `filter`, and `frozenset` (hashable). `hash()` gives CPython 3.14's 64-bit values (COMPILER.md, Built-in functions). **[Open]** `hash()` of a str: CPython's key is random per process, so a str's hash has no one CPython answer. Proposed (and implemented for now): the values CPython gives under `PYTHONHASHSEED=0` (SipHash-1-3 of the code points as CPython stores them, with a key of zeros), which are deterministic and equal one real CPython configuration. Alternatives: reject `hash()` of a str (and of tuples, frozensets and plain Enum members, which hash strs), or any stable hash of Snakehead's own.
- **[Decided]** (option (a)) **`__str__`, `__repr__` and `__format__` are one family of virtual methods**, as CPython's `object` has them: the class that first defines `__repr__` (or a dataclass's generated one) with no `__str__` above gets a default `__str__` that calls `__repr__` (`object.__str__`), and the topmost class that defines any of them gets a default `__format__` that is `str(self)` for an empty spec (`object.__format__`); subclasses override either. `str(x)`, `print(x)` and `%s` always call `__str__`, f-string `{x}` and `format(x)` always call `__format__`, and `repr()`, `!r` and containers `__repr__`, each a virtual call: the object's own class decides, never the declared type. A union or a `T | None` is printed by the runtime, which calls the object's `__str__` too; there an `__str__` that may raise, or a `__format__` of the class's own (or a subclass's), is rejected (narrow the value first). A format spec on an object needs a `__format__` of its class's own or inherited, `def __format__(self, spec: str) -> str`.
- **[Decided]** **`d.keys()`, `d.values()` and `d.items()` are live views of their own types**, typeshed's `dict_keys[K, V]`, `dict_values[K, V]` and `dict_items[K, V]`, as ty and mypy type them: `len`, iteration, `in`, `repr` (`dict_keys(['a'])`) and equality as CPython 3.14's (a keys or items view compares as a set with another view of its kind, a `set` or a `frozenset`; a values view by identity, so `d.values() == d.values()` is `False`), a change of the dict seen through a view made before it, and CPython's `RuntimeError` when a loop over a view (or `zip()`, `enumerate()`, `reversed()`... of one) sees the dict change size. A keys or items view takes `&`, `|`, `-` and `^`, giving a `set`. Indexing a view, `append()` and the other list methods are compile-time errors, as mypy reports them. `list(d.keys())`, `sorted(d)` and `for k in d.keys()` stay as fast as before (a `for` makes no view). Not supported by Snakehead yet (compile-time errors): `isdisjoint()`, `.mapping`, `==` with other types, `KeysView[K]` and the other abstract view types as hints (COMPILER.md, "Dict views").
- **[Decided]** **An override's default argument values are the receiver's class's, as in CPython:** a call that leaves an argument out takes the default of the method it dispatches to, through a base-typed reference too (`a: A = B(); a.f()` uses `B.f`'s default). An override may give another default or none: where it has none, a call through the base type that leaves the argument out raises CPython's `TypeError` ("B.f() missing 1 required positional argument: 'x'") when the object is of that class, and a call through the override's own type is a compile-time error, as mypy reports it. Not supported by Snakehead yet (compile-time errors): an override with other defaults than its base's in another module than the family's top method, in a method without type hints, or of a host class's virtual method.
- **[Decided]** (row 17) **`typing.cast(T, x)` is accepted only where the compiler proves it true**; otherwise it is a compile error that says to narrow. CPython's `cast` checks nothing, so a checked one would raise where CPython does not, and an unchecked one would read memory as another type. **[Proposed]** "Proves" as a typing rule: the type of `x` where the cast stands, after narrowing, is a subtype of `T` by the class and union rules alone, so that the value's representation does not change: an int is not cast to `float` (CPython keeps the int, which prints as one), a class is not cast to a Protocol it conforms to, and nothing is cast from or to `Any` (to `Any`, write the annotation). The cast then compiles to nothing. Built so (C6), and a cast to the type the value has already is rejected as mypy `--strict` rejects it (`warn_redundant_casts`).
- **[Decided]** (row 18) **`snakehead.narrow(T, x)`**, in the support package, is the checked form: it returns `x` as a `T`, or raises `TypeError` when `x` is not one, under CPython and compiled alike. **[Proposed]** `T` is one class that `isinstance` takes in the subset (a class of the program or of a host, an Enum, or one of `int`, `float`, `str`, `bool`, `list`, `dict`, `set`, `tuple`, as for narrowing an `Any`, 3.2): not a union or a tuple of classes, not a subscripted type (`list[int]`), not a Protocol, a TypedDict or a `Literal`. The result's type is what `isinstance(x, T)` narrows `x` to. The message is the support package's own, the same under both: `expected T, got U`, with the classes' names. Built so (C6) for `x` an `Any`, an object (or `None`) or a union of `int`, `float`, `bool`, `str`, `None` and classes; not yet an Enum `T`. A call that can never succeed (the static type is never a `T`) is a compile error. An `Any` holding a bool narrowed to `int` raises `TypeError` where CPython gives the bool back (an `int` cannot hold it), as reading a bool narrowed to `int` out of an `Any` does.
- Module constants are folded from literals and constant expressions; user modules are never imported at build time.
- **[Decided]** **Modules as CPython has them.**
  - Module variables of any type, assigned at the module's top, are read by functions and by other modules (`m.x`, `from m import x`).
  - Each module's top runs once, in CPython's import order.
  - **Import cycles are accepted**, initialised in CPython's order. This replaces the refusal in 7.3. Reading a name of a module that is not yet defined, during a cycle, raises CPython's error at run time: `ImportError: cannot import name ... (most likely due to a circular import)` for `from m import x`, `AttributeError` for `m.x`.
  - **`global`** in a function is allowed for the variables of the function's own module, as in CPython. It is taken out of the Out row of 3.4. `from m import x` copies the value at import time.
  - Implemented so far (COMPILER.md, "Module variables"): module variables, statements at the module's top (loops, `if`, `try`, `with`, tuple and augmented assignments, a main guard with any body), a package's `__init__.py` run before its submodules, the order of initialisation without cycles, and `global` (a variable the module's top assigns; `from m import x` of one a function rebinds copies it). Import cycles: `snakehead check` accepts them (PR 4a), and `cpp` and `build` compile them as one C++ unit per cycle (4b, 7.3); a read of a member's name before it is bound raises CPython's error at run time (4c). The details are in "Modules" below.


#### Modules

What is supported: modules and packages as CPython has them, within the subset (3.4 above). Each module's top runs once, in CPython's import order. Module variables of any type are read by functions and by other modules. `global` works in functions. Import cycles are initialised in CPython's order. A read of a name that a module still initialising has not bound yet raises CPython's error, at run time:

- `NameError: name 'x' is not defined` for a bare name of the running module, read from a function another member's top calls;
- `AttributeError` for `m.x`, and `ImportError` for `from m import x`, in CPython 3.14's two forms:
  - for an undotted module in the program's first directory, `cannot import name 'x' from 'm' (consider renaming 'm.py' if it has the same name as a library you intended to import)`, and `module 'm' has no attribute 'x' (consider renaming ...)`;
  - otherwise `cannot import name 'x' from partially initialized module 'pkg.a' (most likely due to a circular import) (pkg/a.py)`, and `partially initialized module 'pkg.a' from 'pkg/a.py' has no attribute 'x' (most likely due to a circular import)`.

These are run-time errors (`tests/expect/cycles`), and they can be caught. Where the order shows that a read always fails, the compiler also warns of it (D1).

The decisions of the plan:

- **D1** (decided): a read that the order of initialisation shows always fails stays a run-time error, as in CPython, and the compiler also gives a **warning** where it can show it (`always-raises`: only where the read is certain to fail on the path the tops take, never on a maybe; COMPILER.md, "Import cycles").
- **D2** (decided): the errors are catchable exceptions, not faults.
- **D3**: the path in the messages is relative to the project, as tracebacks name it.
- **D4** (decided): a cycle's members share one C++ unit named `<first member>.cycle_`. Each member keeps a forwarding module of its own name.
- **D5** (provisional, invisible): "bound" is a progress mark per module, plus a flag for a variable bound inside a compound statement.
- **D6**: `from m import x` of a variable while `m` is still initialising copies the value, at a module's top and inside a function alike (the latter decided on the 4c review). A later rebinding is not seen.
- **D7** (decided): the program's first module imported by its own name is rejected when compiling. CPython would run it twice.
- **D8** (invisible): a cycle closed only by a function-level import is still one unit.
- **D9** (decided): an unannotated variable typed from a member's variable that is not typed yet asks for a hint. A parameter's or a method's default that reads another member's annotated variable is compiled, and the read is checked where the def statement runs, as any read while that member is still initialising (4c).

Differences from CPython that remain:

- **Compile-time.** These are rejected:
  - `from m import *` of a member still initialising;
  - the program's first module imported by its own name (D7);
  - D9's variables.
- **Run-time.**
  - A module beside the program shadows a standard module of the same name, as CPython's `sys.path[0]` does; `sys` and `snakehead` are the runtime's, and a program module of either name is rejected.
  - The message names the path relative to the project, not the absolute path (D3).
  - A module named like a standard-library module that Snakehead does not provide gets the shadowing form, not CPython's third form (provisional).
  - A function reads `m.x`, or a name bound by `from m import x` at its module's top. If it runs while that import statement has not finished in its own module, CPython raises `NameError` for the name not yet bound there. Here the check is the read module's own, so it raises `AttributeError` (or `ImportError`) for `m`, or finds the value bound (provisional; a check of the reader's own import would close it).
  - Where a read's value cannot be taken into a temporary, its check stands before the whole statement. A call or other effect written earlier in that statement then does not run before the error.

### 3.5 Type inference

**[Decided]** (and its revision 2, recommendations R1–R2) Code may be written without hints; the compiler infers them and `snakehead annotate` writes them into the source (not `snakehead fmt`, which only formats).

- **The shape.** Inference is a pass before the checker. It fills the missing hints in the syntax tree; the checker then checks the filled program unchanged and stays the judge. `snakehead build` of unannotated code and of the code `snakehead annotate` wrote compile the same tree. Written hints are fixed: writing one hint settles what inference cannot.
- **The engine: implicit templates** (D1). An unannotated function is checked by the checker itself once per tuple of argument types, from the roots (`main`, functions whose parameters are all written), memoised on the tuple; its result type is what its returns give. Recursion starts from the returns that do not wait on a recursive call; locals, fields and parameters with a `None` default bound to `[]`, `{}`, `set()` or `None` take their type from their first use (mypy's partial types). An override family shares one signature (an override of a written or host method takes its signature; `__eq__` takes an `object`).
- **Joins**: only `T | None` and a nominal base class. Numbers never join, nor container elements: int and float meeting in one variable or result are an error that says to write `0.0` (D5).
- **Generalisation** (D2), from a function's instances: the join; else a bare type parameter where the body never inspects the values (a parametricity analysis of the body); a union where the body narrows it; constraints `T: (a, b)` last, which the checker checks once per constraint (D4). Parameters share a type parameter only where the body links them.
- **Errors** name the slot and say what was seen and the hint that settles it. An unannotated function never called is a warning and is not compiled (D7). A module a host drives, whose callers are not in the program, needs written hints on its public functions, and so does a hint naming a class the module does not import (R1).
- **`snakehead annotate FILE...`** runs inference over each program and writes the hints into its modules: only the lines that get a hint change (a def's header, an assignment), printed as `snakehead fmt` prints them, plus the `collections.abc` imports the hints need, and `from __future__ import annotations` after the docstring where a parameter's, result's or type parameter's hint names a class defined below (written unquoted; 3.2); every other line is left byte for byte. `--check` lists the files that lack hints (exit 1), `--diff` prints the change.
- **The record** (D6): `snakehead annotate` keeps the hints it wrote, by slot, in `snakehead.hints` beside the project file (beside the program without one), committed with the source; `snakehead annotate`, `check` and `build` read it, and a hint in it and unchanged in the source is inferred again, one the user wrote or edited is fixed (and leaves the record). The build cache keys a module without hints on what inference wrote for it (its C++, and in its importers its C++ interface), and the record is one of the build's inputs.
- Not yet: generic classes (a class made with different field types is an error asking for hints; step 4), the build cache keyed on inferred signatures, and hints on functions of modules shared between programs.

### 3.6 Reflection

**[Decided]** (revision 2 and the decisions N1–N10) Compiled programs get the runtime type information C# (`System.Reflection`, attributes) and Go (`reflect`, struct tags) give: fields, tags, Enum names, properties, methods and construction by name. Rule 3.1 holds for all of it: the same source runs on CPython, and compiled it gives the same answer, or one of the other outcomes 3.1 has. **[Decided]** Faults are gone (section 4), and row 20's order applies to what this section called faults: each case is matched with CPython (where CPython raises, it is that exception, catchable), or rejected at compile time, or (the same day) at run time an ordinary catchable exception where CPython would answer, or, for the steps not yet built, the fatal error "a value the subset cannot represent"; 4.3 lists them one by one, each with whether it is the compiler's or the running program's. P2, P3, P4, P6 and N6 below are reworded for that (they said "a fault"); what they decided otherwise stands. The design, its examples and its size estimates are; COMPILER.md (Reflection) records what is implemented. **Steps 1a and 1b are implemented:** the descriptors below, and fields by name (computed `getattr`/`hasattr`/`setattr` on fields, `snakehead.reflect`'s `fields`/`get`/`get_optional`/`set`/`tag`/`tags`, `dataclasses.fields()` with metadata, `Annotated` constants, `vars()` iterated at once). Properties, methods, construction and build options are still rejected until their step.

**The parity rules.** Every reflective feature follows these.

- **P1. Python's spelling where Python has a good one.** `getattr`, `setattr`, `hasattr` with computed names, `dataclasses.fields()`, `typing.Annotated`, `vars()`, `type(x)`. Where Python's answer is untyped (`Any` everywhere under mypy) or missing, a function in **`snakehead.reflect`** (plain Python in the support package, private like the rest: no PyPI).
- **P2. A value answer is CPython's answer, or one of row 20's outcomes** (4.3), never another value. `hasattr` returns `False`, and `getattr(o, n, d)` returns `d`, only when the compiler can prove CPython would. Where the table cannot prove it (a class CPython gives extra attributes, a property whose getter CPython would run), the call does not answer: it is rejected at compile time where that can be seen, and at run time it raises the exception 4.3's table gives its row (or, for a step of this section not yet built, is the fatal error). A field that may not be set yet is answered from its set bit where the class has them (4.2), as CPython answers. Enumeration is never partial: a list of fields is complete, or the call raises (4.3's table).
- **P3. `snakehead.reflect` checks under CPython what compiled code checks,** and raises the exception the compiled form raises: the same class and message on both sides, catchable. Where it cannot (raw `getattr` is not `snakehead.reflect`'s), the difference is documented (4.3's table, 8.1 item 13), and it is always "compiled raises (4.3's table says what) where CPython succeeds", never another answer.
- **P4. Build options change bytes, never answers.** The configuration is the same in every build kind (N2). Stripping removes code, never names or field entries (N3). A stripped piece of code, called by name, raises an `AttributeError` naming it (4.3, row 23).
- **P5. The checker sees one program at every level.** Which functions are roots, what they may raise and whether they allocate (the claims of 4.5, which replaced realtime) are computed as if every table were complete. Levels change only what is emitted.
- **P6. An error of a reflective call is reported at the Python line of the call,** not at a line in the runtime: an exception's traceback and a fatal error's report alike.

**Descriptors for every script-visible type**. Every type a script can see has a `snakehead::Descriptor`: generated classes, host and engine classes, value structs, Enums and the runtime's types. A heap object's header points to its collector type, `snakehead::gc::Type` (`gc/`: size, trace, finalize, rescan, id), whose **extension pointer**, which the binding fills in, points to the descriptor. The descriptor is a plain struct and does not derive from `snakehead::gc::Type`; the collector never reads it (5). An engine type is visible to script code exactly when its extension pointer is set. One that is not keeps a null pointer, and debug builds stop where script code would read its type (the fatal error "a host broke its contract", 4.4). Reflection adds to the descriptor:

- a `kind`, which `isinstance(v, list)` on an `Any` and reflection read;
- flags: `closed` (the table lists every non-dunder attribute CPython would find), `host` (a host or engine class, or one deriving from one) and `complete` (every field is assigned before `self` can be seen);
- where the `snakehead::Object` part sits in the C++ object (after a vtable pointer, in a class with virtual functions);
- its member table (`members`: names, kinds, and fields with their types, offsets, flags and tags), once the program reflects at all (R2 = b). A union field's kind is `ANY` (no `snakehead::Kind` names a union).

A value struct's or an Enum's descriptor is a constant the compiler generates (N10); the values themselves still carry no header.

**The decisions** (the recommendation was taken for every item except N9):

| | what was decided |
|---|---|
| **N1** | A bound method read by name is narrowed by `reflect.as_method(m, R, A1...)` or read by `reflect.method(o, name, R, A1...)`. Both have overloads for 0 to 4 parameters and return the distinct types `reflect.Method0` ... `Method4` (not `Callable`, so raise sets stay local), with an exact signature rule checked on both sides. |
| **N2** | One reflection configuration for every build kind, kept in the project file. The default is `full`; `auto` is opt-in. The defaults are revisited after step 5's measurements. |
| **N3** | Strip lists and `auto` remove code only (method and property thunks, shims, factories). Names, kinds and field entries are never removed. |
| **N4** | `auto` learns names that come from data only from the implicit keeps: the public members of C3-registered and mod-API classes. This is revisited with the editor. |
| **N5** | Tags (`Annotated[...]` extras) and `field(metadata=...)` are constants only: literals, Enum members, frozen value dataclasses with constant arguments. |
| **N6** | String pools are per module, and types are referred to by descriptor pointers. Identical-code folding is used only where the expect tests of the reported line pass. |
| **N7** | The C7 description (9.4) is the CPython-side source of truth for engine classes, emitted as a data module next to the CPython binding and read by `snakehead.reflect`. CI checks it against `dir()`. |
| **N8** | **[Superseded]** (row 19: CPython 3.14 alone is the reference, 3.1.) Every CPython version in use is the oracle (3.12 and 3.14 today). A construct whose answer differs between them is rejected or faults. |
| **N9** | **`id()` is allowed on any value** (not the recommendation). Two consequences: **(1)** a value struct has no identity of its own. Its `id()` is that of the copy at hand, so two reads may give different ids where CPython gives one. This is a documented difference (8.1). **(2)** Inside Reef, `id()` still must not reveal heap addresses to untrusted mod code. Mods get an opaque per-object number with the same uniqueness rules. This keeps "any value" without leaking addresses. |
| **N10** | Each value struct gets a constant generated descriptor with its table. Values still carry no header. |

**Steps** (section 10). Each is tested as the corpus is, with CPython on the same source as the oracle:

| step | contents |
|---|---|
| 0 | this specification |
| 1a | descriptors for every script-visible type: `kind`, flags and the `Object` part's offset; constant descriptors for value structs and Enums; the debug check; stubgen's descriptors for host classes |
| 1b | field tables; computed `getattr`/`hasattr`/`setattr` on fields; `reflect.fields`/`get`/`get_optional`/`set`/`tag`/`tags`; `dataclasses.fields()` with metadata; `Annotated` constants; `vars()` iterated |
| 1c | the CPython side for engine classes (N7) |
| 2 | properties by name, typed containers, type values, `get_type_hints` (CPython 3.14's answer, since N8 is superseded), `id()` |
| 3 | methods by name (N1) |
| 4 | construction and `find_type` |
| 5 | build options (N2, N3, N4, N6), after measuring |
| 6 | the engine binding (0.3) |
| 7 | Reef (9.1) |

## 4. Errors

**[Decided]** (revision 2, replaces the fault model of this section) Errors follow CPython. The compiler and runtime implemented the earlier model, in which lookup, arithmetic and conversion errors were *faults* that compiled code could not catch, until C1 (part 1), which makes them catchable exceptions of CPython's classes; the rest of this section is being built task by task. COMPILER.md describes what is built; where it and the sources' comments name sections 4.1 to 4.4, they mean this section as it stood before. The four rows that met a later decision of branch `0.2` (6, 19, 20, 21) were settled by the maintainer the same day,, and are written here as decided; the points left to this text are **[Proposed]**.

### 4.1 The rule for errors

- **[Decided]** **An error is an exception:** every error CPython signals as an exception is the same exception in Snakehead, of the same class, with the same `args`, raised at the same point in evaluation order, and caught by the same clauses. `except KeyError`, `except Exception` around any code and `suppress(KeyError)` mean what they mean in CPython. There is no category of error that compiled code cannot catch, except the fatal errors of 4.4.
- **[Decided]** **Checks keep their order.** Which check fails first is visible to a program that catches the error, so the compiler may remove a check it proves cannot fail, and may not hoist, merge or reorder checks. An operation that raises part-way (a `sort` whose key raises, an `extend` from an iterator that raises) leaves its container as CPython leaves it.
- **[Decided]** (row 20) **An error of Snakehead's own is the exception, and each one is listed.** Where Snakehead cannot do what CPython does and CPython raises nothing, a catchable exception runs an `except` path CPython never takes. therefore allowed none; the maintainer then decided that strict consistency with CPython is not what is asked for in these cases and that they do not stop the program: such a case is matched, or rejected at compile time, or **an ordinary catchable exception** (or a comparison by value), and only where 4.3's table says so is it a fatal error. Every such case is a row of that table ("Errors CPython does not have") and falls under 8.1 items 10 and 13; outside the table, compiled code raises only what CPython raises. The earlier argument still decides integer overflow (3.3: no `OverflowError` of Snakehead's own) and `typing.cast` (3.4).

### 4.2 Exceptions

- **[Decided]** **Classes:** CPython's whole built-in hierarchy, with the same names and bases, rooted at `BaseException`. Any class in it can be raised, subclassed and caught by user code: `raise ValueError("x")`, `class Bad(ValueError)`, `raise NotImplementedError`, `except LookupError`. Classes no compiled operation raises (`OSError` and its subclasses, the warnings) exist for user code and hosts.
  - **[Decided]** **Row 6 replaces the decision of **, made the same day on branch `0.2`, which allowed `raise` of eight built-in exceptions as a fault that cannot be caught, with one `str` argument or none, and rejected the creation of one outside a `raise` and the other built-in classes. None of those limits stays: `raise ValueError(...)` is an ordinary catchable exception, and `e = ValueError("bad")` and `raise LookupError(...)` are accepted.
- **[Decided]** **Objects:** `BaseException.__new__` keeps the constructor's arguments in `args`, so `E("message")` works on a class without an `__init__`; `str(e)` and `repr(e)` follow CPython's rules (`str(KeyError("k"))` is `"'k'"`), and a user `__str__` or `__repr__` is used everywhere, the report of an uncaught exception included (3.4, the `__str__` family). The attributes are CPython's: `args`, `__cause__`, `__context__`, `__suppress_context__`, `__notes__` and `add_note()`, `__traceback__` and `with_traceback()`, and each class's own (`StopIteration.value`, `SystemExit.code`), with one exception proposed in 5.1: reading `AttributeError.obj` and `.name` is rejected. **[Decided]** (a): the type of `args` is `tuple[Any, ...]`, as typeshed has it; 3.2 lists it as the one `Any` nobody wrote (option (b) was `tuple[object, ...]`).
- **[Decided]** **Statements:** `raise C` and `raise obj`; `raise X from Y` (sets `__cause__` and `__suppress_context__`; `from None` hides the context); a bare `raise` anywhere, which re-raises the exception being handled, also from a function a handler calls, and raises `RuntimeError` when none is; `except T`, `except (A, B)`, `except (A, B) as e`, a bare `except:` and `except BaseException`, matched by subclass in order. An exception raised while another is handled gets it as `__context__`, across calls and inside `finally` and `__exit__`. The `as` name is unbound at the end of its clause, as in CPython. **[Proposed]** A use of it after the clause, which CPython answers with `NameError` or `UnboundLocalError`, is rejected at compile time (definite assignment). **[Proposed]** `sys.exception()` reads the exception being handled (CPython 3.11 and later); each generator and coroutine keeps its own across suspensions, as in CPython.
- **[Decided]** **`with`:** `__exit__(exc_type, exc, tb)` receives the exception, for every exception, and may use all three arguments; a true result suppresses it. An exception from `__exit__` replaces the body's, with it as context.
- **[Decided]** **`__traceback__` and the `traceback` module:** `__traceback__` is an object, and the `traceback` module formats it. Entries are added as CPython adds them: one for the frame of user code where the exception is raised, at the raising line (so `e.__traceback__` is set inside an `except` of that same frame), and one for each frame of user code it then passes through; a bare `raise` adds none, and `raise e` of an existing object adds one. Frames and bytecode cannot be inspected: `tb_frame`, `tb_lasti`, `sys._getframe` and `sys.settrace` are rejected at compile time. **[Proposed]** What is supported: `tb_next` and `tb_lineno`; `traceback.format_exception`, `format_exc`, `print_exception`, `print_exc`, `format_tb` and `extract_tb` (a `FrameSummary`'s `filename`, `lineno`, `name` and `line`); the rest of the module is rejected until it is asked for. The text is that of 4.8. Built (E3): `__traceback__` (a `TracebackType | None`, typeshed's) and assigning it, `tb_next` (not assignable) and `tb_lineno`, `with_traceback()`, and those six functions with `FrameSummary`, in the forms that take the exception alone (`format_exception(exc, /, *, limit=None, chain=True)`) and without `file=` (stderr; `print_exc`'s `chain` keyword-only); `extract_tb` gives a `list[FrameSummary]` (`StackSummary` is not built). A call of them gets the `cpython-may-diff` warning of 8.1 item 4. On WebAssembly, where the stack is not walked (4.8), an operation's error that jumped lacks the frames it left: `__traceback__` and the module hold the frames a test passed.
- **[Decided]** **`contextlib`:** `contextmanager`, `closing`, `nullcontext` and `suppress`, with CPython's behaviour. `ExitStack` comes later, and the async forms after `async with`. **[Proposed]** They are a module written in Snakehead and shipped with the compiler (3.4, `stdlib/`), CPython's own logic, with `@contextmanager` a decorator the compiler knows, as `@dataclass` is.
- **[Decided]** **`ExceptionGroup` and `except*`** come later; until then they are rejected.
- **[Decided]** **Still rejected, though CPython runs them:** `return`, `break` and `continue` in a `finally` clause (they drop the exception in flight). **[Proposed]** Rejected is what leaves the clause: a `break` or `continue` whose loop is itself inside the `finally` clause stays accepted, and so does a `return` in a function nested in it. Built so (C6).
- **[Decided]** **`SystemExit`:** `sys.exit(x)` raises `SystemExit(x)`, an ordinary `BaseException`: `finally` clauses run and `except SystemExit` catches it. Uncaught, it ends the program with CPython's status (0 for `None`, the int, or 1 after printing anything else to stderr). Built (C6) for a stand-alone program; `sys.exit()` is a statement (in an expression, a compile error). **[Decided]** (review) `SystemExit.code` is typed as typeshed types it, `int | str | None`; a code that union cannot hold (a bool, a float, the tuple of several arguments) raises `TypeError` where it is read, where CPython gives it back (8.1 item 19). `StopIteration.value` is `Any`, as typeshed has it. **[Open]** What a `SystemExit` that leaves a task, or reaches a host entry under the engine, asks of the host (9.4 C2).
- **[Decided]** **`StopIteration`** is a real exception: `next(g)` raises it, a user `__next__` may raise it, and `for`, `yield from` and `next(g, default)` consume it. One that leaves a generator or coroutine body becomes `RuntimeError("generator raised StopIteration")` (for a coroutine, CPython's text for it) with the original as its cause, at run time, as in CPython (PEP 479): it can arrive through `g.throw(e)`, a host function or a `@contextmanager`'s `yield`, so it cannot be decided when compiling. Where the compiler can show the escape (a `next(it)` in a generator outside any `try`) it stays a compile error.
- **[Decided]** **A user method the runtime calls may raise:** `__eq__`, `__hash__`, `__lt__` and the other operators, `__str__`, `__repr__`, `__next__`, a `key=` function, wherever a container, a sort or a built-in function calls it (replaces "may not raise user exceptions in v1"); the operation that called it then raises, and leaves its container as CPython leaves it (4.1). One rejection of 3.4 stays: an `__str__` that may raise, where a union or a `T | None` is printed by the runtime. **[Proposed]** So the calls themselves are results of the program, and their **number, order and operands** are CPython's:
  - in sequences (`in`, `index`, `count`, `remove`, `==` and ordering of lists and tuples) and in `min`, `max`, `sorted`, `list.sort`, `bisect` and `heapq`: identity before `__eq__`, the same operand on the left, and CPython's sort (its merge order and its use of `__lt__` only), so that a comparison that counts or raises does so at the same call;
  - in a dict or a set: `__hash__` once for each operation that hashes its key, and `__eq__` only against entries whose whole hash is equal and that are not the same object;
  - **[Decided]** (option (b)) among several entries of equal hash, the order of `__eq__` calls is CPython's too: **`dict` and `set` use CPython 3.14's table algorithm** (its sizes, its probe sequence, its deleted slots), in C++ containers of our own (5), so the order matches, collisions and deletions included. Nothing is added to 8.1 for it.
- **[Decided]** **Tasks** (9.4 C6): a waiter gets the failed task's own exception object at its suspension, not a wrapper, as `await` does in asyncio; there is no `TaskFailed`. `TaskCancelled` derives from `BaseException`, as `asyncio.CancelledError` does, so `except Exception` in a task does not swallow a cancel.
- **[Decided]** **"May raise" is not part of a method's contract** (replaces the rule that an override may not add it): an override may raise what its base does not, as in Python. The claims of 4.5 are what a caller can rely on.
- **[Decided]** **Construction** (two-phase): every class with an `__init__`, a dataclass's generated one included, is allocated whole, with its own class's type (5.2 A1) and C++ dynamic type, and its `__init__` then runs as the member `init_` on the finished object. An `__init__` that raises returns its error as any call does; the object it leaves is garbage, unless something kept it. A method a subclass overrides, called while a base's `__init__` runs (on `self`, through a function `self` is passed to, a closure, an implicit dunder call or `__post_init__`), runs the override, as in CPython; a field the subclass's `__init__` assigns later, read there (or through `self` stored by a base's `__init__` that raised) before it is set, raises CPython's `AttributeError` (row 1: an exception like any other, where it was a fault). Value structs (frozen dataclasses of value fields, built with braces) have no `__init__` to run.
- **[Decided]** `super().__init__(...)` once at the top level of a subclass's `__init__`, or on some paths only, or not at all (item 6): then the base's fields are default-initialised, and reading one the base's `__init__` would have set, before it is set, raises CPython's `AttributeError` (an exception, as above). `hasattr()` of such a field says whether it is set, `getattr()` with a default gives the default where it is not, and a class pattern on it is no match (matching goes on with the next case). the decision on the open points match CPython too: such a class may be bound to a Protocol, whose read of a field not set is the same AttributeError; two reads of fields that may not be set in one expression are evaluated left to right, so the AttributeError names the field CPython names (4.1's order rule now says the same of every check); and `vars()` of such an object lists the fields set on it, from their set bits, where it used to fault. (point 2) `vars()` lists them **in the order of assignment on that object, as CPython does**: the order is recorded for the classes that carry set bits (the follow-up to implements it), so there is no difference to list in 8.1.
  - **[Decided]** **Row 21 is withdrawn.** It made it a compile error for a derived `__init__` to have a statement that can raise between `super().__init__()` and the assignment of its last field, where the base's `__init__` lets `self` escape, because on the branch was prepared against a caller that caught the exception could read the unassigned field as 0. On `0.2` that read is checked by the field's set bit and is specified to raise `AttributeError`, as CPython does (program was run again on `0.2` at 96d88da4 by another session: the output and exit status equal CPython's; that it can be caught waits for 4.1 to be implemented). The two bullets above are the specification, and no compile error is added.

### 4.3 Errors from operations

All are catchable exceptions with the reference CPython's class, `args` and message (3.1), unless a row says otherwise.

| Family | Exception |
|---|---|
| Indexing, `pop` from an empty list, a missing dict key or set element, `popitem`, a missing TypedDict key | `IndexError` / `KeyError(key)` |
| `index` and `remove` of a missing value, the count in an unpacking, `min`/`max` of nothing, `Enum(v)`, the arguments of `int()`, `float()` and `chr()`, a negative shift, a zero `range` step, a slice assignment of the wrong length, an `int`/`str` conversion past 4300 digits | `ValueError` |
| `/`, `//`, `%` and `divmod` by zero, `0.0 ** -1` | `ZeroDivisionError` |
| `math` domain and range errors, a float result out of range, `int(inf)`, `int(nan)` | `ValueError` / `OverflowError` |
| `f32(x)` of a finite value beyond float32's range (3.3); a big integer passed to a host function's `int`; `int(x)`, `round(x)`, `abs(x)`, `divmod(x, y)`, `x ** y` or `pow(x, y, m)` of a `u64` above `2**63 - 1`, or such a `u64` used as an index, while `int` has 64 bits (a conversion; `abs(i64(-2**63))` and `divmod(i64(-2**63), -1)` wrap, as the int's do, 8.1 item 20) | `OverflowError` |
| A dict or set changed while it is iterated | `RuntimeError` |
| `send()` of a value to a generator that has not started; resuming one that is running; a `close()` answered by a `yield` (7.4) | `TypeError`; `ValueError`; `RuntimeError` |
| A field read before it is set (4.2, Construction); an attribute by a computed name that the object does not have (3.6) | `AttributeError` |
| An abstract method's body (`raise NotImplementedError`) | `NotImplementedError` |
| `ord()` of a str whose length is not 1, and the like | `TypeError` |
| Use of `None`, operand types | excluded by the type system, except a narrowed field that is `None` again (row 11 of the table below); the classes exist for user code |
| `assert` | `AssertionError` (below) |
| Recursion past the limit | `RecursionError` (below) |
| Integer overflow | none: `int` does not overflow (3.3) |
| Memory | a fatal error, except as below |

- **[Decided]** (a consequence of 5.3 T2) **Under a data race these checks are best effort.** A generator resumed on one thread while another runs it (`ValueError: generator already executing`) and a dict or set changed by another thread while it is iterated (`RuntimeError`) raise where the state the check reads shows it, with no promise: a race may go unnoticed, or end worse (5.3 T2). **[Proposed]** In a race-free program another thread's change is seen only after a synchronisation point (5.3 T3), and a dict or set then raises as for a change made on the same thread.
- **[Decided]** **`assert c, m`** raises `AssertionError(m)`; `m` is evaluated only when the assert fails. Asserts are always evaluated: there is no build that leaves them out (no `-O`), so an assert can narrow a type and feed a range proof (3.3).
- **[Decided]** **Recursion:** `RecursionError` is raised at a depth Snakehead defines itself, and is catchable; `finally` clauses run on its way out. The depth counts one for each activation of a user function and each resumption of a generator or coroutine, and nothing for library or runtime code; the limit is 1000. CPython's own count depends on its version, on the construct and on which library code is Python (constructor recursion reached 498 on 3.11, 998 on 3.12 and 503 on 3.13; `random.randint` takes 3 frames, a dataclass constructor 2), so it cannot be matched: the depth is a listed difference (8.1). `sys.setrecursionlimit` is rejected. **[Proposed]** The module's code counts as one activation, as CPython's `<module>` frame does, and the activation that would be the 1001st raises; modules of `stdlib/` compiled as user code (3.4) are library code and count nothing. The runtime has native stack for that depth on every target; running out of native stack all the same is a fatal error (4.4). Built (C1 part 4): every function, method, closure and lambda of the program, the module's top and each generator resumption count, and every call of the program's code can raise `RecursionError` (COMPILER.md, "Exceptions"); a function of `stdlib/` on a cycle of calls still counts, rather than run out of native stack.
- **[Decided]** **Memory:** script code cannot catch the heap running out. Exhaustion is a fatal error (4.4), and the host is told; a warning before memory runs out is an engine API, not an exception. Two cases are catchable exceptions, the same on every target: the `OverflowError` CPython raises when a size fails its limit check (`[0] * 10**30`), and a `MemoryError` for a single request above a size this specification fixes, one no real machine can satisfy, so that 64-bit CPython always fails it too (`[0] * 10**18`). `except MemoryError` is accepted (user code and hosts may raise the class); an exhausted heap never arrives as one.
  - **[Proposed]** **The size is `2**60` bytes**: more than the user address space of any 64-bit platform (at most 57 bits of address today), so CPython fails such a request everywhere whatever the machine's memory, and `[0] * 10**18` (`8 * 10**18` bytes) is above it. A lower figure would raise `MemoryError` sooner but could be granted on some machine (`2**47` bytes is half of arm64 Linux's 48-bit user space); below the size, a request the heap cannot hold is the fatal error (8.1 item 2). Not tried against an allocator. It is judged on the bytes CPython would ask for (8 bytes per list element, as on 64-bit CPython), not on what Snakehead's representation needs, so that the answer is the same on WebAssembly, where far smaller requests already exhaust the heap (a fatal error). Built (M1): `[x] * n`, `xs *= n`, `s * n`, `s *= n`, `b * n`, `bytearray * n`, `ba *= n`, `bytes(n)` and `bytearray(n)` check their size before anything is allocated, with products that saturate instead of wrapping (`"abcd" * 2**62` is CPython's `OverflowError`, not an empty str): CPython's `OverflowError` where CPython has the check (`repeated string is too long` past 2\*\*63 - 1 code points, `repeated bytes are too long`, `byte string is too large` for `bytes(n)` within 33 bytes of 2\*\*63), then `MemoryError()` with no message, as CPython's, above `2**60` bytes as CPython stores the value (a str: 1, 2 or 4 bytes a code point by its widest one, PEP 393); a request below that size but larger than the heap's whole reserved range (256 GiB on 64-bit targets) is the fatal error at once, without trying. Other growth (`append`, a dict's or set's insertion, `join`, padding with `ljust` and the like, `list(range(n))`) has no size check: it reaches the heap's limit one step at a time, a fatal error.
  - **[Proposed]** **The low-memory warning:** the runtime gives the host the heap's figures (live bytes after the last full mark, bytes in use, the limit the host set) and calls a host callback when the live heap after a mark passes a fraction of the limit that the host set. The callback runs at an idle point (5), not inside an allocation, and the engine turns it into its own API (an event a game answers by dropping caches). No script code runs inside the collector for it. Built (M1): `snakehead::set_low_memory(limit, fraction, fn, data)` and `memory_figures()` (C: `snakehead_set_low_memory`, `snakehead_memory_figures` in `host.h`); `collect_step()` and `collect()` call `check_low_memory()`, which calls the callback once for each finished mark after which the live heap passed the fraction; a host that runs `collect_until` itself calls it. The limit only measures: the heap is not stopped at it (it runs out where the collector cannot grow, the fatal error).
- **[Decided]** **Errors CPython does not have** (row 20). Some of what the earlier model made a fault has no CPython exception behind it. Each has one of four outcomes: **(a)** it matches CPython (where CPython itself raises, it is that exception, catchable); **(b)** it is rejected at compile time, where the compiler can see it; **(c)** (changing row 20's "they cannot be catchable" for these rows) at run time it raises an ordinary, catchable exception where CPython would go on, or computes by value; **(d)** it stops with the fatal error "a value the subset cannot represent" (4.4). (c) and (d) are differences 8.1 lists (items 13 and 10). One by one:

  Every row is **[Decided]**: rows 1 to 4, the others by the maintainer. "When" says whether the compiler answers (compile time) or the running program does (run time). The messages of the exceptions that are Snakehead's own are **[Proposed]**, under the table.

  | Case | CPython 3.14 | When | Outcome |
  |---|---|---|---|
  | 1. A bool read as an int out of an `Any` (`isinstance(x, int)` on a box holding `True`) | the bool is an int | run time | **(a)** matched: the tag has values for `True` and `False` (3.3) |
  | 2. Integer overflow: `+`, `-`, `*`, `**`, `<<`, unary minus, `abs()`, `int()` of a long str or a large float, `round()` | a big integer | run time | **(a)** matched (3.3), after Snakehead 0.1; in Snakehead 0.1 the arithmetic wraps and the conversions raise `OverflowError` (3.3, 8.1 item 20) |
  | 3. `int ** int` with a negative exponent known only at run time | a float | run time | **(a)** matched (3.1; its type is open there) |
  | 4. Reading a `u64` above `2**63 - 1` | that integer | run time | **(a)** matched (3.3); a `u64` reads as itself (it wraps, 3.3), and only `int(x)` makes it an int |
  | 5. A negative float to a fractional power (`(-8.0) ** 0.5`) | a complex number | run time | **(c)** no error: the result is a nan, as in C, C++, Java, C#, JavaScript, Go, Rust and Lua. `math.pow` and `math.sqrt` keep CPython's `ValueError` |
  | 6. `sum()` of floats with no float start (CPython's answer for an empty list is the int `0`) | the int `0`, which prints as `0` | compile time | **(b)** a compile error that says `sum(xs, 0.0)` |
  | 7. A nan as a dict key or a set element, `hash()` of a nan, a nan key in a host's dict operation (5.2 B15) | works by the identity of the float object | run time | **(c)** raises `ValueError` |
  | 8. Comparing tuples that hold a nan (`==`, ordering, as `min`/`max`/sort keys) | the result depends on which floats are the same object | run time | **(c)** no error: compared by value (a nan equals nothing, itself included) |
  | 8a. `in`, `index`, `count` and `==` on a list with a nan element | identity first: one nan object is found, and `[x] == [x]` is true | run time | **(c)** no error: compared by value (a nan is not found, and `[x] == [x]` is false). **[Proposed]** The same wherever else CPython tests identity before `==`: `remove`, the same operations on a tuple, `==` of dicts (their values), `in d.values()`, and a dataclass's generated `__eq__` and ordering, which compare tuples of fields (row 8) |
  | 9. Sorting floats with a nan | an order that follows from CPython's sort and `<` alone | run time | **(a)** matched: `sort` is CPython's algorithm (4.2, CPython 3.14's listsort ported into the runtime), and `min`/`max` walk the elements as CPython's linear scan does. A tuple holding a nan stays row 8 |
  | 10. A field or an `Any` narrowed by `isinstance()`, or a union's member, that holds another type where it is read (a call in between changed it) | no check: the code goes on with the other value | run time | **(c)** raises `TypeError` (no longer a fatal error) |
  | 11. A field tested `is not None` that is `None` again where it is read | `AttributeError: 'NoneType' object has no attribute 'x'` where an attribute or a method of it is read; `TypeError` where it is an operand, indexed, called or iterated; nothing where the value is only passed on or stored | run time | **(a)** where an attribute or a method of the value is read: CPython's `AttributeError`. **(c)** where the value is only passed on or stored: raises `TypeError` (no longer a fatal error), as row 10. **[Proposed]** (a) as well for the other uses CPython raises for: its `TypeError`, with its message |
  | 12. An overloaded function whose implementation returns another type than the chosen overload gives (or `None`) | no check | run time | **(c)** raises `TypeError` |
  | 13. A `str` repeated past the runtime's size limit | `MemoryError` or `OverflowError` by size | run time | not this case: the memory rule above (the fixed size, CPython's limit check) |

  The reflective cases (3.6). "Static" means the name is a constant, or the static type decides the answer.

  | Case | CPython 3.14 | When | Outcome |
  |---|---|---|---|
  | 14. A name the table does not list, on a class that is not `closed` (a host class, a class CPython may give more attributes) | answers from the object | compile time when static; run time for a computed name | **(b)** a compile error; **(c)** at run time `TypeError` for `getattr` and `hasattr` (review, they raise `AttributeError` only where CPython does), `AttributeError` for `setattr` |
  | 15. A dunder name read or written by name | answers | as 14 | **(b)**; **(c)** at run time as 14; `__dict__` of a closed class is answered from its table (absent for a `slots=True` dataclass: CPython's `AttributeError` and `False`; else `hasattr` is `True`) |
  | 16. `getattr`/`hasattr` of a field that may not be set yet | `AttributeError` / `False` when it is not set, the value when it is | run time | **(a)** matched, from the field's set bit (4.2), where the class has set bits; `vars()` of such an object lists the fields set, in the order of assignment (4.2) |
  | 17. A property, or a method, read by name before its step (3.6, steps 2 and 3) | runs the getter; gives the bound method | as 14 | **(b)**; at run time **(d)** the fatal error until the step, then **(a)** |
  | 18. A field whose type reflection does not read or write by name yet (step 2) | answers | as 14 | **(b)**; at run time **(d)** the fatal error until the step, then **(a)** |
  | 19. An `InitVar` read by name | the class default, or `AttributeError` | run time | **(a)** matched: both are known from the class |
  | 20. `setattr` of a name that is no field, or that is a `ClassVar` or a method | on a class with a `__dict__`: adds it, or shadows it on that one instance. On a `slots=True` dataclass: `AttributeError`. On a frozen dataclass: `FrozenInstanceError` | as 14 | **(b)**; at run time `AttributeError`, for every class as CPython raises it for a `slots=True` class (**(a)** there, **(c)** elsewhere); on a frozen dataclass CPython's `FrozenInstanceError`, **(a)** |
  | 21. Raw `setattr` of a value of another type than the field's, of a float an `f32` field would round, or (when the integers wrapped, 3.3) of an int a fixed-width field cannot hold | stores it; on a frozen dataclass, `FrozenInstanceError` whatever the value | as 14 | **(b)**; at run time **(c)** `TypeError` (another type) or `OverflowError` (a fixed-width field); **[Proposed]** a float an `f32` field would round is the `TypeError`; on a frozen dataclass CPython's `FrozenInstanceError`, before the value is looked at, **(a)**. `reflect.set` raises the same under CPython too |
  | 22. `vars()` of a class the table cannot give a dict for; reflection on a type with no member table | `TypeError: vars() argument must have __dict__ attribute` for an object of a `slots=True` class; an answer otherwise | compile time where the static type shows it; else run time | **(b)**; at run time `TypeError` (**(a)** for a `slots=True` class, **(c)** otherwise) |
  | 23. Code a build stripped, called by name (P4) | runs it | run time | **(c)** raises `AttributeError` |

  - **[Proposed]** **The messages of the exceptions that are Snakehead's own** (the rows marked (c) that raise; the same text on every target, and a program can read it, 3.1). Where CPython has a text for the same situation elsewhere, it is used:

    | Row | Exception and message |
    |---|---|
    | 10 | `TypeError: expected T, got U`, with the narrowed type's name and the name of the type found (the text `snakehead.narrow` uses, 3.4); for a field, `TypeError: field 'n' of 'C': expected T, got U` |
    | 11 (passed on or stored) | the same text as row 10, with `NoneType` as the type found: `TypeError: field 'n' of 'C': expected T, got NoneType` |
    | 7 | `ValueError: cannot use a nan as a dict key or a set element`; for `hash()`, `ValueError: cannot hash a nan` |
    | 12 | `TypeError: f() returned U, but the overload chosen for this call gives T`, with the function's name and the two types' names |
    | 14, 15 (`getattr`, `hasattr`) | `TypeError: cannot answer for 'n': 'C' is not a closed class (SPEC.md 4.3)`; for a dunder name `TypeError: cannot answer for '__n__': a dunder name is not looked up by name (SPEC.md 4.3)` (review: `hasattr` and a three-argument `getattr` never raise `AttributeError`, a two-argument one only where CPython does) |
    | 14, 15 (`setattr`), 23 | `AttributeError: 'C' object has no attribute 'n'` (CPython's text for a missing attribute); for row 23, `AttributeError: 'C' object has no attribute 'n' (stripped from this build)` |
    | 20 | CPython's texts for a `slots=True` class: `AttributeError: 'C' object has no attribute 'n' and no __dict__ for setting new attributes`; for a method or a `ClassVar`, `AttributeError: 'C' object attribute 'n' is read-only` |
    | 21 | `TypeError: field 'n' of 'C' takes T, not U`; `OverflowError` with the text a fixed-width store gives (3.3, a fixed-width integer field keeps the int modulo its width, on both sides) |
    | 22 | `TypeError: vars() argument must have __dict__ attribute` (CPython's text) |

    Built (V1) for rows 5, 7, 8, 8a, 10, 11 and 12, none of them a fatal error: the texts of rows 7, 10, 11 and 12 as proposed above. Row 10's text without the field (`expected T, got U`) is a local or an `Any` that is not a field; `T` is a union's members joined by ` | ` where the value was narrowed to some of them (`expected int | str, got NoneType`); `U` is the class of the object held, a subclass's included. Row 12 says `f() returned None, ...` for a `None`. Row 11's `AttributeError` is CPython's text, `'NoneType' object has no attribute 'x'` for an attribute read or a method called, with ` and no __dict__ for setting new attributes` for a field stored through the value; its other uses (an operand, indexed, called, iterated: the **[Proposed]** (a) of row 11) still raise the row's `TypeError` with row 10's text, which has CPython's class but not its message. A field narrowed by `isinstance()` that is `None` again gives the same `AttributeError` for an attribute read or stored. A local that a nested function assigns (`nonlocal`) is checked as a field is when read after the narrowing (text without the field). Rows 5, 8 and 8a warn `cpython-may-diff` where the code now goes on silently (a fractional power of a float that may be negative, `**=` included; a tuple or list with float items compared or used as a key). Row 8: C++20's `<=>` of a tuple stops at the first items that are not equal, an unordered nan included, so the sort, `min`, `max` and a NamedTuple's order (now with float fields too) compare by value; row 8a's **[Proposed]** list (`remove`, a tuple's `in`, `index` and `count`, `==` of dicts, `in d.values()`, a dataclass's `__eq__` and order) compared by value already. Row 9 is not part of this.

    Built (V2): rows 14 to 22 at run time as above, catchable; row 19 answers an InitVar's class default where it is a literal (int, float, bool, str, None), and an InitVar with a default of another kind is row 18's fatal error until step 2; rows 17 and 18 are the fatal error for the raw `getattr`, `hasattr`, `setattr` and `vars()` only (snakehead.reflect's `get` and `set` raise `TypeError` there, as under CPython, P3); a float an `f32` field would round is `TypeError: field 'n' of 'C' takes f32, not float: storing would round it`, and a finite float beyond float32's range `OverflowError: 1e+300 does not fit in f32` (the support package's `f32()` text). Row 23 waits for step 5. The static cases were already compile errors (a constant name the class lacks, a constant `setattr` of the wrong type, `vars()` of a `slots=True` class).

  - **[Decided]** **The same order applies to the reflective faults of 3.6** (P2, P3, P4), which had not taken into account. **[Proposed]** (this text's reading of the order's first step) Two kinds are told apart. Where `snakehead.reflect` raises the same exception under CPython (P3: a name that is no field, a tag of another type, a value `reflect.set` refuses), the compiled form is that exception, catchable: CPython, running the support package, raises it too. Where CPython itself answers or raises (a raw `getattr`, `setattr`, `hasattr` or `vars()`), the rows of the table's second part apply (a compile error where static, an ordinary exception at run time), reported at the Python line of the reflective call (P6).

### 4.4 Fatal errors

- **[Decided]** A fatal error is not an exception. There are four kinds: **memory exhaustion** (4.3), **native stack exhaustion** (4.3), **a host breaking its contract** (5.2), and **a value the subset cannot represent** (4.3). Each is a case where CPython's own behaviour is not a function of the program, or where Snakehead cannot give CPython's result.
- **[Decided]** **After a fatal error no script code runs:** no `except`, no `finally`, no `__exit__`. A cleanup would run with the program's state half-changed and, for memory, with nothing to allocate from; an `__exit__` told "no exception" would commit a half-done body (`if exc_type is None: commit()`). What a host class owns outside the heap is released by its finalizer (5.2 A3). The generators alive at that moment are not closed (5.2 A8).
- **[Decided]** The host is told, and **rebuilds the scene or exits**; it does not go on with the same script state (for a mod, 9.1, the state thrown away is the mod's). Stand-alone, the program writes the report (4.8) and exits. **[Decided]** (it replaces the proposed 120 plus the kind) Its exit status is 1 for every kind, as for an uncaught exception; the report tells a fatal error apart. Under the engine the host entry returns "stopped" with the kind. In development the engine shows the report and pauses, so that hot reload can fix the code.
- **[Open]** **Catching some data races.** Go ends a program on some races it notices (`concurrent map writes`). (a) Nothing is detected: a race is 5.3 T2's, with no promise; (b) containers keep a writer flag that other writers test, and a second writer stops the program with a fatal error, a fifth kind ("a data race was detected"); (c) as (b), only in debug builds and under ThreadSanitizer. Recommended: (c) when threads are built, and (b) only if its cost on a single thread is measured to be negligible. Nothing of it exists on `0.2`, which has no shared heap.
- **[Proposed]** The output of a program that stops with a fatal error is a prefix of CPython's (what 3.1's second outcome is taken to mean for a test: nothing wrong is printed before the stop).

### 4.5 Claims: `@noalloc` and `@noraise`

**[Decided]** (rows 12 and 12a, replaces `@realtime` and the rule that "may raise" is part of a method's contract) Two claims, from the support package and no-ops under CPython, are checked by the compiler, each named for what is checked. The build fails at the first site that breaks one, naming the call path down to the cause. **[Proposed]** An override of a claimed method must keep the claim (the claims are what a caller relies on, 4.2; `@realtime` had the same rule).

- **`@noalloc`:** on every path that does not raise, the function allocates nothing on the script heap, so it adds no work for the collector (5). An operation that can raise does not break the claim (the exception object is allocated only when it is raised). An `int` operation whose result is not proven to fit a machine integer does break it (3.3: it could be promoted to a big integer, which is an allocation). An object in its function's frame is not an allocation (5.1). It calls no host function that is `@allocates` or returns a `str` (5.2 B7, B17), and a virtual call is judged over its overrides (5.2 B18).
- **`@noraise`:** no exception leaves the function: an operation that can raise must be proven not to, or be inside a `try` that catches what it raises. It is what a host virtual that cannot propagate an exception asks of its overrides (5.2 B5).
  - **[Proposed]** (which the claims have to state) A read of a field or an `Any` narrowed by a test, with a call between the test and the read, is an operation that can raise (`TypeError`, or the `AttributeError` of row 11): under `@noraise` it must be proven not to (nothing between the test and the read can write the field: read it into a local), or be caught, and `--effects` lists it like any other.
  - **[Open]** **`RecursionError` under `@noraise`.** Since row 5a every call of a user function can raise a catchable `RecursionError` (4.3), and proofs of stack bounds are out of scope (12). The specification does not say what the claim means then. The options: (a) the claim does not cover `RecursionError`, as it does not cover the interrupt checks: one that leaves a `@noraise` function is reported by the host that could not propagate it (4.8); (b) a `@noraise` function may call user functions only inside a `try` that catches `RecursionError`; (c) a call of a `@noraise` function that would pass the depth limit is the fatal error of the native stack, not an exception. Proposed: (a). Built (C5): (a), the proposed reading, until the maintainer decides; `--effects` leaves `RecursionError` out likewise.
- **Both are judged on the shipping build's shape:** the interrupt checks of 4.6 do not count, and whether a program is accepted does not depend on the kind of build.
- `typing.final` and `typing.override` are supported, checked as mypy checks them.
- `snakehead check --effects` reports, per function, what it may raise, whether it allocates, and each `int` operation that could not be given a fixed width. Built (C5): the claims, `typing.final` and `typing.override` (with mypy's messages), and the report of what each function may raise (`noraise` when nothing) and where it may allocate (`noalloc` when nowhere); the `int` part comes with the integers' integration (C9), as does the rule that an `int` operation not proven to fit breaks `@noalloc`. What `@noraise` takes as proven not to raise is listed in COMPILER.md, "Effects and the claims".
- The name `realtime` is gone because it promised more than was checked: the collector never runs inside a call (5), so what the claim gave was "makes no garbage", and "raises no user exception" was only there because raising allocates.
- **[Open]** `@inline` and `@pure`: not decided.

### 4.6 Interrupting a running script

**[Decided]** (row 14) `KeyboardInterrupt` is raised at the next safe point, a loop's back edge or a function's entry, and is then an ordinary `BaseException`. **[Decided]** (reversible) The safe points are every loop's back edge (a range loop's once per block of steps; none in a leaf range of a few constant steps that calls nothing of the program) and the entry of every function on a cycle of calls: code that runs without end loops or recurses, so every request is delivered after bounded work; an entry off every cycle has no check (it cost +28% on aobench). Which builds carry the checks:

| Build | Checks | What raises it |
|---|---|---|
| stand-alone (`snakehead run`, a generated `main`) | yes | SIGINT (Ctrl+C) |
| development, under the engine | yes | the host, through an API: an editor's stop button, a watchdog for a script that does not return |
| shipping, under the engine | no | nothing: it is never delivered |

- Where it arrives differs from CPython, which checks between bytecodes: a listed difference (8.1).
- The analyses (definite assignment, narrowing, escape, the claims of 4.5) do not depend on the kind of build.
- **[Proposed]** **The host API:** `snakehead::request_interrupt()` sets a flag, and may be called from another thread or a signal handler, the second entry of the runtime that may, beside releasing a handle (5.2 I4); the next safe point of the running script clears it and raises `KeyboardInterrupt` there. A request made while no script code runs is delivered at the first safe point of the next host entry.
- **[Decided]** (`docs/design/snakehead-cpython.md` 7.3) **A poll hook.** A host may also set a poll callback, which the checks call at a safe point where the flag is clear, throttled by a counter; when it reports an interrupt, `KeyboardInterrupt` is raised there as for the flag. The callback must run no script code and re-enter nothing: safe points sit on loop back edges, where the analyses keep their facts (the range proofs' unchecked indexes among them). The CPython boundary is its first user: it reads CPython's record of SIGINT without running Python's handlers. A host that sets no callback has only the flag.
- Built (C8): the checks above (a range loop strip-mined into blocks of 4096 steps, the safe point once per block; COMPILER.md "Interrupt checks"), `snakehead::request_interrupt()`, the poll hook (`snakehead::set_interrupt_poll`, polled on the thread that set it), delivery to the main thread only (a job's worker leaves it, as CPython's threads do), SIGINT stand-alone (the console's Ctrl+C on Windows; nothing on WebAssembly; a second Ctrl+C before a safe point ends the process), the exit of an uncaught `KeyboardInterrupt` as CPython's (killed by SIGINT), and the shipping kind (`snakehead build --shipping`, under a host only: decided as the one spelling for now, `build(shipping=True)` when a project needs it); `terminate_script()` is not built.
- **[Proposed]** **A script that swallows the interrupt** (`except BaseException: pass` in a loop): every request raises a new `KeyboardInterrupt`, as each Ctrl+C does in CPython, and stand-alone nothing more is done (CPython cannot stop such a program either). Under the engine the host may then **end the script**: `snakehead::terminate_script()` stops it at its next safe point as a fatal error does (no cleanup runs, the host rebuilds the scene). This is an act of the host, like killing a process, not a fifth kind of fatal error; the report says "stopped by the host".

### 4.7 How an exception propagates

- **[Decided]** (row 2) **The specification fixes one observable semantics, not the mechanism.** The implementation may use a pending exception checked after calls, a `longjmp` to a recovery point that turns into the pending exception there, or both, as long as no program can tell which.
- **[Decided]** No C++ exceptions anywhere, and **no `goto` and no `setjmp` in generated code**: `try` / `except` / `else` / `finally` is the guard `snakehead::try_(body, snakehead::except<T>(handler), snakehead::otherwise(body), snakehead::finally(cleanup))`, and `with` is `snakehead::with_(manager, body)`. The body is a lambda that returns early after a call that raised, and the guard dispatches. A `setjmp`, where the implementation uses one, is inside the guards.
- `break`, `continue` or `return` out of the enclosing function from inside a `try` set a flow variable acted on after the guard.
- **[Decided]** **Across the host:** an exception crosses host frames as the same object, with its traceback and chain: never by a `longjmp` over a host frame, and never as a C++ exception (5.2 I3, B4). A host function can raise any exception class.
- A generator's `finally` that yields while an exception passes through it suspends there, as in CPython (7.4).

A test of the pending exception is one line, a macro of `snakehead/check.hpp`: the frame says once what a failed test returns, and a test adds the frame's traceback entry at its Python line (COMPILER.md, "Exceptions", question 7). `try_cast` of `app.py`:

```cpp
// L53: def try_cast(self, cost: int) -> bool:
bool Mage::try_cast(snakehead::Int cost)
{
    static constexpr snakehead::Function fn_{"try_cast", "app.py", 53};
    SNK_FRAME(bool);                     // a failed test here returns bool()
    SNK_ENTER();                         // the depth (4.3): RecursionError past the limit
    bool result = false;
    snakehead::try_(
        [&] {
            SNK_FRAME(void);             // a failed test in this lambda returns void
            pay(cost);                   // may raise NotEnoughMana
            SNK_CHECK(55);               // leave the body; the clauses decide
            casts += 1;
            result = true;
        },
        snakehead::except<NotEnoughMana>([&](NotEnoughMana* e) {
            snakehead::print("  short by", e->need - e->have);
            result = false;
        }),
        snakehead::finally([&] {
            snakehead::print("  mana left", mana);
        }));
    SNK_PASS                             // a RecursionError of pay() escapes the clauses
    return result;
}
```

```mermaid
flowchart TD
    start(["snakehead::try_"]) --> body["run body()"]
    body --> raisedq{"exception pending?"}
    raisedq -- yes --> match{"an except&lt;T&gt; matches?"}
    match -- yes --> handler["take it, run the handler"]
    match -- no --> keep["leave it pending"]
    raisedq -- no --> otherwise["run else"]
    handler --> cleanup
    keep --> cleanup
    otherwise --> cleanup["run finally (if any)"]
    cleanup --> done(["return to the caller,<br/>which checks snakehead::raised()"])
```

```mermaid
sequenceDiagram
    participant E as engine frame loop
    participant U as compiled update()
    participant H as host function (C++ or Python)
    participant B as compiled on_bounce()
    E->>U: update(dt), inside a host entry
    U->>H: emit(node)
    H->>B: on_bounce(), inside a host entry of its own
    B--xH: raises KeyError: the entry returns the exception object
    H-->>U: the host returns its error (no frame jumped over)
    U->>U: the same object is raised at the line of emit(node)
    U--xE: uncaught: the entry returns the object
    E->>E: report it (4.8), go on with the next node
```

### 4.8 The report of an uncaught exception

- **[Decided]** (row 13) A stand-alone program writes to stderr what CPython writes, in content, and exits with CPython's status: `Traceback (most recent call last):`, then for each frame of user code its file, line, function and source line; the chain of causes and contexts with CPython's joining sentences; the notes; and the last line, the class's qualified name and `str(e)` (the class's own `__str__` where it has one, and CPython's `<exception str() failed>` when that raises; built, E3). **[Proposed]** stdout is flushed first, as CPython's is at exit, so that a test reading both streams sees them in CPython's order.
- **[Decided]** **Not matched** (listed in 8.1): the caret lines under a source line, the spelling of file paths, and frames inside library code. CPython shows frames in `contextlib.py`, in a dataclass's generated `__init__` and in the support package; Snakehead shows user frames only, and the `traceback` module returns the same.
- Under the engine there is no exit: the host receives the object, and the same formatter gives the text for the engine's error display. An exception a host cannot propagate (5.2 B5) is reported the same way, as CPython reports an unraisable one, and the host goes on.
- **[Proposed]** A fatal error's report names its kind and the Python line it stopped at, without the chain: a first line `Fatal error: ` and the kind's name (`a value the subset cannot represent`), then the frames as above. (Built E3: the kinds are `memory exhaustion`, `native stack exhaustion`, `a host broke its contract` and `a value the subset cannot represent`; the line after the first is the error's own text, then the frames.)
- **Line numbers** come from the source map (7.5). How the implementation finds the place of an error is its own. (Today, since E3: the frames a test passes add constant entries (COMPILER.md, "Exceptions", question 3); the frames a fault's jump leaves are recorded as return addresses at the jump and turned into generated C++ lines when the report is written, by DbgHelp on Windows, by `dladdr` and `llvm-symbolizer` on Linux, and by `emsymbolizer` from the JavaScript stack for WebAssembly, where `snakehead run` and `snakehead symbolize` rewrite the report; then the source map. A shipped web build reports offsets, and turning them into lines inside the browser is for the web export.) **[Proposed]** A build shipped without its source map prints what CPython prints when a source file is missing: the frames without their source lines (8.1).

## 5. Memory

- **[Decided]** An **incremental, non-moving, tri-colour mark-and-sweep collector** that works **only at idle points**, under a time budget paced by allocation.
- **[Decided]** (L4 of `docs/design/snakehead-layout.md`) **The collector is Snakehead's library `snakehead::gc`**, in `gc/` (namespace `snakehead::gc`, formerly `snakehead::gc` in `gc/`), on the standard library alone; the engine core depends on it. Its contract is `gc/README.md`. This replaces where the entry below put it; the names in the entries below are those of their time.
- **[Decided]** **The collector is the engine's**: it lives in the engine as its own component, `gc/` (plain C++20 on the standard library only, so a standalone snakehead build takes that directory alone), and Snakehead's runtime uses it. The engine's objects and the script's share **one heap**: the core's typed references and `snakehead::member<T>` are to become one type (`snakehead::gc::Ref<T>`, which `member<T>` already is). What moved: the allocator, the incremental mark-and-sweep, the write barrier, roots and root tracers, the idle-point stepping, the object header and the collector's part of the descriptor (`snakehead::gc::Type`: size, trace, finalize, rescan, id). What stayed in snakehead: `make<T>`, `Handle<T>`, the containers' heap storage (until `dict`, `set`, `list` and `str` move to the engine, below), errors (a status the collector returns becomes the fatal error of memory, 4.4) and the descriptor's names and ancestors (`snakehead::Descriptor`).
- **[Decided]** (the correction) **`snakehead::gc::Type` has an extension pointer that a binding fills in**, and `snakehead::Descriptor` sits behind it instead of deriving from `snakehead::gc::Type` (no downcasting): a heap class has a `gc_type` (the collector's) and a `descriptor` (Snakehead's), linked both ways. A type is visible to script code exactly when its extension pointer is set; an engine type's is null until the Snakehead binding exposes it. Debug builds check that the pointer is not null where script code reads an object's type.
- **[Decided]** **`dict`, `set`, `list` and `str` are Snakehead's and live in `snakehead/`**, as L4 put the collector in `snakehead/gc`: Snakehead depends on no host, and the engine uses Snakehead's containers (L5). They are in `snakehead/runtime` today (`list.hpp`, `dict.hpp`, `str.hpp`). The engine's own `engine::Array` / `Map` / `Set` / `String` that decided for `the engine's containers/` are the engine's for now (not built on 0.2) and are folded into Snakehead's after 0.2. No code moves for this decision. It replaces where the entry below put them; the rest of that entry (one heap, shared with the engine, CPython's table algorithm, what does not move, the open design) stands.
- **[Decided]** (the containers, `str`) **`dict`, `set`, `list` and `str` are defined in the engine, on the collector's heap, and shared by the engine and Snakehead**: the core takes and holds them directly, and Snakehead's `snakehead::dict` / `set` / `list` / `str` become these types (an alias or a thin wrapper). `dict` and `set` follow CPython 3.14's table algorithm (4.2). `list` is a typed, growable, contiguous array object held by reference; `str` is the immutable heap object with its hash. The core carries no Python-side names. Not moving now: the callable type (to decide when signals move), `Any`, the arbitrary-precision `int`, exceptions, generators and the reflection descriptors. **[Open]** The design, for a plan the owner confirms (Q0): what of `str` is the core's and what stays Snakehead's methods, the names in the core, how a container in the core calls a user `__eq__` / `__hash__` that may raise, and what 5.2 B13 to B16 become.
- **Idle point:** the script depth is 0 at the engine's top-level loop. No collector work happens while any compiled frame is live, so **the C++ stack is never scanned**: compiled locals stay plain pointers, and WebAssembly works. (A job's heap has its own idle points, on its own thread. On the shared heap of threads, 5.3, a compiled frame of any thread counts; how that heap is collected is open, 5.3 T5.)
- **Invariants:** a Dijkstra insertion write barrier (`snakehead::member<T>` fields, container stores, host stores through the C API); objects allocated grey while marking (traced before the mark ends), and a cell taken from a page the lazy sweep has not reached yet marked, so that sweep keeps it; marking ends only at depth 0; live coroutine frames are re-greyed at the end; globals and host roots rescanned.
- **Host references** go through handles or root tracers (5.2); every heap type has a descriptor (size, generated trace function, field offsets).
- **Allocator:** size classes in pages with per-page mark bits, lazy sweeping. Heap exhaustion is a fatal error (4.4). A single call is never collected in the middle; long work is a coroutine, whose `yield`s return to depth 0. Memory is the live heap plus headroom (estimate 1.5–2x).
- Code claimed `@noalloc` (4.5) does not allocate, so it triggers no collector work. Nodes are script-heap objects kept alive by the engine's root tracer (below).
- **[Decided]** An object that does not escape the function creating it lives in that function's frame (`snakehead::stack<T>`), not on the heap. It is not an allocation, so `@noalloc` code may create it; the escape rules are part of the language, and a rejection names the escaping use. Section 5.1.
- **[Decided]** Nodes are script-heap objects (`host::Node : snakehead::Object`); the engine keeps them alive through a root tracer (`snakehead::add_root_tracer`), not by host IDs. (shared with the script: above.)

### 5.1 Objects in their function's frame (escape analysis)

**[Decided]** A heap object that never outlives the function creating it lives in that function's C++ frame, not on the script heap. Design and measurements:; implemented.

- **The generated C++** changes only at the allocation: `Hit* h = h_obj.make(...)`, where `snakehead::stack<Hit> h_obj;` is aligned storage declared in the function. `make` sets the object's type as `snakehead::make` does. `snakehead::stack<T>` has a trivial destructor and `static_assert`s that `T` is trivially destructible, so a `longjmp` in the implementation (4.7) skips nothing.
- **Why it is safe:** the collector runs only at depth 0 and never scans the C++ stack, and a frame object is never reachable from the heap, a global, a host root or a generator frame. A frame object may point to heap objects; nothing is collected while its frame is live.
- **Parameter summaries:** for each parameter of a heap class type (`self`, `T | None` and unions containing one included), the analysis decides *escapes* or *borrowed*, as a fixed point over the call graph starting from borrowed. A virtual method's parameter escapes if it escapes in any override; a host function's parameters always escape (5.2, B1). Aliases (`y = p`, `y = p if c else q`, `y = p or q`) are tracked without regard to statement order.
- **Escaping uses:** `return`, `yield`, `raise`; a store into a field, a container or a literal; an argument to an escaping parameter, or the receiver of a method whose `self` escapes; an argument to a host function or a function value; capture by a closure; an argument to a generator function; `with ... as v` where `__enter__` returns it. Everything else borrows: field reads and writes on the value, methods with a borrowed `self`, `is`, `isinstance`, `==`, `print`, `str`, `repr`, f-strings, and runtime builtins that keep nothing. An operand that a raised built-in exception keeps does escape, and is not placed in its function's frame: the key of `d[k]`, `dict.pop(k)` and `set.remove(k)`, which the `KeyError` holds in its `args`. **[Proposed]** That is the whole list: CPython's `AttributeError` also holds the object and the name (`e.obj`, `e.name`), and reading those two attributes is rejected at compile time, so that the `AttributeError` of a field read before it is set (4.2) does not make `self` escape wherever a field is read.
- **A `Ctor` call goes in the frame when all of these hold** (otherwise on the heap, recording the first rule that failed):
  1. The class can live in a frame: not a value struct, not a host class or a subclass of one, not a `BaseException` subclass, and no field of a type with a destructor, a tuple, a union or an iterator.
  2. The call is not in a generator body.
  3. The object is bound in a known way: as the right side of `x = C(...)`, as a temporary passed to a borrowed parameter or receiver, or as a `with` manager without `as` whose `__enter__` and `__exit__` borrow `self`. Its `__init__` borrows `self`.
  4. No use of the binder or its aliases escapes, and none is captured.
  5. **The loop rule:** a call outside loops may have any number of aliases, and its storage is never reused. A call inside a loop may have no alias, and each run builds the new object over the old one.
  6. **The budget:** at most 512 bytes per object, 2 KiB of frame objects per function, 256 bytes in a function on a recursive cycle (estimated as 8 bytes per field, value structs summed, plus an 8-byte header).
- **[Decided]** (4.5) **`@noalloc` uses the result:** a frame object is not an allocation, so `@noalloc` code may create one. The rules above are therefore part of the language, and a rejection names the escaping use, for example `allocates a Hit object (it escapes: returned at line 12)`.
- `snakehead check --escapes FILE` prints every allocation site with its placement and reason, in the style of `--effects`.
- **[Proposed]** The budget and the v1 scope (user classes only; not lists, strings, dicts or generator frames), as implemented. Revisit with real game code.
- **Later, each measured first:** frame objects pointing to frame objects; `with ... as` through an `__enter__` that returns `self`; generator frames used only by a `for` loop.

### 5.2 The host boundary: finalizers and host calls

**[Decided]** The rules for finalizers and for calling host C++, from proposal v2 (reviewed with Fable). Four invariants come first; each rule is a means of keeping them. Implemented in –, except where noted. I1, I3, A1, A4, A7, A8, B4, B5, B15 to B18 are reworded for section 4: where they said "fault", an error is now an exception, which passes a host frame by the host's error return, or a fatal error; a `longjmp` is the implementation's own (4.7). What they describe as implemented is still the earlier model.

**Invariants**

- **I1.** Nothing with a destructor is skipped when an exception or a fatal error leaves a frame: no local with a non-trivial destructor is live across a call that can raise, in generated code and in runtime headers alike. (`recursion_guard` still has a destructor.)
- **I2.** The collector runs only when the host calls `snakehead::collect_step()` (or `collect()`) at script depth 0. At that point the host holds script objects only through handles or root tracers; raw pointers on the host's stack are invisible to the collector.
- **I3.** A `longjmp` never crosses a host frame: an exception passes a host frame by the host's error return (4.7, B4). Each recovery record keeps the number of live host calls (`snakehead::host_call`); a jump that would cross one is the fatal error "a host broke its contract" (4.4). The check is on in release builds too.
- **I4.** (section 5.3, it read "the script runtime runs on one thread".) **Which threads use a heap follows its model (5.3).** A job's heap and its runtime context are used by the job's thread alone, from the job's entry to its end. The shared heap is used by every thread that runs script code, with no lock that serialises them (5.3 T1); what is per thread and what is shared there is 5.3 T4. **[Proposed]** A handle released on a thread that may not use its heap goes through a lock-free release queue with many producers, drained where the collector runs (5.3 T6). **[Proposed]** `snakehead::request_interrupt()` (4.6) may be called from any thread. **On `0.2`** only the first model exists: every heap is used by one thread at a time (the main thread's, or a job's), and no release queue is built.

**Memory and finalizers**

- **A1.** An object has its type before its constructor runs; cells are handed out zeroed, and a finalizer works on a zeroed body. `make` writes the type into the zeroed cell and records the object (finalizer registry, rescans, born grey during a mark) before placement-new; `Object`'s constructor takes the same type from the runtime context, so neither a value-initialization's zeroing nor the derived constructor clears it. A constructor that raises part-way leaves a typed object whose unset fields are zero, which the collector traces, finalizes and frees like any other (`tests/hosts/churn`, `HalfBuilt`). (The sweep no longer reads a dead object's type, since finalizers run from the registry.)
- **A2.** The runtime's own types are trivially destructible: function values are `snakehead::fn` (a collected closure), list, dict and set buffers are heap cells (`detail::HeapVec`), and `str` is one immutable cell with a trailing NUL.
- **A3.** The collector never calls destructors. A descriptor's `finalize` (host classes only) is registered at `make`. After marking, at depth 0, the registry is scanned once and the unreached objects' finalizers run. Sweeping reads only the bitmaps.
- **A4.** A finalizer only frees C++ resources. An exception, an allocation, a handle creation, a host entry or user code inside one stops the program in debug builds (`SNAKEHEAD_DEBUG`), as the fatal error "a host broke its contract" (4.4); releasing a handle is allowed. Its effect is not observable from script code, so CPython comparison tests stay valid.
- **A5.** A script subclass of a host class inherits its `finalize` and trace function.
- **A6.** `__del__` and `weakref` are rejected, in subclasses of host classes too. Resources are released by `__exit__`.
- **A7.** No new RAII helper. Generated code uses `with_` and `try_`, whose cleanups run for every exception; host code never has a frame jumped over (I3), so ordinary C++ RAII is fine there.
- **A8.** **[Decided]** (row 10, replaces "collected without running its `finally`") A generator suspended inside `try`/`finally` or `with` and dropped unfinished is **closed when the collector reclaims it**: `close()` runs its `finally` clauses and `__exit__` calls. When that happens may differ from CPython, which closes it as its last reference goes: a listed difference (8.1). A `for` loop left early still calls `close()` at once, as CPython does when the loop drops the generator (7.4). After a fatal error no close runs (4.4).
  - **[Proposed]** (G1) **Where the closes run.** Not inside the collector's pause. At a mark's finish (its uncut step) the collector only finds them: a generator type that closes has a keep test (`snakehead::gc::Type::keep`: suspended, not before its start, finished or running), and an unreached one it answers true for is kept, on a hand-over list (a root until taken), in the order the generators were made; what it reaches is marked by the collector's steps, not the finish's pause; one that an earlier one reaches waits for a later mark, after its holder was closed. The runtime closes them after the collector returns, at the same idle point, each under a host entry of its own, the last one made first: `collect_step()` and `collect()` do it, and a host that runs the collector itself (`collect_until`, a time box) calls `snakehead::close_dropped_generators()` where it chooses, which may be a later frame. A close is script code at depth 1, not a finalizer: it may allocate and call anything script code may, and what its cleanups store (an object saved in a global, resurrected) lives on. An exception it leaves, an operation's error the runtime raises by a jump (an index past the end in a finally) included, or a yield, is reported as CPython reports it ("Exception ignored while closing generator ...") and dropped; the closes go on.
  - **[Proposed]** (G1) **The end of a stand-alone program**, which `run_main` sees as `main` returning, an uncaught exception after its report, or `SystemExit` after its status is known: every generator still suspended in a cleanup is closed (`snakehead::close_suspended_generators()`), first the dropped ones (whole collections, each handing over what it finds, until one finds none: what a finished function's locals held, the last made first, as CPython drops a frame's locals), then those still reached (module globals) in the order they were made, as CPython's finalization clears a module's names. None after a fatal error. So a stand-alone run prints what CPython prints where nothing is printed after the generator is dropped. **Under an engine** the runtime offers `close_suspended_generators()` and the host decides when (its shutdown); `run_host` does not call it. Built (G1).
  - **[Decided]** **When a program ends normally, every generator still suspended in a `try`/`finally` or a `with` is closed** (alive, or dropped and not yet reclaimed), so that its `finally` clauses and `__exit__` calls run, as CPython does at exit: a stand-alone run prints what CPython prints. After a fatal error none is closed (4.4). The order of these closes may differ from CPython's (8.1 item 1, "the order of finalisation at exit"). **[Proposed]** (this text's reading of "ends normally") It covers a stand-alone `main` returning, `SystemExit`, and also the end after the report of an uncaught exception, since CPython closes them in all three. **[Proposed]** Under the engine, whether the closes run when the game shuts a script down is the host's call, since user code running at shutdown may touch a scene already torn down: the runtime gives the host the entry (close every generator suspended in a region with a cleanup) and does not call it by itself.
  - **[Decided]** **`snakehead::gc::Type` gets one more optional entry** beside `finalize`: a per-type test, after marking, "does this unreachable object ask to be kept, because it must be closed first?" (for a generator: is it suspended inside a region with a cleanup). It is small and generic, with no knowledge of Snakehead. **[Proposed]** **Where the closes run.** A close is user code, which A3 and A4 keep out of the collector. After marking, at depth 0, the collector asks it of the unreached objects of such types, keeps those that say yes (marked grey, what they reach traced by the collector's steps), so that this cycle frees none of them, and hands them to the binding in the order they were made. The runtime closes them **after the collector's step, in a host entry of its own, outside the step's time budget**: by then no collector work is under way, so a close may allocate. A closed generator is finished and is ordinary garbage for the next cycle; one that makes itself reachable again during its close stays alive, finished.
  - **[Proposed]** **What a close may call:** anything script code may call inside a host entry. The engine decides where in its frame the closes run (the binding calls `snakehead::run_pending_closes()` from the frame loop where a task step may run, not from the idle-point hook itself), so that no host function needs a rule of its own for them. An exception a close leaves, or a `yield` in place of finishing, is reported as CPython 3.14 reports one it ignores (`Exception ignored while closing generator <generator object gen at 0x...>:` and the traceback; the address is 8.1 item 6) and dropped (7.4).

**Calling host C++**

- **B1.** Arguments passed to a host function escape by default (5.1); a script subclass of a host class never lives in a frame. A `@borrows` annotation comes when lists or strings can live in frames (**not implemented**).
- **B2.** A host refers to script objects through `snakehead::Handle<T>` in off-heap memory, or through a root tracer for many at once. Never through a handle inside a heap object: that makes an uncollectable cycle. Inside heap objects, `member<T>`.
- **B3.** **[Superseded]**: with one heap shared by the engine and the script, there are no "host references into the script heap"; the engine's own reference type is the collector's (`snakehead::gc::Ref<T>`, which `snakehead::member<T>` is), so the boundary below goes. Until the core uses the collector directly (step 3) the rule stands as implemented. A host class's references into the script heap are declared fields of reference types (`snakehead::member<T>` for one, `snakehead::member_vec<T>` for many; the core's `HostRef`, `HostRefVec` and intrusive tree links map onto them), as Unreal does with `UPROPERTY` / `TObjectPtr`; stubgen generates its trace function from those declarations, and an assignment through the reference type calls the write barrier (decision D2, 9.7). A host class with any other script-heap field (a container, a `str`, a `fn`, a `Handle`, a raw pointer to a heap class) is left out by stubgen. (then widened by D2 the same day.) **Implemented:** the class declares `trace_fields` and stubgen defines it in a generated C++ file the build compiles (COMPILER.md, the host API); `tests/hosts/tree` re-links host nodes under the collector's test mode.
- **B4.** Host code never jumps. **A host function can raise any exception class**: it sets the exception through the host API and returns, and the caller raises it after the call, at its line. (Built, H1: `snakehead_host_fault(kind, text, size)` from `snakehead/host.h` names any built-in class with its message, and `snakehead_host_raise(e)` gives an object of any class, the host's own among them; the caller raises it as a pending exception, and making it is not an allocation the call is checked for, 4.5.) What a host function raises, and with which message, is what its CPython twin (B10) raises. A jump that crosses a host frame anyway is caught by I3.
- **B5.** (replaces "may not raise a user exception") **A script override of a host class's virtual method may raise**, unless the virtual is claimed `@noraise` (4.5), which the compiler then checks of every override. A host entry hands the host the exception object, with its traceback and chain. A host that was itself called from script returns its error, so that the same object goes on in the outer script frame (B4); where the host cannot propagate it, the host reports it (4.8) and goes on. (Built, H1: the stub's `@noraise` on a host method, written by stubgen from `function(noraise=True)`, and `tests/hosts/boundary`; which virtuals of the engine's API are claimed is C7's.)
  - **[Proposed]** **Which virtuals propagate** is said per function in the API description (9.4 C7), the same for both hosts, with one of three words: `propagates` (the default for a virtual the core calls on behalf of a script call: the exception goes on to that caller), `reports` (the default for a virtual the frame loop calls, `update`, `ready`, a signal handler, a task step: the core reports the exception as the desktop does today and goes on with the next node), and `noraise` (the core can neither propagate nor go on, so every override is checked). The list itself is written with C7; there is no engine API description yet.
- **B6.** Host functions callable from script are `noexcept`; stubgen leaves out the others.
- **B7.** A host function that allocates script values is declared `@allocates`, besides what its return type implies. `host_call` compares the allocation count around an undeclared call and stops on a difference (the fatal error "a host broke its contract", 4.4). A host function returning `str` allocates, so `@noalloc` code cannot call it. A host writes into script objects only through `member<T>` or container operations.
- **B8.** A string view passed to a host lives for the call and is not kept; one a host returns lives until the stub copies it. `str` keeps its trailing NUL for C APIs. (Implemented: `snakehead::str` from and to `std::string_view`, no `std::string` in between.)
- **B9.** Once containers cross the boundary, the compiler treats every container as possibly changed by each host call. (Lists, dicts and sets cross now; the compiler already assumed it: a loop's `len()` stays inline only when its body calls nothing, and `for x in xs` rereads the length each step.)
- **B10.** Every host module has a CPython twin for comparison tests.
- **B11.** Nodes are script-heap objects kept alive through a root tracer (section 5, above).
- **B12.** (Later) A generated module is not unloaded while one of its objects is alive; `finalize` lives in the host binary.

**Dicts and sets at the boundary** (items 13 and 14 of the decisions, implemented against the mock host `tests/hosts/tables`)

- **B13.** (`dict`, `set`, `list` and `str` become types that the engine and Snakehead share, section 5; **[Decided]** they are Snakehead's, in `snakehead/`, and the engine uses them; what B13 to B16 become is **[Open]** until that design. They stand as implemented.) `dict[K, V]` and `set[T]` cross as themselves, both ways, as arguments and results: the C++ type is `snakehead::dict<K, V>` / `snakehead::set<T>`, a handle to the script's own table, which is an object of the collector's heap (with, of the one heap script and engine objects share). Nothing is copied, so a change either side makes is the other's, during the call and after it. K, V and T are spelled as generated code spells them (`snakehead::Int`, `double`, `snakehead::str`, `std::int32_t`, `std::pair<snakehead::Int, snakehead::Int>`, a host class pointer as a value...), since nothing converts inside a container; an alias (`using Counts = snakehead::dict<snakehead::str, snakehead::Int>;`) is read through. A host function that makes a dict or set, or adds a key or an element to one, is `@allocates` (B7); replacing a value, removing and reading allocate nothing.
- **B14.** A key or element that crosses is one the language hashes: an int, a float, a str, a bool, a fixed-width number, or a tuple of them. A host class has no `__hash__`, so its objects are values only; a `frozenset`, a `std::map`, `std::unordered_map`, `std::set` or `std::vector` does not cross (the stub's closing comment says why, with the type to take instead).
- **B15.** Host code uses a dict or set only through operations that cannot raise: `size()`, `find(key)` (a pointer to the value or null; a nan is never found), `get(key, otherwise)`, `pop(key, otherwise)`, `set`, `add`, `discard`, `clear`, and iteration. `d[key]`, `pop(key)`, `erase`, `remove` and a change to a dict while host code iterates it raise, and host code has no way to receive an exception from a runtime operation it calls: a host that needs one of those errors raises it itself (B4: `KeyError`), and a raising operation called from host code is the fatal error "a host broke its contract" (I3, 4.4). **[Open]** A nan key: for script code it raises `ValueError` (4.3, row 7), while here `get`, `set` and `add` are among the operations that cannot raise and `find` does not find it; what the host-side operations do with a nan key is settled with the containers' design (5), and until then they are as implemented (`contains`/`get`/`set`/`add` stop the program). Heap exhaustion while host code grows a table is the fatal error of memory, as when it grows a list. Host code walks a set in no defined order: a host whose result depends on the order sorts, as script code does (3.1).
- **B16.** B9 covers them: a dict or set may change in any host call. A script loop over a dict the host grows raises CPython's `RuntimeError` ("dictionary changed size during iteration") at its next step, as CPython does. A host keeps a dict or set past the call through a `Handle` or a root tracer (B2).

```python
counts = tally(["fir", "oak", "fir"])   # snakehead::dict<snakehead::str, snakehead::Int> tables::tally(...) @allocates
counts["ash"] = 4                        # the host's dict, changed by the script
bump(counts, "oak", 10)                  # the script's dict, changed in place by the host
for k in counts:
    bump(counts, k + k, 1)               # RuntimeError at the loop's next step, as in CPython
```

**Host classes' methods** (same decision)

- **B17.** A non-virtual method of a host class is called as a host function is: through `snakehead::host_call`, with a function that calls the method on its receiver, so the receiver and the arguments are evaluated first and the call is counted (I3); an exception the host raises (B4) is raised at the line of the call; the allocation count is compared around the call unless the stub marks the method `@allocates` (B7; stubgen: `function(allocates=True)` under the method's qualified name, `ns::Class::method`); a `str` passes as a `std::string_view` valid for the call and a returned `std::string_view` is copied into a new `str` (B8). The method is `noexcept` (B6). `@noalloc` code may call it unless it is `@allocates` or returns a `str`.
- **B18.** A virtual method may land in a script class's override, which may raise and allocate, so the call (`snakehead::host_method_virtual`) is neither counted nor checked for allocations; an exception the host's own implementation raises (B4) is still raised at the call. Its parameters and result are spelled as a script override's C++ is (`snakehead::Int`, `double`, `snakehead::str`...), since they pass unconverted; stubgen leaves out a virtual method spelled otherwise. A virtual host method that allocates must be declared `@allocates` (not checked at run time); `@noalloc` and `@noraise` follow the overrides as they do for script methods (4.5).
- **B19.** A host method cannot re-enter script code: one marked `@reenters` is left out by stubgen and rejected in a hand-written stub (a re-entering call is a host function). Static methods are left out (they are functions), as are methods that are not `noexcept` (B6) and a method taken as a value.

```cpp
struct Shelf : snakehead::Object {
    void put(std::int64_t n) noexcept;          // host_call; ValueError reported when full
    std::string_view label() const noexcept;    // copied into a new str
    snakehead::dict<snakehead::str, snakehead::Int> contents() noexcept;   // @allocates in the .snkstub
    virtual snakehead::Int audit();                 // host_method_virtual: a script override may run
};
```

**Bugs found with the rules**, all fixed (A1, an object without a type while its constructor ran, too): a `std::string` live across a fault; `guarded_call` leaving a pending user exception; the first fault lost when a cleanup faults (now the later fault is reported, with the first as its context). ("Fault" here is the earlier model's word, section 4.)

```mermaid
flowchart LR
    subgraph frame["one frame"]
        direction LR
        u1["update node 1<br/>(depth 1)"] --> i1(("idle<br/>depth 0"))
        i1 --> u2["update node 2<br/>(depth 1)"] --> i2(("idle"))
        i2 --> dots["…"] --> draw["draw"] --> gc["collector step<br/>within budget<br/>(estimate 0.5–1 ms)"] --> present["wait for present"]
    end
    i1 -. small step only if allocation is fast .-> gc
```

### 5.3 Threads and jobs: two models side by side

**[Decided]** (first recorded in `docs/design/snakehead-cpython.md` 7.4 and 7.5) Snakehead has **two models of parallel code, side by side**: threads, which share one heap and may race, and jobs, which are isolated worlds with private heaps and cannot race. Neither replaces the other. This is Snakehead's own mechanism: the engine's has its own execution model (v5) and is not described here.

What `0.2` does today, against what is specified:

| | Specified | On `0.2` |
|---|---|---|
| Threads on a shared heap (T1 to T6) | decided, below | **not implemented.** `import threading` is rejected (3.4); a heap is used by one thread at a time (`gc/include/snakehead/gc/gc.hpp`); there is no release queue for handles (5.2 I4) |
| Jobs on private heaps (J1, J2) | decided, below | **implemented** as `snakehead.jobs` (slices 1 and 2; COMPILER.md, Jobs): a heap per job, sendable arguments copied in, the result's heap adopted |
| Module globals in a job (J3) | decided, below | **not implemented.** A job may read no module variable except constants of sendable types (`Final`, `ClassVar`), and assigns none; any other read is a compile error |
| Several collectors (C1) | decided, below | one collector, with a `Heap` per job; the bare-metal one is designed |

**Threads: one shared heap**

- **[Decided]** **T1. No GIL-like lock, in any build.** No runtime lock, and nothing else that serialises compiled code. Threads (Snakehead's `threading` support and the like; under CPython, the process's threads, `docs/design/snakehead-cpython.md` 7.4) run script code on **one shared heap** at the same time.
- **[Decided]** **T2. Data races behave as in Go.** Two threads that use the same object at the same time without synchronisation, at least one of them writing, are a data race: a container, an instance's fields, a module global, a generator. A race-free program behaves as this specification says. A program with a race gets no guarantee: it may see stale or torn values, raise, stop with a fatal error, or corrupt memory. The compiler may assume a program has no data race. CPython's atomicity of each operation (the GIL, or the per-object locks of free-threaded builds) is not kept: a listed difference (8.1 item 15). Synchronisation is the program's: locks around the shared use, values passed by copy, or jobs.
- **[Proposed]** **T3. Synchronisation points.** Between two synchronisation points a thread may assume that no other thread changes an object it uses. A synchronisation point is any call that may take or release a lock, start or join a thread, or wait: the `threading` primitives, a host call that is not known to do none of these, and under CPython every call into Python. The analyses treat one as they treat a call that may re-enter script code, for objects other threads may reach; an object made in the frame that has not escaped is reachable by no other thread, so what is proven of it stands across one (COMPILER.md, Threads and jobs).
- **[Proposed]** **T4. What is per thread and what is shared.** Per thread: the pending exception, the exception being handled, the recursion depth (4.3), the records of host entries, `print`'s partial line, and an allocation buffer (allocation takes no lock, as Go's and Java's do). Shared: the heap, module globals and every object, whose use the program synchronises (T2). Shared and atomic: the interrupt flag (4.6) and the state a fatal error leaves (4.4), so that no thread goes on running script code after one. Shared and thread-safe inside the runtime: the runtime's own tables (roots, the release queue, the finalizer registry), where a race is the runtime's bug, not the program's.
- **[Proposed]** **T6. Handles released on any thread** go through a lock-free queue with many producers, drained where the collector runs (5.2 I4).
- **[Open]** **T5. The collector on the shared heap.** Compiled frames hold raw pointers that are in no root (5, I2), so the collector may run only where every thread's compiled frames are at a known point. The options and the recommendation are in "Collectors" below.
- **[Open]** **Which part of `threading` (and `concurrent.futures`) the subset takes.** (a) `Thread` (`start`, `join`), `Lock`, `RLock`, `Event` and `Condition` first, `threading.local` and `ThreadPoolExecutor` later; (b) the whole module, as CPython has it; (c) only what the CPython boundary needs, with no `threading` in stand-alone programs. Recommended: (a), each primitive a synchronisation point (T3).
- What 4.3 checks under a race (a generator resumed on two threads, a dict changed while another thread iterates it) is 4.3's; detecting some races cheaply is 4.4's open point.

**Jobs: isolated worlds on private heaps**

- **[Decided]** (was **[Proposed]** in `docs/design/snakehead-cpython.md` 7.4 and 7.5) **J1. A job behaves like a sub-interpreter** (CPython 3.14's `concurrent.interpreters`, PEP 734): an isolated world with a heap and a runtime context of its own. It reaches no other heap, so it cannot race. Jobs are the parallel model the documentation recommends; the shared heap belongs to threads (T1).
- **[Decided]** **J2. What crosses.** Values cross into a job only as **sendable** values, copied into its heap when it is submitted. The result is adopted as today: the caller's heap takes over the job's, so what the job built is handed over without a copy, and an exception that left the job is raised again by `result()`. Which types are sendable is COMPILER.md's list (Jobs) and `docs/design/snakehead-cpython.md` 7.5.
- **[Decided]** **J3. Module globals in a job** are copied when the job starts: the globals of sendable types, as values. Writes inside the job never reach the caller. Module top levels are not run again for the job, unlike a CPython sub-interpreter, which imports every module afresh: a listed difference (8.1 item 16).
  - **[Proposed]** A global of a type that is not sendable is not visible in a job: a read of one is a compile error that names it and the chain of calls to it, as on `0.2`.
  - **[Open]** **J4. Assignment to a module global inside a job.** Under CPython the support package runs a job as a thread (COMPILER.md, Jobs), which shares the caller's globals. (a) A compile error, as on `0.2`: the job's copy is then never written, and the only difference left against the support package is the caller writing a global while the job runs, which is a race in the threaded form; (b) allowed, the job writing its own copy: a second difference against the support package, which would see the write; (c) allowed, and the support package runs jobs in CPython 3.14's `concurrent.interpreters`, which isolates writes but re-runs module top levels (only on 3.14 and later). Recommended: (a) until a program needs (b).

**Collectors**

- **[Decided]** **C1. More than one collector.** The shared heap of threads, the private heaps of jobs, and the small stop-the-world collector for microcontrollers (one API, two implementations) may each have a collector of its own, behind a common API where that helps. One implementation that serves every model is not a goal. On `0.2` there is one collector, `snakehead::gc` (5), with one `Heap` per job; split is designed and not built.
- **[Open]** **C2. The API they share.** (a) table (objects, roots, idle points, collection, barrier, heaps, test), extended with what the shared heap adds (per-thread allocation buffers, the release queue, a stop-the-world request), each implementation chosen when building; (b) a smaller core of objects, roots and `Ref<T>`, with each collector's collection entries its own; (c) no common API, the runtime calling each collector by name. Recommended: (a), so that generated code and the runtime name one set of entries whatever the model, and an implementation may leave a group out where already does (a compile error if used).
- **[Open]** **C3. How much code they share.** (a) The page layer, the object header and `Type`, the trace and finalize protocol and the mark bitmaps, with the pacing and the synchronisation each collector's own; (b) one collector with build switches for each model; (c) nothing but the API. Recommended: (a), as proposes for the bare-metal one.
- **[Open]** **T5. Collecting the shared heap.** (a) **The global idle point**: collect only when no thread has compiled frames live (every thread's script depth is 0); a thread that enters while a collection runs waits for it. A stop-the-world pause, as Go's, not a lock on compiled code; while threads keep overlapping inside the runtime nothing is collected. (b) **Stop the world at safe points**: threads stop at the safe points already emitted for interrupts (4.6) or at calls into Python, and their frames are found by a shadow stack (each frame pushes its roots, at a cost in every function) or by scanning their stacks conservatively, the heap itself scanned precisely; WebAssembly has no stack to scan, so there it is the shadow stack or (a). (c) **Concurrent marking** with write barriers, as Go does. Recommended: (a) first, where there are few threads; (b) designed with the collector before threads matter in a release, with the shadow stack and the conservative scan measured; (c) only if (b)'s pauses are measured to matter. Whichever is chosen must keep the maintainer's rule that the collector does not affect the frame rate.

## 6. Runtime

- **[Decided]** C++20 headers for templates (`snakehead::list<T>`, `snakehead::dict<K, V>`, `snakehead::member<T>`) and operations that must inline (`snakehead::Int`, indexing, the barrier, the checks that raise), plus a static library `libsnakehead` for strings, formatting (Python's float `repr` and format specs), MT19937, error reporting. Built once per target and cached.
- **[Decided]** The collector is the engine's (`gc/`, section 5): its headers are included by the runtime's (as the module `snakehead`, in its global module fragment, so they are not attached to the module), and its one source, `gc.cpp`, is built beside the runtime's. The driver finds it beside Snakehead in the checkout (the directory holding `gc` is an include directory of every build).
- **[Decided]** The runtime is used as the C++ module `snakehead` (`runtime/modules/snakehead.cppm` includes the headers with `SNAKEHEAD_EXPORT` set to `export`; `snakehead_impl.cpp` is the implementation unit). The headers stay the one source: the header form (7.3) includes them directly and compiles `runtime/src` as ordinary sources.
- All runtime state is one context owned by one module, so several compiled modules share one heap, one pending exception and one recovery stack. (Per thread and per job, as 5.3 says: a job has a context and a heap of its own; threads share the heap and keep the pending exception and the recovery records per thread.)
- No C++ exceptions; C only at the host boundary (`bc_*` table).
- **[Decided]** No C++ RTTI: the runtime and generated code build with `-fno-rtti` / `/GR-`, and nothing uses `dynamic_cast` or `typeid`. **snakehead's runtime type information is the descriptor** (`snakehead::Descriptor`), which every heap object reaches through its collector type's extension pointer (5, 3.6):
  - its names (`__name__`, `__qualname__`, `__module__`), a **type id** (FNV-1a, 64 bits, of the fully qualified name `module.name`; the compiler checks the whole program's for collisions), and its ancestors as a **display** (depth plus an array, root first), so "is D a subtype of C" is `d == c || (c.depth < d.depth && d.display[c.depth] == c)`, constant time, across modules and for host classes;
  - `isinstance(x, C)`, `isinstance(x, (C, D))` and `type(x) is C` on an object test its descriptor and narrow `x` to the subclass, which the C++ then reads through a `static_cast`; `type(x)` is a type object (a descriptor pointer) with its names and CPython's text (`<class 'mod.C'>`);
  - host code has `snakehead::is<T>`, `snakehead::as<T>` (null when it is not one), `snakehead::type_of` and `snakehead::type_name`; a host class's collector type by `snakehead::heap_type<T>` and its descriptor by `snakehead::describe<T, Ancestors...>`, which gives its display at compile time;
  - values of value structs and Enums carry no descriptor (they are never behind a base-class type, so `isinstance` on them is decided when compiling); `type()` of one is its type's descriptor, for its names and identity: a constant the compiler generates (3.6, N10);
  - `hasattr`, `getattr` and `setattr` with constant names are answered statically where the class has the attribute and from the descriptor where only subclasses do: the compiler knows every class of the program (closed world). So will runtime-checkable Protocols: a table of the conforming types' ids per protocol tested. A mod (9.1), whose classes load later, breaks that assumption: the VM must extend those answers (or refuse them) for the classes it loads.
  - The descriptor's `members` slot is where reflection's member table goes (3.6). It stays null until step 1b fills it.

## 7. The compiler

### 7.1 Language and parser

- **[Decided]** Written in **OCaml** (dune, Menhir). A hand-written lexer (indentation, f-strings) and a Menhir grammar **for the subset only**.
- `snakehead check` compares its tree with CPython's `ast` for every user file (CPython is present in development); CI runs the front end over CPython's own `Lib/test` sources (each file rejected, or an equal normalised dump).

### 7.2 Passes

```mermaid
flowchart TD
    load["load: modules, imports, allowlist"] --> parse["parse: lexer + Menhir"]
    parse --> lower["lower: syntax tree, subset check"]
    lower --> declare["declare: scopes, classes, fields, signatures"]
    declare --> check["check: inference, narrowing,<br/>definite assignment, call resolution"]
    check --> hir["HIR: resolved calls, explicit conversions,<br/>allocation / raise / barrier sites"]
    hir --> effects["effects report<br/>(allocates, may raise, host calls)"]
    hir --> desugar["desugar: error lowering, generators,<br/>temporaries for evaluation order"]
    desugar --> emit["emit: one .cppm and .impl.cpp per module (or .hpp and .cpp),<br/>&lt;program&gt;_main.cpp, source map"]
    emit --> build["build: C++ compiler, link-time optimisation"]
    hir -. interface summaries per module .-> declare
```

- **[Decided]** A real HIR: resolved calls, explicit conversions, explicit allocation, raise and barrier sites, stable node ids (no fault sites, an operation that can raise is a raise site). Generator bodies get a control-flow-graph form. One output mode. SSA and an optimiser are not planned now.
- **Interface summaries** per module (signatures and effects) let modules compile separately. Implemented as `<module>.snki`: signatures, effects (may raise, may fault, realtime;: what it may raise, whether it allocates, its claims), parameter escape summaries, class layouts (base, fields, value or heap, virtual methods and their overrides) and a digest of the module's C++ interface (its interface unit, or in the header form its header: the declarations, without the bodies of functions and member functions that are not inline, constexpr or templates; comments blanked). Since B4 the summaries are not part of the build cache key: an object is keyed by its own C++ and the C++ interfaces of the modules it imports (COMPILER.md, "The build cache"). The checking itself still runs over the whole program on any change, since reachability and the effects over overrides are whole-program; a build whose inputs did not change skips it.
- **Effects** are a report (`snakehead check --effects`), and the claims `@noalloc` and `@noraise` (no-ops in the Python support package) fail the build when violated (4.5, replacing `@realtime`).

### 7.3 Emission

- **[Decided]** **One C++20 module per Python module, by default:** `app.py` becomes `app.cppm` (`export module app;`, `import snakehead;`, public names in `export namespace snk::app`: under the program's root namespace `snk`, so that a namespace at global scope cannot meet the C library's names, standard headers in the global module fragment). `main` is in a separate ordinary translation unit (`app_main.cpp`: `import snakehead; import app;`), since it may not belong to a named module. The bodies of the module's functions and of its classes' member functions (not templates, inline or constexpr functions) are in its implementation unit, `app.impl.cpp` (`module app;`), so that an edit of a body leaves the interface its importers read unchanged (decision 2 of COMPILER.md "Build speed", implemented by B4). Step 0: a one-file edit rebuilds 35–50% faster than a header form, at the same run time.
- **[Decided]** (provisional: PR 4b took D4 of the plan's recommendation) **An import cycle is one interface unit**, `<first member>.cycle_.cppm` (`export module <first member>.cycle_;`, in the header form `<first member>.cycle_.hpp`), holding the members' interfaces merged in one order. Each member keeps its implementation unit (`module <first member>.cycle_;`, or its `.cpp`), and its own `.cppm` (`.hpp`) only forwards (`export module m; export import <first member>.cycle_;`, or `#include`), so importers still write `import m;`. A module whose name is the cycle unit's is rejected.
- **[Decided]** **The header form, an option:** `snakehead build --no-modules` (also `cpp` and `run`), or `build(modules=False)` in snakehead.build, makes each Python module an ordinary header and source instead. `app.hpp` (`#pragma once`) includes the standard headers, the runtime's `snakehead/snakehead.hpp`, the host headers and the headers of the modules it imports, then holds the namespace with the classes, Enums, constants (`inline constexpr`), inline functions, templates and a declaration of every other function (with its default arguments); `app.cpp` includes it and holds what is defined once: the bodies of the other functions, the member functions of the classes that are not templates (out of line, as in the module form's implementation unit; B4b) and the heap classes' descriptors. A release build without link-time optimisation (GCC, Emscripten, clang without lld) keeps the member functions inside their classes, in the header, as before B4b: there no link inlines a method into another module, and release must not get slower at run time (COMPILER.md, "The header form"). The runtime is included as headers and built from `runtime/src` as ordinary translation units, so each runtime object is defined once, there. Every translation unit is compiled with `SNAKEHEAD_NO_MODULES` defined, so a hand-written main can include the generated header instead of importing. The order inside a header is the module's own (module_order); the modules of an import cycle share one merged header (the bullet above), so headers include each other without a cycle. A host given as a C++ module (`__cpp_module__`) needs the module form: the header form rejects it and asks for a header host (`__cpp_header__`). It works with Clang, MSVC, Emscripten and GCC (GCC builds only this form); the corpus gives the same results in both forms.
- **Values:** Python's `int` is `snakehead::Int` with ordinary operators (`mana -= cost`); frozen dataclasses with value fields are value structs with operators (`Vec operator+`); other objects are heap objects (`snakehead::make<T>`); lists are `snakehead::list<T>` handles.
- **[Decided] Comments:** class and function definitions carry their Python line and signature (`// L52: def try_cast(self, cost: int) -> bool:`). A statement carries a comment with its Python line and source, on the line above, only where the C++ does not read like the Python: a `raise`, a statement split into several (temporaries), a `yield` lowered to the state machine, a host call that can re-enter script code. The file starts with `// Snakehead source: app.py`.
- **Evaluation order:** C++ leaves the order of function arguments unspecified and Python goes left to right, so arguments with side effects become named temporaries in Python's order.
- Python names are kept; C++ keywords get a trailing underscore; reserved names are mapped (`__eq__` → `operator==`, `__getitem__` → `operator[]`, `__repr__` → `repr_()`, `__str__` → `str_()`, `__format__` → `format_()`). Translation-unit-local entities go in an unnamed namespace, never file-scope `static`.

### 7.4 Generators

- **[Decided]** **The header form is the default:** `snakehead cpp`, `build` and
  `run` build a header and a source per module unless `--modules` (or `build(modules=True)` in
  snakehead.build) asks for the C++20 module form, which stays supported. The maintainer chose
  stability first and accepted a possibly slower but reliable default; with the runtime's
  shared object cache, the precompiled header of its headers and the interfaces' trimmed
  imports (COMPILER.md, "Build speed"), the header form is also the faster one on the
  generated chain and wide programs.
- **[Decided]** A generator is a heap object; its locals become fields and `next(out)` returns `false` when it is finished. The body is cut at each `yield` into blocks; `next()` is `for (;;) switch (state)` over them (one `yield` in one loop keeps the loop's shape).
- Every generator derives from the runtime's `snakehead::Generator<Y, S, R>` (`Iterator[Y]` is `snakehead::Iterator<Y>`, its base) and is `final`, so a loop over a generator call calls its `next()` directly, and a generator held as a value (`Iterator[Y]`, `Generator[Y, S, R]`) is resumed through the base. `next(g)` and `next(g, default)`, `g.send(v)` (the value of the `x = yield v` it resumes, in the field `sent`), `g.throw(e)` and `g.close()` are CPython's; each yield checks for a pending exception when it resumes, which is how `throw()` and `close()` reach it. A generator that is resumed while it runs raises `ValueError` ("generator already executing"), and one an exception leaves is finished, as in CPython. `send()` of a value that is not `None` to a generator that has not started raises `TypeError`. **[Decided]**: S as ty/mypy. A yield's value (`x = yield v`, and a yield inside a larger expression) has the send type `S`, as mypy and ty type it: `None` for an `Iterator[Y]` or `Iterable[Y]` (an unannotated generator is inferred, 3.5). `next()`, a `for` loop and `send(None)` resume it with `None` all the same; where `S` (the target's type) cannot hold `None`, compiled code raises `TypeError` where the generator resumes, while CPython goes on with the `None` and raises at the first operation it does not support (8.1). A local holding only `None` (`x = yield v` in an `Iterator[Y]`) is a compile error.
- A generator's `return v` is kept in the field `returned`: `yield from g` runs `g` inside the generator, hands on its values and what the outer one is sent and thrown, closes it when the outer one is closed, and gives its return value. A generator method is the generator function `Class_method` (self first), which the method makes, so an override dispatches as any method does. Each resumption of a generator counts its depth in `next()` (4.3). Generators may make each other (the one defined first has its member functions defined after the others), be generic (a class template; a generator method of a generic class too), and be nested in a function (a module generator taking what it captures, made by a closure of the nested name).
- A `yield`, `yield from` or `await` inside a larger expression is evaluated into a local by a statement before it, in Python's order: what Python evaluates before the suspension (a field, a call) is evaluated into a local first, since it may change while the generator is suspended. One evaluated only sometimes (a later operand of `and`, `or` or a comparison chain, a branch of a conditional expression) is rejected.
- `async def` (9.4 C6) is a generator that yields what it waits on (`snakehead::Coroutine<T>`, a `Generator<Awaitable*, None, T>`): `await coro()` is `yield from`, so it runs inside the same task; `await w` of a host awaitable suspends until `w` is ready and then raises its error or reads its result.
- A `try`, a `with`, or a `for` loop over a generator that closes, with a `yield` inside, is a *region*: its body is a machine of its own (a member function with its own state) that the enclosing machine resumes, with its cleanup (the finally, `__exit__`, the inner generator's `close()`) run for every exception that leaves it. Regions nest. `except`, `else` and `finally` clauses are code of the enclosing machine, so they may yield; `return`, `break` and `continue` out of a region set a flag acted on after it.
- `close()` is CPython's: a `for` loop that leaves a generator early calls it, and it raises `GeneratorExit` where the generator is suspended, which runs its finally clauses and `__exit__` calls (`except GeneratorExit` and `except BaseException` catch it). A `close()` answered by a `yield` raises `RuntimeError("generator ignored GeneratorExit")`. What CPython reports as ignored when it closes a dropped generator (an exception the cleanups leave, or a yield instead of finishing) Snakehead reports the same way and drops; a dropped generator is closed when the collector reclaims it (5.2 A8). (replaces "a `finally` a fault runs goes on past its yields") An exception that passes through a `finally` with a `yield` suspends there, as in CPython: the consumer gets the value, and the exception goes on when the generator is resumed. A `StopIteration` that leaves the body becomes a `RuntimeError` (4.2). After a fatal error nothing of a generator runs (4.4). Built (C3): the three errors of `send()`, a running generator and `close()`, a `finally` that suspends with an exception held, PEP 479 at run time (the compile error is kept where the body shows the escape: a `next()` or `send()` of its own outside a try that catches it), and the exception a generator handles given back at each resumption (COMPILER.md, "Generators"). A user class's `__next__` is not called by `next()` or `for` yet. Built (follow-up): a yield's value is an `S`, and `snakehead::take_sent` raises the `TypeError`. Built (G1): a dropped generator is closed after the collection that finds it, and the ones left at a stand-alone program's end then (5.2 A8).

```mermaid
stateDiagram-v2
    direction LR
    state "state 0: print open, i = 0" as start
    state "inside the try: is i below last?" as body
    state "state 1: suspended inside the try" as suspended
    state "state 2: finished" as finished
    state "state 2: closed" as closed
    state "unwinding goes on" as unwound
    [*] --> start: first next()
    start --> body
    body --> suspended: yes, yield the line, return true
    suspended --> body: next(), i += 1
    suspended --> closed: close() when the loop leaves early, runs finally
    body --> finished: no, runs finally, return false
    body --> unwound: exception, runs finally
```

### 7.5 Source map

- **[Decided]** The compiler writes `<program>.snkmap` from its HIR node ids: plain text, `snakehead-sourcemap 1`, then per generated file (in the header form, a module's `.hpp` and its `.cpp`; an import cycle's unit has one per member, each with that member's lines) `file <C++ file> <Python file>` and records `<C++ line> <Python line> <Python source>` (a C++ line maps to the greatest record not after it). (E3) Frame records follow them: `f <first> <last> <def line> <name>` for a function's C++ lines from its opening brace to its closing one, `c` the same for a generator's machine function, and `l <first> <last>` for a guard's lambda (a `try`'s body or clause, a `with`'s body), part of the function around it; the report turns a native frame into the program's frame with them. A program with a main guard has a record `0 <line> <source>` for the guard's call, the `<module>` frame. The runtime reads it beside the program when it writes a traceback (4.8):

```
Traceback (most recent call last):
  File "app.py", line 97, in <module>
    main()
  File "app.py", line 85, in main
    print("slot", slots[mage.casts])
IndexError: list index out of range
```

- **[Proposed]** The generated C++ line, which the report printed after the source line (`(generated C++: app.cppm, line 183)`), is not part of the report, whose content is CPython's (4.8); `snakehead run --cpp-lines` adds it for work on the compiler. (E3: gone from the report; the option is not built.)

### 7.6 Driver

- **[Decided]** (implemented by B1) Two build profiles: `dev`, the default of `snakehead build` and `snakehead run`, without optimisation and linked by lld where it is found (clang on Windows: `link.exe`, incremental; lld-link links its release builds); `release` (`--release`, or `build(release=True)` in snakehead.build) optimised. Each builds in its own directory (COMPILER.md, "Build profiles"). Two MSVC fault lines that differ from CPython's, one per profile, are accepted until P1 (listed there); the dev profile's is gone since B4 put member functions outside their classes, so the release profile's is left. Release builds use link-time optimisation (MSVC was 3.5 times slower than Clang without `/GL /LTCG`, close to it with them; ThinLTO with clang, which needs lld). The build cache is keyed by the generated unit's hash and the interfaces it depends on (its key changed by B4: an object is compiled again when its unit's text or the interface unit of a module it imports, directly or not, changed, a body edit, of a function or a method, recompiles one implementation unit, an override that makes an imported method virtual recompiles the base's module and its dependents, COMPILER.md, "The build cache"). In the header form a module's header holds the declarations and its source the bodies, member functions among them, the same split (compilers without C++20 modules get the build-speed gains too, implemented by B4b), and the key is the module's header and source with the headers of the modules it includes.
- A build runs its compiles in parallel (implemented by B3): `-j N`, by default `SNAKEHEAD_JOBS` or the number of cores, each compile once the BMIs it reads are written (with clang a module's BMI first, then its object); the output is printed in the order of a serial build. A build holds its build directory's lock, so two builds into one directory run one after the other (COMPILER.md, "Build speed", S3).
- Modules are found in the program's directory, then in the directories of `build(paths=[...])` in snakehead.build, then in those of `SNAKEHEADPATH` (as PYTHONPATH).
- `snakehead fmt FILE...` formats files in place as `ruff format` does (line length 88), keeping comments, blank lines and docstrings; `--check` reports without writing, `--diff` prints the change; a file that does not parse is reported and left unchanged. `--no-infer` only formats, as `snakehead fmt` always does: the hints are written by `snakehead annotate` (3.5). Tested against `ruff format` on the corpus and the test cases (COMPILER.md, "The formatter").

## 8. Testing

- **The oracle is the same source run by CPython**; no second implementation is kept.
- **Corpus** programs run under a mock frame loop where it matters; stdout, the exit status and the report of an uncaught exception (4.8, less what 8.1 lists) must equal CPython's, on every target. A program that stops with a fatal error declares it.
- **Rejects**: each construct outside the subset gives the expected error and line. **Golden C++** for corpus programs, so emitter changes show as diffs in review. Parser differential tests (7.1), runtime unit tests, a collector test mode (a one-object marking budget, checked against a stop-the-world mark), a test that compiled locals are trivially destructible, mypy over the corpus.
- **[Proposed]** (left this sentence to this text; replaces "error message text, traceback shape, `__exit__`'s return value on a fault") Allowed differences: those of 8.1, and no others. A difference in an exception's message is no longer allowed, since `str(e)` and `e.args` are results of the program (3.1, decided); "traceback shape" is what 8.1 items 3 and 4 still allow; `__exit__` always receives the exception (4.2).

### 8.1 Differences from CPython that remain

**[Decided]** The closed list 3.1 refers to. Each is a place where CPython's behaviour cannot be matched, or is not a function of the program. Adding an entry is a change of this specification.

1. **When a dropped generator is closed** (5.2 A8), and the order in which what is left is finalised when the program ends. (G1) Under a host it is closed after the collection that found it unreached; in a stand-alone program, which never collects, when the program ends. **A generator a named variable still holds when its function returns** (`g = gen()`, then `break` out of `for x in g`) is not closed at that return, where CPython closes it as the frame's last reference goes: Snakehead closes it when the collector reclaims it (under a host) or at the stand-alone program's end, or never within the program's lifetime, so the `finally` CPython runs at the return runs at that later point or not at all, and CPython's report of an exception it ignored (`Exception ignored in: <generator ...>`; 3.14: `Exception ignored while closing generator ...`) is written there and not at the return, or never, and an `except GeneratorExit` or `__exit__` sees it there. A `for` loop whose only iterator is the generated object (`for x in gen()`, not a named variable) still closes it at once, as CPython does (5.2 A8). Among the ones dropped together, one that another dropped generator holds is closed after every one closed at that point, where CPython closes it as its holder lets go of it. At a stand-alone program's end at most twice as many closes run as there were generators suspended in a cleanup when it ended (each, and as many as their cleanups make, as CPython's finalization goes one level past what is left); one made beyond that is not closed. A fatal error inside such a close ends the program with status 1 and closes nothing more.
2. **Memory:** the point where it runs out; a fatal error where CPython raises a catchable `MemoryError` (for a request below the fixed size, 4.3), or where CPython goes on because it frees at once the big integers a single call has dropped (3.3).
3. **The depth at which `RecursionError` is raised** (4.3), and which frames a traceback shows for library code (4.8).
4. **Text the `traceback` module returns** and the report of an uncaught exception writes, which a program can read: the spelling of file paths and the caret lines (4.8); (review) and for an operation spanning several lines, where CPython 3.14 prints each line of it under the frame, the first line alone (the source map keeps no columns, which say what CPython prints).
5. **Frame and bytecode introspection** (`tb_frame`, `sys._getframe`, `sys.settrace`): rejected at compile time (4.2).
6. **Addresses in text.**
7. **The point where `KeyboardInterrupt` is delivered** (4.6), and that a shipping build under the engine never gets one.
8. **Compile-time diagnostics** (what CPython prints when a program starts, such as a `SyntaxWarning`): printed when the program is built.
9. **`ImportError` at run time:** modules are linked when the program is built, and a missing one is a build error.
10. **The fatal stops of 4.3** ("a value the subset cannot represent"); 4.3's table names them (outcome (d)): since the decision, only rows 17 and 18, until their step of 3.6.
11. Already in this specification before : **`math` results** across platforms by an ulp (libm, 3.3), and on every platform for `gamma` and `lgamma` (by design: the platform's libm, not CPython's own `m_tgamma` and `m_lgamma`), and **`hash()` of a str** (open in 3.4). `math`'s int functions (`factorial`, `comb`, `perm`, `gcd`, `lcm`) give 64-bit results: past that, they give CPython's value wrapped modulo `2**64` (item 20) where CPython gives a larger int (`comb` takes the primes of `k!` out of its factors before multiplying, so it divides nothing that wrapped; `lcm` is exact for two arguments, and with more a later step divides a wrapped value), until big integers (3.3) reach them.

12. **[Decided]** **`id()` of a value struct** is that of the copy at hand (3.6 N9, which stands).

13. **[Decided]** **Where 4.3's table says so (outcome (c)), compiled code raises an exception, or computes by value, where CPython goes on or answers otherwise**: a negative float to a fractional power (a nan, where CPython gives a complex number), a nan as a key or in `hash()`, a nan compared by value where CPython tests identity first (rows 8 and 8a: tuples and lists, and the other places row 8a proposes), a narrowed value that holds another type where it is read, a `None` again value that is passed on or stored, an overload's implementation returning another type, and the reflective rows.

14. **[Decided]** **An int where a float is expected** (an argument, a variable, a field, a return, an element) is accepted, as mypy accepts it, and converted to a float: the value prints as `2.0` where CPython keeps the int and prints `2` (also its `type()`, `repr` and `isinstance(x, int)`).

15. **[Decided]** **Data races** (5.3 T2): two threads that use one object without synchronisation get no guarantee, where CPython makes each operation atomic. The checks of 4.3 that see one are best effort.

16. **[Decided]** **Module globals in a job** (5.3 J3): a job sees a copy of the sendable globals taken when it starts, and its module top levels are not run again, where a CPython sub-interpreter imports every module afresh. Under CPython the support package runs a job as a thread, which shares the globals; what that leaves is 5.3 J4 (open).
17. **[Decided]** **A yield resumed with None where its send type cannot hold it** (7.4): compiled code raises `TypeError` where the generator resumes (`next()`, a `for` loop or `send(None)` on a generator whose yield value is an `int`, say), with its own message; CPython raises it later, at the first operation the `None` does not support, and the code between runs. A program whose generator ends or is closed before using the `None` runs on in CPython.
18. **[Decided]** (review: decision 1, option (c) as recommended; for now, until 3.3's range rules let the compiler prove an exponent's sign) **`int ** int` with an exponent whose sign is not known when compiling** is an `int`, and a negative exponent raises `ValueError` at run time where CPython gives a float (3.1; a constant negative exponent gives the float).
19. **[Decided]** (review: decision 2, option (a) as recommended) **`SystemExit.code` that `int | str | None` cannot hold** (a bool, a float, the tuple of several arguments, 4.2): reading it raises `TypeError`, where CPython gives the value back. Likewise `snakehead.narrow(int, x)` keeps no bool: of an `Any` holding one it raises `TypeError`, and of a `bool` value it gives an `int`, which prints as `1` or `0` (3.4).
20. **[Decided]** (until arbitrary precision, after Snakehead 0.1, replaces the same day's "raises `OverflowError`", merged) **`int` is a 64-bit integer whose arithmetic wraps modulo 2\*\*64** (3.3), as `i64`'s does, and never raises `OverflowError`, where CPython gives a larger int: `2**62 * 4` is `0`, `-(-2**63)` is `-2**63`. Conversions that cannot give the value (`int()` of a large float or str, `round()` of a large float) keep CPython's `OverflowError`. A wrapped value can also pass a check where CPython's would fail: `xs[i * 4]` with `i = 2**62 + 1` indexes `xs[4]` where CPython raises `IndexError`.
21. **[Decided]** (per-combination classes) **`type()` of objects of a generic class made with different type arguments**: each instance of a generic class is a class of its own when compiled (a class template's instance, `Box<Int>`; a constrained class's combination, `Num<double>`), so `type(Box(1)) is type(Box("a"))` and `type(Num(1)) == type(Num(1.5))` are `False` where CPython, which has one class `Box`, says `True`. The same holds for every generic class, constrained or not; a non-generic class is one class, as in CPython. `type(x).__name__` is the same for every instance.
22. **[Decided]** **`getattr`, `hasattr` and `setattr` with a constant name the static class settles** stay compile errors where mypy and ty accept the program: a constant name no class of the value's type has (CPython: `AttributeError`, or `False` from `hasattr`, at run time), and a constant `setattr` of a value of the wrong type. Written as `x.a` the same program is rejected by mypy too; a computed name is answered at run time (4.3 rows 14 to 22).

**[Decided]** **The compiler warns where it compiles code whose behaviour differs from CPython**, at each site it can see: `warning: differs from CPython: ... [cpython-diff]` where it certainly does, `warning: may differ from CPython: ... [cpython-may-diff]` where it depends on the run, each with a hint that says how to write it so that it matches. A cause that does not depend on the site is printed once per build. COMPILER.md (Warnings) has the options and the sites warned about so far.

What the compiler says of each item above:

| Item | Warning |
|---|---|
| 1. When a dropped generator is closed | **may**: a generator that yields inside `try`/`finally` or `with`, at its definition |
| 2. Memory | not visible: the point depends on the run, and big integers (whose early freeing it names) are not built yet |
| 3. The depth of `RecursionError` | **may**: each function or method on a cycle of script-to-script calls (direct, through a call of a function value, or by a method's dispatch), at its definition; a cycle that passes through a host function that re-enters script code is not reported (an accepted false negative: the host's re-entry would be an edge to every override it may call, and those warnings would be mostly noise) |
| 4. Text of `traceback` and of the report | **may**: the first call in a module of a `traceback` function that gives the text or the frames' files (`format_exception`, `format_exc`, `format_tb`, `extract_tb`, `print_exception`, `print_exc`); the report is the program's end, not visible |
| 5. Frame and bytecode introspection | not a warning: rejected at compile time |
| 6. Addresses in text | not warned: CPython's addresses change from run to run too, so a program cannot depend on them |
| 7. Where `KeyboardInterrupt` is delivered | not visible: every loop's back edge (a range loop's once per block of steps) and the entry of every function on a cycle of calls is a safe point (4.6), so no loop or recursion lacks one; where in the loop's body CPython would have stopped cannot be seen |
| 8. Compile-time diagnostics | these warnings themselves |
| 9. `ImportError` at run time | not a warning: a build error |
| 10. The fatal stops of 4.3 | not a warning: rows 17 and 18 are compile errors where the name is static; a computed name is not visible |
| 11. `math` across platforms; `hash()` of a str | **may**: `math.sin`/`math.cos` once per module (the other functions are correctly rounded, or not built yet); `hash()` of a str (or a tuple or frozenset holding one, or a plain Enum) once per build |
| 12. `id()` of a value struct | not visible: `id()` is not in the subset yet (rejected) |
| 13. 4.3's outcome (c) | **may**, where the operands' types are visible: a float to a float power that may be negative and fractional (row 5); `hash()` of a float not constant (row 7); `==`, ordering and `in` on lists and tuples of floats (rows 8, 8a). Not visible: rows 10, 11, 12 and 23 (a value changed by a call between, a build's strip), and 14 and 15 at run time (a computed name) |
| 14. An int where a float is expected | **certain**: at each conversion |
| 15. Data races | not visible: a race depends on the run (threads are not built yet) |
| 16. Module globals in a job | not warned yet: on `0.2` a job reads no module global but a constant (5.3, J3 not built). **[Proposed]** **may**, at each read of a module global in a job's call graph, once J3 is built |
| 17. A yield resumed with None | not warned |
| 18. `int ** int` of an exponent of unknown sign | not warned |
| 19. `SystemExit.code`; `narrow(int, x)` of a bool | **certain** for `narrow(int, x)` of a `bool` value, at the call; not visible otherwise (the value comes at run time) |
| 20. 64-bit `int` | **certain**: a constant expression whose wrapped value is not CPython's, at its outermost operation (`1 << 64`; `2**63 - 1` wraps on the way and is not warned); not visible otherwise (the values come at run time) |
| 21. `type()` of a generic class's objects | **may**: each `type(x) is type(y)`, `is not`, `==` or `!=` where either side's static type is a generic class |
| 22. Constant-name reflective calls | not a warning: a compile error |

Considered and **not** on the list: the order in which `vars()` lists fields (it is CPython's, 4.2), and the order of `__eq__` calls among keys of equal hash (it is CPython's, 4.2).

Proposed with their items, and part of the list only if those are taken: the source lines of a build shipped without its source map (4.8); a script the host ended after it swallowed interrupts (4.6).

## 9. The engine binding (planned)

- **[Decided]** Planned for the engine's 0.3, together with the C++ runtime a shipped game needs and the first non-desktop export (the web, then Android); comment. Besides compiled node classes, the binding covers a game's entry point, scenes and tasks, so that a whole game runs without CPython.

- **The design** is in 9.2 to 9.8 (from, revision 2, reviewed with Fable). It says what the engine's 0.2 core provides so that the binding fits it (C1 to C7), what Snakehead adds (S1 to S7), and in what order. The core issues are .
- Python does not see compiled objects (section 1); if needed, the type descriptors are extended with properties, methods and signals reachable by name through the host API, like Qt's meta-objects.
- To settle then: properties (`prop()`), hot reload and state migration between interpreted and compiled code, which host calls can re-enter compiled code.

### 9.1 Mods (planned)

- **[Decided]** A shipped game can load **mods: code and data.** Code mods add or change node classes, scenes and tasks; data mods add or replace assets and scene files.
- **[Decided]** **Desktop only.** On the web, Android, iOS and consoles a game loads no mods.
- **[Decided]** **Mod code is untrusted and sandboxed:** a mod downloaded from anywhere cannot harm the player's machine or crash the game.
- **[Decided]** **Mods are written in Snakehead** (the same subset as the game) and run in a **register-based bytecode VM** inside the product. A mod SDK tool compiles a mod to bytecode from the same HIR as the C++ back end; the product contains the VM, not the compiler. The VM shares the runtime (`libsnakehead`, the collector, the host boundary) with compiled code.
- **[Proposed]** What the sandbox needs:
  - **A bytecode verifier at load.** The bytecode comes from an untrusted file, so the VM checks types, register use, jumps and calls itself and does not trust the SDK's compiler. Bytecode that fails is not loaded.
  - **A mod API**: the host API a mod sees is a declared, limited set (its own `.snkstub`), with no files, network, processes or engine internals; a game can widen it on purpose.
  - **Limits per mod:** an instruction budget per frame and a heap limit. Going over, an exception no code of the mod catches, or a fatal error (4.4) stops and unloads that mod and reports it; the game goes on: the script state a fatal error throws away (4.4) is the mod's own heap region and globals, which isolation keeps apart from the game's.
  - **Isolation:** each mod has its own heap region and globals; mods and the game exchange objects only through the mod API.
- **[Decided]** A modded desktop game ships **compiled** (the game by Snakehead, the mods in the VM, one runtime). A game on CPython would need a second boundary between CPython objects and VM objects. So for games that take mods, "desktop builds ship compiled code" is settled: they do. For other desktop games it stays open.
- **[Proposed]** During development a mod runs in CPython like game code, without the sandbox; the SDK's test command runs it in the VM against the shipped game.
- **[Open]** When: after the 0.3 exports is the earliest that makes sense, since it needs the binding (section 9) and a compiled desktop build.

### 9.2 Two hosts, one core source

```
              game code (the snakehead subset)
           ┌──────────────┴──────────────┐
   desktop: CPython                 other targets: compiled by snakehead
   CPython binding                  snakehead binding
           └──── bc/host.hpp (compile-time host) ────┘
                 core (C++, no Python.h)
```

- **[Proposed] One core source, built once per host.** A compile-time header, `bc/host.hpp`, supplies:
  - the object base (`PyObject` or `snakehead::Object`);
  - the reference hooks (C4);
  - the entry loop (C2).

  The CPython product and the Snakehead product are never the same binary. The core's algorithms are written once against `NodeData*` and these hooks; they are never templated per call site or duplicated.
- A node's identity is its host object (consequence 2; nodes on the script heap, section 5).
- The same game source runs on both hosts, so every public API must fit the subset (consequence 5), and both bindings come from one description (C7).

### 9.3 Rules the core keeps under the Snakehead host

These follow from the Snakehead runtime: one context, no C++ stack scan, collection only at idle points, and no jump over a host frame (sections 4 and 5).

1. **One thread runs host code.**
   - Under the Snakehead host nodes, scenes and their code run on the main thread (execution model v5 removed the domains, which ran there one after the other).
   - Worker jobs (`pool`, `blocking`) produce plain data only. Host objects such as an `Image` are created when the result arrives, in the events stage.
   - **[Decided]** (D5) `in_thread(f)` with a script function runs `f` on a worker thread with **a heap and runtime context of its own** (as Roblox's Parallel Luau and LÖVE's threads do). Arguments and the result are plain data (numbers, strings, lists, value structs), copied across; `f` cannot reach nodes or the caller's heap, and nothing from the worker's heap leaks back. It is built together with the mod VM (section 9.1), which needs the same per-heap isolation. Until then, Snakehead rejects such a call at compile time with an error that names it; the desktop keeps running it on a CPython thread. **[Implemented in part]** (execution model v5) As `snakehead.jobs.submit(f, *args)`, a job: `f` runs on a thread with a heap of its own, its sendable arguments are copied in, and the result is not copied out but handed over, the caller's heap adopting the job's (COMPILER.md, Jobs; the engine's docs/design/jobs-0.2.md).
   - The Snakehead context, its root list and the barrier flag are not thread-safe, and stay so under the engine: one thread runs host code, and workers run jobs on heaps of their own. The shared heap of threads (5.3) is Snakehead's own model and does not change this rule.
2. **The engine owns `main`.** A compiled game starts in the engine's entry (`snakehead::run_host`). The script's setup (the module's code, the first scene) runs inside a host entry that returns before the frame loop starts. What setup creates is held by the core.
   - Otherwise the loop runs at script depth 1 and `collect_step()` never runs, or it runs and frees what `main`'s locals hold.
   - No collection happens inside a core call that pumps frames from within a script call (a preload barrier, a blocking wait); such calls are marked as re-entering (C2).
3. **The core never drops a live task.** Kill, leaving a scene, mod unload and shutdown cancel tasks explicitly, in a fixed order.
   - A suspended generator the collector reclaims is closed then, later than CPython closes it (decided, 5.2 A8; before that it ran no `finally`; built G1: after the collection, by `close_dropped_generators()`), so the core still cancels explicitly and does not rely on it.
   - A task whose step raised is dead: it is neither resumed nor closed again (its cleanups already ran as the exception left it). After a fatal error no task is resumed or closed: the host rebuilds the scene (4.4).
4. **Removal is explicit.** The core keeps no weak tables of host objects. A weak entry clears at once under CPython and at some later mark under Snakehead, which a script could observe (`len(group)`).

### 9.4 What the engine's 0.2 core provides

#### C1. Node data inside the host object, for both hosts

- **[Decided]** (D1) A node's engine data (`NodeData`, `Node2DData`: transform, world cache, flags) sits inside the host object, for the CPython host as well. CPython objects do not move either, so this is step 0 gate 2's "inside" option, chosen for both.
  - The core works on `NodeData*`; `host_of(data)` is a fixed offset.
  - Two placements would mean two code paths for every tree algorithm.
  - The layout stays behind inline accessors, as requires for plugins.
- **Tree links are intrusive and live in `NodeData`:** `parent`, `first_child`, `next_sibling` (trivially destructible).
  - **Collector cost:** with links in side tables, the root tracer would walk the whole tree at the start and again at the end of every mark, an O(nodes) pause twice per cycle. With intrusive links, only scene roots are roots, and the tree is marked incrementally like any object graph.
  - **[Decided]** (D2) **As Unreal does with UObjects:** the links and every other script-heap reference a host class holds are declared fields of reference types (`HostRef`, `HostRefVec`, the intrusive link type), like `UPROPERTY` / `TObjectPtr`. The trace function is **generated from those declarations** by Snakehead's stubgen (section 5.2 B3, option (b)), never written by hand, and an assignment through the reference type calls the write barrier (through `bc/host.hpp`), as Unreal 5.4's incremental reachability does. A raw pointer to a host object is not traced and is not allowed in the core (C4).
  - This replaces the v1 rule "host classes hold no script-heap fields" (section 5.2 B3) for classes whose fields are all of the declared reference types; a host class with any other script-heap field is still left out by stubgen.
- Other host references a node holds (`image`, `frames`, `hitbox`, `tint`, groups, the pool, its task group) are `HostRef` fields (C4), traced by the same function.
- No node needs a finalizer.

#### C2. The host interface: virtual calls, entries, errors

- **Virtual dispatch:** a script override is a C++ override of the core class's virtual function. Override flags come from the compiler at registration (C3); the core skips nodes that override nothing.
- **Host entries:** the core calls script code only inside an entry: a batch loop (`guarded_loop` under Snakehead) or one call (`guarded_call`).
- **What no core frame may hold between an entry and the script call:**
  - a non-trivial destructor (locks, profiler scopes, iterators over containers);
  - a half-updated invariant.

  A tree walk is a flattened index list made before the batch, which tolerates add and kill during it.
- **To verify in 0.2:** `longjmp` on Windows x64 can unwind through SEH and run destructors, where Linux skips them. Emscripten needs one longjmp mode across all translation units.
- **Lifecycle callbacks are queued, not called synchronously.** `add_child` → ready, `kill` → `on_killed`, `Signal.emit`, `Future.set_result` and the like are recorded and drained from the frame loop. Then few API functions re-enter script code, and every one that does is marked `reenters` in the API description (C7). A missed mark stops the program in release builds (the fatal error "a host broke its contract", 5.2 I3).
- **Errors from core functions:**
  - **[Decided]** (replaces the split into faults and user exceptions) Every error of a core function is an exception, of the same class on both hosts, raised through the host (5.2 B4); the function then returns. A precondition broken (an index, a killed node used) raises the built-in class the desktop raises (`IndexError`, `ValueError`, ...); a failure a game handles raises the class the function declares (`raises LoadError`). Both are catchable on both hosts. **[Proposed]** The message is written once, in the API description (C7), since a program can read it (3.1).
  - **Asynchronous failures** (a load that fails later) are made by a host hook, `make_error(kind, message)`, and stored in the Future (C6).
  - **[Open]** A `SystemExit` that reaches a host entry (4.2): proposed, a request to exit that the host honours at the end of the frame; one that leaves a task ends that task and makes the same request.
- No C++ exceptions cross the interface. The functions scripts call are `noexcept`.

#### C3. Class registration, with compiled classes as a fourth user

- **Users:** the CPython binding, C++ plugins, snakehead-compiled classes, and later the mod VM (mods).
- **A compiled class registers:**
  - its name and parent, and its size;
  - its descriptor (trace, finalize);
  - its overrides;
  - a **factory**: a scene file instantiates by name; a constructor can raise, so the factory runs under a host entry;
  - its **properties**: typed get and set thunks, with a value representation for numbers, str, enums, node references and lists, and a barrier on set. The editor and scene files set properties by name;
  - its **methods and signals by name** (section 9).
- **Removing a class** (mods): the registry entry goes at once, but the descriptor (trace, finalize, vtable) stays until a full collection proves no instance is left.

#### C4. Host references: one slot type, enumerable

- **[Proposed]** The core stores a host object only in `HostRef` (one reference) or `HostRefVec` (many), never in a raw pointer. Their hooks come from `bc/host.hpp`:
  - **CPython:** acquire and release are INCREF and DECREF, and the same enumeration serves `tp_traverse`.
  - **snakehead:** acquire shades (the write barrier); release does nothing.
- **What holds them:**
  - scene roots;
  - the frame queue (results posted for a later frame, also while paused);
  - outboxes and merge-point queues;
  - Pool free lists;
  - Futures' results and stored exceptions;
  - task inboxes (`task.send`);
  - timers, due owners, groups and name tables;
  - nodes out of the tree whose tasks are suspended.

  Since every one is a `HostRef`, completeness is a property of the type, not of a list.
- **The Snakehead binding registers one root tracer** (`snakehead::add_root_tracer`). It visits the core's root holders; nodes are reached through C1's trace function.
- **0.2 CI tests the enumeration** with a small host that has no Python: a "paranoid host" that, at a simulated collection, poisons every host object not enumerated. The core's tests run under it with AddressSanitizer. The CPython host never exercises the enumeration, so without this an omission would only show as a use after free in a compiled game.
- **The idle point:** each frame the core calls the host once with no host frame live, after `submit` and before the next `input` stage. Paused and loading frames call it too. Under Snakehead it runs `snakehead::collect_step()` (incremental, paced by allocation, lazy sweep).

#### C5. Resources other threads read

- An object a host class wraps (a texture, a sound, a font) is reference-counted in the core.
- The host object's finalizer only drops its reference. In-flight draw lists and playing voices hold references of their own, so a collection at the idle point never frees what the render thread or the mixer still reads.

#### C6. The scheduler and host coroutines

defines a task as `{resume, destroy, state}` plus the wait it returned. holds the details. Proposed for both hosts:

- **The core carries no script values.** `resume(task) -> waiting | done | failed | stopped` (stopped: a fatal error, 4.4, `faulted`). The result or the exception of a wait lives in the typed host Future or Task object it waited on. Generated code reads `w.result()`, or raises, after the suspension.
  - **Prototyped** against a mock core (`tests/hosts/tasks`, its CPython twin driving the coroutines with `send()` and `throw()`): a coroutine yields the `snakehead::Awaitable` it waits on (a host class with `ready()` and a typed `result()`; its `error` field, set by the host, is raised at the waiter's suspension), the host resumes it with `next()` under a host entry and keeps it in a table traced by a root tracer, and cancel throws `TaskCancelled` where the task waits at the end of the tasks stage. `TaskCancelled` is the host's: the mock's stub declares it (`class TaskCancelled(BaseException)`), as the engine's will (Snakehead knows it by no name). The prototype follows the decision below (C4): no `TaskFailed`; a waiter gets the task's own exception, and every waiter the same object, in the scheduler's order on both hosts. snakehead stubgen writes `__await__` for an awaitable host class from its `result()`, and takes a `snakehead::Coroutine<T>*` parameter as `Coroutine[None, None, T]`.
- **Typing in the subset:**
  - A wait with a value is awaited: `x = await load_image(path)` in an `async def` (rev 7 decided `async def`), typed per awaitable.
  - A generator's `yield` is for waits without a value (`yield seconds(1)`, `yield frames(1)`). `x = yield w` cannot be typed when waits differ, since a generator has one send type.
  - `yield 0.5` (a bare number) and bare `yield` stay desktop-only, or become `yield seconds(0.5)` and `yield frames(1)`: an item consequence 5's list.
- **What has that the protocol must keep:**
  - **Throw:** `Task.throw(exc)`; a waiter gets the waited task's error at its suspension; `TaskCancelled` reaches waiters.
  - **Nested bodies:** `await coro()` and `yield gen()` run inside the same task.
  - **Inbox:** `task.send`.
  - **Combinators:** `all_of`, `any_of` and `timeout` cancel their parts.
- **Cancel is deferred** to a fixed point (the end of the tasks stage), never run inside `kill()`. Then `kill()` calls no script code, and a task cancelling itself or its owner mid-step is safe.
- **Failures seen by waiters:** **[Decided]** (rows 15 and 16, replaces D6's `TaskFailed`) one rule for both hosts: a waiter gets the failed task's own exception object at its suspension, not a wrapper, and `TaskFailed` is removed. `TaskCancelled` derives from `BaseException` (4.2). A task stopped by a fatal error has no waiters left to tell: the host rebuilds the scene (4.4).
  - **[Decided]**: (a). **Several waiters, one object.** The host delivers the object with `throw(exc)` to each waiter in the scheduler's order, on both hosts, so that its traceback grows by the same entries in the same order under CPython and compiled (each waiter adds its frames to the one `__traceback__`, as CPython does when one object is raised in several places). A waiter that wants the failure apart from the others' frames raises its own exception `from` it. Waiters of a cancelled task share **one `TaskCancelled` object**, made when the task is cancelled, for the same reason; a waiter cancelled in its own right gets its own.
- **The watchdog** is desktop development only. Under CPython it reports a resume past `hang_limit` once, on stderr and the overlay, and raises nothing (`TaskHung` and its `sys.monitoring` machinery are gone). (row 14) A development build under Snakehead has checks on loop back edges and function entries, through which the host interrupts a step that never yields (4.6); a shipping build has none, and a step that never yields is not preempted there.
- **Mark-end cost:** the collector traces all live generators again at a mark's end. A dirty flag set on resume limits that to the tasks that ran.

#### C7. One API description for both hosts

- The public API is declared once: C++ headers of the core plus a description of each function and class:
  - its Python types, including generics (`Future[T]`, `Signal`, `Channel[T]`, `Pool[T]`);
  - `raises X`, `reenters`, `allocates`, `async`.
- Both bindings are generated from it: the CPython types and functions, and the Snakehead stub (`engine.pyi`, by `snakehead stubgen`).
- **Checks:**
  - mypy over the same games against the real package and against the stub;
  - **behaviour parity:** the same games run on both hosts (desktop CPython, desktop compiled) with their recorded frames and output compared, as compares the two node implementations.
- **[Decided]** (D4) The desktop Python API is generated from the description where it is a thin binding over the core; hand-written Python modules stay desktop-only and are listed.

### 9.5 What Snakehead adds

Ordered by need. Each is tested against a mock core first: tests/hosts compiled against `bc/host.hpp`, the contract (9.4).

- **S1. Programs of several modules [blocking].** `import` of user modules, one C++ module per Python module, a whole package built.
- **S2. Host classes with engine data:**
  - properties (getter and setter pairs from stubgen, a setter that invalidates the world cache);
  - trace functions generated by stubgen for host classes whose script-heap fields are declared reference types (C1, D2) (implemented: `snakehead::member<T>`, `snakehead::member_vec<T>`, 5.2 B3);
  - generic host classes (`Future[T]` and the others of C7), which COMPILER.md lists as not supported.
- **S3. Registration output:** for each class, its parent, size, descriptor, overrides, factory, typed property thunks, and its methods and signals by name (C3), plus a module init.
- **S4. Generators and coroutines as tasks:**
  - `async def` and `await` of the core's awaitables (C6) (implemented against a mock core, `tests/hosts/tasks`: nested `await coro()` in the same task, a waiter of a failed task gets the task's own exception, several waiters one object (C6), deferred cancel; 7.4);
  - a `with` block around a `yield`, nested tries with yields, and a yield in `except` or `finally` (implemented: 7.4);
  - generators as values: `send()`, `throw()`, `close()`, `next()`, `yield from`, generator methods, recursion (implemented: 7.4).
- **S5. Callbacks, lists and strings across the boundary:** a `snakehead::fn` passed to the core (a signal handler), lists both ways, and str as `string_view` (C7). Implemented against a mock host (`tests/hosts/tree`): a handler kept in a Handle and called later inside a host entry, `list[T]` both ways, str as `std::string_view`. Dicts and sets cross as themselves too (5.2 B13–B16, `tests/hosts/tables`).
- **S6. The binding:** the root tracer, the idle-point hook and the entry (rules 1 and 2), in the engine (D3).

### 9.6 Order

| when | core (0.2) | Snakehead |
|---|---|---|
| now | `bc/host.hpp` as the contract; `HostRef` everywhere; intrusive links; queued lifecycle callbacks; the idle-point hook; the paranoid host in CI | S1 several modules; a mock core against `bc/host.hpp` |
| core scheduler (0.2) | resume, cancel and Futures (C6) | S4: a prototype compiled task (cancel, throw, nested body) on the mock before C6 is frozen |
| 0.3 | the C++ runtime (frame loop, scenes, input, audio, assets) | S5 to S7; export to the web, then Android |

### 9.7 Decisions

| | options | decision |
|---|---|---|
| **[Decided]** D1 where node data lives | inside the host object for both hosts / chosen per host | inside, for both hosts (C1) |
| **[Superseded]** D2 script-heap references in core node classes | hand-written trace and barrier on tree links / tree links in side tables traced as roots / as Unreal: declared reference fields, trace generated | **as Unreal** (C1): declared reference fields, trace function generated by stubgen, barrier in the reference type's assignment. Superseded by one heap for engine and script objects: the core's references are the collector's own (`snakehead::gc::Ref<T>`), not references into another heap |
| **[Decided]** D3 where the Snakehead binding and the paranoid host live | the engine / the Snakehead runtime | the engine (they depend on the core) |
| **[Decided]** D4 the desktop Python API | generated where thin / hand-written and checked | generated where thin |
| **[Decided]** D5 `in_thread` with a script function | run on the frame thread / rejected under Snakehead / rejected on both hosts / a separate heap per thread | **a separate heap per thread**, plain data copied in and out, built with the mod VM; rejected at compile time until then |
| **[Superseded]** D6 a failure seen by a waiter | `TaskFailed` for both hosts / host-specific | `TaskFailed` for both hosts. Superseded (row 15) by the task's own exception object, for both hosts (C6) |
| **[Proposed]** D7 the resume protocol | as in C6, prototyped first | as in C6 |

### 9.8 Not in this design

- Hot reload stays CPython-only.
- Moving state between interpreted and compiled code (section 9, open).
- The mod VM (section 9.1). One tension is noted: each mod's heap region needs its own roots, which C4's single root tracer does not yet split.
- Compiling hot classes for desktop builds (open question 4).

## 10. Steps

- **Step 1:** front end and checker (`snakehead check`), rejects, parser differential tests.
- **Step 2:** HIR, effects, error lowering, generators, emission for the first slice; `libsnakehead` with the collector; the corpus green on every target.
- **Step 3:** `dict`, `set`, `str`, `enum`, the `@realtime` claim (4.5).
- **Step 4:** written unions, generics, closures, fixed-width storage, `match`.
- **Step 5 (nothing of it is implemented yet):** errors as CPython's exceptions (section 4), the built-in exception classes and objects, tracebacks, arbitrary-precision `int` with the range rules (3.3, after Snakehead 0.1), `@noalloc` and `@noraise`, dropped generators closed at collection, `contextlib`, the interrupt checks.
- **Then (the engine's 0.3):** the engine binding (section 9) and the web and Android exports.
- **Later:** the register VM, its verifier and the mod SDK (section 9.1).

## 11. Open questions

1. **[Decided]** Automatic big integers: yes, with machine integers where a range is proven (3.3).
2. **[Decided]** How the fixed-width types are defined in the Python support package: subclasses of `int` and `float`, storing explicit and checked (3.3). The integer ones wrap instead of checking, and their operators keep the type (3.3).
3. **Done** Symbolising WebAssembly fault reports in the build driver: `snakehead run` and `snakehead symbolize` (4.8); inside a shipped web build, with the web export.
4. GCC and macOS: revisit when needed.
5. **[Open]** When mods are built, and the shape of the mod API (9.1).
6. **[Decided]** `Any`: allowed where written, narrowed before use, mypy `--strict` as the baseline (3.1, 3.2).
7. **[Decided]** The four rows that met a later decision of branch `0.2`: CPython 3.14 alone is the reference and N8 is replaced (3.1); row 6 replaces (4.2); row 21 is withdrawn, and the `AttributeError` item 6 is the specification (4.2); row 20's order applies to the reflective faults of 3.6 (4.3). And: `id()` of a value struct joins 8.1; `vars()` lists fields in assignment order (4.2); `dict` and `set` use CPython 3.14's table algorithm (4.2); two new entries in `gc/` (3.3, 5.2 A8); `dict`, `set`, `list` and `str` are defined in the engine (5); the whole of 4.3's table (the rows that are not matched raise an ordinary exception or compute by value; a fatal error is left only in rows 17 and 18, until their step of 3.6).
8. **[Proposed]** What is left to this text and is still a proposal, each marked where it stands: the size above which a request raises `MemoryError` and the low-memory warning (4.3); the host API that interrupts a script and a script that swallows the interrupt (4.6); where collector-time closes run and what they may call, what "ends normally" covers, and the closes at an engine's shutdown (5.2 A8); what "proves" means for `typing.cast` and which types `snakehead.narrow` takes (3.4); the number, order and operands of `__eq__` / `__hash__` / `__lt__` calls in sequences and sorts (4.2; among keys of equal hash it is decided); `break` / `continue` inside a `finally` (4.2); which host virtuals propagate (5.2 B5); section 8's sentence on allowed differences. Also proposed here: `sys.exception()` and the supported part of `traceback` (4.2); the exit status and the report of a fatal error (4.4, 4.8); a big integer as an ordinary object of the one heap (3.3; freeing it at once is decided); the generated C++ line in a report (7.5); the messages of the exceptions 4.3's table adds, and the places beyond the maintainer's rows where a nan is compared by value (4.3, rows 8a and 21); a narrowed read under `@noraise` (4.5); the rules of finding 16 of the first review (3.1, 3.3, 4.2, 4.4, 4.5, 4.8, 5.1). What left and the maintainer has since decided is in item 7: the table of 4.3, the order of `__eq__` calls among equal hashes, the two entries of `gc/`; how one exception object reaches several waiters (9.4 C6, (a): one object raised at each waiter in the scheduler's order, owner).
9. **[Open]** Threads and jobs (5.3): collecting the shared heap (T5), the collectors' common API (C2) and the code they share (C3), the part of `threading` the subset takes, assignment to a module global in a job (J4), and catching some races (4.4). `@inline` and `@pure` (4.5); what `SystemExit` asks of a host (9.4 C2); the messages of the exceptions 4.3's table adds (proposed there); `RecursionError` under `@noraise` (4.5); an `Any` nobody wrote, for `int ** int` and `args` (3.1, 4.2, against 3.2); the design of the containers in the engine (5).

## 12. Not in scope now

`ParamSpec`; an SSA form and optimiser beyond the C++ compiler's; proofs of loop and stack bounds; a bytecode VM other than the mod VM (9.1), for instance to run game code on devices; dynamic typing beyond explicit, narrowed `Any` (3.2); console toolchains (planned later); mods outside the desktop.
