# Typing that 0.4 still lacks

**Status: decided** (2026-12-26); steps 1 and 2 are built, and 3 but for `io.Reader` and its kin. Item 7 of SPEC.md section 10: a second exception class among a class's bases, generic Protocols,
properties in a Protocol, `TypeIs`. Each is refused today with a message; what is said of today was tried on the compiler of
2026-12-26. Sizes are estimates: S, M, L as in [pedantic.md](pedantic.md), section 7.

| Order | What | Today | Size | Needs |
|---|---|---|---|---|
| 1 | (built) A property in a Protocol | | S to M | nothing |
| 2 | (built) `TypeIs` | | S | nothing |
| 3 | Generic Protocols, given their argument: `Source[int]`; `io.Reader` and its kin | `a generic Protocol is not supported yet` | M | 1 |
| 4 | A second exception class among the bases | `multiple inheritance is not supported` | M or L | the trial in section 4 |
| 5, if there is room | The argument inferred: `def first[T](s: Source[T]) -> T` | as 3 | M | 3 |

`LineReader` and `ReadSeeker` ([types-module.md](types-module.md)) come with 3 too.

## 1. A property in a Protocol

A class conforms if it has a field or a property of that name and type. A Protocol's property without a setter is only read, so a
subclass's type is right there too, where a Protocol's attribute asks for the same type (mypy's rule).

- In `Types.conform_error`: the members a read finds, field or property; `Decl` takes the `@property` with a body of `...`.
- A template reads `x->name` of one class and `x->name()` of another: an accessor beside the Protocol, as `P_n_` is one today. The
  erased form has a virtual getter in the place of a reference.
- A getter may raise and allocate: the effects take it as an implementation of a method. A field that may not be set gives none yet: an error.
- Later: a setter. Refused with a message that says so.

## 2. `TypeIs`

mypy believes the function: `def is_str(x: object) -> TypeIs[str]` that returns the wrong answer gives code a value of another type.
Here that would be a wrong read of memory, so the answer is not believed alone:

- Where the body is one `return` of a test that narrows (`isinstance(x, str)`, `x is None`, an `or` of them) to exactly that type,
  the call narrows as the test does, and nothing is added.
- Otherwise the branch it narrows tests the type as `isinstance` does, both where the answer is true and where it is false, and
  raises a `TypeError` that names the function. CPython goes on there: a difference, for programs whose function is wrong, and a line
  in differences.md. Dynamic code is narrowed by the first kind alone, which adds nothing, so nothing is tested there. `--pedantic` counts it as a test of an `Any`.
- A type that no test can show when the program runs (`TypeIs[list[str]]` of a `list[object]`) is refused, with a message that says why.

`TypeGuard` narrows only where it is true and may name an unrelated type. It is not in item 7; the second rule would serve it.

## 3 and 5. Generic Protocols

- **3, the argument written.** `Source[int]` is an instance as `Box[int]` is one of a generic class: its members with `T` replaced, then
  conformance, the template and the erased form as today, one wrapper struct an instance. Another parameter's `T` in it
  (`Source[list[T]]`) is a template's.
- Variance: mypy asks for it, and infers it for `class Source[T](Protocol)`. Our types are exact in containers, so `Source[Dog]` where `Source[Animal]`
  is expected converts by wrapping again; what mypy refuses is refused.
- **5, the argument inferred.** From the class's member that conforms: `get() -> int` gives `T = int`. Where two members give
  different types, the error of `infer_generic`. A class with several fits cannot be, since a method has one signature.
- What follows with 3: `io.Reader[str]` and its kin, for files and `StringIO`, needs standard classes of `stdlib/` as conformers, which
  works today for ordinary classes. Protocols with special methods (`__iter__`, `__sub__`) stay as
  [operator-protocols.md](operator-protocols.md) says.

## 4. A second exception class among the bases

`class NotThere(KeyError, AttributeError)`, so that both `except` clauses catch it. Of CPython's standard library `calendar`,
`http.client`, `email` and `concurrent.interpreters` do it, and `decimal`, whose exceptions have one base each here (differences.md). 110 tests of
CPython's that the survey ran want several bases, of every kind; how many of them exceptions alone would serve is not counted.

- **What is taken.** All bases are exception classes. The first is the C++ base, as today. Each other one, with the classes above it that
  the first has not, may have no fields of its own: `OSError`, `SystemExit`, `StopIteration`, the Unicode errors and a
  program's class with fields only stand first. CPython refuses two such builtin classes itself ("instance lay-out conflict"); a
  program's class with fields in the second place is our limit, and an error that names the field.
- **Methods** by CPython's order (C3), at compile time. It matters: `class E(ValueError, KeyError)` prints `str(E("x"))` as `'x'`,
  with quotes, since `ValueError` has no `__str__` and `KeyError` has. A method of a program's second base is compiled into the class
  again.
- **The test.** `is_subtype` is two comparisons in the ancestors' display. A class with more bases gets a flag, and a list of the
  others, which is read only where the display says no and the flag is set: no cost for a match, one flag's test for a miss.
- **The open point: the pointer.** In `except AttributeError as e`, `e` is an `AttributeError*`, and an object of `NotThere` is none in
  C++. Proposed: where some class of the program has a second base `B`, a value typed `B` is held as the nearest class above
  that both share (`Exception` here), which has all the members `B` has, as `B` adds none. To be tried first, before the rest: if it
  spreads through the types, the size is L.
- The checker's `subclass`, the raise sets of the effects, `jobs`, reflection, the VM's classes (one base each in the image), dynamic
  code's `type(e).__mro__` and `__bases__`, and the port of the effects follow.

## For each step

Cases against CPython on the VM and in C++, typed and dynamic; rejects for what stays refused; mypy accepts each case; the HIR's JSON
and its port; golden files of programs without the feature unchanged; types.md, differences.md and SPEC.md 3.
