# Hints: what they bind, an option that ignores them, and unhinted code compiled faster

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed for 0.5; built is section 1's rule on conflicts, for 0.4** (2026-12-27). **[Decided]** by the owner: no `Any` is forbidden, inference is not cut off, and where no one type fits a variant or a Protocol is inferred before anything is asked.
An option that trusts hints, `--trust-hints`, was planned and is **dropped** (2026-12-28; section 2). The rest is **[Proposed]**.
Marks as in [separate-compilation.md](separate-compilation.md), which this goes with: **measured**, **read** (in the code at `81f040db`), **run** (a small program through `snakehead check` of that commit), *est.*

**In short.** A hint that a programmer wrote in full is already trusted, in typed and in dynamic code: no mode drops it or tries another type. What is slow is something else: **one gap in one function has the hinted functions checked again too**, once for each restart. Leaving them out changes no result, so it needs no option and
should come for every program. A conflict with a hint that the compiler can see is an error, in dynamic code too since 0.4 (section 1). Code without hints gets faster by other means (sections 4 and 5). An option that ignores hints is section 7; what inference does for an `Any`, section 8.

## 1. What a written hint is today

| hint | typed code | dynamic code |
|---|---|---|
| written in full (`n: int`, `-> str`, `x: list[int]`) | **never dropped, never retried** | **never dropped, never retried**: the names made `Any`s are those without a hint (`Anys.has_hint`, `Anys.unhinted`; **read**) |
| written by `snakehead annotate`, unedited, with `snakehead.hints` beside the program | taken out and inferred again (`Infer.Record.strip`; **run**: `def g(a: int)` became `a: str` once the call gave a str) | the same |
| a type without its arguments (`xs: list`) | an error | left out, its items inferred; put back as a `list[Any]` in the next load where that fails (`Bare_hints`) |

A field is in that set by its name alone, for all classes: `.x` may stand among the `Any`s while `x: int` of a class stays an `int`, in the checked program and in the C++ (**run**).

Beside these, the REPL's prompt and a module loaded while a program runs take hints off, since CPython reads none there. What is found, dropped and tried again in all other cases is the compiler's own: the solver's hints and the inferred forms.

**A conflict between a hint and a value.** Typed code: always a compile error. `--pedantic` changes nothing in either: it only adds reports (rule R3 of [pedantic.md](pedantic.md)). Dynamic code, 60 small programs through `check`, and those it accepted on the register VM (**run**):

| in dynamic code | what happened before the rule below |
|---|---|
| the expression has a type of its own: a literal, `None`, a display, `f(g())` of a hinted `g`, an object of a known class; given to a parameter, a hinted local or module variable, a result, a default, a field of a hinted object, a `list[int]`, `dict`, `set`, `tuple`, `Callable`, `yield`. In a function that nothing calls too, and inside `try: ... except TypeError` | **a compile error**, as in typed code; it comes after some loads that make other names `Any`s in vain |
| **1. through a name without a hint**: `v = "a"`, then `f(v)`; a local, a parameter (`h("a")` with `f(v)` in it), a result (`f(g())` of an unhinted `g`), an operation's result (`"a" + "b"`), the item of a list; `return v` for `-> int`; `v = ["a"]` for a `list[int]` | accepted: `v` becomes an `Any`. A `TypeError` when it runs |
| **2. to an object or a function without a hint**: `p = P(1)`, then `p.x = "a"` or `p.m("a")`; the same of a dataclass; `g = f`, then `g("a")` | accepted: `p` becomes an `Any`. A `TypeError` when it runs |
| **3.** `setattr(p, "x", "a")` | the same |
| **4.** `x, y = "a", 2` where `x: int` | the same, though all of it is written there |
| **5. a bool for an `int`**, through a name that also holds ints | converted without a word: `True` prints as `1` ([differences.md](../differences.md)). A literal `True` is a compile error |
| **6. an int for a `float`**, through an `Any` | converted, and without the warning `cpython-diff` that a literal gives; mypy allows it, so it is a difference and no conflict |
| **7. a method that overrides one with other hints** | accepted, where typed code refuses it |
| 8. `annotate`'s unedited hints | the hint gives way: it is inferred again (above), in typed code too |

No conflict was found that passes without a test: 1 to 4 all end in `expected int, got str` or its like. The hint is never the one that gives way but in 8.

### A conflict that the compiler can see is an error

**[Decided]** by the owner: what conflicts with a hint is an error, always and in 0.4 if the work is small (but for None in dynamic code: below). It was: **built for 0.4** (2026-12-27, `semantic/hint_conflicts.ml`, branch `claude/04-hint-conflicts`), about 200 lines, with the solver's sets as they are. The rule for dynamic code:

- **A compile error where no type that the value can have fits the hint.** What it can have is what the checker knows, or the solver's set for that expression when it is closed (flow-types.md, 10, has it by place). That takes in 1 to 4, and 5 where the name holds only bools. The error names the hint and where the value comes from.
- **A test when it runs where some type fits and some does not**, or the set is open (`v = 1`, later `v = "a"`; `json.loads()`): a `TypeError`, as now.
- **None is let through**, **[Decided]** by the owner on 2027-01-01, for dynamic code alone: where it is one of several things that the value can be, where nothing is known of the value, and where it
  is written (`def f(p: P = None)`, `self.p: P = None`, `f(None)`, `return None`, a name that is never anything else). The hint is read as `T | None` in the next load of the program (`semantic/wider_hints.ml`), and the use raises what CPython raises. Of a value
  that is None or a str where an int is expected the str is still the error. Typed code is as it was, and so is a function of dynamic code that can reach its end without returning the value that its hint says.
  **What it costs**, accepted by the owner on 2027-01-01: in a program that loads modules while it runs, a module may put a None into any list that it can reach, so an item of a `list[int]` that a method with the hint `-> int` gives is an `int | None`, which its caller tests, also where no None ever comes. `bench/loading/ops.py` (microseconds for 1,000 calls) on the register VM: an item read 6.4 before and 7.0 to 7.2 now, `append()` and `pop()` about 15 both; in C++ of a release build 1.02 and 1.05. A method that gives a `str`, whose result is compared, takes about a third more on the VM (10 and 13).
- 6 stays a conversion, with the warning where all types are ints. 7 becomes an error, as mypy has it. 8: an unedited hint is the compiler's own guess; if it is to bind too, `annotate` writes no record.
- The error must not come from a name having been *made* an `Any`: the set decides, not the order of loads.

**What is built**: an argument to a function, a method or a class's `__init__`, a result, an assignment to a hinted variable or field, and `p.x = v`, `p.m(v)` of an object without a hint. Also inside `try: ... except TypeError`, and where the line is never reached: a literal is refused there too. Not where a test of the value that the flow does not read may keep the place from running (`if type(v) is int: f(v)`), here or in a caller: a conflict
is looked for again with every name in such a test taken as anything. A helper that raises for the value (`need(v)`, then `f(v)`) is not seen as one. A name that the program hinted `Any` is the way out; it is
always tested when it runs. **Still found only when it runs**: `g = f; g("a")`; `setattr()`; `x, y = "a", 2`; a dataclass's field through an object without a hint; the items of a list, dict or set; the bool for an int, the override (7), and all of a program that the solver leaves alone.

**Measured**: none of the 2,813 programs under `tests`, `docs/examples`, `bench`, `demos`, `stdlib` and `compiler/python` is refused for it, as written or with `--dynamic`; nor is any of 3,198 variants of the tests' programs from which half of the hints were taken out at random. So the sets were too narrow in none of them.

## 2. No option that trusts hints

`--trust-hints` was to make hints binding, for speed. It is dropped, as nothing is left for it to switch on:

- hints written in full bind already, and section 1's rule on conflicts holds for every program;
- the hints of `annotate` stay as written once the file `snakehead.hints` is gone (**run**), and an edited one always does. If that is wanted, a switch of `annotate` that writes no record;
- a bare `list` taken as `list[Any]` at once would be a slower program for one load less;
- checking a hinted function by itself needs no promise from the programmer: see below.

**What is slow, and can go.** `Infer.has_gaps` asks for the program: one missing hint, or one `xs = []`, in any module starts the inference, and each of its runs checks every reached function, hinted ones too; only the instances of unhinted functions are kept between runs. **Measured** with the compiler of `81f040db` on 500 functions
with every hint and no gap (7,000 lines), and beside them functions that each have one `xs = []`:

| gaps | runs of the inference | seconds in them (CPU) | `check`, user seconds |
|---|---|---|---|
| 0 | 0 | 0 | 0.47 to 0.50 |
| 1 | 2 | 0.11 to 0.18 | 0.57 to 0.77 |
| 10 | 11 | 0.55 to 0.64 | 1.0 to 1.1 |
| 40 | 41 | 2.0 to 3.4 | 2.5 to 4.2 |

(Three runs each on a shared machine, one generated program; the compiler built with OCaml 4.14 from a copy in which the few library functions it lacks were written out, so the seconds are to be compared with one another only.) Nothing in those 500 functions can change between the runs.

So, for typed and dynamic code alike:

1. **A function whose signature is written, that has no gap in its body and reads or calls nothing without a type, takes no part in the inference.** It gives no evidence and gets none. The table's upper bound for this program is the whole third column.
2. **A gap in the body of a function whose signature is written** (`xs = []`) is settled by checking that function again, not the program: all of the gaps above are such.
3. **A hinted function that calls an unhinted one** stays in: its call is evidence. What it takes part in is that group's inference and no other's.
4. **Checking such functions in any order, in several processes, and keeping each one's result** by its text and the signatures it read. Possible without a promise too, but not yet: a checked body leaves marks elsewhere (flags such as `hashed` and `printed`, instances of generic functions, tables of the process). They have to become the body's result first; see
  separate-compilation.md, remedies T and G. No figure is claimed for it.

1 and 2 must give the same C++ and the same errors for every program of the tests, or they are wrong.

## 3. What is checked at run time

Where both types are known: **nothing**, both sides were checked when compiled. A test is made where an `Any`, or a variant with members that do not fit, comes to a hint: from an unhinted name of dynamic code, a module whose hints are ignored, a loaded module, `modules` in `[exports]`, or by narrowing. These are today's tests, and none is to be added.

| the hint | the test at the border (today's, **read** in SPEC.md 3.2 and [differences.md](../differences.md)) | cost |
|---|---|---|
| `int`, `float`, `str`, `bool`, `bytes` | the tag; `TypeError: expected int, got str` | a compare |
| a class, `T \| None`, a union | the descriptor, by its ancestors; each member in turn | a few compares |
| `list[int]`, `dict[str, T]`, `set[T]` | each item, into a new container; what a call changed is given back at its end, and a change that would be lost is a `TypeError` | the length, at each call |
| `list[Any]`, `Any` | none | none |
| `Callable[[A], R]` | a wrapper that tests the result at each call | a wrapper, and a test a call |
| a `Protocol` | refused today: narrow to a class first. A test of the class against those known to conform is to be built (types.md names the hook) | a look-up |

The test is made by the side that has the unknown value, before the call, so a function with a written signature has one body and no tests of its own. Code that crosses often with long lists should hold them by a hint on the dynamic side too (`xs: list[int] = []`), which then crosses by reference.

CPython checks no hint, so the `TypeError` is a difference; it is the one that dynamic code has now. An int given to a hint of `float` becomes a float, also as now.

## 4. Where no one type fits

This is about names **without** a hint, in dynamic code.

**[Decided]** That there are `Any`s is unavoidable and no fault; where a type does not settle to one, inference can still say something; and it is not cut off. So the compiler goes down this list by itself, and a hint is what the
programmer writes where the result matters and is not good enough:

| | taken when | in C++ | |
|---|---|---|---|
| 1. one type, `T \| None`, a base class of the program | as today | the type | exists |
| 2. **a variant** | the solver's set is closed and has **2 to 4** members after classes with a base are joined | the `std::variant` of a written union; of classes alone, one pointer and a test of the class | the type exists; inferring it, no |
| 3. **a Protocol** | a parameter whose set is larger, or open because others may call the function, and whose body only calls methods and reads attributes that every class seen has with one signature | the template of a parameter that has a Protocol as its hint, an instance for each class | the type exists; making one from uses, no |
| 4. **an `Any`** | all else: open sets, more than four with no common form, computed names | the box, tested at each use | exists |

**It is inferred, never asked for first.** `check --report=types` prints which it was. A programmer who wants less than an `Any` writes a union or a Protocol, or tests with `isinstance()`, `match` or `narrow()`, which narrows a variant or an `Any` from there on.

**What the solver has, and lacks.** Its set is an upper bound, so a variant made of it never meets another type. Of are-we-fast-yet's 3,061 sets 112 have two to four types and 59 are open, and yet 454 of 1,933 names end as `Any`s (**measured**, flow-types.md, 9): most of those are not for want of a set. It does not follow generators,
`with`, most special methods, library functions that call back; and it solves nothing for a program with a host, `modules` in `[exports]` or loaded modules. There row 4 is what comes, unless it is taught. (With the solver first and its proofs used, 405 of 1,934: **measured**, flow-types.md, 10.)

**What the checker needs.**

- *For a variant*: the uses of a union that is not narrowed. Attributes, method calls and stores by member exist (`Check.of_each_member`, `union_store`), as do printing and most of `==`. Missing: arithmetic, order, indexing, iteration, truth, calls, and a member that lacks the operation (refused today, CPython's error at run time here). The result of `x + 1` is the join of the members' results, which may be a variant
  again, or past four an `Any`. Two operands of four members each are sixteen cases: past four cases the operation is done on boxes.
- *An `int` and a `float`* stay two members, as CPython keeps them apart, as in dynamic code now.
- *A container's items*: `list[int | str]` is another C++ type than `list[Any]` or `list[int]`, and does not go into them without a copy. An inferred variant is therefore taken for items only if every place the list reaches has the same set; else the items are `Any`s.
- *For a Protocol*: the members from the body's uses, and `Types.conform_error` for each class. A **stored** value of a Protocol is a wrapper object, another one at each conversion, so `is` and `isinstance()` would see it. A Protocol is therefore inferred for parameters of functions only, never for a field, a local or an item: those are a variant or an `Any`. Not
  for operators, whose Protocols are not built ([operator-protocols.md](operator-protocols.md)); not with a built-in type or a value struct among the classes; and an `Any` given to one has no way in, so such a call goes to a second body of the function, for `Any`s.
- *Fewer loads.* An inferred type that the checker cannot work with in some statement makes that **operation** one on boxes, not the name an `Any`. For an `Any` that the solver knows to be one type this is built (flow-types.md, 10); a variant is the same with a set.

**What it costs in compile time.**

| | front end | clang | |
|---|---|---|---|
| the solver | 1 to 18 ms for up to 1,600 lines (**measured**); at 100k lines unknown: it is over the whole unit and looks at a function again when a place grows | | to be measured |
| a variant | a use is checked once a member, at most four times | up to four branches a use; each new union is a type of its own, and each `list` or `dict` of one a new set of instances (*est.*: the dearer half, see S4 of [build-speed.md](build-speed.md)) | cap: four |
| a Protocol | the body is checked once | an instance a class | cap: past eight classes (a guess) an `Any` |
| an `Any` | least | least | slowest when it runs |

**And what it gains when it runs is not known.** Tests of the class steered by the solver's sets were built once and taken out: 0 to 2% ([flow-types.md](flow-types.md), 7), since the time was in what holds the values. Variants of numbers and strs should gain more than those of classes. Reading an `Any` as the one type that is proved gave 1 to 11% on most programs, and cost two of them 1 and 2% (flow-types.md, 10). So the variant is built first for locals, parameters and results, and measured before items and fields.

## 5. Unhinted code, faster

Ways that change no result come first. Leaving the hinted functions out (section 2) is before all of them. All keep to one rule: **the types do not depend on what was built before, on the profile, or on time spent.**

| | way | gain | what it costs |
|---|---|---|---|
| a | **Restarts by component**: a group of unhinted functions that call each other is settled by itself, callees first, with the cap of runs its own (S6b, not built) | R records take R runs over the program now; then over their group. *Est.*: large where gaps are many and apart, none in one knot | the first use of an empty container may be met in another order: `tests/reuse_test.py`'s comparison over all programs, and a rule where two orders differ |
| b | **No runs: a worklist.** (Built for code without `Any`s: [types.md](../types.md), "Records settled within a run".) An instance knows which records it read (the reuse between runs needs it already). When one changes, only its readers are checked again | the way down to the stopping point, repeated each run, is saved | the largest change to `Implicit`. What an instance left in tables must be taken back, which reuse avoids now by not keeping such instances |
| c | **Keep what was found**: the result of a component, by the text of its functions and the types its callers and callees give | an edit infers its own component | the format of separate-compilation.md. An old result may be reused only under an equal key; as a first guess for changed code it could settle on other types than a build from nothing |
| d | **Units**: inference ends at the package's border | the libraries', and work in several processes | the same note, section 6: instances in place of joined signatures |
| e | **Fewer loads of dynamic code.** The solver first, and an `Any` read as the one type it proves, are the default since 0.4 (flow-types.md, 9 and 10). Next: sets of two to four (section 4); then libraries that name attributes by computed names, open by themselves with the rest solved | are-we-fast-yet from 115 loads and 4.6 s to 89 and 3.5 s so far (**measured**); the 219 dynamic cases rose from 47 to 49 s. What is left is not known | section 4's work in the checker; more C++ for clang |
| f | **`snakehead annotate`**, module by module, with the hints kept (no `snakehead.hints`) | what is written is not inferred: 0.74 to 0.08 s for a generated program of 3,370 lines where all is (**measured**, [types.md](../types.md), "Inference") | hints in the source |

Not proposed:

- **Give up after a time or a number of loads and take `Any`**: the program would be slower at run time by an amount nobody chose. The limits that exist count rounds, not time, and stay.
- **Fewer types in dev than in release**: what is tested would not be what ships.
- **Types from a function's body alone, without its callers**: in `def f(a, b): return a + b` it gives neither a type nor code.

**Order**: count first, with `SNAKEHEAD_INFER_STATS` and `SNAKEHEAD_FLOW_STATS`, on the measuring session's programs with their hints taken out: how many runs and loads, and whether the time is in the runs, the last check or the loads. For typed code then a, and c with the unit cache; b only if a leaves large groups. For dynamic code e.

## 6. For separate compilation

- A public function with a written signature is the fast path there, in dynamic code too: its hints hold.
- A public function of dynamic code without hints, whose callers are not seen, has a Protocol from its body or `Any`s; a public class without hints has fields that are `Any`s. Typed code asks for the hint, as that note says.
- An unedited hint of `annotate`'s depends on callers, so a unit's shape would too. For a package that others use the record has to go, or its hints count as written.

## 7. Hints ignored: `--ignore-hints`

**[Decided]** by the owner: an option that does not trust hints and infers everything, and its name, `--ignore-hints`. **[Proposed]**: that it is one of two questions that do not depend on each other:

| | no type is found: an error | no type is found: an `Any` |
|---|---|---|
| **hints kept** | typed code (the default) | `# snakehead: dynamic` |
| **hints ignored** | **`ignore-hints`** | **`ignore-hints, dynamic`**, which is what `untyped` was to mean |

**Today** (**read**): there is no mode `untyped`, only the warning tag of that name (names of dynamic code left open; [pedantic.md](pedantic.md), 2.7), so the new word should not be `untyped`. Neither cell of the lower row can be had for a program. Hints are taken off in two places, both dynamic code: a module compiled to be loaded
(`snakehead build --lib --vm`, `Syntax.Loaded`), and in part at the REPL's prompt (`Dynamic.erase_hints`: containers and functions, not numbers, strs and classes). `tests/hints_out_test.py` takes them out of the source and compiles it with `--dynamic`: the fourth cell, by hand.

**What it does**: `# snakehead: ignore-hints` for a module, `--ignore-hints[=NAME,...]`, `build(ignore_hints=True)`. The hints of parameters, results and variables are taken out of the tree before anything reads it. What stays, as it is no hint or the program reads it:

- the fields of a dataclass, a `NamedTuple`, a `TypedDict`, a `Protocol`: CPython makes the class from them. (Their types too, in the figures below. Whether a dataclass's `x: int` is still tested is to be settled.)
- types that change the result: the fixed widths (`i32` wraps), `Final` and `ClassVar`. Ignoring `x: i32` would change what is computed, so a module that has one is an error with the option (proposed), or keeps those.
- `stdlib/` and installed packages keep their hints, as they do under `--dynamic`.

An `int` given to `x: float` then stays an `int`, as in CPython.

**Measured** (`check`, the 1,099 programs of `tests/cases` and `tests/corpus` that are no dynamic code and compile as they are; hints and type parameters taken out as `tests/hints_out_test.py` does; whether they then print the same was not looked at here):

| | accepted | user seconds, the 493 that all three accept |
|---|---|---|
| as written | 1,099 | 29.1 |
| hints ignored, no type an error | **493** (45%) | 30.9 |
| hints ignored, dynamic | **960** (87%) | 31.0 |

So in small programs (most of these are under a hundred lines) ignoring hints costs little time where it works. All 1,099 took 125 s in the last row for 56 s as written: those that do not settle are the dear ones. What settled a type and is gone, by the first error of the 606: a type argument that no argument gives (generic classes and functions, `T` itself), empty lists,
`None` first and something else later, functions given to `Callable` parameters, items or results of several types, `write` and other methods called by a Protocol.

**What it costs beyond that**: every function takes part in the inference, so section 2's gain is nothing; a unit's shape depends on callers and bodies, and at a package's border an unhinted public function is an `Any` or is specialised (section 6); section 1's rule on conflicts has nothing to apply to. It is part of every key.

**Who gains**: a program whose hints are wrong, or more general than what it does (`x: object`, `Sequence[float]` given ints), and a comparison of what inference finds with what was written.

## 8. An `Any` does not turn inference off

**[Decided]** by the owner: also where a name is an `Any`, or dynamic code is allowed, types are inferred, to make the code faster. The rule for it (**[Proposed]**):

- **To the checker a written `Any` stays an `Any`.** What may be done with it, the errors, the warnings and `--pedantic`'s reports are as without the types found. They are for the generated code alone.
- **What is proved is used without a way back; what is only likely is behind a test**, with today's general operation for any other value. A wrong guess costs a comparison and never a result.
- **No option for `Any` or dynamic code turns it off.** Running from source without inference over the program ([jit.md](jit.md), 9) stays an option of the run and not the default.

| | today | missing |
|---|---|---|
| the solver's sets | for a program that has dynamic code, is seen whole and names no attribute by a computed name (**read**, `Front`, `Flow`) | programs with a host, `modules` in `[exports]` or loaded modules; programs of typed code alone, whose written `Any`s have no sets; a library that computes names has it off for the whole program |
| a proved type | the **result** of an expression is read as its type where a type is wanted (flow-types.md, 10) | the **operands**. `def f(x: Any)`, called with an int alone, `n = x + 1`: `n` is an `int`, and the addition is still `dyn::add` on boxes (**run**) |
| a likely class | a test for each class that has the name, three lines of classes at most, then the method called directly (`Known_classes`): `o.go()` of an `o: Any` has it (**run**) | the VM; programs with threads; classes that the module does not import; choosing by the solver's set, tried and not worth it for classes (0 to 2%, flow-types.md, 7) |
| the value itself | a box of 16 bytes wherever the name is an `Any` | an `Any` whose set is one number type held as that number, a box made only where it leaves for an `Any` elsewhere |
| two to four types | nothing | section 4's variant, for the code even where the name was written `Any` |

For a **written** `Any` a proof must leave what the program can see as it is: the exact type (`True` is no `1`), identity of objects, and no copy of a list. Flow-types.md, 10, has those limits already. First of the missing: operands, since both halves exist and arithmetic on boxes was 7% of Havlak's instructions and operations by number 10 to 22% there and in DeltaBlue (**measured**, flow-types.md, 7, before section 10 of it).

## 9. Steps

1. **Hinted functions out of the inference, and gaps settled in their function** (section 2, 1 and 2). For every program, no option. Measured on the table above and on the measuring session's programs.
2. **Conflicts that the compiler can see are errors**: built (section 1). Left: the places listed there, and an error at once, without the loads in vain, where the value's type rests on nothing inferred.
3. **Variants inferred** for locals, parameters and results of dynamic code; the missing operations on unions. Measured: `Any`s left, loads, compile time with clang's, instructions. Then items and fields, if it pays.
4. **Protocols inferred** for parameters.
5. **Proved operands** of an `Any` as their types (section 8), and unboxed names; then the solver for typed programs with written `Any`s.
6. **`--ignore-hints`** (section 7): the rewrite of the tree is small, `hints_out_test.py` has the programs; the errors' texts must say that a hint was ignored.
7. Bodies that leave no marks (*est.*: it touches most of `check.ml`'s tables), shared with step 1 of separate-compilation.md. Then groups in several processes, and the cache by function.
8. Section 5's ways for typed code, by the counts.

## 10. To decide

1. The caps: four members for a variant, eight classes for a Protocol; guesses until step 3 has figures.
2. What `--ignore-hints` does with the types of dataclass fields and with fixed widths (section 7).
