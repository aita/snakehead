# Hints as declarations, and unhinted code compiled faster

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed for 0.5, nothing built** (2026-12-27). That the mode comes is the owner's wish; its name, its rules and section 5 are **[Proposed]**.
Marks as in [separate-compilation.md](separate-compilation.md), which this goes with: **measured**, **read** (in the code at `d23feb18`), *est.*

**In short.** A module can say that its signatures are its hints and nothing else: `# snakehead: declared`. Each function is then checked alone against the signatures of the others, once, so the work can be split over
processes, repeated for one function after an edit, and done by package. No type is looked for outside a function's body; where the body does not settle one, the compiler asks. Code without hints stays as it is and gets faster by other means (section 5).

## 1. What a hint is today

- **In typed code a written hint is already binding**: a value of another type is an error, and no hint is dropped (SPEC.md 3.5: "Written hints are fixed"). What is dropped and loaded again are hints the compiler
  made itself: the solver's ([flow-types.md](flow-types.md), 4), the recorded ones of `snakehead annotate` (inferred again while they are unedited), and in dynamic code a bare `list` ([dynamic-speed.md](dynamic-speed.md)).
- **What hints do not do today is stop the search.** `Infer.has_gaps` asks for the program: one missing hint, or one `xs = []`, in any module, and the inference runs over all of it (**read**). Each run checks from the start to where the run before stopped. A generated program of 3,370 lines takes 0.74 s with its gaps and 0.08 s
  with the same hints fixed (**measured**, [types.md](../types.md), "Inference").
- **And a checked body still leaves marks elsewhere**: a class's fields come from its `__init__`, flags such as `hashed` and `printed` from uses, and state is in global tables. So today no function is checked by itself, hinted or not.

The mode is therefore not a stricter kind of typing. It is a promise that lets the compiler do less.

## 2. The mode

`# snakehead: declared` in a module, `--declared[=NAME,...]`, `build(declared=True)` or a list, through the one table of options ([source-options.md](source-options.md)).

| | rule |
|---|---|
| functions and methods of the module | every parameter and result has a hint. Left out as now: `self`, `cls`, `-> None` of `__init__`, what `object` or an overridden method gives, `__exit__`'s parameters |
| fields | hinted, or assigned in `__init__` from an expression whose type the signatures give (`self.n = n`, `self.p = load()`). `None` and an empty container need a hint |
| module variables | the same |
| locals, lambdas, nested functions | inferred, inside the body alone. `xs = []` takes its type from its first use in the body |
| a call | gives the called function's declared result; never tells the called function a type |
| a violation | an error at its place. Nothing is widened to `Any`, taken back or loaded again |
| a function nothing calls | checked and compiled like any other |

Every hint the mode asks for is named with what `snakehead annotate` would write. **`annotate` is the way in**: it infers once over the whole program and writes the hints; from then on they hold. In a declared module its record does not make them inferred again.

**What this gives the compiler.**

- **Signatures first, bodies after.** The shape of a unit follows from its declarations without looking into a body. So the shapes of all units can be made first, and then all bodies at the same time, in any order. (A `Final` constant's value and an `__init__`'s simple assignments are read with the declarations.)
- **An edit in a body never changes the shape**, so no user is built again. In separate-compilation.md, section 6 has nothing to do for such a unit but for generic functions.
- **One function is the grain of the cache**: its key is its text and the signatures it read.

What must be built for it: the body's checker without global marks (each body returns what it asks for: `eq_` of this class, an instance of that generic function; remedies T and G there), and restarts for partial types that begin at the function and not at the program.

**What it does not give**: the C++ compiler's time, and the whole-program analyses (effects, escape), which follow the rules of that note. For a program whose hints are complete today, the gain is the splitting alone, as it has no inference now.

## 3. Where the checker cannot settle a type

The owner's last line, **as read here** (to be confirmed): what can only be an `Any` is accepted as one, and the mode does not try to do better. In every other case where no type is settled it does not search on, but asks the programmer for one of three things.

| what is met | the error asks for |
|---|---|
| a name takes an `int` here and a `str` there | a union, `x: int \| str`, a variant in C++; or two names |
| an attribute or a method is wanted of classes with no common base | a `Protocol` with that member; or the union of the classes |
| a value of a union or an `Any` is used as one type | `isinstance()`, a `match` pattern, or `snakehead.types.narrow(T, x)` |
| data from outside: `json.loads()`, a dynamic module's result | nothing for the `Any` itself: `x: Any` is fine to hold and pass on; the test, where it is used |

- The use of an untested `Any` is an error in typed code already (SPEC.md 3.2), and is so here.
- Limits of today that such a program will meet: `Any` cannot be a member of a union of more than two, an `Any` cannot be given to a `Protocol` without being narrowed to a class first, `isinstance()` with a `Protocol` is not supported, and a `list[int]` does not go into an `Any` of typed code. The third row's advice must not name what is refused.

## 4. What is checked at run time

Between declared modules, and from ordinary typed ones: **nothing**, both sides were checked when compiled. A test is made only where a value of unknown type comes in: from dynamic code, a loaded module, `register=`, or by narrowing.

| declared | the test at the border (today's, **read** in SPEC.md 3.2 and [differences.md](../differences.md)) | cost |
|---|---|---|
| `int`, `float`, `str`, `bool`, `bytes` | the tag; `TypeError: expected int, got str`. An int for a `float` is converted | a compare |
| a class, `T \| None`, a union | the descriptor, by its ancestors; each member in turn | a few compares |
| `list[int]`, `dict[str, T]`, `set[T]` | each item, into a new container; what a call changed is given back at its end, and a change that would be lost is a `TypeError` | the length, at each call |
| `list[Any]`, `Any` | none | none |
| `Callable[[A], R]` | a wrapper that tests the result at each call | a wrapper, and a test a call |
| a `Protocol` | refused: narrow to a class first | |

The test is made by the side that has the unknown value, before the call, so a declared function has one body and no tests of its own. Code that crosses often with long lists should hold them by a hint on the dynamic side too (`xs: list[int] = []`), which then crosses by reference.

CPython checks no hint, so the `TypeError` is a difference; it is the one that dynamic code has now.

## 5. Unhinted code, faster

Ways that change no result come first. All keep to one rule: **the types do not depend on what was built before, on the profile, or on time spent.**

| | way | gain | what it costs |
|---|---|---|---|
| a | **Restarts by component**: a group of unhinted functions that call each other is settled by itself, callees first, with the cap of runs its own (S6b, not built) | R records take R runs over the program now; then over their group. *Est.*: large where gaps are many and apart, none in one knot | the first use of an empty container may be met in another order: `tests/reuse_test.py`'s comparison over all programs, and a rule where two orders differ |
| b | **No runs: a worklist.** An instance knows which records it read (the reuse between runs needs it already). When one changes, only its readers are checked again | the way down to the stopping point, repeated each run, is saved | the largest change to `Implicit`. What an instance left in tables must be taken back, which reuse avoids now by not keeping such instances |
| c | **Keep what was found**: the result of a component, by the text of its functions and the types its callers and callees give | an edit infers its own component | the format of separate-compilation.md. An old result may be reused only under an equal key; as a first guess for changed code it could settle on other types than a build from nothing |
| d | **Units**: inference ends at the package's border | the libraries', and work in several processes | the same note, section 6: instances in place of joined signatures |
| e | **Dynamic code: fewer loads.** Each round of new `Any`s loads the program again. First let a hint and an `Any` meet by a conversion with a test, where the solver's set proves the type (flow-types.md, 9, item 1); then take the solver's types first | not known. Without that rule the solver first took 6.1 s for 4.9 (**measured**, there) | a rule of the checker; tests at run time where the hint was refused before |
| f | **`snakehead annotate`** and the mode of section 2, module by module | inference is gone for them: 0.74 to 0.08 s in the example above | hints in the source |

Not proposed:

- **Give up after a time or a number of loads and take `Any`**: the program would be slower at run time by an amount nobody chose. The limits that exist count rounds, not time, and stay.
- **Fewer types in dev than in release**: what is tested would not be what ships.
- **Types from a function's body alone, without its callers**: in `def f(a, b): return a + b` it gives neither a type nor code.

**Order**: count first, with `SNAKEHEAD_INFER_STATS` and `SNAKEHEAD_FLOW_STATS`, on the measuring session's programs with their hints taken out: how many runs and loads, and whether the time is in the runs, the last check or the loads. Then a, c with the unit cache, and e if the loads
are the time. b only if a leaves large components.

## 6. Beside the modes there are

| | a parameter without a hint | its type from | an `Any` | generated code |
|---|---|---|---|---|
| ordinary | inferred, else an error | its callers | where written; narrowed before use | |
| `dynamic` | inferred, else an `Any` | its callers | used freely, tested when it runs | |
| **`declared`** | **an error** | **its hint** | where written; narrowed before use | that of an ordinary module with the same hints |
| `--pedantic` | a level of warnings over any of them | | `untyped`, `unchecked-any` in dynamic code | never changed (R3) |

- **It is not `--pedantic`**, whose rule R3 is that no inference and no code changes, and which finds likely faults. `declared` changes how types are found. The two combine; in a declared module `untyped` and `unchecked-any` have nothing left to report, since both are its errors.
- **It is not a second typed mode**: an ordinary module whose hints are complete compiles to the same C++ with the word and without. That is its test, as `tests/marker_test.py` is the marker's.
- **`declared` with `dynamic`** on one module is an error of two words that contradict each other. A program mixes modules of the three kinds freely. `--declared` alone takes the program's own modules, not `stdlib/` and installed packages; a module's own `# snakehead: dynamic` stands against it.
- **A declared body that calls an unhinted function** is allowed: it gives that function a type as any caller does, and waits for its result. `snakehead check --show-inferred` lists such calls, as each takes a body out of what can be checked alone.
- Should the mode become the default for packages that others use? Later: it answers the hint that separate-compilation.md, section 12, item 1, has to ask for.

## 7. Steps

1. The word, its errors, and `annotate`'s hints held (the rules of section 2, by today's checker). Useful at once: it says where a program leaves the types open. Test: the same C++ as without the word; each rule with a rejected program.
2. No inference for declared modules, though another module has gaps. Small, and the first gain in mixed programs.
3. Partial types that restart at the function; bodies that leave no marks. The hard step (*est.*: it touches most of `check.ml`'s tables), shared with step 1 of separate-compilation.md.
4. Bodies in several processes, and the cache by function.
5. Section 5's ways, by the counts.

## 8. To decide

1. Section 3's reading, and whether the third row should offer `narrow()` beside `isinstance()`.
2. The name: `declared` (proposed), `typed` (which the REPL's `--typed` has for something else), `strict-hints`.
3. Private functions (`_name`) and results: hinted too (proposed, or a body waits for another), or left to inference inside the module.
