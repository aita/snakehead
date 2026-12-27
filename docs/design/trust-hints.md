# `--trust-hints`, and unhinted code compiled faster

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed for 0.5, nothing built** (2026-12-27). **[Decided]** by the owner: no `Any` is forbidden, inference is not cut off, and where no one type fits a variant or a Protocol is inferred before anything is asked. That trusting hints is an option beside the modes, as `--pedantic` is, and no mode of its own,
is the owner's leaning. The name and the rest are **[Proposed]**.
Marks as in [separate-compilation.md](separate-compilation.md), which this goes with: **measured**, **read** (in the code at `81f040db`), *est.*

**In short.** `--trust-hints` says that a written hint is a declaration: it is never dropped or tried again, a value known to break it is an error, and a value that is not known is tested where it comes in. The option asks for no hint: a name without one is inferred as today. A function
whose signature is written can then be checked once, by itself; a package written so throughout, in parallel. Code without hints gets faster by other means (sections 4 and 5), which need no option.

## 1. What a hint is today

- **In typed code a written hint is already binding**: a value of another type is an error, and no hint is dropped (SPEC.md 3.5: "Written hints are fixed"). The recorded ones of `snakehead annotate` are taken out and inferred again while they are unedited.
- **In dynamic code** a written hint keeps its name's type too, and an unknown value is tested on its way in. But a statement that contradicts it is not an error: the module goes on, other names of the statement or of its callers become `Any`s, and the program is loaded again ([dynamic-speed.md](dynamic-speed.md), 2). So what stands in a hinted function
  can still change the types of functions elsewhere.
- **Hints do not stop the search.** `Infer.has_gaps` asks for the program: one missing hint, or one `xs = []`, in any module, and the inference runs over all of it (**read**), hinted functions too. A generated program of 3,370 lines takes 0.74 s with its gaps and 0.08 s with the same hints fixed (**measured**, [types.md](../types.md), "Inference").
- **And a checked body leaves marks elsewhere**: a class's fields come from its `__init__`, flags such as `hashed` and `printed` from uses, and state is in global tables. So today no function is checked by itself, hinted or not.

## 2. The option

`--trust-hints`, `# snakehead: trust-hints` for one module, `build(trust_hints=True)`; `--no-trust-hints` undoes the project file's. An option of a module, in the one table of them ([source-options.md](source-options.md)).

| | with the option |
|---|---|
| a written hint | holds, one that `annotate` wrote too: it is never widened, dropped or inferred again |
| a value known to be of another type, given to it | a compile error at its place, in dynamic code as in typed code |
| a value that is not known there (an `Any`, a variant with a member that fits) | dynamic code: a test when it runs (section 3), and no reason to change any name. Typed code: narrowed first, as now |
| a function whose parameters and result are written | checked against its signature alone. What its callers give is no evidence, and what is wrong in it changes no name outside it |
| a name without a hint, in a hinted function too | inferred as the module's mode has it. A local's type stays the function's own matter |
| a bare `list`, `dict`, ... in dynamic code | says the kind and not the items: the kind is trusted, the items are inferred as now |
| `x: Any` | trusted as well: the name is an `Any`, and the solver does not look for more |

**What the compiler gets from it.**

- **No load for the sake of a hint**: a contradiction ends the build instead of making `Any`s.
- **Written signatures cut the program apart.** What is left to infer is the groups of unhinted functions between them. Two groups that meet only at a written signature do not know of each other. A function with a written signature that calls no unhinted one is a group by itself; one that does waits for that group's result.
- **A function or a package hinted throughout** is checked once, function by function, in any order and in several processes. Its key is its text and the signatures it read. An edit in a body builds no user again, and a unit's shape follows from its declarations before any body is looked at.

The gain grows with the hints, function by function. A program without any gains nothing. `snakehead annotate` is the way to more of them.

**Most of this needs no option in typed code**: its hints bind already, so leaving hinted functions out of the inference and checking them apart changes no result there and should come for every program. What the option adds there is that `annotate`'s hints stay. In dynamic code it is what makes a hinted function's check independent at all.

**What must be built for it**: a body's checker without global marks (each body returns what it asks for: `eq_` of this class, an instance of that generic function; remedies T and G of separate-compilation.md), and partial types that restart at the function or the group and not at the program.

**What it does not give**: the C++ compiler's time, and the whole-program analyses (effects, escape). For typed code whose hints are complete today the gain is the splitting alone, as it has no inference now.

### Beside the modes and `--pedantic`

| mode | a parameter without a hint | a hint without the option | with it |
|---|---|---|---|
| typed (no word) | inferred, else an error | binding; `annotate`'s are inferred again | binding, all |
| `dynamic` | inferred, else an `Any` | its name keeps the type; a contradiction makes `Any`s of others | a contradiction is an error |
| `untyped` (hints are ignored; not in the compiler at `81f040db`) | an `Any` | says nothing | **does not apply** |

- **`untyped` and `trust-hints` on one module** contradict each other, and that is an error, as for any two such words (source-options.md, 1). Given for the whole program on the command line or in the project file, `--trust-hints` passes over the untyped modules without a word: a value from one of them is unknown, and is tested where it meets a trusted hint.
- **`stdlib/` and installed packages** are not touched by the program's option, as with `--dynamic`; a package's own comment counts for it.
- **Like `--pedantic`** it is a level laid over any typed or dynamic module, off by default, and it can refuse a program that runs without it.
- **Unlike `--pedantic`**, whose rule R3 is that no inference and no generated code changes: here both may. In dynamic code a name that a contradiction would have made an `Any` keeps its type, or the build stops; a hint of `annotate`'s is no longer found anew. Therefore it is an option of its own: `--pedantic` does not turn it on, and it is part of a build's keys.
  What it must not change is what an accepted program prints, but for the `TypeError` of section 3.
- **Together** they find different things: `--trust-hints` what contradicts a hint, `--pedantic` the names left open (`untyped`, the tag) and the untested uses of an `Any` (`unchecked-any`).

## 3. What is checked at run time

Where both types are known: **nothing**, both sides were checked when compiled. A test is made where an `Any`, or a variant with members that do not fit, comes to a hint: from an unhinted name of dynamic code, an untyped module, a loaded module, `register=`, or by narrowing. These are today's tests; the option adds none.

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

This is about names **without** a hint, in dynamic code, with the option or without.

**[Decided]** That there are `Any`s is unavoidable and no fault; where a type does not settle to one, inference can still say something; and it is not cut off. So the compiler goes down this list by itself, and a hint is what the
programmer writes where the result matters and is not good enough:

| | taken when | in C++ | |
|---|---|---|---|
| 1. one type, `T \| None`, a base class of the program | as today | the type | exists |
| 2. **a variant** | the solver's set is closed and has **2 to 4** members after classes with a base are joined | the `std::variant` of a written union; of classes alone, one pointer and a test of the class | the type exists; inferring it, no |
| 3. **a Protocol** | a parameter whose set is larger, or open because others may call the function, and whose body only calls methods and reads attributes that every class seen has with one signature | the template of a parameter that has a Protocol as its hint, an instance for each class | the type exists; making one from uses, no |
| 4. **an `Any`** | all else: open sets, more than four with no common form, computed names | the box, tested at each use | exists |

**It is inferred, never asked for first.** `check --show-inferred` prints which it was. A programmer who wants less than an `Any` writes a union or a Protocol, or tests with `isinstance()`, `match` or `narrow()`, which narrows a variant or an `Any` from there on.

**What the solver has, and lacks.** Its set is an upper bound, so a variant made of it never meets another type. Of are-we-fast-yet's 3,061 sets 112 have two to four types and 59 are open, and yet 454 of 1,933 names end as `Any`s (**measured**, flow-types.md, 9): most of those are not for want of a set. It does not follow generators,
`with`, most special methods, library functions that call back; and it solves nothing for a program with a host, `register=` or loaded modules. There row 4 is what comes, unless it is taught. (With the solver first and its proofs used, 405 of 1,934: **measured**, flow-types.md, 10.)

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

Ways that change no result come first. None needs the option, but f. All keep to one rule: **the types do not depend on what was built before, on the profile, or on time spent.**

| | way | gain | what it costs |
|---|---|---|---|
| a | **Restarts by component**: a group of unhinted functions that call each other is settled by itself, callees first, with the cap of runs its own (S6b, not built) | R records take R runs over the program now; then over their group. *Est.*: large where gaps are many and apart, none in one knot | the first use of an empty container may be met in another order: `tests/reuse_test.py`'s comparison over all programs, and a rule where two orders differ |
| b | **No runs: a worklist.** An instance knows which records it read (the reuse between runs needs it already). When one changes, only its readers are checked again | the way down to the stopping point, repeated each run, is saved | the largest change to `Implicit`. What an instance left in tables must be taken back, which reuse avoids now by not keeping such instances |
| c | **Keep what was found**: the result of a component, by the text of its functions and the types its callers and callees give | an edit infers its own component | the format of separate-compilation.md. An old result may be reused only under an equal key; as a first guess for changed code it could settle on other types than a build from nothing |
| d | **Units**: inference ends at the package's border | the libraries', and work in several processes | the same note, section 6: instances in place of joined signatures |
| e | **Fewer loads of dynamic code.** The solver first, and an `Any` read as the one type it proves, are the default since 0.4 (flow-types.md, 9 and 10). Next: sets of two to four (section 4); then libraries that name attributes by computed names, open by themselves with the rest solved | are-we-fast-yet from 115 loads and 4.6 s to 89 and 3.5 s so far (**measured**); the 219 dynamic cases rose from 47 to 49 s. What is left is not known | section 4's work in the checker; more C++ for clang |
| f | **`snakehead annotate`** and `--trust-hints`, module by module | what is written is not inferred: 0.74 to 0.08 s in the example above, where all is | hints in the source |

Not proposed:

- **Give up after a time or a number of loads and take `Any`**: the program would be slower at run time by an amount nobody chose. The limits that exist count rounds, not time, and stay.
- **Fewer types in dev than in release**: what is tested would not be what ships.
- **Types from a function's body alone, without its callers**: in `def f(a, b): return a + b` it gives neither a type nor code.

**Order**: count first, with `SNAKEHEAD_INFER_STATS` and `SNAKEHEAD_FLOW_STATS`, on the measuring session's programs with their hints taken out: how many runs and loads, and whether the time is in the runs, the last check or the loads. For typed code then a, and c with the unit cache; b only if a leaves large groups. For dynamic code e.

## 6. For separate compilation

- A public function with a written signature is the fast path there with the option or without; with it, in dynamic code too.
- A public function of dynamic code without hints, whose callers are not seen, has a Protocol from its body or `Any`s; a public class without hints has fields that are `Any`s. Typed code asks for the hint, as that note says.
- The option is part of a unit's configuration. A using unit's option says nothing of the used one's hints: those are trusted by what the used unit was built with, and a value that comes in is tested either way.

## 7. Steps

1. **Leave functions with written signatures out of the inference**, though others have gaps: typed code, no option. Test: the same C++ and the same errors for every program of the tests.
2. **The option**: `annotate`'s hints stay; in dynamic code a contradiction is an error, and a hinted function gives no evidence elsewhere. Tests: a program that is accepted prints the same with it and without; each rule with a program that runs and one that is refused; both words on one module; an untyped module beside it.
3. **Variants inferred** for locals, parameters and results of dynamic code; the missing operations on unions. Measured: `Any`s left, loads, compile time with clang's, instructions. Then items and fields, if it pays.
4. **Protocols inferred** for parameters.
5. Partial types that restart at the group; bodies that leave no marks (*est.*: it touches most of `check.ml`'s tables), shared with step 1 of separate-compilation.md. Then groups in several processes, and the cache by function.
6. Section 5's ways for typed code, by the counts.

1 and 2 are useful alone. The large gain for hinted packages is 5.

## 8. To decide

1. An option (written so here) or a mode; and its name, `--trust-hints`.
2. The caps: four members for a variant, eight classes for a Protocol; guesses until step 3 has figures.
