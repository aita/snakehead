# Formal verification (Rocq)

Machine-checked proofs about Snakehead's front end, in [Rocq](https://rocq-prover.org)
(formerly Coq). The scope is the compiler up to the typed HIR and the analysis passes on the
HIR; the C++ lowering is out of scope. Not part of the compiler's build.

## What is here

A slice of the HIR (`compiler/lib/hir/hir.ml`): `int`, `bool`, `None` and `str`, locals,
arithmetic and comparisons, `and` / `or`, conditional expressions, calls of module functions,
`if`, `while`, `for` over a `range`, `break`, `continue` and `return`, `print` of `int`,
`bool`, `None` and `str` values; `str` literals, `+`, comparisons, `len()`, `str()` and
f-strings (without format specs) of those values; classes as records of fields (a dataclass's
constructor), field reads and writes, `C | None` with `is None` / `is not None` and the HIR's
checked read of a narrowed value (`NotNone`), and the subtyping `C`, `None` <: `C | None`;
lists (`list[T]`) as objects of the heap: literals, reading and storing an element (a negative
index counts from the end, one out of range raises `IndexError`), `append`, `len()` and
`for x in xs`, which reads the list's length afresh at each step as CPython's list iterator
does (the bridge keeps the list and the next position in two hidden locals).
Objects live in a heap that only grows; soundness keeps it well typed. The heap also keeps what
`print` wrote, so a run's result shows the program's output.

Locals of type `C | None` are narrowed as the checker narrows them: by `is None` /
`is not None` tests in `if`, `while`, `and`, `or`, `not` and conditional expressions, after a
branch that returns or breaks, and until the local is assigned. A loop keeps the narrowing of
the locals its body does not assign.

Exceptions are a few built-in classes with CPython's hierarchy (`ZeroDivisionError` is an
`ArithmeticError`, and so on), raised by `raise` and by the operations that fail, and caught by
`try` with handlers, `else` and `finally`, as the HIR's `Try`. An exception keeps what ran
before it (the frame and the heap); a `finally` runs on every way out of the `try`, and one that
returns, breaks or raises overrides how the `try` ended. A handler starts knowing no narrowing,
which rejects some programs mypy accepts; a `finally` is checked once for each way into it, so
it keeps the narrowing a `break` or `continue` needs unless it assigns the local. Handlers do not
bind the exception (`except E as e`) and there is no bare `raise` yet.

| File | |
|---|---|
| `theories/Syntax.v` | the core HIR |
| `theories/Semantics.v` | the HIR interpreter: a function with fuel, the dynamic semantics the proofs are about |
| `theories/Typing.v` | the typing rules, as relations |
| `theories/Soundness.v` | type soundness: a well-typed program never gets stuck, and its values have their types |
| `theories/Checker.v` | an executable typed-HIR checker, proved to accept only well-typed programs |
| `theories/Raises.v` | what a function may raise, with definite assignment: a function's claimed raise set, checked, is sound |
| `theories/Escape.v` | escape analysis: a checked placement of objects in their function's frame never lets one outlive it |
| `theories/Examples.v` | the interpreter against CPython's results; the checker accepting and rejecting programs |

The checker is what makes inference safe to leave unverified: whatever filled in the types,
a program the checker accepts is sound.

## The checker and the interpreter on the compiler's HIR

`extraction/Extract.v` extracts the checker and the interpreter to OCaml (`Z` as zarith's big
integers, as Python's `int`; `nat` as OCaml's `int`). The extracted `formal_hir.ml` and `.mli`
are kept, generated, in `compiler/lib/formal/`, so the compiler builds without Rocq.
`compiler/lib/formal/bridge.ml` translates the compiler's HIR into the Rocq HIR, and
`snakehead check FILE --formal` runs the extracted checker on it:

```
$ snakehead check t.py --formal
total: accepted, raise set verified
safe_div: accepted, raise set verified
g: REJECTED by the verified checker
half: outside the slice (the type float)
formal: 2 accepted (2 raise sets, 2 frame placements verified), 1 rejected, 1 outside the slice
```

A function wholly inside the slice is translated (one that calls a function outside it is left
out too); the translated functions are checked as one program. "Rejected" names a function the
compiler accepted that the proofs do not cover: either the compiler's checker is unsound there,
or the verified checker is stricter (a handler starts with no narrowing, for one).

An accepted function's raise set, the one the compiler's effects analysis gave it (`Hir.func.raises`,
which decides where the C++ checks for an error and what `@noraise` is checked against), is
checked too, by the analysis of `theories/Raises.v` (theorem `raises_sound`: a call then ends only
with a class of its set, or a subclass of one). The analysis follows definite assignment: a read
of a local some path reaches unassigned may raise `UnboundLocalError`, so a function whose set
leaves that class out, as every function the compiler's definite-assignment pass accepts does,
is proved never to read one. A function whose body may raise a class beyond the compiler's set is
reported (`RAISES ... beyond the compiler's raise set`): the C++ may not check for that error.
Classes the slice never raises (`RecursionError`, `KeyboardInterrupt`, ...) are left out of the
compiler's set first.

The compiler's frame placement is checked as well, by the analysis of `theories/Escape.v`: the
allocation sites its escape analysis puts in their function's frame (`snakehead::stack<T>`), and
each function's parameters summarised as borrowed or kept. A local is kept when it may hold an
object that must not escape (a borrowed parameter, or a local assigned a frame object); no such
value may be returned, stored in a field, in a new object or in a list (an element, a literal's
or an appended one), or passed to a parameter the callee keeps. Theorem `frame_objects_unreferenced`: no field ever refers to a frame object and a call
never returns one, so nothing refers to it once the function that made it returns. A function
where the placement fails that is reported (`FRAME OBJECT MAY ESCAPE`). Not modelled: in a loop
the compiler reuses a frame object's storage at the next iteration, and its frame budget; both
only make it place fewer objects in the frame.

The command exits 1 if a function is rejected, a raise set misses a class, or a frame object may
escape.

`snakehead interp FILE` runs the whole program (its initialisation and `main`) through the
extracted interpreter, when every function it reaches is inside the slice, after the verified
checker has accepted them: what it prints is what the proofs say the program does. An uncaught
exception prints its class to stderr and exits 1, as CPython exits; a program outside the slice
exits 2. `tests/formal_test.py --corpus` runs every test program the interpreter can run under
both and compares their output. The interpreter is the reference semantics, not a fast one: its
frames and heap are lists.

Classes: a plain class (no base or subclass, not generic) is inside the slice when it is a
dataclass whose generated `__init__` sets its fields, or has its own `__init__` that first sets
every field, in field order (the compiler's Unset finds no field read before it is set). A method
is a function taking the object first; a call of one that no subclass overrides is a call of
that function. `C(args)` of a class with its own `__init__` calls a function made from it: the
object built with the values the `__init__` first stores (the compiler allocates it whole, too),
then the rest of the `__init__` run on it, returning the object. So the frame placement of such
an object is the `__init__` function's, not its caller's: a function that places one in its
frame is reported (`its placement not checked`) and not counted as verified.

The bridge also maps a condition that is not a `bool` (the HIR's `Truth`): an `int` is
`x != 0`, an object of a plain dataclass `x is not None`.

The bridge leaves out what the slice evaluates in another order than CPython: a call whose
arguments are evaluated out of parameter order (keywords), and a field store whose object is not
a local (the slice evaluates the object first, CPython the value).

After a change to the checker, regenerate the OCaml:

```
dune build --root formal
cp formal/_build/default/extraction/formal_hir.ml* compiler/lib/formal/
```

## Plan

1. HIR semantics and type soundness, grown from this core: classes and fields, `T | None`
   and narrowing, exceptions and `finally` (done), then binding the exception and re-raising,
   fixed-width wrapping, evaluation order.
2. The typed-HIR checker, extracted to OCaml and run on the compiler's HIR (done, as
   `check --formal`), and the slice grown until most of the test programs are inside it.
3. Escape-analysis safety, with a checker for the placements `--escapes` reports (done,
   `Escape.v`; the reuse of a frame object's storage in a loop is not yet modelled).
4. The other HIR passes: definite assignment and raise sets (done, `Raises.v`), unset fields,
   side-effect levels, realtime / `@noalloc`.
5. Soundness of type inference: when inference succeeds, the program it annotates is well typed.
6. The checker itself written in Rocq.
7. The parser through Menhir's Rocq backend.

## Building

Needs Rocq 9 (`opam install rocq-prover`) and dune 3.21 or later:

```
dune build --root formal
```
