# The HIR as a framework for languages, dynamically typed ones first

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the direction is decided** (2026-12-28; SPEC.md, section 10); how is proposed, and nothing here is built. Its first part is the untyped HIR of 0.5 ([untyped-hir.md](untyped-hir.md)).

**The aim:** somebody with a dynamically typed language brings its parser, its rules and what its runtime has of its own, and gets the rest: types found where the program gives them, code compiled ahead of time where they are,
dynamic code with caches where they are not, a collector, closures, exceptions, generators, a REPL, a JIT when there is one. Python is the first such language, and stays the one all of it is measured by.

## In short

- **Made for dynamically typed languages.** They need the same things, and Snakehead's HIR has most of them because Python needs them.
- **A statically typed language can use it too** (decided, 2026-12-28): it is the case where every type is known and nothing is general. It pays for nothing dynamic: no box, no cache, no general form (section 4). One with raw memory, as C, may still do better
  to go to MIR by [frontend.md](frontend.md).
- **One HIR from dynamic to typed.** An operation whose types are known is a typed one; any other is the language's *general* operation, on boxed values. Both stand in one function.
- **A language is a set of rules, and a small runtime.** The HIR and the checker's machinery ask the rules what `a + b` is.
- **Today's HIR is where it begins.** It has a dynamic operation (`Dyn`), a box for any value (`Any`) and a way from each to typed code; what is Python's in it is moved out piece by piece.
- **Nothing is taken from Python for it:** the typed HIR of a Python program is the same after each step.

## 1. Where it stands among the others

```
Python ─┐                                               ┌─> C++
dynamic ┼─> untyped HIR ── types, by rules ──> typed HIR ┼─> register VM ── JIT ─┐
static  ┘        (untyped-hir.md)               (this)   └──────────────────────> MIR ──> LIR
C, mini-C++, a language with an interpreter in staged code ─────────────────────>  MIR
```

| a language | goes by | as |
|---|---|---|
| with values of any type in its variables | the HIR | types have to be found, or done without |
| static, with objects a collector owns (as Java, Go or TypeScript without its `any` have) | the HIR (section 4) | the object model, exceptions, closures and the back ends are what it needs |
| static, with pointers and layouts of its own (C, mini-C++) | MIR, by a `staged` interpreter | the HIR has no pointers, and would only be passed through |
| dynamic, but small, or odd in what it has | either | [frontend.md](frontend.md) asks less of it, and finds no types |

## 2. What dynamic languages share, and what they do not

| | shared: the framework's | each language's |
|---|---|---|
| **values** | a box with the value's kind in it; integers and floats unboxed in typed code; an object of the heap | which numbers there are (Python's int, a double alone); one nothing or two (`null`, `undefined`); what a string's items are |
| **operators** | a general form with a cache at each place; a typed form | what `+` does with each pair of kinds; what is true; what equals what |
| **objects** | fields at fixed places while an object's shape is known; a dict beside them where it grows | how a name is looked up: bases, a prototype, a metatable; what a missing name gives |
| **functions** | closures, captured variables, calls with places for a cache | how arguments meet parameters; `this`; whether too few is an error |
| **control** | exceptions, what runs on the way out, iteration, generators (which keep no stack) | what may be raised; what a loop asks of a value |
| **types** | inference, narrowing, unions, generic functions made into instances | which test narrows; whether a hint exists, and what it means |
| **refusal** | a place, a text, going on as dynamic code | whether a type that does not fit is an error, or slow |

Not in it: coroutines with a stack of their own, continuations, `eval` of text in the scope around it, classes changed while objects of them are in typed code beyond what dynamic code may do today.

## 3. An operation in its two forms

`a + b` in the untyped HIR is one node. What becomes of it:

| what is known | the typed HIR has |
|---|---|
| both types | the operation the language's rule names for them: an addition of ints, a call of `__add__` |
| nothing, or one | `general(add, a, b)`, on boxes, with a cache; its result is a box |
| what a recorded run saw (SPEC.md, section 10, "After 0.4") | a test, the typed form behind it, and the general one for the rest |

**A new language writes the general form alone.** It is a function in the language of the runtime, Python of the [`system` dialect](dialects.md) and what that may call:

```python
def add(a: Value, b: Value) -> Value:
    if a.is_number and b.is_number:
        return number(a.number + b.number)
    if a.is_string or b.is_string:
        return string(to_string(a) + to_string(b))
    ...
```

With the kinds of `a` and `b` known, the tests at its start are decided and what is left is the typed form: the specialiser of [frontend.md](frontend.md) does this for values, here it is done for types. So the rule of
[untyped-hir.md](untyped-hir.md), section 4, comes out of the general form, and the two cannot disagree. A language may still write a rule by hand, as Python's are: for the text of an error, or where a type says more than a kind does (`list[int]`). Then the
two are run against each other by a test.

## 4. Statically typed languages

**They are checked from the untyped HIR as well** (decided, 2026-12-28): one way in for every language, and one checker for all that it suits; another can be put in its place ([untyped-hir.md](untyped-hir.md), section 5). With the shared one a language brings rules, which name a typed operation for each pair of types and refuse the rest, and
no general form. It gets the machinery (inference of locals, generics, narrowing, messages) and all after it.

What its rules answer besides those that Python's do ([untyped-hir.md](untyped-hir.md), section 4):

| asked | why Python does not ask it |
|---|---|
| `declared(hint)`: the type that a written one means | its hints are expressions of Python; `int[]`, `List<? extends T>` are not |
| `choose(functions, args)`: which of several by one name | `@overload` is the only case, and takes the first that fits |
| `fits(type, type)`: by name, by structure, with variance | one answer, mypy's |
| `expects(form, type)`: what a literal, a lambda or a call takes from where it stands | the same machinery, asked less |
| `infers(place)`: whether a missing type is found or is an error: a local yes, a parameter no | always found where it can be |

What is checked *after* types (what may be borrowed, that a `switch` leaves none out, that a value is used once) is a pass of the language over the typed HIR (untyped-hir.md, section 6), not a second checker.

The typed HIR's JSON stays a door for tools and passes, not for languages.

**What a language says of itself: its mode.**

| | a type that is not known, or does not fit |
|---|---|
| **static** | an error, always. The general operation and the box cannot appear: a property that a pass can ask for and the verifier holds, `no-general` |
| **typed first** | an error, but in a module that is marked (Python: `# snakehead: dynamic`) |
| **dynamic** | the general operation |

`no-general` is also what a typed Python module has that uses no `Any`, so it is tried on Python before any other language.

**What the core needs for them that Python does not ask for**, and what there is of it:

| | today |
|---|---|
| integers of a width, that wrap or stop | the fixed types, `TFixed` |
| records held by value | value classes |
| a function chosen by its arguments' types | `@overload`, by rules of Python's own: becomes a rule |
| a reference that is never nothing, and one that may be | `T` and `T \| None` |
| interfaces, called through a table | `Protocol`'s wrapper, which allocates; a table in the class would not (S7) |
| conversions that are written, or silent | `Widen`, `ToFloat`; which are silent is a rule |
| arrays that hold their items side by side | `array`, for numbers alone |

These come into the core when a language wants them, not before; none of them changes what Python's programs become.

## 5. What is written for a language

| | how large, for a small language |
|---|---|
| a parser, and its tree to the untyped HIR, with names resolved | most of the work |
| the general operations: arithmetic, comparison, truth, attributes, calls, iteration. For a static language: its typed rules in their place | some hundred lines |
| which kinds of value it has, and how each is boxed: chosen from the runtime's, or an object of a class of its own | a table |
| its mode (section 4) | a word |
| its library | as it likes, in Python |
| hand-written rules, forms of its own (`own`) | only where wanted |

(The sizes are guesses until there is a second one.)

## 6. What has to leave today's HIR

`compiler/ocaml/src/hir/hir.ml` has 33 kinds of types, 48 of expressions, 25 of statements and 53 built-in operations. For languages with a collector and objects much more of it is common than for all languages:

| | stays, in the core | moves to Python's rules |
|---|---|---|
| types | numbers, str, list, dict, class, function, union, optional, generator, any | views of a dict, `Literal`, `Protocol`, exceptions' types, `frozenset` |
| expressions | constants, variables, calls, fields, closures, `and`, `or`, tests of a type, general operations | chains of comparison, formats, `super()` |
| statements | all but a few | `with`, unpacking with a star |
| built-in operations | containers, conversions of boxes | nearly all others: a name, facts (what it allocates, whether it raises) and a call of the runtime, as data and not as a case of the compiler |

**The core stays closed.** What moves out becomes data (a built-in with its facts) or a language's `own` form, which a rule turns into core forms before a back end sees it. So the back ends know the core and nothing else, and OCaml still names a
case forgotten there. The back ends written today go on; each move is held by the typed HIR's comparison or, where its form changes, by the C++ and the bytecode staying the same.

An operation says what it does (reads, writes, allocates, raises, keeps its operands), as built-ins do today. One that does not say is taken to do all of it: slow, and never wrong.

## 7. A language's operations in the back ends

**The back ends name no language.** What a rule answers is one of three, and the first two reach C++, the VM and MIR with no change there:

| | example | what is needed |
|---|---|---|
| 1. an operation of the core | adding ints, a call, an item of a list | nothing |
| 2. an operation of the language's own, declared as data | `===`, a table read through a metatable | the declaration below |
| 3. another shape of code | how a class is laid out, a call with too few arguments, a `switch` that falls through | a pass over the typed HIR that makes 1 and 2 of it. Only if none can: a new form in the core, in every back end |

**Half of 2 is there.** `Builtin` carries its facts, and one of the kind `Runtime` is a C++ function's name with them; the checker names 97 such functions, and the lowering has one case for them all. What is missing: the name is C++'s, the VM has a table of its own
(`compiler/ocaml/src/vm/natives.def`), and 52 other kinds are cases of the compiler.

An operation is declared once, by a name that is of no back end:

```python
@operation("js.concat", allocates="a str", raises=[])
@pragma.system
def concat(a: Value, b: Value) -> Value: ...
```

| part | from where |
|---|---|
| its meaning | the function's body, in the `system` [dialect](dialects.md): compiled to C++ with the program, to bytecode for the VM, expanded in MIR |
| a faster one by hand | `implemented(cpp="js::concat")`, `implemented(vm=...)`: beside the body, not in its place |
| its facts (allocates, raises, writes, keeps, waits) | **found from the body**; what the declaration says is checked against that |

- **The body is always there.** So an operation runs on every back end from the first day, and one by hand is tested against it on the same arguments.
- **A fact about code by hand is a promise nobody checks when compiling.** One that says "allocates nothing" and does would let an object be collected that is in use. So a build for tests watches it: a call that allocates, raises or writes where it said it would not
  stops the program with the operation's name. With no fact given, all of them are taken.
- **Python's own built-ins become declarations of this kind** (step 2 below), those with a form of their own (`print`, literals, checked conversions) last or never. The C++ made for them stays, letter for letter.
- **Names in the C++** come from the declaration (`js::concat`), so that the output stays readable. How a class or a function is named is the back end's, the same for all.

## 8. Order of work

| | step | done when | version |
|---|---|---|---|
| 1 | the untyped HIR, passes, Python's rules behind one interface | Python's typed HIR is the same | 0.5 |
| 2 | operations declared as data (section 7), one kind of built-in after another | the C++ and the bytecode are the same; an operation is added without a case in the back ends | open |
| 3 | **a second language, small and really dynamic,** general operations alone | its programs run on the VM and compiled; nothing in the core or the back ends names it | open |
| 4 | its rules from the general forms (section 3) | a loop over its numbers compiles to machine arithmetic, with no box | open |
| 5 | what 3 showed to be Python's still, moved out | | open |
| 6 | caches, recorded types, a JIT | serve both, with nothing written for either | with "After 0.4" |
| 7 | **a static language, small,** in the mode `static` | its programs compile with `no-general` held, and as fast as the same in typed Python | open; needs 1, not 3 |

**The second language decides whether this is a framework.** Before it, every "shared" above is a guess. Proposed: a part of Lua (without coroutines): it has one kind of table, metatables, closures, results in several, integers and floats, and it is
small enough to finish. JavaScript differs more (prototypes, two nothings, strings by UTF-16 units) and is a better third. (S1)

## Open

- **S1. The second language.** Lua's part, JavaScript's, or one made up for it.
- **S2. Kinds of values:** a fixed set that languages choose from (proposed), or some free tags in the box for each. The box is 16 bytes and its kinds are known to the collector.
- **S3. Two languages in one program:** do they share boxes and call each other directly, or only through a declared boundary? An exception and a nothing that crosses need an answer.
- **S4. Strings:** Python's is by characters. By UTF-16 units or bytes it needs a second type in the runtime, or an index that converts.
- **S5. Objects that grow:** what dynamic code has today is enough for Python's `x.new = 1`; whether it is fast enough where every object is a table is to be measured at step 3.
- **S6. The name** of the general operation, which is `Dyn` today and has Python's names in it.
- **S7. Interfaces** of a static language: the table of functions in the class, or beside the reference.
- **S8. Pointers:** whether the core ever gets them, so that a C-like language could come this way too. Proposed: no; the `system` [dialect](dialects.md) has them, and MIR.
- **S9. A checker that works another way.** The shared one goes through a function in the order it is written, and again where that was not enough. Types found by unification over a whole definition (ML, Haskell, Rust's locals) are another order of work: such a
  language names a checker of its own. Which of its parts could be shared is seen when one is wanted.
- **S10. `system` code that raises or allocates** says so and is then a call: how much of a language's general operations can be written in it, and whether the rest is ordinary Python of the runtime (slower to call, but with no facts to promise).
- **S11. Classes:** one layout for all languages, with a table of functions, or one that a language describes. Proposed: one, until a second language shows what it lacks.
