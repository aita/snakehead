# Snakehead specification

Specification of **Snakehead** (`snakehead` for short): a compiler from a typed subset of Python to readable C++, for the engine's user game code.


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

- **[Decided]** It lives in `snakehead/` at the repository root as its own distribution: not part of an engine release (the engine wheel and sdist leave it out), and no dependency on the engine in either direction until the engine binding (section 9). It left `experimental/snakehead/`, where it started, when the maintainer decided that the engine's objects are managed by snakehead's collector.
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

- **[Decided]** A program the compiler accepts is a valid Python program, and compiled it **gives the same result as under CPython, or stops with a documented fault** (section 4.1). The compiler only rejects; it never gives a construct a meaning CPython does not.
- **[Decided]** **The baseline is mypy `--strict`**: every program the compiler accepts passes `mypy --strict`, and the compiler rejects what strict mypy rejects for implicit `Any`: bare generic types (`list`, `dict`, `Callable` without arguments), untyped decorators, names from untyped imports, and also what would let mypy see another program than the compiler (`# type:` comments, names a module imports without re-exporting them). The compiler is stricter than mypy in places, never laxer; where it is stricter by design (an `Any` used before it is narrowed, 3.2) it says so. **[Decided]** Unannotated functions and parameters are **inferred** (3.5): the program with the inferred hints written in is what passes mypy `--strict`; what inference cannot decide is rejected, with the hint that settles it. Every *reached* function is compiled: an unannotated function never called is a warning and is not compiled (D7).
- Rules that follow from it: iterating a `set` only through `sorted()` (CPython's order depends on the hash seed); `int ** int` is an int, and a negative exponent known only when the program runs is a fault (CPython gives a float; a negative constant exponent gives a float, as in CPython); deep recursion and integer overflow are faults.

### 3.2 Types

- **[Decided]** Types come from annotations, with inference.
- **[Decided]** (replaces "No `Any` in v1") **`Any` only where it is written** (`x: Any`, `list[Any]`, `-> Any`); never implicit (3.1). **Narrow before use**: an `Any` may be stored, passed, returned and compared with `is` / `is None`; any other use (arithmetic, attributes, methods, indexing, calls, iteration, truth, printing, `==`) needs `isinstance` (or a `match` class pattern) first, as for `object`, and so does passing it where a concrete type is expected: `Any` never flows into a typed place unchecked. Using an un-narrowed `Any` is a compile error that says to narrow it. This is stricter than mypy, by design. Compiled, an `Any` is a tagged box (None, an int, a float, a bool or a heap object, with its type), a value of 16 bytes the collector traces; what a box can hold and what isinstance narrows it to are in COMPILER.md (Any).
- **Written or inferred** (3.5): every parameter and return; empty containers (`xs: list[int] = []`) and variables or fields that start as `None`. **Written:** dataclass fields and class-body annotations; module variables that are rebound.
- **Inferred:** locals from their first assignment, one type per variable; fields assigned in `__init__`; module constants; comprehension element types.
- **Unions** only where written. The first slice has `T | None`; written unions with narrowing by `isinstance` come later (as `std::variant` or a checked class test). Generics come later, as templates.
- **[Decided]** **Structural types, `Literal` and overloads are in the type system;** each type-checks as mypy does and gives CPython's results (COMPILER.md, "Structural types"):
  - `typing.Protocol`: a class conforms by its members, with no inheritance, checked at each use. A module function with a Protocol parameter is a template constrained by a C++20 concept (static dispatch, no allocation); a Protocol value that is stored (a local, a field, an element, a result) is a small wrapper object over the class's object (type erasure: an allocation, which the effects and escape analyses see). Generic Protocols, value structs as conformers, and `isinstance()` with a Protocol (`@runtime_checkable`) are not supported yet.
  - `typing.NamedTuple` (class syntax): a frozen dataclass that is also a tuple (constant indexing, unpacking, `len`, `==`, tuple order, hashing, its repr, `_replace`). Where a plain tuple is expected it is rejected, although mypy allows it: CPython keeps it a NamedTuple, which prints differently.
  - `typing.TypedDict` (class syntax, `total=`, `Required`, `NotRequired`): a struct with dict syntax, made from a dict literal where one is expected; a missing key that is not required is a KeyError fault; it prints and compares as CPython's dict, its keys in insertion order.
  - `typing.Literal[...]` of ints, strs, bools and Enum members: held as the underlying type, narrowed by `==`, `is` and `in` a tuple of constants (an Enum is the Literal of its members), exhaustive for `assert_never`. `match` is not in the subset yet.
  - `@typing.overload` on module functions: a call takes the first overload that fits and its result type; the implementation is compiled once with its own signature and calls convert to it. Overloaded methods and generic overloads are not supported yet.
- **[Decided]** `ParamSpec` stays out of the type system.

### 3.3 Numbers

- **[Decided]** `int` is `snakehead::Int`, 64 bits; an overflow is a fault. Where the compiler proves a range (a `range()` counter, an index bounded by an earlier test) it writes `std::int64_t` and no check.
- **[Open]** Automatic promotion to big integers on overflow: decided later. It would make every `int` field and `list[int]` element a traced maybe-pointer and unproven arithmetic an allocation; nothing depends on it now.
- **[Decided]** Fixed-width types (`i8`…`i64`, `u8`…`u64`, `f32`, `f64`) are **storage types**: fields, arrays and host data have the width, arithmetic is done in `int64` / `double`, and storing checks the range (integers) or rounds (`f32`). Wrap-around only through explicit functions (`wrap_u32(x)`) defined identically in the Python support package. **[Decided]** On the Python side `i32` ... `u64` derive from `int` and `f32`, `f64` from `float`: arithmetic gives a plain `int` or `float`, so mypy accepts ordinary arithmetic, and storing back is explicit, `i32(a + b)`, which checks the range (OverflowError, a fault when compiled).
- `float` is `double`, evaluated in source order with no FMA and no fast-math (`-ffp-contract=off`, `/fp:precise`). `math` functions use the platform's libm (step 0 found them bit-identical to CPython on Windows and in WebAssembly).
- Division and modulo by zero (int and float) are faults; `//` and `%` use Python's floor semantics.

### 3.4 Constructs

| Stage | Constructs |
|---|---|
| **First slice** | functions with defaults and keyword arguments; `int`, `float`, `bool`; `if`, `while`, `for` over `range` and lists; `break`, `continue`; classes with single inheritance and dataclasses (frozen ones with value fields become value structs; `field()` options and factories, `InitVar`, `ClassVar` constants, `KW_ONLY`, `eq`/`order`/`unsafe_hash`/`kw_only`/`slots` on the decorator, dataclass inheritance, hashing by fields, `replace()` and `astuple()`; `asdict()` only of fields of one type; `fields()` with reflection, 3.6); `list[T]`; `T \| None`; `print` and f-strings; user exceptions with `raise` / `try` / `except` / `else` / `finally`; `with`; generators |
| Next | `dict`, `set`, `str` methods; `enum`; `Protocol`, `NamedTuple`, `TypedDict`, `Literal`, `@overload` (3.2) |
| Later | written unions and narrowing; generics; closures and lambdas, including `nonlocal` (the variable lives in a cell shared by the function and its closures); `match` (capture, wildcard, value, class, sequence and mapping patterns, `\|`, `as` and guards, narrowing as mypy does, an if chain in C++, COMPILER.md); fixed-width storage types; `*args: T` (homogeneous: a `tuple[T, ...]`), with keyword-only and positional-only parameters and `f(*xs)` |
| Reflection (delivered in steps, 3.6) | `getattr`/`setattr`/`hasattr` with computed names (constant names are supported already: 6), `dataclasses.fields()` with `field(metadata=...)`, `typing.Annotated` extras, `vars()` iterated at once, and `snakehead.reflect` (fields, then properties, methods and construction by name). Until its step a construct is a compile-time rejection, as today |
| Out | `eval`, `exec`, metaclasses, multiple inheritance, `__del__` and `weakref` (5.2), monkey-patching, attributes added outside `__init__`, `**kwargs`, `global` in functions |

- Standard library allowlist: `math`, `random` (CPython's MT19937 and its algorithms, so seeded output matches), `dataclasses`, `enum`, `typing`, `abc`, `time.perf_counter`, `sys.argv`, `sys.exit`. **[Decided]** the supported modules and their tiers, no OS, file, network, asyncio or threading modules (an import of one is an error naming the engine API), and modules written in Snakehead where possible, shipped with the compiler (`stdlib/`) and compiled like user code (COMPILER.md, Standard modules).
- Built-in functions: besides the containers' and `print`, `len`, `sorted`, `min`, `max`, `sum`, `any`, `all`, `isinstance`, `next` and the conversions, `round`, `divmod`, `pow` (with a modulus), `hash`, `hex`, `bin`, `oct`, `format`, `issubclass` (of class names), the iterators of `iter`, `reversed`, `map` and `filter`, and `frozenset` (hashable). `hash()` gives CPython 3.14's 64-bit values (COMPILER.md, Built-in functions). **[Open]** `hash()` of a str: CPython's key is random per process, so a str's hash has no one CPython answer. Proposed (and implemented for now): the values CPython gives under `PYTHONHASHSEED=0` (SipHash-1-3 of the code points as CPython stores them, with a key of zeros), which are deterministic and equal one real CPython configuration. Alternatives: reject `hash()` of a str (and of tuples, frozensets and plain Enum members, which hash strs), or any stable hash of snakehead's own.
- **[Decided]** (option (a)) **`__str__`, `__repr__` and `__format__` are one family of virtual methods**, as CPython's `object` has them: the class that first defines `__repr__` (or a dataclass's generated one) with no `__str__` above gets a default `__str__` that calls `__repr__` (`object.__str__`), and the topmost class that defines any of them gets a default `__format__` that is `str(self)` for an empty spec (`object.__format__`); subclasses override either. `str(x)`, `print(x)` and `%s` always call `__str__`, f-string `{x}` and `format(x)` always call `__format__`, and `repr()`, `!r` and containers `__repr__`, each a virtual call: the object's own class decides, never the declared type. A union or a `T | None` is printed by the runtime, which calls the object's `__str__` too; there an `__str__` that may raise, or a `__format__` of the class's own (or a subclass's), is rejected (narrow the value first). A format spec on an object needs a `__format__` of its class's own or inherited, `def __format__(self, spec: str) -> str`.
- Module constants are folded from literals and constant expressions; user modules are never imported at build time.

### 3.5 Type inference

**[Decided]** (and its revision 2, recommendations R1–R2) Code may be written without hints; the compiler infers them and `snakehead annotate` writes them into the source (not `snakehead fmt`, which only formats).

- **The shape.** Inference is a pass before the checker. It fills the missing hints in the syntax tree; the checker then checks the filled program unchanged and stays the judge. `snakehead build` of unannotated code and of the code `snakehead annotate` wrote compile the same tree. Written hints are fixed: writing one hint settles what inference cannot.
- **The engine: implicit templates** (D1). An unannotated function is checked by the checker itself once per tuple of argument types, from the roots (`main`, functions whose parameters are all written), memoised on the tuple; its result type is what its returns give. Recursion starts from the returns that do not wait on a recursive call; locals, fields and parameters with a `None` default bound to `[]`, `{}`, `set()` or `None` take their type from their first use (mypy's partial types). An override family shares one signature (an override of a written or host method takes its signature; `__eq__` takes an `object`).
- **Joins**: only `T | None` and a nominal base class. Numbers never join, nor container elements: int and float meeting in one variable or result are an error that says to write `0.0` (D5).
- **Generalisation** (D2), from a function's instances: the join; else a bare type parameter where the body never inspects the values (a parametricity analysis of the body); a union where the body narrows it; constraints `T: (a, b)` last, which the checker checks once per constraint (D4). Parameters share a type parameter only where the body links them.
- **Errors** name the slot and say what was seen and the hint that settles it. An unannotated function never called is a warning and is not compiled (D7). A module a host drives, whose callers are not in the program, needs written hints on its public functions, and so does a hint naming a class the module does not import (R1).
- **`snakehead annotate FILE...`** runs inference over each program and writes the hints into its modules: only the lines that get a hint change (a def's header, an assignment), printed as `snakehead fmt` prints them, plus the `collections.abc` imports the hints need; every other line is left byte for byte. `--check` lists the files that lack hints (exit 1), `--diff` prints the change.
- **The record** (D6): `snakehead annotate` keeps the hints it wrote, by slot, in `snakehead.hints` beside the project file (beside the program without one), committed with the source; `snakehead annotate`, `check` and `build` read it, and a hint in it and unchanged in the source is inferred again, one the user wrote or edited is fixed (and leaves the record). The build cache keys a module without hints on what inference wrote for it (its C++ and its interface summary), and the record is one of the build's inputs.
- Not yet: generic classes (a class made with different field types is an error asking for hints; step 4), the build cache keyed on inferred signatures, and hints on functions of modules shared between programs.

### 3.6 Reflection

**[Decided]** (revision 2 and the decisions N1–N10) Compiled programs get the runtime type information C# (`System.Reflection`, attributes) and Go (`reflect`, struct tags) give: fields, tags, Enum names, properties, methods and construction by name. Rule 3.1 holds for all of it: the same source runs on CPython, and compiled it gives the same answer or stops with a documented fault. The design, its examples and its size estimates are; COMPILER.md (Reflection) records what is implemented. **Steps 1a and 1b are implemented:** the descriptors below, and fields by name (computed `getattr`/`hasattr`/`setattr` on fields, `snakehead.reflect`'s `fields`/`get`/`get_optional`/`set`/`tag`/`tags`, `dataclasses.fields()` with metadata, `Annotated` constants, `vars()` iterated at once). Properties, methods, construction and build options are still rejected until their step.

**The parity rules.** Every reflective feature follows these.

- **P1. Python's spelling where Python has a good one.** `getattr`, `setattr`, `hasattr` with computed names, `dataclasses.fields()`, `typing.Annotated`, `vars()`, `type(x)`. Where Python's answer is untyped (`Any` everywhere under mypy) or missing, a function in **`snakehead.reflect`** (plain Python in the support package, private like the rest: no PyPI).
- **P2. A value answer is CPython's answer, or a fault.** `hasattr` returns `False`, and `getattr(o, n, d)` returns `d`, only when the compiler can prove CPython would. Where the table cannot prove it (a class CPython gives extra attributes, a property whose getter CPython would run, a field that may not be set yet), the answer is a fault. Enumeration is never partial: a list of fields is complete, or the call faults.
- **P3. `snakehead.reflect` checks under CPython what compiled code checks,** and raises the exception the compiled form reports as a fault. Where it cannot (raw `getattr` is not `snakehead.reflect`'s), the difference is documented, and it is always "compiled faults where CPython succeeds", the direction 3.1 allows.
- **P4. Build options change bytes, never answers.** The configuration is the same in every build kind (N2). Stripping removes code, never names or field entries (N3). A stripped piece of code faults by name.
- **P5. The checker sees one program at every level.** Which functions are roots, what they may raise and what is realtime are computed as if every table were complete. Levels change only what is emitted.
- **P6. Faults report the Python line of the reflective call,** not a line in the runtime.

**Descriptors for every script-visible type**. Every type a script can see has a `snakehead::Descriptor`: generated classes, host and engine classes, value structs, Enums and the runtime's types. A heap object's header points to its collector type, `snakehead::gc::Type` (`gc/`: size, trace, finalize, rescan, id), whose **extension pointer**, which the binding fills in, points to the descriptor. The descriptor is a plain struct and does not derive from `snakehead::gc::Type`; the collector never reads it (5). An engine type is visible to script code exactly when its extension pointer is set. One that is not keeps a null pointer, and debug builds stop where script code would read its type. Reflection adds to the descriptor:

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
| **N6** | String pools are per module, and types are referred to by descriptor pointers. Identical-code folding is used only where the fault-line expect tests pass. |
| **N7** | The C7 description (9.4) is the CPython-side source of truth for engine classes, emitted as a data module next to the CPython binding and read by `snakehead.reflect`. CI checks it against `dir()`. |
| **N8** | Every CPython version in use is the oracle (3.12 and 3.14 today). A construct whose answer differs between them is rejected or faults. |
| **N9** | **`id()` is allowed on any value** (not the recommendation). Two consequences: **(1)** a value struct has no identity of its own. Its `id()` is that of the copy at hand, so two reads may give different ids where CPython gives one. This is a documented difference. **(2)** Inside Reef, `id()` still must not reveal heap addresses to untrusted mod code. Mods get an opaque per-object number with the same uniqueness rules. This keeps "any value" without leaking addresses. |
| **N10** | Each value struct gets a constant generated descriptor with its table. Values still carry no header. |

**Steps** (section 10). Each is tested as the corpus is, with CPython on the same source as the oracle:

| step | contents |
|---|---|
| 0 | this specification |
| 1a | descriptors for every script-visible type: `kind`, flags and the `Object` part's offset; constant descriptors for value structs and Enums; the debug check; stubgen's descriptors for host classes |
| 1b | field tables; computed `getattr`/`hasattr`/`setattr` on fields; `reflect.fields`/`get`/`get_optional`/`set`/`tag`/`tags`; `dataclasses.fields()` with metadata; `Annotated` constants; `vars()` iterated |
| 1c | the CPython side for engine classes (N7) |
| 2 | properties by name, typed containers, type values, `get_type_hints` where version-stable, `id()` |
| 3 | methods by name (N1) |
| 4 | construction and `find_type` |
| 5 | build options (N2, N3, N4, N6), after measuring |
| 6 | the engine binding (0.3) |
| 7 | Reef (9.1) |

## 4. Errors

### 4.1 Faults

- **[Decided]** Faults **cannot be caught** by compiled code. They are, by where they come from: lookup failures (indexing, `pop` from an empty list, `index`/`remove` of a missing value, a missing dict key), integer overflow, division and modulo by zero, `math` domain errors, a failed `assert`, recursion beyond the depth limit, heap exhaustion, and a `raise` of a built-in exception that is a fault.
- **[Decided]** **`raise` of a built-in exception that is a fault** is allowed in any module, user code included: `raise ValueError("bad")`, and likewise `IndexError`, `KeyError`, `ZeroDivisionError`, `OverflowError`, `RuntimeError`, `TypeError`, `NotImplementedError`. It stops the program with CPython's exception type and message (a `KeyError` shows its argument's repr; without a message, the type alone), reported at the line of the `raise`, and it cannot be caught in compiled code: a `try` that could catch it under CPython keeps the rule below for faults. The argument is one `str`, or none. Creating such an exception other than in a `raise` (`e = ValueError("bad")`) and the other built-in exceptions (`raise LookupError(...)`) stay rejected: define an exception class of your own.
- The compiler **rejects** `except IndexError`, `KeyError`, `ZeroDivisionError`, `OverflowError`, `AssertionError`, `RecursionError`, `MemoryError`, `ValueError`, `AttributeError`, `RuntimeError`, `TypeError`, `NotImplementedError`, and `except Exception` / `BaseException` / bare `except` around code that can fault (a `raise ValueError(...)` in the `try` body, or in a function it calls, can fault); it suggests the checking form (`d.get(k, default)`, `if k in d`, `if 0 <= i < len(xs)`).
- **[Decided]** **A fault runs the cleanups on its way out:** every `finally` and `__exit__` between the fault and its recovery point runs, innermost first, as CPython runs them for an uncaught exception. `__exit__` cannot suppress a fault; `return`, `break` and `continue` inside `finally` are rejected (they would swallow it).
- In the engine development the engine shows the fault and pauses, as for an uncaught Python exception today, so hot reload can fix the code.

### 4.2 User exceptions

- **[Decided]** No C++ exceptions anywhere. A function that can raise sets the pending exception in the runtime context and returns its error value; the caller checks `snakehead::raised()` after the call. Calls to functions that cannot raise get no check.
- **[Decided]** `try` / `except` / `else` / `finally` is the guard `snakehead::try_(body, snakehead::except<T>(handler), snakehead::otherwise(body), snakehead::finally(cleanup))`; `with` is `snakehead::with_(manager, body)`. There is **no `goto` and no `setjmp` in generated code**: the body is a lambda that returns early after a call that raised, and the guard dispatches.
- `break`, `continue` or `return` out of the enclosing function from inside a `try` set a flow variable acted on after the guard. User operators and `__eq__` / `__hash__` called from runtime templates may not raise user exceptions in v1; `__next__` uses an end protocol (a `bool` result), not `StopIteration`. "May raise" is part of a method's contract (an override may not add it).
- **[Decided]** Two-phase construction: every class with an `__init__`, a dataclass's generated one included, is allocated whole, with its own class's type (5.2 A1) and C++ dynamic type, and its `__init__` then runs as the member `init_` on the finished object. An `__init__` that raises returns its error as any call does; the object it leaves is garbage. A method a subclass overrides, called while a base's `__init__` runs (on `self`, through a function `self` is passed to, a closure, an implicit dunder call or `__post_init__`), runs the override, as in CPython; a field the subclass's `__init__` assigns later, read there (or through `self` stored by a base's `__init__` that raised) before it is set, is CPython's AttributeError as a fault. Value structs (frozen dataclasses of value fields, built with braces) have no `__init__` to run.
- **[Decided]** `super().__init__(...)` once at the top level of a subclass's `__init__`, or on some paths only, or not at all (item 6): then the base's fields are default-initialised, and reading one the base's `__init__` would have set, before it is set, is CPython's AttributeError as a fault. `hasattr()` of such a field says whether it is set, `getattr()` with a default gives the default where it is not, and a class pattern on it is no match (matching goes on with the next case). the decision on the open points match CPython too: such a class may be bound to a Protocol, whose read of a field not set is the same AttributeError; two reads of fields that may not be set in one expression are evaluated left to right, so the AttributeError names the field CPython names (other faults keep the general order rule); and `vars()` of such an object lists the fields set on it, from their set bits, where it used to fault. Compiled code does not record the order in which fields set after the object was made were set, so `vars()` may list those in another order than CPython (COMPILER.md, Reflection).

```cpp
snakehead::try_(
    [&] {
        pay(cost);                       // may raise NotEnoughMana
        if (snakehead::raised())
            return;                      // leave the body; the clauses decide
        casts += 1;
        result = true;
    },
    snakehead::except<NotEnoughMana>([&](NotEnoughMana* e) {
        snakehead::print("  short by", e->need - e->have);
    }),
    snakehead::finally([&] {
        snakehead::print("  mana left", mana);
    }));
```

```mermaid
flowchart TD
    start(["snakehead::try_"]) --> fin{"has finally?"}
    fin -- yes --> region["push a cleanup region<br/>(setjmp inside the guard)"]
    fin -- no --> body
    region --> body["run body()"]
    body --> fault{{"fault?"}}
    fault -- yes --> cleanup1["run finally"] --> refault(["go on outward (refault)"])
    fault -- no --> raisedq{"exception pending?"}
    raisedq -- yes --> match{"an except&lt;T&gt; matches?"}
    match -- yes --> handler["take it, run the handler"]
    match -- no --> keep["leave it pending"]
    raisedq -- no --> otherwise["run else"]
    handler --> cleanup2
    keep --> cleanup2
    otherwise --> cleanup2["run finally (if any)"]
    cleanup2 --> done(["return to the caller,<br/>which checks snakehead::raised()"])
```

### 4.3 How faults are checked and recovered

- **The checks are in operators.** `snakehead::Int`'s arithmetic and `snakehead::list`'s `operator[]` compare and branch to a cold, never-returning fault function; nothing else is on the hot path, and step 0 measured no cost. The compiler leaves out the checks it proves (and writes `std::int64_t`, `xs.unchecked(i)`); the C++ compiler removes or hoists more.
- **Recovery points** are records on a stack in the runtime context. A fault jumps (`longjmp`) to the innermost record:
  - a **host entry** (the engine calling script code, `snakehead::guarded_call` / `snakehead::guarded_loop`, one per batch of nodes) returns "faulted" to the host;
  - a **cleanup region** (a `try` with `finally` or a `with` whose body can fault) runs its cleanup and goes on outward.
- **Never across engine or CPython frames** (checked at run time, 5.2 I3): a host call that can re-enter script code is a host entry of its own, so a fault inside the re-entered call comes back there; the host returns normally, and the outer script call re-faults to its own entry.
- `longjmp` is defined here because compiled locals are pointers and numbers (no non-trivial destructors are skipped), the runtime never calls user code while a structure is inconsistent, and recovery resets the pending exception, the script depth and the running coroutine.
- Functions on recursive cycles of the call graph count depth; past the limit is a fault.
- A fault does not unwind the function it occurs in, so a function that can only fault can still be classified realtime.

```mermaid
sequenceDiagram
    participant E as engine frame loop
    participant U as compiled update()
    participant H as host function (C++ or Python)
    participant B as compiled on_bounce()
    E->>E: push host entry (one per batch)
    E->>U: update(dt)
    U->>H: emit(node)
    H->>H: push host entry of its own
    H->>B: on_bounce()
    B--xH: fault: longjmp to the innermost record
    H->>H: report the fault once
    H-->>U: return "faulted" (no frame jumped over)
    U--xE: refault: longjmp to the batch's record
    E->>E: re-arm, go on with the next node
```

### 4.4 Where a fault is reported

- The fault function records its return address; the checks are force-inlined, so it lies inside the generated function. No location is passed at a check.
- **Windows:** DbgHelp turns it into the generated C++ line, walking inline frames past the runtime's own headers.
- **Linux:** `dladdr` and `llvm-symbolizer` do the same (GNU addr2line 2.42 does not follow clang's DWARF 5 inline chains, so it is only the fallback).
- **WebAssembly:** no return address exists, so the runtime takes the generated function and its wasm offset from the JavaScript stack at the fault; `emsymbolizer` gives the exact line (verified in step 0). **Done**: `snakehead run --cc wasm` rewrites each such line of the report into the Python and C++ lines as the program's stderr passes, and `snakehead symbolize PROG.js [REPORT]` does the same for a report printed where `snakehead run` did not run the program (node directly, a browser, a host embedding it). A shipped web build (the engine's 0.3) reports offsets; turning them into lines inside the browser, without the DWARF, is for the web export (an offset-to-line table written at build time is the likely form).
- **Python line:** the compiler writes a source map (section 7.5) that the runtime reads to turn the C++ line into the Python file, line and source.

## 5. Memory

- **[Decided]** An **incremental, non-moving, tri-colour mark-and-sweep collector** that works **only at idle points**, under a time budget paced by allocation.
- **[Decided]** **The collector is the engine's**: it lives in the engine as its own component, `gc/` (plain C++20 on the standard library only, so a standalone snakehead build takes that directory alone), and snakehead's runtime uses it. The engine's objects and the script's share **one heap**: the core's typed references and `snakehead::member<T>` are to become one type (`snakehead::gc::Ref<T>`, which `member<T>` already is). What moved: the allocator, the incremental mark-and-sweep, the write barrier, roots and root tracers, the idle-point stepping, the object header and the collector's part of the descriptor (`snakehead::gc::Type`: size, trace, finalize, rescan, id). What stayed in snakehead: `make<T>`, `Handle<T>`, the containers' heap storage, faults (a status the collector returns becomes a fault or the program's end) and the descriptor's names and ancestors (`snakehead::Descriptor`).
- **[Decided]** (the correction) **`snakehead::gc::Type` has an extension pointer that a binding fills in**, and `snakehead::Descriptor` sits behind it instead of deriving from `snakehead::gc::Type` (no downcasting): a heap class has a `gc_type` (the collector's) and a `descriptor` (snakehead's), linked both ways. A type is visible to script code exactly when its extension pointer is set; an engine type's is null until the snakehead binding exposes it. Debug builds check that the pointer is not null where script code reads an object's type.
- **Idle point:** the script depth is 0 at the engine's top-level loop. No collector work happens while any compiled frame is live, so **the C++ stack is never scanned**: compiled locals stay plain pointers, and WebAssembly works.
- **Invariants:** a Dijkstra insertion write barrier (`snakehead::member<T>` fields, container stores, host stores through the C API); objects allocated grey while marking (traced before the mark ends), and a cell taken from a page the lazy sweep has not reached yet marked, so that sweep keeps it; marking ends only at depth 0; live coroutine frames are re-greyed at the end; globals and host roots rescanned.
- **Host references** go through handles or root tracers (5.2); every heap type has a descriptor (size, generated trace function, field offsets).
- **Allocator:** size classes in pages with per-page mark bits, lazy sweeping. Heap exhaustion is a fault. A single call is never collected in the middle; long work is a coroutine, whose `yield`s return to depth 0. Memory is the live heap plus headroom (estimate 1.5–2x).
- Code classified realtime does not allocate, so it triggers no collector work. Nodes are script-heap objects kept alive by the engine's root tracer (below).
- **[Decided]** An object that does not escape the function creating it lives in that function's frame (`snakehead::stack<T>`), not on the heap. It is not an allocation, so realtime code may create it; the escape rules are part of the language, and a rejection names the escaping use. Section 5.1.
- **[Decided]** Nodes are script-heap objects (`host::Node : snakehead::Object`); the engine keeps them alive through a root tracer (`snakehead::add_root_tracer`), not by host IDs. (shared with the script: above.)

### 5.1 Objects in their function's frame (escape analysis)

**[Decided]** A heap object that never outlives the function creating it lives in that function's C++ frame, not on the script heap. Design and measurements:; implemented.

- **The generated C++** changes only at the allocation: `Hit* h = h_obj.make(...)`, where `snakehead::stack<Hit> h_obj;` is aligned storage declared in the function. `make` sets the object's type as `snakehead::make` does. `snakehead::stack<T>` has a trivial destructor and `static_assert`s that `T` is trivially destructible, so a fault's `longjmp` skips nothing (4.3).
- **Why it is safe:** the collector runs only at depth 0 and never scans the C++ stack, and a frame object is never reachable from the heap, a global, a host root or a generator frame. A frame object may point to heap objects; nothing is collected while its frame is live.
- **Parameter summaries:** for each parameter of a heap class type (`self`, `T | None` and unions containing one included), the analysis decides *escapes* or *borrowed*, as a fixed point over the call graph starting from borrowed. A virtual method's parameter escapes if it escapes in any override; a host function's parameters always escape (5.2, B1). Aliases (`y = p`, `y = p if c else q`, `y = p or q`) are tracked without regard to statement order.
- **Escaping uses:** `return`, `yield`, `raise`; a store into a field, a container or a literal; an argument to an escaping parameter, or the receiver of a method whose `self` escapes; an argument to a host function or a function value; capture by a closure; an argument to a generator function; `with ... as v` where `__enter__` returns it. Everything else borrows: field reads and writes on the value, methods with a borrowed `self`, `is`, `isinstance`, `==`, `print`, `str`, `repr`, f-strings, and runtime builtins that keep nothing.
- **A `Ctor` call goes in the frame when all of these hold** (otherwise on the heap, recording the first rule that failed):
  1. The class can live in a frame: not a value struct, not a host class or a subclass of one, not a `BaseException` subclass, and no field of a type with a destructor, a tuple, a union or an iterator.
  2. The call is not in a generator body.
  3. The object is bound in a known way: as the right side of `x = C(...)`, as a temporary passed to a borrowed parameter or receiver, or as a `with` manager without `as` whose `__enter__` and `__exit__` borrow `self`. Its `__init__` borrows `self`.
  4. No use of the binder or its aliases escapes, and none is captured.
  5. **The loop rule:** a call outside loops may have any number of aliases, and its storage is never reused. A call inside a loop may have no alias, and each run builds the new object over the old one.
  6. **The budget:** at most 512 bytes per object, 2 KiB of frame objects per function, 256 bytes in a function on a recursive cycle (estimated as 8 bytes per field, value structs summed, plus an 8-byte header).
- **[Decided]** **Realtime uses the result:** a frame object is not an allocation, so realtime code may create one. The rules above are therefore part of the language, and a realtime rejection names the escaping use, for example `allocates a Hit object (it escapes: returned at line 12)`.
- `snakehead check --escapes FILE` prints every allocation site with its placement and reason, in the style of `--effects`.
- **[Proposed]** The budget and the v1 scope (user classes only; not lists, strings, dicts or generator frames), as implemented. Revisit with real game code.
- **Later, each measured first:** frame objects pointing to frame objects; `with ... as` through an `__enter__` that returns `self`; generator frames used only by a `for` loop.

### 5.2 The host boundary: finalizers and host calls

**[Decided]** The rules for finalizers and for calling host C++, from proposal v2 (reviewed with Fable). Four invariants come first; each rule is a means of keeping them. Implemented in –, except where noted.

**Invariants**

- **I1.** A fault's `longjmp` skips nothing with a destructor: no local with a non-trivial destructor is live across a call that can fault, in generated code and in runtime headers alike. (`recursion_guard` still has a destructor.)
- **I2.** The collector runs only when the host calls `snakehead::collect_step()` (or `collect()`) at script depth 0. At that point the host holds script objects only through handles or root tracers; raw pointers on the host's stack are invisible to the collector.
- **I3.** A `longjmp` never crosses a host frame. Each recovery record keeps the number of live host calls (`snakehead::host_call`); `unwind()` aborts with "fatal: a fault crossed a host function" when they differ. The check is on in release builds too.
- **I4.** The script runtime runs on one thread: script code, the runtime, and creating and releasing handles. A handle released on another thread goes through a queue.

**Memory and finalizers**

- **A1.** An object has its type before its constructor runs; cells are handed out zeroed, and a finalizer works on a zeroed body. `make` writes the type into the zeroed cell and records the object (finalizer registry, rescans, born grey during a mark) before placement-new; `Object`'s constructor takes the same type from the runtime context, so neither a value-initialization's zeroing nor the derived constructor clears it. A constructor that faults part-way leaves a typed object whose unset fields are zero, which the collector traces, finalizes and frees like any other (`tests/hosts/churn`, `HalfBuilt`). (The sweep no longer reads a dead object's type, since finalizers run from the registry.)
- **A2.** The runtime's own types are trivially destructible: function values are `snakehead::fn` (a collected closure), list, dict and set buffers are heap cells (`detail::HeapVec`), and `str` is one immutable cell with a trailing NUL.
- **A3.** The collector never calls destructors. A descriptor's `finalize` (host classes only) is registered at `make`. After marking, at depth 0, the registry is scanned once and the unreached objects' finalizers run. Sweeping reads only the bitmaps.
- **A4.** A finalizer only frees C++ resources. A fault, an allocation, a handle creation, a host entry or user code inside one stops the program in debug builds (`SNAKEHEAD_DEBUG`); releasing a handle is allowed. Its effect is not observable from script code, so CPython comparison tests stay valid.
- **A5.** A script subclass of a host class inherits its `finalize` and trace function.
- **A6.** `__del__` and `weakref` are rejected, in subclasses of host classes too. Resources are released by `__exit__`.
- **A7.** No new RAII helper. Generated code uses `with_` and `try_`, whose cleanups run on a fault too; host code never has a frame jumped over (I3), so ordinary C++ RAII is fine there.
- **A8.** A generator suspended inside `try`/`finally` or `with` and dropped unfinished is collected without running its `finally`: a documented difference from CPython. A `for` loop left early still calls `close()`, as CPython does when the loop drops the generator (7.4).

**Calling host C++**

- **B1.** Arguments passed to a host function escape by default (5.1); a script subclass of a host class never lives in a frame. A `@borrows` annotation comes when lists or strings can live in frames (**not implemented**).
- **B2.** A host refers to script objects through `snakehead::Handle<T>` in off-heap memory, or through a root tracer for many at once. Never through a handle inside a heap object: that makes an uncollectable cycle. Inside heap objects, `member<T>`.
- **B3.** **[Superseded]**: with one heap shared by the engine and the script, there are no "host references into the script heap"; the engine's own reference type is the collector's (`snakehead::gc::Ref<T>`, which `snakehead::member<T>` is), so the boundary below goes. Until the core uses the collector directly (step 3) the rule stands as implemented. A host class's references into the script heap are declared fields of reference types (`snakehead::member<T>` for one, `snakehead::member_vec<T>` for many; the core's `HostRef`, `HostRefVec` and intrusive tree links map onto them), as Unreal does with `UPROPERTY` / `TObjectPtr`; stubgen generates its trace function from those declarations, and an assignment through the reference type calls the write barrier (decision D2, 9.7). A host class with any other script-heap field (a container, a `str`, a `fn`, a `Handle`, a raw pointer to a heap class) is left out by stubgen. (then widened by D2 the same day.) **Implemented:** the class declares `trace_fields` and stubgen defines it in a generated C++ file the build compiles (COMPILER.md, the host API); `tests/hosts/tree` re-links host nodes under the collector's test mode.
- **B4.** Host code never faults by `longjmp`. A host function reports a fault with `snakehead_host_fault(kind, text, size)` from `snakehead/host.h` and returns; the caller faults after the call, at its line. A fault that escapes anyway is caught by I3.
- **B5.** A script override of a host class's virtual method may not raise a user exception (checked; "may raise" is part of a method's contract, 4.2). A host entry still reports one that escapes as its fault (`FaultKind::Uncaught`), and `unwind()` clears the pending exception.
- **B6.** Host functions callable from script are `noexcept`; stubgen leaves out the others.
- **B7.** A host function that allocates script values is declared `@allocates`, besides what its return type implies. `host_call` compares the allocation count around an undeclared call and stops on a difference. A host function returning `str` is not realtime. A host writes into script objects only through `member<T>` or container operations.
- **B8.** A string view passed to a host lives for the call and is not kept; one a host returns lives until the stub copies it. `str` keeps its trailing NUL for C APIs. (Implemented: `snakehead::str` from and to `std::string_view`, no `std::string` in between.)
- **B9.** Once containers cross the boundary, the compiler treats every container as possibly changed by each host call. (Lists, dicts and sets cross now; the compiler already assumed it: a loop's `len()` stays inline only when its body calls nothing, and `for x in xs` rereads the length each step.)
- **B10.** Every host module has a CPython twin for comparison tests.
- **B11.** Nodes are script-heap objects kept alive through a root tracer (section 5, above).
- **B12.** (Later) A generated module is not unloaded while one of its objects is alive; `finalize` lives in the host binary.

**Dicts and sets at the boundary** (items 13 and 14 of the decisions, implemented against the mock host `tests/hosts/tables`)

- **B13.** `dict[K, V]` and `set[T]` cross as themselves, both ways, as arguments and results: the C++ type is `snakehead::dict<K, V>` / `snakehead::set<T>`, a handle to the script's own table, which is an object of the collector's heap (with, of the one heap script and engine objects share). Nothing is copied, so a change either side makes is the other's, during the call and after it. K, V and T are spelled as generated code spells them (`snakehead::Int`, `double`, `snakehead::str`, `std::int32_t`, `std::pair<snakehead::Int, snakehead::Int>`, a host class pointer as a value...), since nothing converts inside a container; an alias (`using Counts = snakehead::dict<snakehead::str, snakehead::Int>;`) is read through. A host function that makes a dict or set, or adds a key or an element to one, is `@allocates` (B7); replacing a value, removing and reading allocate nothing.
- **B14.** A key or element that crosses is one the language hashes: an int, a float, a str, a bool, a fixed-width number, or a tuple of them. A host class has no `__hash__`, so its objects are values only; a `frozenset`, a `std::map`, `std::unordered_map`, `std::set` or `std::vector` does not cross (the stub's closing comment says why, with the type to take instead).
- **B15.** Host code uses a dict or set only through operations that cannot fault: `size()`, `find(key)` (a pointer to the value or null; a nan is never found), `get(key, otherwise)`, `pop(key, otherwise)`, `set`, `add`, `discard`, `clear`, and iteration. `d[key]`, `pop(key)`, `erase`, `remove`, a nan key in `contains`/`get`/`set`/`add`, and a change to a dict while host code iterates it fault by `longjmp`, which host code must never do (B4); a host that needs one of those faults reports it (`snakehead_host_fault("KeyError", ...)`), and one that escapes stops the program (I3). (So does heap exhaustion while host code grows a table, as when it grows a list.) Host code walks a set in no defined order: a host whose result depends on the order sorts, as script code does (3.1).
- **B16.** B9 covers them: a dict or set may change in any host call. A script loop over a dict the host grows faults at its next step with CPython's `RuntimeError` ("dictionary changed size during iteration"), as CPython raises. A host keeps a dict or set past the call through a `Handle` or a root tracer (B2).

```python
counts = tally(["fir", "oak", "fir"])   # snakehead::dict<snakehead::str, snakehead::Int> tables::tally(...) @allocates
counts["ash"] = 4                        # the host's dict, changed by the script
bump(counts, "oak", 10)                  # the script's dict, changed in place by the host
for k in counts:
    bump(counts, k + k, 1)               # RuntimeError fault at the loop's next step, as in CPython
```

**Host classes' methods** (same decision)

- **B17.** A non-virtual method of a host class is called as a host function is: through `snakehead::host_call`, with a function that calls the method on its receiver, so the receiver and the arguments are evaluated first and the call is counted (I3); a fault the host reports with `snakehead_host_fault` is raised at the line of the call (B4); the allocation count is compared around the call unless the stub marks the method `@allocates` (B7; stubgen: `function(allocates=True)` under the method's qualified name, `ns::Class::method`); a `str` passes as a `std::string_view` valid for the call and a returned `std::string_view` is copied into a new `str` (B8). The method is `noexcept` (B6). Realtime code may call it unless it is `@allocates` or returns a `str`.
- **B18.** A virtual method may land in a script class's override, which may fault and allocate, so the call (`snakehead::host_method_virtual`) is neither counted nor checked for allocations; a fault the host's own implementation reports is still raised at the call. Its parameters and result are spelled as a script override's C++ is (`snakehead::Int`, `double`, `snakehead::str`...), since they pass unconverted; stubgen leaves out a virtual method spelled otherwise. A virtual host method that allocates must be declared `@allocates` (not checked at run time); realtime follows the overrides as it does for script methods.
- **B19.** A host method cannot re-enter script code: one marked `@reenters` is left out by stubgen and rejected in a hand-written stub (a re-entering call is a host function). Static methods are left out (they are functions), as are methods that are not `noexcept` (B6) and a method taken as a value.

```cpp
struct Shelf : snakehead::Object {
    void put(std::int64_t n) noexcept;          // host_call; ValueError reported when full
    std::string_view label() const noexcept;    // copied into a new str
    snakehead::dict<snakehead::str, snakehead::Int> contents() noexcept;   // @allocates in the .snkstub
    virtual snakehead::Int audit();                 // host_method_virtual: a script override may run
};
```

**Bugs found with the rules**, all fixed (A1, an object without a type while its constructor ran, too): a `std::string` live across a fault; `guarded_call` leaving a pending user exception; the first fault lost when a cleanup faults (now the later fault is reported, with the first as its context).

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

## 6. Runtime

- **[Decided]** C++20 headers for templates (`snakehead::list<T>`, `snakehead::dict<K, V>`, `snakehead::member<T>`) and operations that must inline (`snakehead::Int`, indexing, the barrier, fault checks), plus a static library `libsnakehead` for strings, formatting (Python's float `repr` and format specs), MT19937, fault reporting. Built once per target and cached.
- **[Decided]** The collector is the engine's (`gc/`, section 5): its headers are included by the runtime's (as the module `snakehead`, in its global module fragment, so they are not attached to the module), and its one source, `gc.cpp`, is built beside the runtime's. The driver finds it beside snakehead in the checkout (the directory holding `gc` is an include directory of every build).
- **[Decided]** The runtime is used as the C++ module `snakehead` (`runtime/modules/snakehead.cppm` includes the headers with `SNAKEHEAD_EXPORT` set to `export`; `snakehead_impl.cpp` is the implementation unit). The headers stay the one source: the header form (7.3) includes them directly and compiles `runtime/src` as ordinary sources.
- All runtime state is one context owned by one module, so several compiled modules share one heap, one pending exception and one recovery stack.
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
    check --> hir["HIR: resolved calls, explicit conversions,<br/>allocation / raise / fault / barrier sites"]
    hir --> effects["effects report<br/>(allocates, may raise, may fault, host calls)"]
    hir --> desugar["desugar: error lowering, generators,<br/>temporaries for evaluation order"]
    desugar --> emit["emit: one .cppm per module (or .hpp and .cpp),<br/>&lt;program&gt;_main.cpp, source map"]
    emit --> build["build: C++ compiler, link-time optimisation"]
    hir -. interface summaries per module .-> declare
```

- **[Decided]** A real HIR: resolved calls, explicit conversions, explicit allocation, raise, fault and barrier sites, stable node ids. Generator bodies get a control-flow-graph form. One output mode. SSA and an optimiser are not planned now.
- **Interface summaries** per module (signatures and effects) let modules compile separately and are part of the build cache key. Implemented as `<module>.spi`: signatures, effects (may raise, may fault, realtime), parameter escape summaries, class layouts (base, fields, value or heap, virtual methods and their overrides) and a digest of the module's C++ interface (its C++ without the bodies of namespace-scope functions that are not inline, constexpr or templates, each kept part at its line). The checking itself still runs over the whole program on any change, since reachability and the effects over overrides are whole-program; a build whose inputs did not change skips it.
- **Effects** are a report first; later an optional `@realtime` claim (a no-op in the Python support package) that fails the build when violated.

### 7.3 Emission

- **[Decided]** **One C++20 module per Python module, by default:** `app.py` becomes `app.cppm` (`export module app;`, `import snakehead;`, public names in `export namespace app`, standard headers in the global module fragment). `main` is in a separate ordinary translation unit (`app_main.cpp`: `import snakehead; import app;`), since it may not belong to a named module. Step 0: a one-file edit rebuilds 35–50% faster than a header form, at the same run time.
- **[Decided]** **The header form, an option:** `snakehead build --no-modules` (also `cpp` and `run`), or `build(modules=False)` in snakehead.build, makes each Python module an ordinary header and source instead. `app.hpp` (`#pragma once`) includes the standard headers, the runtime's `snakehead/snakehead.hpp`, the host headers and the headers of the modules it imports, then holds the namespace with the classes, Enums, constants (`inline constexpr`), inline functions, templates and a declaration of every other function (with its default arguments); `app.cpp` includes it and holds what is defined once: the bodies of the other functions, the member functions defined after their classes and the heap classes' descriptors. The runtime is included as headers and built from `runtime/src` as ordinary translation units, so each runtime object is defined once, there. Every translation unit is compiled with `SNAKEHEAD_NO_MODULES` defined, so a hand-written main can include the generated header instead of importing. The order inside a header is the module's own (module_order); modules cannot import each other in a cycle, so headers include each other without one. A host given as a C++ module (`__cpp_module__`) needs the module form: the header form rejects it and asks for a header host (`__cpp_header__`). It works with Clang, MSVC, Emscripten and GCC (GCC builds only this form); the corpus gives the same results in both forms.
- **Values:** Python's `int` is `snakehead::Int` with ordinary operators (`mana -= cost`); frozen dataclasses with value fields are value structs with operators (`Vec operator+`); other objects are heap objects (`snakehead::make<T>`); lists are `snakehead::list<T>` handles.
- **[Decided] Comments:** class and function definitions carry their Python line and signature (`// L52: def try_cast(self, cost: int) -> bool:`). A statement carries a comment with its Python line and source, on the line above, only where the C++ does not read like the Python: a `raise`, a statement split into several (temporaries), a `yield` lowered to the state machine, a host call that can re-enter script code. The file starts with `// Snakehead source: app.py`.
- **Evaluation order:** C++ leaves the order of function arguments unspecified and Python goes left to right, so arguments with side effects become named temporaries in Python's order.
- Python names are kept; C++ keywords get a trailing underscore; reserved names are mapped (`__eq__` → `operator==`, `__getitem__` → `operator[]`, `__repr__` → `repr_()`, `__str__` → `str_()`, `__format__` → `format_()`). Translation-unit-local entities go in an unnamed namespace, never file-scope `static`.

### 7.4 Generators

- **[Decided]** A generator is a heap object; its locals become fields and `next(out)` returns `false` when it is finished. The body is cut at each `yield` into blocks; `next()` is `for (;;) switch (state)` over them (one `yield` in one loop keeps the loop's shape).
- Every generator derives from the runtime's `snakehead::Generator<Y, S, R>` (`Iterator[Y]` is `snakehead::Iterator<Y>`, its base) and is `final`, so a loop over a generator call calls its `next()` directly, and a generator held as a value (`Iterator[Y]`, `Generator[Y, S, R]`) is resumed through the base. `next(g)` and `next(g, default)`, `g.send(v)` (the value of the `x = yield v` it resumes, in the field `sent`), `g.throw(e)` and `g.close()` are CPython's; each yield checks for a pending exception when it resumes, which is how `throw()` and `close()` reach it. A generator is marked finished while it runs, so a fault leaves it finished.
- A generator's `return v` is kept in the field `returned`: `yield from g` runs `g` inside the generator, hands on its values and what the outer one is sent and thrown, closes it when the outer one is closed, and gives its return value. A generator method is the generator function `Class_method` (self first), which the method makes, so an override dispatches as any method does. A generator on a cycle of calls counts its depth in `next()`. Generators may make each other (the one defined first has its member functions defined after the others), be generic (a class template; a generator method of a generic class too), and be nested in a function (a module generator taking what it captures, made by a closure of the nested name).
- A `yield`, `yield from` or `await` inside a larger expression is evaluated into a local by a statement before it, in Python's order: what Python evaluates before the suspension (a field, a call) is evaluated into a local first, since it may change while the generator is suspended. One evaluated only sometimes (a later operand of `and`, `or` or a comparison chain, a branch of a conditional expression) is rejected.
- `async def` (9.4 C6) is a generator that yields what it waits on (`snakehead::Coroutine<T>`, a `Generator<Awaitable*, None, T>`): `await coro()` is `yield from`, so it runs inside the same task; `await w` of a host awaitable suspends until `w` is ready and then raises its error or reads its result.
- A `try`, a `with`, or a `for` loop over a generator that closes, with a `yield` inside, is a *region*: its body is a machine of its own (a member function with its own state) that the enclosing machine resumes, under `snakehead::cleanup_on_fault` where a fault must run a cleanup (the finally, `__exit__`, the inner generator's `close()`). Regions nest. `except`, `else` and `finally` clauses are code of the enclosing machine, so they may yield; `return`, `break` and `continue` out of a region set a flag acted on after it.
- `close()` is CPython's: a `for` loop that leaves a generator early calls it, and it raises `GeneratorExit` where the generator is suspended, which runs its finally clauses and `__exit__` calls (`except GeneratorExit` and `except BaseException` catch it). What CPython reports as ignored when it closes a dropped generator (an exception the cleanups leave, or a yield instead of finishing) snakehead reports the same way and drops. A fault runs every cleanup on its way out and leaves the generator finished; a `finally` it runs goes on past its yields, since a fault cannot be held at a yield (CPython would hand the value to the loop first), and stops at a `yield from` or an `await`, whose result what follows would need.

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
    body --> unwound: fault or exception, runs finally
```

### 7.5 Source map

- **[Decided]** The compiler writes `<program>.snkmap` from its HIR node ids: plain text, `snakehead-sourcemap 1`, then per generated file (in the header form, a module's `.hpp` and its `.cpp`) `file <C++ file> <Python file>` and records `<C++ line> <Python line> <Python source>` (a C++ line maps to the greatest record not after it). The runtime reads it beside the program when it reports a fault:

```
Traceback (most recent call last):
  File "app.py", line 85
    print("slot", slots[mage.casts])
  (generated C++: app.cppm, line 183)
IndexError: list index out of range
```

### 7.6 Driver

- Release builds use link-time optimisation (MSVC was 3.5 times slower than Clang without `/GL /LTCG`, close to it with them). The build cache is keyed by the generated file's hash and the interface summaries it depends on (directly or not, changed, a body edit recompiles one module, an override that makes an imported method virtual recompiles the base's module and its dependents, COMPILER.md, "The build cache"). In the header form the key is the module's header and source with the same summaries, whose C++ interface is then the header.
- Modules are found in the program's directory, then in the directories of `build(paths=[...])` in snakehead.build, then in those of `SNAKEHEADPATH` (as PYTHONPATH).
- `snakehead fmt FILE...` formats files in place as `ruff format` does (line length 88), keeping comments, blank lines and docstrings; `--check` reports without writing, `--diff` prints the change; a file that does not parse is reported and left unchanged. `--no-infer` only formats, as `snakehead fmt` always does: the hints are written by `snakehead annotate` (3.5). Tested against `ruff format` on the corpus and the test cases (COMPILER.md, "The formatter").

## 8. Testing

- **The oracle is the same source run by CPython**; no second implementation is kept.
- **Corpus** programs run under a mock frame loop where it matters; stdout, the exit status and the type of an uncaught exception must equal CPython's, on every target. Programs declare their expected faults (CPython raises nothing on an int64 overflow).
- **Rejects**: each construct outside the subset gives the expected error and line. **Golden C++** for corpus programs, so emitter changes show as diffs in review. Parser differential tests (7.1), runtime unit tests, a collector test mode (a one-object marking budget, checked against a stop-the-world mark), a test that compiled locals are trivially destructible, mypy over the corpus.
- Allowed differences: libm results across platforms by an ulp, error message text, traceback shape, `__exit__`'s return value on a fault.

## 9. The engine binding (planned)

- **[Decided]** Planned for the engine's 0.3, together with the C++ runtime a shipped game needs and the first non-desktop export (the web, then Android); comment. Besides compiled node classes, the binding covers a game's entry point, scenes and tasks, so that a whole game runs without CPython.

- **The design** is in 9.2 to 9.8 (from, revision 2, reviewed with Fable). It says what the engine's 0.2 core provides so that the binding fits it (C1 to C7), what snakehead adds (S1 to S7), and in what order. The core issues are .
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
  - **Limits per mod:** an instruction budget per frame and a heap limit. Going over, or a fault (section 4), stops and unloads that mod and reports it; the game goes on.
  - **Isolation:** each mod has its own heap region and globals; mods and the game exchange objects only through the mod API.
- **[Decided]** A modded desktop game ships **compiled** (the game by snakehead, the mods in the VM, one runtime). A game on CPython would need a second boundary between CPython objects and VM objects. So for games that take mods, "desktop builds ship compiled code" is settled: they do. For other desktop games it stays open.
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

  The CPython product and the snakehead product are never the same binary. The core's algorithms are written once against `NodeData*` and these hooks; they are never templated per call site or duplicated.
- A node's identity is its host object (consequence 2; nodes on the script heap, section 5).
- The same game source runs on both hosts, so every public API must fit the subset (consequence 5), and both bindings come from one description (C7).

### 9.4 What the engine's 0.2 core provides

#### C1. Node data inside the host object, for both hosts

- **[Decided]** (D1) A node's engine data (`NodeData`, `Node2DData`: transform, world cache, flags) sits inside the host object, for the CPython host as well. CPython objects do not move either, so this is step 0 gate 2's "inside" option, chosen for both.
  - The core works on `NodeData*`; `host_of(data)` is a fixed offset.
  - Two placements would mean two code paths for every tree algorithm.
  - The layout stays behind inline accessors, as requires for plugins.
- **Tree links are intrusive and live in `NodeData`:** `parent`, `first_child`, `next_sibling` (trivially destructible).
  - **Collector cost:** with links in side tables, the root tracer would walk the whole tree at the start and again at the end of every mark, an O(nodes) pause twice per cycle. With intrusive links, only scene roots are roots, and the tree is marked incrementally like any object graph.
  - **[Decided]** (D2) **As Unreal does with UObjects:** the links and every other script-heap reference a host class holds are declared fields of reference types (`HostRef`, `HostRefVec`, the intrusive link type), like `UPROPERTY` / `TObjectPtr`. The trace function is **generated from those declarations** by snakehead's stubgen (section 5.2 B3, option (b)), never written by hand, and an assignment through the reference type calls the write barrier (through `bc/host.hpp`), as Unreal 5.4's incremental reachability does. A raw pointer to a host object is not traced and is not allowed in the core (C4).
  - This replaces the v1 rule "host classes hold no script-heap fields" (section 5.2 B3) for classes whose fields are all of the declared reference types; a host class with any other script-heap field is still left out by stubgen.
- Other host references a node holds (`image`, `frames`, `hitbox`, `tint`, groups, the pool, its task group) are `HostRef` fields (C4), traced by the same function.
- No node needs a finalizer.

#### C2. The host interface: virtual calls, entries, errors

- **Virtual dispatch:** a script override is a C++ override of the core class's virtual function. Override flags come from the compiler at registration (C3); the core skips nodes that override nothing.
- **Host entries:** the core calls script code only inside an entry: a batch loop (`guarded_loop` under snakehead) or one call (`guarded_call`).
- **What no core frame may hold between an entry and the script call:**
  - a non-trivial destructor (locks, profiler scopes, iterators over containers);
  - a half-updated invariant.

  A tree walk is a flattened index list made before the batch, which tolerates add and kill during it.
- **To verify in 0.2:** `longjmp` on Windows x64 can unwind through SEH and run destructors, where Linux skips them. Emscripten needs one longjmp mode across all translation units.
- **Lifecycle callbacks are queued, not called synchronously.** `add_child` → ready, `kill` → `on_killed`, `Signal.emit`, `Future.set_result` and the like are recorded and drained from the frame loop. Then few API functions re-enter script code, and every one that does is marked `reenters` in the API description (C7). A missed mark stops the program in release builds ("a fault crossed a host function", snakehead).
- **Errors from core functions:**
  - **Faults:** a precondition broken (an index, a killed node used) is reported through the host: a Python exception on the desktop, `snakehead_host_fault` under snakehead. The function then returns.
  - **User exceptions:** a function that can fail in a way a game handles declares it (`raises LoadError`). Both hosts raise it as a catchable exception. The API description separates the two, so an error is never catchable on the desktop and uncatchable when compiled.
  - **Asynchronous failures** (a load that fails later) are made by a host hook, `make_error(kind, message)`, and stored in the Future (C6).
- No C++ exceptions cross the interface. The functions scripts call are `noexcept`.

#### C3. Class registration, with compiled classes as a fourth user

- **Users:** the CPython binding, C++ plugins, snakehead-compiled classes, and later the mod VM (mods).
- **A compiled class registers:**
  - its name and parent, and its size;
  - its descriptor (trace, finalize);
  - its overrides;
  - a **factory**: a scene file instantiates by name; a constructor can fault, so the factory runs under a host entry;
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
  - signal arguments queued for another domain;
  - timers, due owners, groups and name tables;
  - nodes out of the tree whose tasks are suspended.

  Since every one is a `HostRef`, completeness is a property of the type, not of a list.
- **The snakehead binding registers one root tracer** (`snakehead::add_root_tracer`). It visits the core's root holders; nodes are reached through C1's trace function.
- **0.2 CI tests the enumeration** with a small host that has no Python: a "paranoid host" that, at a simulated collection, poisons every host object not enumerated. The core's tests run under it with AddressSanitizer. The CPython host never exercises the enumeration, so without this an omission would only show as a use after free in a compiled game.
- **The idle point:** each frame the core calls the host once with no host frame live, after `submit` and before the next `input` stage. Paused and loading frames call it too. Under snakehead it runs `snakehead::collect_step()` (incremental, paced by allocation, lazy sweep).

#### C5. Resources other threads read

- An object a host class wraps (a texture, a sound, a font) is reference-counted in the core.
- The host object's finalizer only drops its reference. In-flight draw lists and playing voices hold references of their own, so a collection at the idle point never frees what the render thread or the mixer still reads.

#### C6. The scheduler and host coroutines

defines a task as `{resume, destroy, state}` plus the wait it returned. holds the details. Proposed for both hosts:

- **The core carries no script values.** `resume(task) -> waiting | done | failed | faulted`. The result or the exception of a wait lives in the typed host Future or Task object it waited on. Generated code reads `w.result()`, or raises, after the suspension.
  - **Prototyped** against a mock core (`tests/hosts/tasks`, its CPython twin driving the coroutines with `send()` and `throw()`): a coroutine yields the `snakehead::Awaitable` it waits on (a host class with `ready()` and a typed `result()`; its `error` field, set by the host, is raised at the waiter's suspension), the host resumes it with `next()` under a host entry and keeps it in a table traced by a root tracer, and cancel throws `TaskCancelled` where the task waits at the end of the tasks stage. `TaskFailed` and `TaskCancelled` are the runtime's (`from snakehead import TaskFailed`). snakehead stubgen writes `__await__` for an awaitable host class from its `result()`, and takes a `snakehead::Coroutine<T>*` parameter as `Coroutine[None, None, T]`.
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
- **Faults seen by waiters:** under snakehead a fault cannot be caught. **[Decided]** (D6) one rule for both hosts: a waiter whose task faulted gets `TaskFailed`, a user exception, at its suspension. On the desktop the original exception is its cause.
- **The watchdog** (`TaskHung`, through `sys.monitoring`) is desktop development only. A compiled step that never yields is not preempted. A debug-build poll on loop back-edges is a later option.
- **Mark-end cost:** the collector traces all live generators again at a mark's end. A dirty flag set on resume limits that to the tasks that ran.

#### C7. One API description for both hosts

- The public API is declared once: C++ headers of the core plus a description of each function and class:
  - its Python types, including generics (`Future[T]`, `Signal`, `Channel[T]`, `Pool[T]`);
  - `raises X`, `reenters`, `allocates`, `async`.
- Both bindings are generated from it: the CPython types and functions, and the snakehead stub (`engine.pyi`, by `snakehead stubgen`).
- **Checks:**
  - mypy over the same games against the real package and against the stub;
  - **behaviour parity:** the same games run on both hosts (desktop CPython, desktop compiled) with their recorded frames and output compared, as compares the two node implementations.
- **[Decided]** (D4) The desktop Python API is generated from the description where it is a thin binding over the core; hand-written Python modules stay desktop-only and are listed.

### 9.6 Order

| when | core (0.2) | snakehead |
|---|---|---|
| now | `bc/host.hpp` as the contract; `HostRef` everywhere; intrusive links; queued lifecycle callbacks; the idle-point hook; the paranoid host in CI | S1 several modules; a mock core against `bc/host.hpp` |
| core scheduler (0.2) | resume, cancel and Futures (C6) | S4: a prototype compiled task (cancel, throw, nested body) on the mock before C6 is frozen |
| 0.3 | the C++ runtime (frame loop, scenes, input, audio, assets) | S5 to S7; export to the web, then Android |

### 9.7 Decisions

| | options | decision |
|---|---|---|
| **[Decided]** D1 where node data lives | inside the host object for both hosts / chosen per host | inside, for both hosts (C1) |
| **[Superseded]** D2 script-heap references in core node classes | hand-written trace and barrier on tree links / tree links in side tables traced as roots / as Unreal: declared reference fields, trace generated | **as Unreal** (C1): declared reference fields, trace function generated by stubgen, barrier in the reference type's assignment. Superseded by one heap for engine and script objects: the core's references are the collector's own (`snakehead::gc::Ref<T>`), not references into another heap |
| **[Decided]** D3 where the snakehead binding and the paranoid host live | the engine / the snakehead runtime | the engine (they depend on the core) |
| **[Decided]** D4 the desktop Python API | generated where thin / hand-written and checked | generated where thin |
| **[Decided]** D5 `in_thread` with a script function | run on the frame thread / rejected under snakehead / rejected on both hosts / a separate heap per thread | **a separate heap per thread**, plain data copied in and out, built with the mod VM; rejected at compile time until then |
| **[Decided]** D6 a fault seen by a waiter | `TaskFailed` for both hosts / host-specific | `TaskFailed` for both hosts |
| **[Proposed]** D7 the resume protocol | as in C6, prototyped first | as in C6 |

### 9.8 Not in this design

- Hot reload stays CPython-only.
- Moving state between interpreted and compiled code (section 9, open).
- The mod VM (section 9.1). One tension is noted: each mod's heap region needs its own roots, which C4's single root tracer does not yet split.
- Compiling hot classes for desktop builds (open question 4).

## 10. Steps

- **Step 1:** front end and checker (`snakehead check`), rejects, parser differential tests.
- **Step 2:** HIR, effects, error lowering, generators, emission for the first slice; `libsnakehead` with the collector; the corpus green on every target.
- **Step 3:** `dict`, `set`, `str`, `enum`, the `@realtime` claim.
- **Step 4:** written unions, generics, closures, fixed-width storage, `match`.
- **Then (the engine's 0.3):** the engine binding (section 9) and the web and Android exports.
- **Later:** the register VM, its verifier and the mod SDK (section 9.1).

## 11. Open questions

1. **[Open]** Automatic big integers (3.3).
2. **[Decided]** How the fixed-width types are defined in the Python support package: subclasses of `int` and `float`, storing explicit and checked (3.3).
3. **Done** Symbolising WebAssembly fault reports in the build driver: `snakehead run` and `snakehead symbolize` (4.4); inside a shipped web build, with the web export.
4. GCC and macOS: revisit when needed.
5. **[Open]** When mods are built, and the shape of the mod API (9.1).
6. **[Decided]** `Any`: allowed where written, narrowed before use, mypy `--strict` as the baseline (3.1, 3.2).

## 12. Not in scope now

`ParamSpec`; an SSA form and optimiser beyond the C++ compiler's; proofs of loop and stack bounds; a bytecode VM other than the mod VM (9.1), for instance to run game code on devices; dynamic typing beyond explicit, narrowed `Any` (3.2); console toolchains (planned later); mods outside the desktop.
