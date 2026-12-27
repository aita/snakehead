# `hinted`: hints as declarations, and unhinted code compiled faster

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed for 0.5, nothing built** (2026-12-27). **[Decided]** by the owner: that the mode comes, its name, and section 3's order (no `Any` is forbidden, inference is not cut off, a variant or a Protocol is inferred first). The rest is **[Proposed]**.
Marks as in [separate-compilation.md](separate-compilation.md), which this goes with: **measured**, **read** (in the code at `d23feb18`), *est.*

**In short.** A module can say that its hints are declarations: `# snakehead: hinted`. A hint then settles its name for good, no load is thrown away for it, and a function whose signature is written is
checked once, by itself. Names without a hint are still inferred, **as far as it goes: one type, else a small variant, else a Protocol, else an `Any`**. The mode forbids no `Any`, does not stop looking early, and refuses nothing for want of a type.
**Its speed comes from hints being binding and from sets of types being used as they are, not from searching less.** Code without hints gets faster by other means too (section 5).

## 1. What a hint is today

- **In typed code a written hint is already binding**: a value of another type is an error, and no hint is dropped (SPEC.md 3.5: "Written hints are fixed"). What is dropped and loaded again are hints the compiler
  made itself: the solver's ([flow-types.md](flow-types.md), 4), the recorded ones of `snakehead annotate` (inferred again while they are unedited), and in dynamic code a bare `list` ([dynamic-speed.md](dynamic-speed.md)).
- **What hints do not do today is stop the search.** `Infer.has_gaps` asks for the program: one missing hint, or one `xs = []`, in any module, and the inference runs over all of it (**read**). Each run checks from the start to where the run before stopped. A generated program of 3,370 lines takes 0.74 s with its gaps and 0.08 s
  with the same hints fixed (**measured**, [types.md](../types.md), "Inference").
- **And a checked body still leaves marks elsewhere**: a class's fields come from its `__init__`, flags such as `hashed` and `printed` from uses, and state is in global tables. So today no function is checked by itself, hinted or not.
- **What costs most is asking again.** In dynamic code the checker judges the compiler's own guesses: an error makes a name an `Any` and the program is loaded anew. The solver, which has the set of types of every name, takes 1 to 18 ms on programs of up to 1,600 lines; one load of
  such a program is about a seventh of its whole inference, and DeltaBlue took 36 (**measured**, flow-types.md, 4, 7 and 9).

So the mode is a promise about hints, not a stricter kind of typing.

## 2. The mode

`# snakehead: hinted` in a module, `--hinted[=NAME,...]`, `build(hinted=True)` or a list, through the one table of options ([source-options.md](source-options.md)).

| | rule |
|---|---|
| a written hint | holds, whatever comes. It is never widened, dropped or inferred again, one that `annotate` wrote neither |
| a value known to be of another type, given to it | an error at its place, as in typed code |
| a value that **may** be of another type (an `Any`, a variant with one member that fits) | converted there with a test when it runs (section 4). Not an error, and no reason to change any name. This is the rule flow-types.md, 9, item 1, asks for |
| a function whose parameters and result are written | checked once against its signature. What its callers give is no evidence, what it does tells no other function anything but its signature |
| a name without a hint | inferred by section 3. A bare `list` or `dict` is one of what inference finds, else of `Any`s, as in dynamic code |
| an `Any`, written or inferred | used without narrowing, each use tested when it runs, as in dynamic code. Who wants those found has `--pedantic`: `untyped` names the first, `unchecked-any` the second |
| an operation on an inferred name that some types of its set lack | CPython's error when one of those comes. Where all lack it, that too, and the warning `always-raises`: the program may mean to catch it |
| a function nothing calls | checked and compiled if its signature is written; else as today |
| a private function (`_name`) | needs no hints: it is inferred within its module, as any name without one (proposed to the owner, not objected to) |

**What this gives the compiler.**

- **One solving, one check.** Sets are found by the solver first, each body is checked with them, and no error leads to another load.
- **Written signatures cut the program apart.** What is left to infer is the groups of unhinted functions between them; two groups that meet only at a written signature do not know of each other, and can be done in two processes. With every signature written, each function is a group.
- **An edit in the body of a function with a written signature** builds that function again and no user of it. The shape of a unit whose public signatures and fields are written follows from its declarations alone, so all units' shapes can be made before any body.
- **The key of a function's result** is its text and the signatures it read; of a group's, those of its functions.

So the gain grows with the hints, function by function, and a program without any has the first point alone. `snakehead annotate` writes what was inferred, unions and Protocols too, and it then holds.

What must be built for it: the body's checker without global marks (each body returns what it asks for: `eq_` of this class, an instance of that generic function; remedies T and G there), and restarts for partial types that begin at the group and not at the program.

**What it does not give**: the C++ compiler's time, and the whole-program analyses (effects, escape), which follow the rules of that note. For a program whose hints are complete today, the gain is the splitting alone, as it has no inference now.

## 3. Where no one type fits

**[Decided]** That there are `Any`s is unavoidable and no fault; where a type does not settle to one, inference can still say something; and the mode does not cut off. So the compiler goes down this list by itself, and a hint is what the
programmer writes where the result matters and is not good enough:

| | taken when | in C++ | |
|---|---|---|---|
| 1. one type, `T \| None`, a base class of the program | as today | the type | exists |
| 2. **a variant** | the solver's set is closed and has **2 to 4** members after classes with a base are joined | the `std::variant` of a written union; of classes alone, one pointer and a test of the class | the type exists; inferring it, no |
| 3. **a Protocol** | a parameter whose set is larger, or open because others may call the function, and whose body only calls methods and reads attributes that every class seen has with one signature | the template of a parameter that has a Protocol as its hint, an instance for each class | the type exists; making one from uses, no |
| 4. **an `Any`** | all else: open sets, more than four with no common form, computed names | the box, tested at each use | exists |

**It is inferred, never asked for first.** `check --show-inferred` prints which it was. A programmer who wants less than an `Any` writes a union or a Protocol, or tests with `isinstance()`, `match` or `narrow()`, which narrows a variant or an `Any` from there on.

**What the solver has, and lacks.** Its set is an upper bound, so a variant made of it never meets another type. Of are-we-fast-yet's 3,061 sets 112 have two to four types and 59 are open, and yet 454 of 1,933 names end as `Any`s (**measured**, flow-types.md, 9): most of those are not for want of a set. It does not follow generators,
`with`, most special methods, library functions that call back; and it solves nothing for a program with a host, `register=` or loaded modules. There row 4 is what comes, unless it is taught.

**What the checker needs.**

- *For a variant*: the uses of a union that is not narrowed. Attributes, method calls and stores by member exist (`Check.of_each_member`, `union_store`), as do printing and most of `==`. Missing: arithmetic, order, indexing, iteration, truth, calls, and a member that lacks the operation (refused today, CPython's error at run time here). The result of `x + 1` is the join of the members' results, which may be a variant
  again, or past four an `Any`. Two operands of four members each are sixteen cases: past four cases the operation is done on boxes.
- *An `int` and a `float`* stay two members, as CPython keeps them apart: dynamic code's rule, not typed code's.
- *A container's items*: `list[int | str]` is another C++ type than `list[Any]` or `list[int]`, and does not go into them without a copy. An inferred variant is therefore taken for items only if every place the list reaches has the same set; else the items are `Any`s.
- *For a Protocol*: the members from the body's uses, and `Types.conform_error` for each class. A **stored** value of a Protocol is a wrapper object, another one at each conversion, so `is` and `isinstance()` would see it. A Protocol is therefore inferred for parameters of functions only, never for a field, a local or an item: those are a variant or an `Any`. Not
  for operators, whose Protocols are not built ([operator-protocols.md](operator-protocols.md)); not with a built-in type or a value struct among the classes; and an `Any` given to one has no way in, so such a call goes to a second body of the function, for `Any`s.
- *No second load.* An inferred type that the checker cannot work with in some statement makes that **operation** one on boxes, not the name an `Any`. This is what keeps it one pass, and is the hard rule to keep.

**What it costs in compile time.**

| | front end | clang | |
|---|---|---|---|
| the solver | 1 to 18 ms for up to 1,600 lines (**measured**); at 100k lines unknown: it is over the whole unit and looks at a function again when a place grows | | to be measured |
| a variant | a use is checked once a member, at most four times | up to four branches a use; each new union is a type of its own, and each `list` or `dict` of one a new set of instances (*est.*: the dearer half, see S4 of [build-speed.md](build-speed.md)) | cap: four |
| a Protocol | the body is checked once | an instance a class | cap: past eight classes (a guess) an `Any` |
| an `Any` | least | least | slowest when it runs |

**And what it gains when it runs is not known.** Tests of the class steered by the solver's sets were built once and taken out: 0 to 2% ([flow-types.md](flow-types.md), 7), since the time was in what holds the values. Variants of numbers and strs should gain more than those of classes. So the variant is built first for locals, parameters and results, and measured before items and fields.

## 4. What is checked at run time

Where both types are known: **nothing**, both sides were checked when compiled. A test is made where an `Any`, or a variant with members that do not fit, comes to a hint: from an unhinted name, dynamic code, a loaded module, `register=`, or by narrowing.

| the hint | the test at the border (today's, **read** in SPEC.md 3.2 and [differences.md](../differences.md)) | cost |
|---|---|---|
| `int`, `float`, `str`, `bool`, `bytes` | the tag; `TypeError: expected int, got str`. An int for a `float` is converted | a compare |
| a class, `T \| None`, a union | the descriptor, by its ancestors; each member in turn | a few compares |
| `list[int]`, `dict[str, T]`, `set[T]` | each item, into a new container; what a call changed is given back at its end, and a change that would be lost is a `TypeError` | the length, at each call |
| `list[Any]`, `Any` | none | none |
| `Callable[[A], R]` | a wrapper that tests the result at each call | a wrapper, and a test a call |
| a `Protocol` | refused today: narrow to a class first. In this mode a test of the class against those known to conform is to be built (types.md names the hook) | a look-up |

The test is made by the side that has the unknown value, before the call, so a function with a written signature has one body and no tests of its own. Code that crosses often with long lists should hold them by a hint on the dynamic side too (`xs: list[int] = []`), which then crosses by reference.

CPython checks no hint, so the `TypeError` is a difference; it is the one that dynamic code has now.

## 5. Unhinted code, faster

Ways that change no result come first. All keep to one rule: **the types do not depend on what was built before, on the profile, or on time spent.**

| | way | gain | what it costs |
|---|---|---|---|
| a | **Restarts by component**: a group of unhinted functions that call each other is settled by itself, callees first, with the cap of runs its own (S6b, not built) | R records take R runs over the program now; then over their group. *Est.*: large where gaps are many and apart, none in one knot | the first use of an empty container may be met in another order: `tests/reuse_test.py`'s comparison over all programs, and a rule where two orders differ |
| b | **No runs: a worklist.** An instance knows which records it read (the reuse between runs needs it already). When one changes, only its readers are checked again | the way down to the stopping point, repeated each run, is saved | the largest change to `Implicit`. What an instance left in tables must be taken back, which reuse avoids now by not keeping such instances |
| c | **Keep what was found**: the result of a component, by the text of its functions and the types its callers and callees give | an edit infers its own component | the format of separate-compilation.md. An old result may be reused only under an equal key; as a first guess for changed code it could settle on other types than a build from nothing |
| d | **Units**: inference ends at the package's border | the libraries', and work in several processes | the same note, section 6: instances in place of joined signatures |
| e | **One solving in place of loads.** Each round of new `Any`s loads the program again. Section 3's way: the solver first, its sets as they are (one type, a variant, a Protocol, an `Any`), and a hint that meets an `Any` by a conversion with a test. In `hinted` modules at once; for `dynamic` ones once it holds there | the loads after the first. The solver first **without** this took longer, 6.1 s for 4.9 (**measured**, flow-types.md, 9), and the two causes named there are the two that go: the `Any` that a hint refuses, and sets of two to four | section 3's work in the checker; tests at run time; more C++ for clang |
| f | **`snakehead annotate`** and the mode of section 2, module by module | what is written is not inferred: 0.74 to 0.08 s in the example above, where all is | hints in the source |

Not proposed:

- **Give up after a time or a number of loads and take `Any`**: the program would be slower at run time by an amount nobody chose. The limits that exist count rounds, not time, and stay.
- **Fewer types in dev than in release**: what is tested would not be what ships.
- **Types from a function's body alone, without its callers**: in `def f(a, b): return a + b` it gives neither a type nor code.

**Order**: count first, with `SNAKEHEAD_INFER_STATS` and `SNAKEHEAD_FLOW_STATS`, on the measuring session's programs with their hints taken out: how many runs and loads, and whether the time is in the runs, the last check or the loads. For typed code then a, and c with the unit cache; b only if a leaves large groups. For dynamic code e.

## 6. Beside the modes there are

| | a parameter without a hint | its type from | an `Any` | generated code |
|---|---|---|---|---|
| ordinary | inferred, else an error | its callers | where written; narrowed before use | |
| `dynamic` | inferred, else an `Any` | its callers | used freely, tested when it runs | |
| **`hinted`** | **inferred: a type, a variant, a Protocol, else an `Any`** | **the sets of the solver; a written hint is final** | used freely, tested when it runs | |
| `--pedantic` | a level of warnings over any of them | | `untyped`, `unchecked-any` in dynamic code | never changed (R3) |

- **Near to `dynamic`, and not the same.** `dynamic` permits: the module is first tried as typed code, and what fails is made `Any`, name after name, load after load; an error in one function can take the type of a name in another. `hinted` has the same operations on `Any`s, but hints and known types that contradict each other are errors, and
  one function's error never changes another's names. It includes the permission, so the two words together mean `hinted`. If section 5 e holds up, `dynamic` could take the same way, and only the treatment of contradictions would be left between them: the owner may then want one word less.
- **It is not `--pedantic`**, whose rule R3 is that no inference and no code changes. The two combine: `hinted` accepts an `Any`, and `--pedantic` beside it reports the names left open and the untested uses.
- **A module whose hints are complete** (no written `Any` used untested) compiles to the same C++ as an ordinary module and with the word. That is a test, as `tests/marker_test.py` is the marker's.
- A program mixes modules of the three kinds freely. `--hinted` alone takes the program's own modules, not `stdlib/` and installed packages.
- **SPEC.md** would change in 3.2: "`Any` only where it is written" and "unions only where written" get this mode beside dynamic code as an exception.
- **For separate compilation**: a public function without hints, whose callers are not seen, has a Protocol from its body or `Any`s, and a public class without hints fields that are `Any`s, in place of the error that separate-compilation.md, section 6, has for typed code.

## 7. Steps

1. **Hints bind**: the word; written and recorded hints fixed; an `Any` that meets a hint converted with a test; a body with a written signature gives no evidence elsewhere. What has no hint: today's inference, an `Any` where it fails. Test: the same C++ for complete hints; each rule with a program that runs and one that is refused.
2. **No inference for functions with written signatures**, though others have gaps. The first gain in mixed programs.
3. **The solver first** for these modules, one check, operations on boxes in place of reloads. Measured against flow-types.md's table (loads, seconds, names left `Any`).
4. **Variants inferred** for locals, parameters and results; the missing operations on unions. Measured: `Any`s left, compile time with clang's, instructions. Then items and fields, if it pays.
5. **Protocols inferred** for parameters.
6. Partial types that restart at the group; bodies that leave no marks (*est.*: it touches most of `check.ml`'s tables), shared with step 1 of separate-compilation.md. Then groups in several processes, and the cache by function.
7. Section 5's ways for typed code, by the counts.

1 and 2 are useful alone. 3 decides whether 4 and 5 are worth their work.

## 8. To decide

1. The caps: four members for a variant, eight classes for a Protocol; guesses until step 4 has figures.
2. Whether the word stays beside `dynamic` once both infer in the same way.
3. A **written** `Any` in this mode: used freely as an inferred one (proposed, with `unchecked-any` for who wants it found), or narrowed first as in typed code.
