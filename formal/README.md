# Formal verification (Rocq)

Machine-checked proofs about Snakehead's front end, in [Rocq](https://rocq-prover.org)
(formerly Coq). The scope is the compiler up to the typed HIR and the analysis passes on the
HIR. Of the C++ lowering only some rules are covered (`LowBits.v`, `Frames.v`, `Owner.v`), not the C++ it
writes.

The compiler (`snakehead`) neither runs nor links any of this. The checks, the inference and the
interpreter are extracted to OCaml, and `snakehead-formal`, an executable of its own that the tests
and development build, runs them on the compiler's HIR (`compiler/ocaml/formal`, "Building" below).

## What is here

A slice of the HIR (`compiler/ocaml/src/hir/hir.ml`): `int`, `bool`, `None`, `str` and `float` (its
literals; its arithmetic, comparisons and conversions from `int` are opaque parts), tuples of those types (literals, an item at a
constant index, unpacking into locals), unions whose members a run-time test tells apart
(`int | str`, `int | None`, `C | float`; not `int | bool`): a member is the union by
subtyping, `isinstance()` of a local and `is None` narrow it, and a local reads as the one member
the tests leave (the narrowing is facts about a local's kind, `x` is / is not of kind `k`), and
`Any` (a value boxed as it is, `isinstance()` tests of its kind, where an `int` test takes a
`bool` as CPython's does, and a read as `int`, `bool`, `float`, `str` or `None` after them that
tests it again, raising `TypeError`), dicts of `int` or `str` keys (`dict[K, V]` as objects of
the heap: displays, where a later key's value replaces an earlier one's, `d[k]` raising
`KeyError`, `list(d)`, `d[k] = v` with `v` evaluated first, `k in d` of a dict in a local, `len()`),
generic functions as C++ instantiates them: a copy of concrete types per instantiation the
program makes (`first[int]`, `first[str]`; a bounded `N: int` too), per combination for a
constrained one (`T: (int, str)`), its calls the matching copy's; type parameters left (a
generic function no call instantiates, a `Protocol` parameter, which the compiler makes a
template parameter, a value of a `Protocol` type) as abstract types any value has, used only as
itself, method calls through a `Protocol` staying opaque parts; locals,
arithmetic and comparisons, `and` / `or`, conditional expressions, calls of module functions,
`if`, `while`, `for` over a `range`, `break`, `continue` and `return`, `print` of `int`,
`bool`, `None` and `str` values (for the checker, a `print` of others is an opaque part over its
arguments); `v += x` of a `float` or `str` local as `v = v + x`; `str` literals, `+`, comparisons, `len()`, `str()` and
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
branch that returns or breaks, and until the local is assigned; a true `or` (a false `and`)
shows what both its sides show. A loop keeps the narrowing of
the locals its body does not assign. After a loop that no `break` leaves its test does not hold (`WT_While`),
and a true `isinstance(x, (int, str))` shows that `x` is not None (`meet`). An assignment narrows too, until the next one: `x = 5` makes an `int | None`
local an `int`, and an object of a class with subclasses, or of a union of classes, is not None (`assign_narrow`). A test that then contradicts it opens a branch that never runs, where the
local is what the test says (`live`), and which says nothing of what holds after it (`implied`). Union locals are narrowed the same way, by `isinstance()`
and `is None`. Subtyping goes into tuples (each item, since a tuple
never changes) and unions (each member), never into a list or a dict; a conditional expression of
two types has their union. Fields are not narrowed: a union field read as a member, or a narrowed
`C | None` field read for an attribute (CPython's `AttributeError`), is outside the slice.

Exceptions are a few built-in classes with CPython's hierarchy (`ZeroDivisionError` is an
`ArithmeticError`, and so on), raised by `raise` and by the operations that fail, and caught by
`try` with handlers, `else` and `finally`, as the HIR's `Try`. An exception keeps what ran
before it (the frame and the heap); a `finally` runs on every way out of the `try`, and one that
returns, breaks or raises overrides how the `try` ended. A handler starts
with the narrowing that held before the `try` for the locals its body does not assign (lemma
`exec_keeps`: a statement leaves the others as they were); a `finally` is checked once for each way into it, so
it keeps the narrowing a `break` or `continue` needs unless it assigns the local. Handlers do not
bind the exception (`except E as e`) and there is no bare `raise` yet.

| File | |
|---|---|
| `theories/Syntax.v` | the core HIR |
| `theories/Vec.v`, `theories/Values.v` | arrays with a list view; the values, the heap and the interpreter's helpers |
| `theories/Semantics.v` | the HIR interpreter: a function with fuel, the dynamic semantics the proofs are about |
| `theories/Prims.v`, `theories/Listsort.v` | the operations only the interpreter runs; CPython's list sort |
| `theories/Typing.v` | the typing rules, as relations |
| `theories/Soundness.v` | type soundness: a well-typed program never gets stuck, and its values have their types |
| `theories/Checker.v` | an executable typed-HIR checker, proved to accept only well-typed programs |
| `theories/Raises.v` | what a function may raise, with definite assignment: a function's claimed raise set, checked, is sound |
| `theories/Escape.v` | escape analysis: a checked placement of objects in their function's frame never lets one outlive it |
| `theories/Reuse.v` | the reuse of a frame object's storage in a loop: nothing reads the old object |
| `theories/Effects.v` | what a call leaves as it was: side-effect levels, and functions that allocate nothing |
| `theories/Unset.v` | the fields that may be read before an `__init__` has set them |
| `theories/Owner.v` | objects given back early or changed in place: only by the one reference to them |
| `theories/Bounds.v`, `theories/Ranges.v` | the ranges of ints: the rule of each operation; a function |
| `theories/Linear.v`, `theories/Relations.v` | inequalities between ints: a proof of one from others; the walk that proves what the compiler leaves unchecked |
| `theories/LowBits.v`, `theories/Frames.v` | two rules of the lowering: the low 64 bits of an int; which functions need a frame of the shadow stack |
| `theories/Generic.v` | a generic function checked once, its type parameters abstract: every instance is well typed |
| `theories/Examples.v` | the interpreter against CPython's results; the checker accepting and rejecting programs |
| `theories/Inference.v` | inference of unannotated locals, parameters, return types, class fields and displays' element types, proved sound |

The checker is what makes inference safe to leave unverified: whatever filled in the types,
a program the checker accepts is sound.

## Type inference

`theories/Inference.v` proves type inference sound: when it succeeds, the program it gives is
well typed. Completeness (inference succeeds whenever a typing exists) is not claimed.

**Proved** (`infer_program_sound`, `infer_classes_sound`): for each function inference gives back,
that it is well typed under the signatures and class fields found, its own among them, and that it
is its source with the holes filled and nothing else changed. A hole is what the source leaves
unannotated: a local, a parameter, a return type, a class field, the element type of a list
display, the key and value types of a dict display. By type soundness, the function's values then
have the types inferred, given that the other functions do too and that opaque parts keep to
their types.

**Only checked by running** (`snakehead-formal infer`, the gate of `tests/formal_test.py`):

- that these types are the ones the compiler's own inference finds. The compiler's inference is
  not proved, nor is that the two agree on programs the tests do not have;
- that the verified inference finds types at all where the compiler does.

**Trusted**: that `compiler/ocaml/src/formal/bridge.ml` states the HIR faithfully; and, for a part of a
function the slice has no rule for (a call of a built-in, say), the type the compiler gives it,
as for the result of a virtual call or of a call of a function value. The report counts them
(`inferred the same (5 holes, beside 1 part typed by the compiler)`): what is proved of such a
function is that its types fit together with those parts', not that the parts have them. A
function with none rests, inside it, on no type the compiler found; the calls functions outside
the slice make of it are given as the compiler types them, and only guide the search.

What the figures are: `tests/formal_test.py --hint-free` takes the hints out of the test programs
(as `tests/infer_roundtrip_test.py` does, as many as the compiler still infers) and compares.
Over 1851 programs, 124785 functions are typed the same, 41881 of them with something to infer and
9448 of those with no part typed by the compiler; 446 are not inferred; 874 definitions (2008 types) are left to the
compiler's inference (functions the verified checker does not accept with their opaque parts,
generic functions instantiated only by way of another's constraints, reflection). The
functions that are typed otherwise are named in the test with why (`NARROWER`, `DISPLAYS`): `typing.cast`, which
the HIR does not keep, the instances of a function without hints, a list display in `[x] * n`, a field that only a
function outside the slice fills. On the programs as they are
written (`--corpus`) one definition is left to the compiler's inference, and 39 functions, named in the
test (`UNTYPED`), are not inferred.

Inference runs in three steps:

- a flow analysis over types with holes gives each unannotated local the join of what is
  assigned to it, through both branches of an `if` and through loops, repeated until nothing
  changes: `x = None` and `x = C()` give `C | None`; `xs = []` and `xs.append(1)` give
  `list[int]`; a store into a container found through others types them all
  (`groups[k].append(w)`: `groups` is a dict of lists), and so does giving one to a function that
  fills it (`note(log, "x")`); a `for` variable is an `int` or the list's element type. An empty list nothing
  fills fails, as mypy asks for an annotation;
- elaboration fills the holes: the locals' types, and each list or dict display's types from
  what its context expects (the local it is assigned to, the parameter or field it is passed
  to, the list it is appended to, the return type) or else from its elements;
- the verified checker judges the result, and inference succeeds only if it accepts.

Theorem `infer_sound`: a program inference gives is well typed (`wt_program`, so type soundness
applies to it) and refines its input: elaboration changes nothing but the holes (`refines`;
`infer_sigs`: calls are typed by the declared signatures). The flow analysis itself is not
proved: its result is checked, so it can grow without new proofs.

A part the slice leaves out (`XOpaque`) gives the flow analysis its type, and its arguments
are elaborated against the types it takes.

Signatures too (`infer_program`, `call_sigs`): a program whose functions leave parameters or
return types unannotated gets them from its calls and returns. Each pass infers every
function's locals under the signatures known so far, then joins what each call passes into its
callee's parameters and what each `return` gives into the return type (`None` where the body
may end without one; a scalar and `None` give their union, `int | None`); passes repeat until
nothing changes. A parameter no call constrains is a type parameter (the bare `T` of the
compiler's generalisation). The signatures are only a guess: each function is then inferred and
checked against all of them, so theorem `infer_program_sound` holds whatever the guess was (a
function it gives is well typed under the signatures found, its own among them, and is its
source with the holes filled). The bridge adds, as given calls, those that functions outside the
slice make of functions inside it, their arguments typed by the compiler: guesses like any
other, the checker judging where they lead.

`snakehead-formal infer FILE` runs this inference on the compiler's HIR (extracted).
Each function of the slice the verified checker accepts gets as holes what its source leaves
unannotated (a hint the compiler's inference wrote in counts as unannotated): locals,
parameters, return types, and its list literals' element types; the inferred types are then
compared with the compiler's (type parameters matched up to renaming). `tests/formal_test.py
--corpus` fails on a function they differ on; its corpus includes `tests/infer`, the programs
written without hints.

`snakehead-formal types FILE` has the compiler's front end take its types from this inference: what the source leaves unannotated in each function of the slice is
typed by the verified inference (equal to the compiler's, which the gate holds), and where it
finds no type it stops with an error in the compiler's words, at the name it fails on,
with the hint that settles it (the type the compiler's inference found):

    tests/infer/closures.py:31:11: error: parameter x of twice: no call the verified inference
    sees gives it a type (...); write its hint (x: int, the compiler's inference's)

For inference, which compares types only, the bridge takes more than for the other checks. A set,
an iterator, a generator, a `*args` tuple or a dict's view is a list of tuples whose first item is
an abstract tag of its kind, so that what fills one (`add`, `yield`, a display) is an append and
its element types are inferred as a list's are; a `Generator[Y, S, R]` is an iterator of `Y`. An
`__init__` of any shape is a function that stores into an object; a method that may be overridden
is a call of one of its overrides; a `with` runs its body; `raise` ends its block. An exception
object of a built-in class or a traceback is a value of one abstract type: what is inferred of a
name of such a type is only that it is one.

The functions outside the slice keep the compiler's inference; `snakehead-formal infer` lists each
definition with types it left to it (`left to the compiler's inference: f (2 types)`).
`tests/formal_test.py` holds it on `tests/infer` (`tests/formal/verified_infer.txt`), and with
`--corpus` on every program: none of the corpus may stop.

A generic function is inferred and checked per instantiation (`first[int]` with `xs:
list[int]`), its copies' holes compared with the compiler's types read with the instantiation's;
a constrained one per combination of its constraints, as the compiler's monomorphised ones are
(where the compiler checked the body once with the constraints, the bridge makes the copies, the
type parameters read as the combination's types). Instantiations are found transitively, a
generic body's calls read with its own (64 functions and classes at most, their types at most four deep, so that polymorphic recursion ends). Calls no caller shows as one (an operator's method, `==` of a class with
`__eq__`, a function passed as a value, typed as its `Callable` says) are given calls too.

A generic function's own signature as one judgement is the checker's (`Generic.v`, below), not
inference's: its hints are inferred per instantiation.

## The checker and the interpreter on the compiler's HIR

`extraction/Extract.v` extracts the checker and the interpreter to OCaml (`Z` as zarith's big
integers, as Python's `int`; `nat` as OCaml's `int`). The extracted `formal_hir.ml` and `.mli`
are kept, generated, in `compiler/ocaml/src/formal/extracted/`, so `snakehead-formal` builds without Rocq.
`compiler/ocaml/src/formal/bridge.ml` (with the `bridge_*.ml` that it includes) translates the compiler's HIR into the Rocq HIR, and
`snakehead-formal check FILE` runs the extracted checker on it:

```
$ snakehead-formal check t.py
total: accepted, raise set verified, frame placement verified, pure verified
safe_div: accepted, raise set verified, frame placement verified
half: accepted with 1 opaque part, raise set verified given the compiler's for opaque parts, frame placement verified, ...
$init: accepted with 1 opaque part, raise set verified given the compiler's for opaque parts, frame placement verified
...
formal: 5 accepted (2 with opaque parts), 0 rejected, 0 outside the slice; raise sets: 2 verified, 3 given ...
```

The functions the slice can translate are checked as one program; a call of one it leaves out is
an opaque part of its caller (below). "Rejected" names a function the compiler accepted that the proofs do
not cover: either the compiler's checker is unsound there, or the verified checker is stricter.

What the slice has no rules for is taken abstractly rather than left out. A type (`bytes`,
`set[int]`, an Enum, a class it leaves out: a hierarchy as one) is an abstract type, any value,
used only as itself. An expression that evaluates its operands once each, in order, and then does
something else is an opaque part over them (`XOpaque`): any value of its type, or any exception it
may raise; so is a read of a module variable, and a store into one takes a value of its declared
type. A `for` over something other than a list runs any number of times. Such a function is
"accepted with N opaque parts".

**What a verdict rests on.** The theorems are about a whole program, so the claims are settled over the
whole program: a function whose raise set is not verified is taken to raise anything by those that
call it, one whose frame placement is not verified to keep every argument (its own objects as placed on
the heap), and a function the checker rejects is left out, its calls opaque parts; until nothing
changes. Then:

- `verified`: whatever the opaque parts do, in the function and in all it calls;
- `verified given the compiler's for opaque parts`: with the compiler's own raise sets and escapes for the
  opaque parts, in the function or in one it calls (`caller: accepted, raise set verified given ...` with
  no opaque part of its own); or with its word that an index, a divisor or a shift's count cannot raise, by a relation
  between values that the verified walk (below, `Relations.v`) does not prove;
- `not verified`: neither. Nothing is then known of the claim: it may be wrong. The command does not
  fail for it, but the test does: no raise set, frame placement, side-effect level or claim to allocate
  nothing of the test programs is so.

In each, the type of what an opaque part gives is the compiler's word. So is that a name has a
value after a loop's `else` where every `break` gives it one: the check of raises does not follow the flag that says a `break` ended the loop,
and the bridge, which itself asks that every path to a `break` assigns such a name, gives it an opaque value there. Were that false, an
`UnboundLocalError` could be missing from the function's raise set, and nothing else.

**What fails.** An opaque part must not hide a claim that contradicts what the compiler itself says of
the part. So each body is read once more, each opaque part and each function it calls raising what the
compiler says it does, the program's own exception classes among them: a class that then leaves the
function and is not in its raise set is reported (`RAISES`), whether its own statement raises it or an
opaque part does. What the compiler says of a part is not checked: where that is wrong in the same way
as the function's set, nothing is reported. Frame placement is read the same way: an
opaque part keeps the operands the compiler's escape analysis says it keeps (`lent_by`, `arg_escapes`: a
comparison or a text only reads an object, but where an `__eq__` or a `__str__` of the program's keeps it; a store
keeps what is stored, not what it is stored in; the lists are the analysis's own, `Escape.kept_operands`, `kept_by` and
`gives_back`, so that a wrong entry there for such a part is not found here), and a value read as another type (a member of a union, what
an `Any` holds) is that value. An object that is said to be lent, or is placed in the frame, and is kept, is
reported (`FRAME OBJECT MAY ESCAPE`).

For the types, an opaque part has the type the compiler gives it, and the statement around it is
checked with that type: a result, a parameter, a field or a yield of another type is `REJECTED`. What the
checks do not see inside an opaque part: its operands are checked by themselves, but not against what the
operation takes; and a value put into a union outside the slice is an opaque part that takes any
type. Two things the typing rules cannot see leave a function out rather than fail, each named in
`tests/formal/corpus.txt`; a function accepted there that is left out now fails the test:

- a `match` that covers every value, or a `while True` with no `break`, has no way past it (449 in the list,
  which has a standard module's function under each program that imports it; 42 different names). The check must pass with
  those places taken as not reached, and no others;
- a type the slice has no rules for passes for another, a `Generator` for an `Iterator`, one instance of a protocol's method for another (23 in the list, 16 different names).

A function that makes an object at a frame site whose `__init__` is outside the slice is left out too.

An accepted function's raise set, the one the compiler's effects analysis gave it (`Hir.func.raises`,
which decides where the C++ checks for an error and what `@noraise` is checked against), is
checked too, by the analysis of `theories/Raises.v` (theorem `raises_sound`: a call then ends only
with a class of its set, or a subclass of one). The analysis follows definite assignment: a read
of a local some path reaches unassigned may raise `UnboundLocalError`, so a function whose set
leaves that class out, as every function the compiler's definite-assignment pass accepts does,
is proved never to read one. After a `while True`, what is assigned is what every `break` of it has assigned
(`brk_sound`); one with no `break` is never left. A handler adds what it raises only where its clause may
catch something the body raises (`meets`): the compiler has one of its own around a generator expression, for a
`StopIteration` that most raise nowhere. A function whose body may raise a class beyond the compiler's set is
reported (`RAISES ... beyond the compiler's raise set`): the C++ may not check for that error.
The program's own exception classes are named in it (`XClass`: the class, those of the program above it, and its
built-in base): one stands for any object of the class or of a class below it, so a clause that names it, or a
class above it, catches it, and one that names a class below it does not. A `raise` of one is an opaque part
that raises any of them; the object itself is outside the slice.
Classes the slice never raises (`RecursionError`, `KeyboardInterrupt`, ...) are left out of the
compiler's set first.

A generic function is also checked once, for every type (`theories/Generic.v`), unless
its type parameters are constrained to a list of types (each combination is then a function of its own). Its body is translated with each parameter an abstract type, and a
call of a generic function, itself among them, is typed by the callee's signature with the call's type
arguments put in (`gen_ok`). A method of a generic class is one of the class's type parameters, its
object first; `Box[T]` is in its body a class of its own, whose fields are written with the
parameters, and in an instance the program's class that has those fields with the types in them.
Theorem `instance_typed`: a function well typed so stays well typed with any types in place of its
parameters, and such classes in place of its own. Theorem `generics_sound`: in a program whose
generic functions pass, whose instances hold each one that a body calls, with the classes it takes
them for (`insts_closed`), and whose other functions are checked against the instances' signatures,
every function is well typed, each instance without a check of its own. The instance is there the
generic body with the types put in. The bridge asks more: that its signature is the one the instance has
when it is translated by itself. Two classes of a body may become one in an instance (`Box[T]` and
`Box[int]`), which only a virtual call could tell: its table may name the program's classes alone. A type the slice has no
rules for that names a parameter (`Iterator[T]`) is a parameter more, and `Iterator[int]` what it is
in the instance. A value of a bounded parameter (`S: Shape`) read as its bound is an opaque part: nothing is
proved of the bound's own operations there.

`check` says for each `checked once for every type`, with its instances and opaque parts, or
`checked per instance` and why: closures, constructs outside the slice, and a
method that names an instance of a larger type (the slice takes every method of a class's instance,
called or not, so these would have no end). A union with a parameter in it (`T | None`, a `Callable[[],
T] | None` field) is a union of an abstract type; where an instance's is another type of the core HIR
than that one with `T`'s type put in (`T` a class, or a union itself), the function is translated
once more with the union a parameter of its own, and a member read from it is an opaque part. Of the test programs' 3963 generic functions and methods
of this kind, 3525 are checked once. (Where the slice leaves out an instance by itself, its signature is
compared with nothing; the report counts those, and names what is beyond the limits of 64 instances and four levels.) The instances' own checks stay: raise sets, frame
placements and the rest are verified on them.

A generator's body, and an async function's, is a function that no call reaches (a call of the
generator makes an object, an opaque part): what runs from its first step to its end. A `yield` is an opaque part
that takes the value given out, gives the one sent in or raises, and lets anything happen to the
heap in between. Its raise set is the compiler's for resuming the generator, in which a
`StopIteration` that leaves the body is a `RuntimeError`; what `throw()` and `close()` raise at a
`yield` is no part of it, so that it is verified given the compiler's. The value given out is checked
against the type the generator is declared to give; what a `yield from` gives out is not. That a
generator's arguments outlive the call that makes it, so that none is lent, is the compiler's word.

The compiler's frame placement is checked as well, by the analysis of `theories/Escape.v`: the
allocation sites its escape analysis puts in their function's frame (`snakehead::stack<T>`), and
each function's parameters summarised as borrowed or kept. A local is kept when it may hold an
object that must not escape (a borrowed parameter, or a local assigned a frame object); no such
value may be returned, stored in a field, in a new object or in a list (an element, a literal's
or an appended one, or an item of a tuple literal), or passed to a parameter the callee keeps. A
value that is no frame object holds none either: a tuple's items are looked into. A parameter of
a type whose values hold no object (`int`, `float`, `str`, tuples...) is taken as kept,
whatever the compiler's summary, since no frame object can be passed to it: a tuple's items neither, as the
compiler puts no object stored in a tuple in a frame, which the check of the callers confirms. (A
parameter that is an object or a tuple of them, `P | tuple[P, P]`, has one summary for both: a function that
returns an item of the tuple is reported, though nothing escapes.) Theorem `frame_objects_unreferenced`: no field ever refers to a frame object and a call
never returns one, so nothing refers to it once the function that made it returns. A function
where the placement fails that is reported (`FRAME OBJECT MAY ESCAPE`). An object a class's `__init__` makes is
made by the function of that `__init__` (a *maker*, one per site in a frame), which may give it
back; the function that holds it is then checked as for one it makes itself. Not modelled: the
frame budget, which only makes the compiler place fewer objects in the frame.

In a loop the compiler makes a site's object in the same storage at each iteration, over the one
of the iteration before. `theories/Reuse.v` checks that nothing reads the old one any more: no
other local of the function may hold an object of the site, the object made is assigned to the
one local with arguments that do not name it, and no `try` of the function goes on after an
exception while it is made (unless the raise analysis finds that it raises nothing). Theorem
`reuse_sound` says it of every statement that a call of the function reaches (`always`, which
follows the interpreter), given that no argument and nothing in the heap refers to an object of the
site when the call starts, and that opaque parts keep to what they are taken to do: where the site
makes its next object, no field, list or dict refers to an earlier one, no local but that one does,
and making the new one does not depend on what that local holds (`eval_expr_reads`). The semantics
makes every object anew: that the C++ may therefore use one storage for them is the conclusion
drawn from the theorem, not a theorem about storage. The report `FRAME OBJECT MAY BE READ AFTER
ITS STORAGE IS REUSED` means that the check could not show this, not that the program does it.
Writing the check brought out a bug of the compiler: `a = C(a.n + 1)` in a loop cleared the storage
before `a.n` was read (`tests/cases/frame_reuse_loop.py`).

The compiler's side-effect levels, which decide what the C++ may evaluate in another order, and
its word that a function allocates nothing, which `@noalloc` reads, are checked by
`theories/Effects.v`, for a call that returns and one that raises:

- `pure_sound`: a call of a function of the level `Pure` leaves every object that was there as it
  was and prints nothing. It may make objects, and write to those it made itself where a local
  only ever holds such an object (an `__init__`, which stores in its own object).
- `ordered_sound`: the same for `Ordered`, but it may print. The other things of that level (the
  random stream, a clock) are opaque parts.
- `noalloc_sound`: every object the call makes is at a site the compiler places in a frame. A
  list or a dict is an object. A str is a value here, not an object: the check refuses what makes
  one (`+`, an f-string), but the theorem says nothing of it. Whether an int stays in a machine
  integer is the range analysis's to say (`Ranges.v`, below), which this theorem does not use.

What an opaque part does is the compiler's word (`verified given the compiler's`). A function
whose own statements break the claim is reported (`beyond the compiler's word`). This found a bug
of the compiler: `@noalloc` accepted `a + b` on values of `T: (int, str)`, which makes a str or an
int of no known range (`tests/rejects/noalloc_constrained.py`). Another: `a == b`, `d[k]` and `k in xs`
of objects run their `__eq__` and `__hash__`, which `@noalloc` did not look at
(`tests/rejects/noalloc_eq.py`).

An object may be seen before its `__init__` has set all its fields: by an override that the base's
`__init__` calls, or after a `return`. The compiler names the fields that this can happen to and
tests a bit where they are read (CPython's `AttributeError`); it reads every other field directly.
`theories/Unset.v` checks that naming, class by class. The bridge turns what makes an object into
a command that keeps only what is done to its fields: set, read, `self` given to other code, and
the ways through `if`, loops, `try`, `return` and `super().__init__()`. Theorem `unset_sound`:
where the check accepts, each time other code gets the object, and once it is made, every field
is set but the named ones, and a field the `__init__` reads itself is set or named. That the
command stands for the `__init__` is the bridge's word: an expression counts as giving the object
away when it uses `self` for anything but a field of it, and a function over `self` that is
stored in a field of `self` when that field is read. This found a bug of the compiler: with
`super().__init__()` under an `if`, in a `try` or in a loop, a field set after it was read as if
it were there (`tests/cases/super_init_late_nested.py`).

A big `int` is an object that never changes, which any number of references may share. The lowering
gives some back to the heap at once instead of leaving them to the collector (`eager.ml`): what
an *exclusive* local held, when the local is assigned, and an operand that is itself the result of
an operation. `theories/Owner.v` models a function as a command on the objects its locals hold,
with the moves between them, and the rest of the program as a list of objects referred to from
elsewhere. Theorem `owner_sound`: in a function the check accepts, an object is given back only
when no other local, nothing elsewhere and no waiting operand refers to it; nothing is read after
it was given back; and no local is read after its object moved away. The compiler's decisions are
the input (the exclusive locals, the moves); the bridge reads from the HIR which reads lend an
integer and which may keep it. Taken as given: that the command says what the function does, that
an int operation's result is never an operand's own object, and that the C++ does what the
decisions say. Writing the check brought out two bugs of the compiler
(`tests/cases/big_int_owners.py`): `a, b, c = c, c, a + 1` made two locals the owner of one integer,
and a tuple assignment to variables shared with a closure left two references to one, which crashed.

The strs that grow in place (`s += t`) are in the same model. The compiler keeps a room beside the
local, not 0 only where the object is the local's alone. In the model the room is a yes or no, and
`owner_sound` says that a text changes in place only where nothing else refers to its object. It
does not say that the text fits: the room's size, and that the runtime keeps to it, are not
modelled. A read lends the object or is a share, which sets the room to 0; which of the two is the
compiler's decision, and the check refuses a read taken for a loan that may keep the object. That a
built-in function of plain values keeps none of its arguments is taken as given.

A known limit of this check, for the integers and the strs: a loan ends in the command once its operand is
evaluated, not where the operation reads all its operands (an f-string its pieces, a built-in its arguments). So
what a later operand does to an earlier one's object is not checked. Only a `:=` can do it,
`f"{s}{(s := s + t)}"`, and `eager.ml` takes no local that a `:=` binds (its `Comp (_, v)` case);
a change of that decision needs the loans held to the end in `ownership` first.

Bringing the check to these strs led to `s *= 2`, which left the room of the object before (`tests/cases/str_grow.py`,
`multiplied`), so that the next `+=` wrote past the end of the new one.

The ranges the compiler gives ints (`compiler/ocaml/src/semantic/ranges.ml`) decide what is computed in a
machine integer with no test, and what `@noalloc` accepts. `theories/Bounds.v` has its rule for each
operation as that file computes it, with missing bounds and the cut at 128 bits, and proves each
(`binop_sound`, `unop_sound`): the value of an operation on values in their ranges is in the range the
rule gives. `theories/Ranges.v` does a function: the facts a comparison gives on the branch taken and
when they are dropped, loops, `try`, and the counting of `+=` and `-=` in loops of a known number of
steps. Its check takes the compiler's range of each int local as given, finds each expression's from
them, and asks that none is wider than the compiler's and that no definition of a local leaves its
range: each definition alone, or the counted ones together. Theorem `ranges_sound`: in a function the
check accepts, no run gives an int local a value outside its range, and each expression has, whenever
it is computed, a value in its range. A bound that a relation between values gives is taken as known (`EMeet`: in a run, the value is in it):
where the walk of `Relations.v` proves it, that is so; the others are counted (`N of them given M bounds by relations between values, not proven`: 4749 in 1606 functions, most of them in the programs with threads, where the walk proves none). Both hold with ints of any size and with ints of `n` bits, for every `n` (`int = 64`, `int = 32`),
which wrap modulo 2^`n`: there a result that may leave the `n` bits has no range (`op_range_sound`). `compiler/ocaml/src/formal/range_bridge.ml` states each function in these terms
and runs the check: every function of the test programs passes (68417 functions, 808822 expressions; 67210 functions with ints
of 64 bits, 29363 of 32, where a literal past the bits is an error), and a range narrower by one is refused
(a control in the tree: one end of one local passes, where the compiler's range is wider than the rules'). The mode was brought to light
by a review, not by the proof, which first knew ints of any size alone; the check then refused what the compiler said in it. A function with an
assignment expression (`x := e`), which gives a local a value in the middle of an expression, is not checked (1138
functions). Taken as given: the bridge; that
a value read by its type (a fixed width, a `bool`, `len()`, `ord()`) is in the type's range, and an int read
from `n` bytes in that of `n` bytes; that a
container has at most 2^60 elements. A comprehension's loops are placed before the statement that
has it, whose locals they do not touch. What the C++ then does with a range is not modelled (`tests/int_word_fuzz_test.py` tests it, on random programs).

One check has no theorem behind it. A generic body is checked once, whatever its type parameters stand for, and the compiler keeps
for the whole program which classes they are given (`Type_args`) and which generated methods the C++ needs of them: a dataclass's `==`,
order, hash and text. A class missed there is no error anywhere: the C++ compares two objects by their addresses, or shows one as a
bool. `compiler/ocaml/src/formal/param_classes.ml` finds the instances again from the program alone, by the calls of generic functions
and methods, the generic functions used as values, and the instances of generic classes, with their type arguments put into each body
and so on into the generics it uses; and asks at each instance that its classes are known, and at each operation on a value of a type
parameter that what it runs is written. It is a second walk of the compiler's tree, not a proof, and says that a class is known, not
that the C++ takes the right method. Not followed: instances nested deeper than 8, or more than 400 of one body (counted where there are any), and
texts the program does not ask for itself (an exception's `args`, a log record's values). `snakehead-formal forget FILE` is its control: each class and each generated method
an instance needs, taken away, must be refused. It came from one fault of the compiler, a generic function used as a value
(`tests/cases/generic_value_order.py`), and brought out three more: the calls made for a thread pool's functions, a sort by a key of a class of the program in a generic body
(`tests/rejects/ordered_key.py`) and the text of a class that derives from an instance (`tests/cases/generic_base_text.py`).

`theories/Linear.v` checks a proof that one inequality between ints follows from others (`i < len(xs)` from
`i <= mid` and `mid < len(xs)`): a list of sums of earlier lines, each divided and rounded down, that ends in a
constant below 0. Theorem `proof_ok_sound`: where the facts and bounds it names hold, so does its goal, for ints of any size;
`edge_sound` says it of a fact kept where paths meet, `bits_sound` of `a | b` and `a ^ b` of numbers of `n` bits.
Such a proof does not show that a fact holds at the place that uses it (one of the other branch does not, nor
one found after the loop), nor that a term is the value `i` or `len(xs)` has there. `theories/Relations.v` is the walk that
does: it follows a function's int locals and the lengths of the objects its locals name, each as a term over values that
never change, and the facts of the tests on the way. Two locals may name one object. Joins, loops (what holds at the head must
hold again at the end of the body), `break`, `continue` and `try` are in it. Theorem `walk_sound`: whenever a run of the
function comes to a claim (`i` is inside `xs`, a divisor is not 0, an int is between two bounds), the claim is true or the walk
has named it as not proven. Any statement may raise in these runs, so that one cut short anywhere is a run too.
What holds in a loop, and the proofs, are found by an oracle of which the theorem assumes nothing (`Oracle` in
`compiler/ocaml/src/formal/relations_bridge.ml`, by the compiler's own prover): a wrong guess is a claim not proven. The bridge
gives the walk each place where the compiler leaves a check out by relations between values, and reads nothing of the
compiler's proofs.

A call runs the body of a function of the program on the same objects (any of several, for a method that is overridden). A table says which functions leave
every length as it was; the check asks that it is closed (`closed`: such a function changes no length itself and calls only such functions), so after any
other call nothing is known of the lengths. Theorem `program_sound` says of the whole program what `walk_sound` says of a function: in any run of any of its functions, with
the calls it makes and however deep, each claim it comes to, there or in a function called, is true or named as not proven.

Not in it: fields and elements, so a claim that rests on those is reported as not proven; a function that changes only the length of an object of its own (its
caller forgets every length); a generator run by a `for`, and a call of a function value, after which every length is unknown too; two names of one list whose length changes in a loop; and programs with threads, which are reported as not checked. Taken as given: the
bridge, with which bodies a call may run; that a container has at most 2^48 items; and with `int = 32` that a `len()` past 2^31 - 1 raises.

`snakehead-formal relations FILE` runs it, on the program as the compiler analyses it with relations. What it proves of the test programs
(a standard module's places count again in each program that imports it):

<!-- relations: written by tests/formal_test.py --corpus --update -->
| | proven, ints of any size | `--int 64` | `--int 32` |
|---|---|---|---|
| an index inside its container | 6581 of 7571 | 5972 of 7018 | 2566 of 2847 |
| a divisor not 0 | 293 of 295 | 208 of 210 | 136 of 137 |
| a shift's count not negative | 795 of 795 | 531 of 531 | 178 of 196 |
| a `pop()` of a list not empty | 209 of 274 | 207 of 271 | 96 of 102 |
| an int between two bounds | 53464 of 56200 | none claimed | none claimed |
| programs with threads, not checked | 137 of 2123 | 137 of 2108 | 110 of 1914 |
<!-- /relations -->

What it does not prove is in `tests/formal/relations_left.txt`, by program and function. A place that is proven and is no longer fails
the gate, and so does a new one that is not. With each claim taken narrower by one, the walk refuses all of `tests/formal/relations.py` but those that hold so
too (`relations.claims.txt`), and with every function said to leave each length as it was it proves nothing. That the C++ is written without the check only where the compiler claims it is not proved: `-X assert-ranges` tests it.

Two rules of the lowering are proved as rules. **No output of the compiler is checked against them
yet**: that it follows them is read from its code.

- `theories/LowBits.v`: `E & m` with a constant mask below 2^64, `E % 2^k` and a conversion to a
  fixed width need only the low 64 bits of `E`, computed in `std::uint64_t` arithmetic that wraps.
  `low_ok` says which C++ expression may stand for which int expression, `llow` is the lowering's
  function (`llow_ok`: what it writes is allowed, whatever it computes whole or folds). Theorem
  `low_ok_sound`: the C++ expression is defined and its value is `E` modulo 2^64. `mask_sound`,
  `mod_sound` and `wrap_sound`: what the program gets is Python's value, for operands of any size
  and sign. `low_bits_sound`: so is what the runtime reads from a big integer's digits, and
  `shift_masked_sound` covers `(x << n) & m` of a count known when the program runs. Taken as
  given: that an operand computed whole is right, and C++'s arithmetic modulo 2^64.
- `theories/Frames.v`: when a function needs no frame of the shadow stack, and what the others must
  keep in their slots. `quiet_sound`: where `closed` holds of the compiler's word for each function,
  no collection runs during a call of one that is said to reach no safe point. `frames_sound`: where
  `frames_ok` holds too, no freed object is read, passed or returned, whatever a collection frees
  that no slot holds. The model has the object under construction while its `__init__` runs, a call
  that may reach any of several functions, and the frames of the runtime under which safe points do
  nothing. It is a model of the generated C++, written by hand. Stating it brought out a call that
  the compiler's analysis would have missed: `super().__init__()`, which is a statement.

The command exits 1 if a function is rejected, but for the two reasons above; if it raises a class its
raise set misses, its opaque parts raising what the compiler says; if its statements in the slice let a
frame object escape or read one after its storage is reused, change an object, print or allocate beyond
the compiler's word (what a raising path allocates does not count, SPEC.md 4.5); or if a class has a field that may be read before it is set
and that the compiler does not test, an integer may be given back while something else holds it, or
an int's range does not hold by the rules. It exits 0 where a claim is only not verified, or a function
left out: `tests/formal/corpus.txt` has their counts, a line for each program, which may not get worse; a program it does
not list yet is checked the same and only told of.

A build rewrites the HIR before its back end (`compiler/ocaml/src/opt`). `snakehead-formal check --opt` and `interp --opt` read
the program after that, and `tests/formal_test.py --corpus` does both for each program a rewrite changes: the same checks
must hold, and the interpreter must do what it does with the program as written. That is a test, program by program, of
each rewrite against the verified semantics, not a proof of the rewrite. Two rewrites are not among them yet: functions put into the
places of their calls (`inline`), and generators of the library written into the loops over them (`spread`).

A build holds an int field as a machine integer where every value it ever has is proven to be small (`docs/design/program-ranges.md`).
`snakehead-formal fields` checks the ranges found, body by body, with the rules of `theories/Ranges.v` for locals: each store into a field
of an object that a name stands for makes a local of its own, which is the field until other code can look; every value stored must
be in the range *held*, and the last one before other code can look in the range *settled*, which is what each body may assume of what it reads. A store through
another name leaves either value. Given and not checked: that nothing but the program's assignments writes such a field
(`Field_ranges.fields` says why any other has no range), and the test at run time that keeps a counter small. The control, `narrow-fields`, takes each range narrower by one.
Parameters and results of plain `int` are machine integers by the same proof, and checked in the same run: a parameter's range is taken as given in its body, a result's at each call, and
each argument, default and returned value must be in the range of where it goes. Given: that only the calls of the HIR give a parameter its value (`Field_ranges.parameters`), and the test of one that is stepped.
A body with an assignment expression that gives one is counted as not checked.
What the check does not follow is code that no value reaches, where the analysis may use a contradiction: it refuses that, which no program here has.

A build also holds some ordinary classes by value (`docs/design/value-classes.md`), and compiles another program than the one
checked above. `check --values` and `interp --values` read that program, and `--corpus` does both for each program with such a
class, without the rewrites and with them: the same checks must hold, and the interpreter must do what it does with the program as
written. The control is `--hold CLASS`, a class held by value whatever the compiler found of its
uses: of the classes of `tests/cases/value_classes_kept.py` each that must stay an object is then refused by the checker, or is an
object all the same, its `__eq__` being one that may say no of an object and itself (`compiler/ocaml/src/semantic/own_eq.ml`).

`tests/formal_test.py` also runs controls, in which the compiler's word is made wrong and the check must
fail: each range narrower by one (`snakehead-formal narrow`), each claim of the relations likewise (`snakehead-formal relations --narrower`), a class left out of the raise sets, every
parameter said to be lent, each generator said to yield another type, a class that must stay an object held by value. `snakehead-formal mutate` makes each claim
about a function wrong by itself. On `tests/formal` (`tests/formal/mutations.txt`), refused, silent (only a
verdict changes, exit 0) and of no effect (the claim is not needed, such as a parameter with no object):

| the claim made wrong | refused | silent | no effect |
|---|---|---|---|
| a class left out of a raise set | 179 | 0 | 90 |
| another return type | 414 | 0 | 0 |
| another parameter type | 440 | 0 | 8 |
| a parameter said to be lent | 160 | 9 | 105 |

On 467 of the 579 programs `tests/cases` had then (a run by hand, cut short by a time limit; not pinned):

| the claim made wrong | refused | silent | no effect |
|---|---|---|---|
| a class left out of a raise set | 5061 | 0 | 576 |
| another return type | 5222 | 10 | 37 |
| another parameter type | 5219 | 0 | 776 |
| a parameter said to be lent | 2091 | 49 | 1404 |

By sorting the cases and looking at samples:

- a parameter silently said to be lent is, in those looked at, one that the function does only read, where the
  compiler's word on it is more careful than the check's: the placement is then verified by the
  compiler's word on its opaque parts;
- a silent return type is that of a function that never returns (a `while True` without a `break`);
- a class with no effect is one the claim does not need: a class above it is in the set too, or the set is
  wider than the function (it is one for all instances of a generic function, and counts what reading
  an `Any` may raise whatever a test showed);
- a parameter type with no effect is nearly always **not checked**: the function does not use the
  parameter in a way that tells, and nothing the slice sees calls it. It is called through a function value, by a `with`
  statement or by the runtime (`__eq__`, `__exit__`), and the check does not compare the arguments given there with
  the parameters.

`RecursionError` and `KeyboardInterrupt`, which no statement of the slice raises, are not tried.

`snakehead-formal interp FILE` runs the whole program (its initialisation and `main`) through the
extracted interpreter. `compiler/ocaml/src/formal/interp.ml` (with its `interp_*.ml`) translates every function and method the
program reaches into the Rocq HIR; what the typed slice leaves out (float operations, containers,
exceptions as objects, closures, generators, `with`, enums, reflection...) becomes the
interpreter-only node `X` (`Syntax.v`), whose operations `Prims.v` defines. That translation is
not checked: what is trusted is the interpreter's definition, and the corpus compares it with
CPython. A program that uses something the translation does not cover, or that reaches a case
the interpreter does not model at run time (it is stuck, or runs past 60 s), is not run: the
command says why on stderr and exits 2. An uncaught exception prints CPython's last traceback
line to stderr and exits 1, as CPython does.

Each class carries a `cmeta` (`Syntax.v`): its name, its fields' names (an empty name for a
field a dataclass's `repr()` does not show), whether it is a dataclass, its user classes, its
nearest built-in exception base and its method table. An Enum is a class after the user classes,
its members objects with the fields `name` and `value`, made when the program starts.

`bytes` is a value (`VBytes`) and `bytearray` an object (`OBytes`) whose elements are ints 0 to
255; `str.encode`, `bytes.decode` and `fromhex` call the runtime's codec (utf-8, ascii and latin-1
with the strict, ignore, replace and backslashreplace handlers). A program that calls `vars()`
makes every object record the names of its fields in the order they were first assigned, as
CPython's `__dict__` holds them. Fixed-width integers (`i8` ... `u64`) are ints wrapped modulo
their width after each operation. `__context__` is kept by a program that reads it: the
exceptions being handled form a stack, and each exception records the one it was raised
under (generators keep their own and are not modelled with it). A nan is found by the containers
as Snakehead finds one, where CPython asks which floats are the same object (SPEC.md 4.3 rows 7, 8, 8a):
as a key, an element and an item it is the same as a nan, and nothing raises; an order of tuples or lists passes
over it; the fields of a dataclass compare by `==`, of one held by value as a tuple's items.
Snakehead tells two nans by their bits. Rocq's floats
have one nan (their axioms make all nans equal), so the model takes any two for the same, and `hash()`
of one for 0: a program that keeps nans of different bits apart is not modelled in that.
`tests/formal/nan_items.py` holds the interpreter to CPython on it.

Where the compiled program stops and CPython does not (SPEC.md 4.3's rows), `tests/formal_test.py`
holds the interpreter to the program's `# expect:` line, as `tests/expect_test.py` holds the
compiled program, and to the compiled program's output and exit status.

A program that calls a host's C++ (SPEC.md 5.2) runs replaying the host. Built with
`snakehead-formal build`, the compiled program writes what crosses the host boundary to the
file `SNAKEHEAD_HOST_TRACE` names (`runtime/include/snakehead/trace.hpp`): each host call with
its arguments, what it returned or raised, each call of script code host code makes and how it
ended, host code's lines on stdout, a fatal error's report, and each KeyboardInterrupt with the
number of safe points taken since the previous event. (The runtime's part of it is compiled in only by that
command, with `-DSNAKEHEAD_HOST_TRACE`: other programs never read the variable.) `snakehead-formal interp`, given that file in
`SNAKEHEAD_INTERP_REPLAY`, embeds the events in the program as data: a host call checks that the
next event is the same call with the same arguments, then does what the trace says host code did
(it calls script functions and methods by name, prints, raises, stops with the fatal error) and
returns the trace's value. Host objects are proxies numbered as the trace numbers them; a loop's
back edge and a recursive function's entry are safe points as the lowering places them. A
program and trace that disagree stop with a fatal error. `tests/formal_test.py` replays a
program beside a stub that the interpreter does not run alone.

Floats are Rocq's primitive floats (IEEE 754 binary64, as CPython's `float`); their text
(`repr`, `str`, format specs) is computed exactly from the binary value in
`compiler/ocaml/src/formal/runtime.ml` (shortest round-trip digits, round-half-even), not by C's
`printf`.

Generators are state machines: the generator object is a list of a resume function, its state
(not started, running, finished, or the yield it is suspended at) and its saved locals.
`send`, `throw` and `close` resume it in a mode; a `try`, `with` or handler around a yield is
split into regions entered again at resumption. A generator still suspended inside a `try` when
the program ends is not run (CPython runs its `finally` when it is collected, which depends on
reference counting).

`tests/formal_test.py --corpus` runs every test program under both and compares their output and
exit code. CPython runs each program with `cpython-compat/` on its path (the `snakehead`
module as plain Python), as `tests/corpus_test.py` does. The corpus (2136
programs) gives: 1036 identical to CPython, 27 stopping as their
`# expect:` line and the compiled program do (some of them replaying a host), 20 rejected by the
compiler's checker (programs the compiler refuses, exit 1), 40 different, named with why in the test
(`INTERP_GAPS`: five print a set, which the interpreter keeps in insertion order and the runtime in CPython's
table order; the others meet what the runtime has learned since, such as the limit of 4300 digits or an
`__eq__` that changes the list being searched), 9 that take more than its 60 s, and 1004 not run: they
use what the interpreter does not model (dynamic code, type objects as values, reflection of
properties and containers, a class attribute read through an object, a set or dict of what has the program's
own `__eq__`, threads, host code beyond the trace), reach a value it cannot use, or are the demos, which are only checked. In a program built with 64-bit ints
(`int = "native"` in `[build]`) the interpreter wraps int arithmetic as the compiled program does; the
theorems are about `int` as Python has it, of any size.
The interpreter is the reference semantics, not a fast one: its frames and heap are lists, so a
program building a million-element list is not run (out of time).

Classes: a plain class is inside the slice when it is a dataclass with no base or
subclass whose generated `__init__` sets its fields, or has its own `__init__` that first sets
every field, in field order (the compiler's Unset finds no field read before it is set); a
subclass's `__init__` first calls its base's (`super().__init__(args)`), whose `__init__` only
sets the base's fields. A class hierarchy is inside with all its classes: an object's fields are
its base's then its own (as the C++ struct derives), so a field is at the same place in every
class below the one declaring it, and the type of a class with subclasses is the union of its
class and those below it (`Typing.v`'s `WT_FieldUnion` / `WT_SetFieldUnion`: a field of an object
of one of several classes, the same type in each). A subclass with no `__init__` of its own (and
no field of its own) inherits its base's: the bridge makes one that only calls it. `C | None` of
a class with subclasses is the union with `None`; `is not None` narrows a union local to the
members its facts allow (`WT_LocalMembers`), and a narrowed read of one (`NotNone`) to the
classes (`WT_NotNoneUnion`). A method is a function taking the object first; a call of one that no subclass overrides, or through `super()`, is a call of that
function. A virtual call is `Call (Virt tbl r)`: the receiver's class picks the function from the
table (`Semantics.v`), and `WT_CallVirt` asks, for every class the receiver's type may hold, a
function taking an object of it first, the same other parameters, and a result below `r`; its
raise set is the table's functions' (`Raises.v`), and each of them must take its arguments as
the escape check asks (`Escape.v`). `C(args)` of a class with its own `__init__` calls a function made from it: the
object built with the values the `__init__` first stores (the compiler allocates it whole, too),
then the rest of the `__init__` run on it, returning the object. Where the compiler
places the object in its caller's frame, the site has a function of its own (a maker, above).

An instance of a generic class (`Box[int]`) is a class of its own, as C++ instantiates the
template: the bridge copies the class with the instance's types for its type parameters, for
each instance the program makes, and a generic method (`pair_with[U]`) per type arguments its
calls give it. A generic class with a base or a subclass stays outside.

Class fields are inferred too (`infer_classes`): a field the compiler's inference writes a hint
for (`self.items = []` filled by `self.items.append(name)`) takes the join of every store into it
(an object made, a field set, an append to it or an item set on it), iterated with the
signatures until nothing changes. The classes found are a guess as the signatures are: the
program is inferred and checked under them, so soundness is `infer_program_sound` at those
classes (`infer_classes_sound`), and `infer_classes_refines` says they are the source's with
the holes filled. Objects of different classes join to the type of their nearest common base
(`pjoin_h`): the union of the classes below it, from the class hierarchy the bridge gives
(`hier`; any list is sound, the checker judging the result).

A local shared with a closure (`nonlocal`) is a cell: an object of a class of one field (after
the function values' classes), made where its function starts and read and set through; the
closure's object holds the cell. Its field is a hole, inferred as the class fields are.

`a == b` of a class with its own `__eq__` and no subclass is `a.__eq__(b)` (`!=` its negation,
where the class has no `__ne__`), and a class with no fields and no `__init__` in its chain is
made with no arguments.

Function values are defunctionalised by the bridge, so the proofs need nothing new: each kind
of function value (a nested def or a lambda with the outer locals it captures, a module
function or a generic function's instantiation as a value) is a class after the program's,
whose fields are the captured values, read when the value is made (as the compiler's closures
capture them). A `Callable` type is the union of the kinds of that type in the whole program
(closed world: a type with a kind outside the slice is outside too), and a call of a value is a
virtual call (`Virt`) over them, each to the kind's function: its object first, which sets the
captured locals from its fields, then the closure's body (or a call of the module function).
The object's parameter is only lent, which the escape check verifies. A closure reading
`self` or capturing a function value stays outside. For inference an object is of its nominal
type (`nominal`): a class with the classes below it, a kind with the kinds of its `Callable`
type, so a hole a function value fills gets that type. A nested function's and a lambda's
parameters are typed by the calls of the values; where inference sees none (a key given to
`sorted()`), as the `Callable` type it is made at says.

A comprehension (the HIR's `Comp`: the statements that build its hidden local, then the local)
is run before its statement when nothing the statement evaluates before it can tell: only
literals and locals come first (the comprehension's statements assign only its own locals, and a
local the compiler's definite-assignment pass accepts is set), so effects and exceptions keep
CPython's order. Elsewhere (after a call, under `and` / `or`, in a `while` condition) it stays
outside the slice.

The bridge also maps a condition that is not a `bool` (the HIR's `Truth`): an `int` is
`x != 0`, an object of a plain dataclass `x is not None`.

The bridge leaves out what the slice evaluates in another order than CPython: a call whose
arguments are evaluated out of parameter order (keywords), and a field store whose object is not
a local (the slice evaluates the object first, CPython the value).

After a change to what is extracted, `python tests/formal_proofs_test.py --update` builds the proofs
and writes the OCaml.

## What is proved, and what is trusted

Proved in Rocq, for any program of the core HIR: the theorems named above, each about a check that
is extracted to OCaml and run on the compiler's own HIR. So a verdict of `snakehead-formal check` rests on:

- **Rocq and its extraction**, and Rocq's primitive floats and integers.
- **What the extraction puts in place of definitions** (`extraction/Extract.v`), which no proof
  relates to them. From Rocq's library: `Z` and `positive` as zarith's integers, `nat` as OCaml's
  `int` (it counts and indexes; a sum past 2^62 would wrap), and `bool`, `option`, `list` and pairs
  as OCaml's own. Written by hand there: the comparisons, `div2` and `even` of `nat`; the
  conversions between `nat` and the integers (a number past OCaml's `int` gives the largest one);
  `nth_error` as `List.nth_opt`; the insertion into the trie that holds locals and elements
  (`Vec.Trie.add_f`), transcribed; and the primitive floats' operations as OCaml's.
- **The semantics** (`Semantics.v`): that it is Python's. The gate compares it with CPython on every
  test program the interpreter runs.
- **The bridge** (`bridge.ml`): that the core HIR says what the compiler's HIR says. For the checks
  on a simpler model the same holds of the command it makes: of an `__init__` (`Unset.v`), and of
  what a function does with its integers and strs (`Owner.v`).
- **The compiler's word on opaque parts**, where a verdict says `given the compiler's`: what
  they raise, what they keep, whether they change an object or allocate. A verdict
  without those words takes the worst case of them. Their types are the compiler's word in every verdict.
- **What the runtime does**: that a comparison or a built-in of plain values keeps none of its
  arguments, and that an int operation's result is a new object.

Not modelled: that an int whose range fits a machine word allocates nothing (`Ranges.v` proves the
range, not what the C++ does with it); that a str is an allocation (the check refuses what makes one, no theorem says so); and all that
comes after the HIR, the C++ and the collector.

**Relations between values are covered in part** ([docs/design/relations.md](../docs/design/relations.md)). The compiler removes
checks and narrows ranges by proofs that relate one value to another (`i < len(xs)`), and every check here takes the program with them, as a build does.
`snakehead-formal` first proves these places again by a walk of its own (the table is above, under "The checker and the interpreter on the compiler's
HIR"; `relations_left.txt` lists those it does not prove). An operation the walk proves cannot raise is, in the check of the raise sets, one that raises nothing, and a bound it proves is known to the check of
the ranges; one it does not prove is taken on the compiler's word, and the verdict says `given`. That the two theorems meet there is the bridge's: `program_sound` speaks of the
walk's statements, `raises_sound` and `ranges_sound` of theirs, all three made from the same HIR.
For a place the walk does not prove, and for every one of a program with threads, there are the compiler's certificates, which
`tests/certificates.py --programs`, a checker that shares nothing with the compiler and is not itself proved, checks in
CI at every push: a removal without one fails it. It counts them again in the programs of the corpus test. When the test had 1130 of them: 2761 checks removed
(2274 of an index, 152 of a divisor, 250 of a shift's count, 85 of a `pop()`) and 6389 ranges narrowed, each with its certificate. What a certificate does not say (that a fact holds where it is used) is then tested,
not proved: `tests/relations_test.py`, and `tests/corpus_test.py --assert-ranges`.

How much that is, in plain figures (`tests/formal/corpus.txt` has them all). Of the 1789 programs of
`tests/cases`, 729 have every function in the slice and every raise set and frame placement verified, 702 of
them given the compiler's word for some opaque part and 27 without it. In the
others the theorems speak of a part of the program, with the rest as opaque parts. Over all 2136 test
programs, 122932 functions are accepted, 88746 of them with opaque parts, and 9494 are outside the slice; 31376
raise sets are verified and 91556 given the compiler's; 97291 frame placements are verified and 25641 given the
compiler's; none of either is not verified. Of the programs about class
attributes, inherited generic classes and decorators, 502 functions were accepted and 76 left out when they came (not counted again since): mostly a
decorator's wrapper (27, a closure that captures a function value) and a class whose base is outside the slice.

## Plan

1. HIR semantics and type soundness, grown from this core: classes and fields, `T | None`
   and narrowing, exceptions and `finally` (done), then binding the exception and re-raising,
   fixed-width wrapping (as a rule of the lowering: done, `LowBits.v`), evaluation order.
2. The typed-HIR checker, extracted to OCaml and run on the compiler's HIR (done, as
   `snakehead-formal check`), and the slice grown until most of the test programs are inside it.
3. Escape-analysis safety, with a checker for the placements `--report=escapes` reports (done,
   `Escape.v`), and the reuse of a frame object's storage in a loop (done, `Reuse.v`).
4. The other HIR passes: definite assignment and raise sets (done, `Raises.v`),
   side-effect levels and `@noalloc` (done, `Effects.v`), unset fields (done, `Unset.v`), integers given
   back early (done, `Owner.v`), the shadow stack's frames (the rule, `Frames.v`; left: the generated C++
   in its terms), the ranges of ints (done, `Bounds.v` and `Ranges.v`),
   inequalities between ints and lengths, with calls (`Linear.v`, `Relations.v`; left: fields).
5. Soundness of type inference: when inference succeeds, the program it annotates is well typed
   (done, `Inference.v`: unannotated locals, list and dict displays, parameters from their calls,
   return types, class fields, nested functions; what is only compared is under "Type
   inference"), and a generic function's signature as one judgement (done, `Generic.v`; what a bounded
   parameter does through its bound is an opaque part).
6. The checker itself written in Rocq.
7. The parser.

## Building

`snakehead-formal` needs the compiler's dependencies and zarith, and no Rocq. `dune build` leaves it
out, and the compiler builds without zarith:

```
opam install ./snakehead-formal.opam --deps-only
dune build compiler/ocaml/formal/main.exe
```

The proofs need Rocq 9 and dune 3.21 or later. The CI has Rocq 9.2.1 with its standard library 9.2.0:

```
opam install rocq-core.9.2.1 rocq-stdlib.9.2.0
dune build --root formal
```

There is no `Admitted` and no axiom but Rocq's primitive floats and integers:
`tests/formal_proofs_test.py` builds the proofs, asks Rocq for the main theorems' assumptions, and
compares the extraction with the code `snakehead-formal` is built with (but for white space: another
Rocq 9 release may wrap its lines elsewhere). The CI runs it every night, and the gate below
(`proofs` and `formal` in `.github/ci/ci.py`).

`tests/formal_test.py --corpus --reasons` runs the gate on every test program, as many at a time
as the machine has cores, and lists why functions are outside the slice. After new programs came,
`tests/formal_test.py --lists` writes anew all the gate compares with, and the figures here; it fails for what no list may have (a rejection,
a claim that does not hold, a difference that is not named in the test).
