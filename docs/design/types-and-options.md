# Types, hints and their options: two language modes

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided in its main lines, nothing built** (2026-12-30). The owner asked for the handling of types to be looked at again and the options put in order, with libraries and the build, judged **by how
clean the design is, not by what the change costs**. Section 12 has the owner's lines of that day, word for word; what rests on them is marked **[Decided]**, all else is **[Proposed]**, and section 13 lists
what is still open. SPEC.md and the other notes are not changed by this one (section 14 says what would change).

Read for it: `compiler/ocaml/src/syntax/options.ml`, `diag.ml`, `semantic/project.ml`, `cli/main.ml`; SPEC.md 3.1, 3.2, 3.5; [docs/options.md](../options.md), [no-hints.md](../no-hints.md),
[differences.md](../differences.md), [types.md](../types.md), [usage.md](../usage.md), [hosts.md](../hosts.md); [trust-hints.md](trust-hints.md), [source-options.md](source-options.md),
[pedantic.md](pedantic.md), [flow-types.md](flow-types.md), [separate-compilation.md](separate-compilation.md) (*SC* below), [loading.md](loading.md) with its section 13 as `claude/05-loading` has it, and
`check-cache.md` of `claude/05-check-cache`, which is the mechanism under section 10. The findings of `claude/05-infer-compat` (results that differ in typed code and not in dynamic code) are used as that
session reported them.

## 1. In short

Today the question "what does this hint do?" has eight answers and "what does a name without a hint do?" has four, chosen by the kind of module, by where the module is loaded, by a file beside the program
and by three options named after mechanisms (`dynamic`, `ignore-hints`, `open-containers`).

**[Decided]** There are **two language modes**, and every module is in one of them:

- **`snakehead`**: a statically typed language over Python's grammar. Every name has a type, written or inferred. A value that does not fit **fails the build**. A `TypeError` for a hint comes as the program
  runs only where no build could decide: at the border to what is bound later (a module that is loaded, a plug-in, a host) or to a module of the other mode. An integer literal takes the type of its place.
- **`python`**: CPython's behaviour. A hint is a comment, a name takes any value, nothing is converted, and no `TypeError` comes from a hint. Types are still inferred, for speed alone, and cannot be seen. The one exception to "nothing is converted" is an int literal that it gives to a `snakehead` module's `float` parameter (section 6).

A module says its mode in its text; a build only gives the default (`snakehead`) to files that say nothing. What is typed in the REPL has a mode of its own (`python` unless told); a module that it loads runs in the
mode it was built in, as everywhere (section 9). Options of speed and of diagnostics change no meaning.

`dynamic`, `ignore-hints`, `open-containers`, `--open-exports`, `repl --typed`, the record `snakehead.hints`, the warning `any-container`, and the special rules for hints at the prompt and in loaded modules go
(section 11).

## 2. What there is today

### 2.1 What a written hint does: eight answers

| | Where | What `n: int` or `xs: list[int]` does |
|---|---|---|
| 1 | an ordinary module | binds; every conflict is a compile error; an int for a `float` is converted (warning `cpython-diff`) |
| 2 | a module with `# snakehead: dynamic` | binds; a conflict that is seen is a compile error, another a `TypeError` as it runs; **but** a hint that the compiler can make no type of is dropped without a word ("hints that say nothing", no-hints.md); a bare `list` is a `list[Any]` or what its uses agree on, where 1 refuses it |
| 3 | the REPL's prompt | hints of numbers, strs and classes are tested; those of containers, functions and type parameters say nothing (`repl --typed`: as 1) |
| 4 | a module loaded while the program runs (`vm --module`) | not checked, neither when it is compiled nor at a call |
| 5 | a hint that `snakehead annotate` wrote, with `snakehead.hints` beside the program | gives way: it is inferred again when the calls change. The same text in a file without the record binds |
| 6 | a container of a module that `build(register=...)` names, under `--open-containers` (`claude/05-loading`) | read as `Any`; the module's other hints bind |
| 7 | a module under `--ignore-hints` (decided 2026-12-28, not built) | taken out before anything reads it; dataclass fields and fixed widths not settled |
| 8 | a stub of a host's API, a `cdef` of `snakehead.ffi`, `i32` and its like, `Final`, `ClassVar`, a dataclass's fields | not a claim at all: it chooses the layout, the C type, or what is computed (`i32` wraps) |

### 2.2 What a name without a hint does: four answers

| | Where | What `setting = 80` and later `setting = "eighty"` does |
|---|---|---|
| 1 | an ordinary module | the inferred type binds as a written one would: a compile error (`expected int, got str`). Ints and floats that meet are an error; an inferred `float` converts an int. A function that nothing calls is not compiled (warning `never-called`, or an error) |
| 2 | a dynamic module | one type, else a union, else an `Any`; an int that reaches a float stays an int |
| 3 | a registered module of a program that loads modules, for a container without a hint | the **whole module** is compiled as dynamic code (warning `any-container`), and so is a typed module that then fails; "if nothing helps the program is compiled as before, with a note" (loading.md, 13): what the program does depends on which attempt compiled |
| 4 | a loaded module, the REPL's prompt | an `Any` |

### 2.3 The options and words that touch types

| Word | Where it is said | What it answers |
|---|---|---|
| `dynamic` | comment, `--dynamic[=NAME,...]`, `build(dynamic=True or [...])` | 2.1 row 2 and 2.2 row 2 together, and that a written `Any` may be used without narrowing, and that bare generics pass |
| `ignore-hints` | comment, `--ignore-hints[=NAME,...]`, `build(ignore_hints=)` (not built) | 2.1 row 7; with `dynamic` a fourth cell of a table of its own (trust-hints.md, 7) |
| `open-containers` | `--open-containers[=NAME,...]`, `build(open_containers=)` (`claude/05-loading`) | 2.1 row 6 |
| `--trust-hints` | dropped, 2026-12-28 | nothing was left for it |
| `snakehead.hints` | a file that `annotate` writes | 2.1 row 5 |
| `repl --typed` | the command | row 1 in place of row 3 |
| `int=big\|native\|64\|32`, `no-bigint` | comment (a demand in an imported module), command, `build(int=, bigint=)` | what `int` is; `no-bigint` is `int=native` said twice |
| `pedantic`, `no-pedantic` | comment, command, `build(pedantic=)` | errors for `always-raises`, `unused-ignore`, `untyped`, `unchecked-any` |
| `TAG-warnings=error\|warn\|off`, `no-TAG-warnings` | comment, command, `warnings(tag="...")` | one tag: `cpython-diff`, `cpython-may-diff`, `always-raises`, `unused-ignore`, `untyped`, `unchecked-any`, `any-container`, `never-called` |
| `# snakehead: ignore[TAG]` | a line | that line |
| `build(register=True or [...])`, `refuse=[...]` | the project file | what a host or a loaded module reaches by name; which modules a loaded one may not import |
| `host_threads`, `host_shares` | `build(...)`, command | threads of a host; not about types, listed since the request names the host's options |
| `host_enters` | `build(host_enters=True)`, `--host-enters` (`claude/thread-overhead`, docs/hosts.md) | that the host uses the objects of a program with threads only inside its entries and by handles; not about types |
| `--open-exports` | the command (`claude/05-loading`, `dd95daac5`) | 2.2 row 3 only when asked for, in place of by itself |
| `check --show-inferred`, `annotate [--diff\|--check]` | commands | show or write what inference found |
| `threads=racy` | comment, command | no locks; changes results, not about types |

## 3. What is wrong with it

1. **The same text means different things by where it stands.** `def f(n: int)` is checked in a module of the program, not in the same module compiled to be loaded, half at the prompt. A hint in a file is a
   contract or a guess by whether another file lies beside it (2.1 row 5).
2. **Inference can be seen.** In an ordinary module an inferred type refuses a program that CPython runs, and converts values that CPython keeps (the int in a `deque` that held floats, the bool that becomes `1`:
   the cases `claude/05-infer-compat` collects under "differs: typed"). Nobody wrote the type that does it, and nothing says that the module is in another language than Python.
3. **`dynamic` is four switches under one name**: no type found is an `Any` and no error; an unhinted int stays an int; a written `Any` needs no narrowing; hints that the compiler cannot read are dropped. None can
   be had without the others, and the first three are not about the module at all but about names that have no hint.
4. **The unit is the module where the fact is the name.** One list without a hint makes a whole module dynamic (2.2 row 3); one function that needs two types makes the programmer mark the file.
5. **Three options answer one question**, "does this hint bind?": `dynamic` (not if it says nothing), `ignore-hints` (none), `open-containers` (not a container's, in registered modules). Their products are tables
   that the notes have to draw (trust-hints.md, 7; loading.md, 13: "with both, `--ignore-hints` leaves nothing for this one to do").
6. **An option that changes what a program does sits among those that only report.** `dynamic` has the scope of `pedantic` in `options.ml` (`Of_module`), yet a program gives other results with it.
7. **What the program does depends on whether an attempt compiled** (2.2 row 3's last clause), and on the order of loads where a name is *made* an `Any` (trust-hints.md, 1, had to rule that out for conflicts).
8. **Silent conversions are neither CPython's result nor an error.** An int given to a `float` prints as `2.0`, a bool given to an `int` as `1`. They head the list "What you will notice" of differences.md.
9. **Some hints are not hints** (2.1 row 8), and no rule says which, so every option that weakens hints has an open question about them (trust-hints.md, 10.2).
10. **Two spellings of one thing**: `no-bigint` and `int=native`; `no-TAG-warnings` and `TAG-warnings=off`; `build(bigint=False)` and `build(int="native")`.
11. **SPEC.md 3.1's baseline no longer describes the compiler.** "Every program the compiler accepts passes `mypy --strict`" holds for ordinary modules alone, and only of "the program with the inferred hints
    written in"; dynamic code, the REPL and loaded modules are outside it by construction.

## 4. Principles

- **P1. Two languages, each with one rule for what a program may do.** A `snakehead` module gives what CPython gives for the same text, or its build fails, or, at a border alone, a `TypeError` is raised for a
  value that a hint refuses; the one listed exception is section 6's literal. A `python` module gives what CPython gives. Neither goes on in silence with a value that CPython would not have. (The differences
  that are not about types, SPEC.md 8.1, are not this note's.)
- **P2. The mode is the module's.** It says in which language a text is read. It is no property of a build, a command or a way of running: the same module means the same compiled to C++, on the VM, in a
  library built beforehand, loaded as a plug-in and imported in the REPL (section 9).
- **P3. In `snakehead`, types bind when compiling and are not tested as the program runs.** A hint is the name's type; without one the inferred type is. Inside one build no test for a hint is left in the code.
- **P4. In `python`, inference cannot be seen.** It decides how a value is held and which code is written; never whether a program is accepted, and never a result. What it proves is used without a way back;
  what it only expects is behind a test, with the general operation beside it.
- **P5. One rule at every border**: a `snakehead` module's hints are tested where a value enters from a place that its build did not check. What is on the other side (a `python` module, a plug-in, a host)
  changes how much is known, not the rule.
- **P6. A hint is never dropped in silence.** In `snakehead` it is checked or it is an error that says why it cannot be; in `python` all of them are comments, by the mode and not by a case.
- **P7. An option answers one question, and its kind says what it may do.** *Meaning*: it may change what an accepted program does (`int=`, `threads=racy`). *Diagnostics*: it may refuse a program or report
  on it, and an accepted program is the same with it and without. *Build*, *profile*, *machine*: as source-options.md has them; they change how the code is made, not what it does. One spelling for each
  answer. The mode is none of these: it is the language.
- **P8. What a program means does not depend on where it is cut into units**, nor on the cache, the profile or the order of builds.

## 5. The two modes

### 5.1 What each accepts

| | `snakehead` | `python` |
|---|---|---|
| What it is | a statically typed subset of Python: an accepted program passes `mypy --strict` with its inferred hints written in (SPEC.md 3.1, as it is) | CPython's behaviour for every program of the language that Snakehead has |
| A hint (a claim, section 7) | the name's type | a comment. It may guide what the compiler expects, behind a test |
| A value that does not fit a hint | **the build fails**; no test is left in the program | accepted, as in CPython |
| A name without a hint | inferred (SPEC.md 3.5); where no one type, written union or base class fits, the build fails with the hint that settles it | takes anything. Held as what is proved, else as what was seen and widened, else a box; never an error |
| What inference finds | binds within the build | cannot be seen (P4) |
| `Any` | only where written; used without narrowing but for what line 19 of section 12 names, each use tested as it runs, a `TypeError` where the value does not fit | any name may be one; used freely |
| An int **literal** where a `float` is wanted | it is the float: `x: float = 0` holds `0.0` (section 6) | stays the int `0`; given to a `snakehead` module's `float` parameter it is the float (section 6) |
| An int **value** for a `float`, a bool for an `int` | the build fails (`write float(n)`, `int(flag)`); at a border a `TypeError`. Today it is converted | kept as it is |
| A bare `list`, an untyped decorator, a hint that cannot be checked | the build fails | accepted |
| A function without hints that nothing calls | has no type: not compiled, the warning `never-called` (as today) | compiled |
| Declarations (section 7): a dataclass's fields, `Final`, a host's stubs, `cdef` | as they say | as they say |
| A fixed width (`i32`) | wraps | the build fails: there is no result of CPython's to match |
| A `TypeError` for a hint as it runs | at a border (section 8), and where an `Any` or an `object` is used (line 18) | never for its own hints; at a `snakehead` module's border |
| `eval()`, what the language lacks | the build fails | the build fails |

All rows but "what it is" and the last are **[Decided]** (lines 2 to 4 and 6 to 11 of section 12).

- **Of today's**, `snakehead` is an ordinary module with section 6's rule for numbers, and `python` is `# snakehead: dynamic` taken to its end: there hints do not bind either, and no int becomes a float.
- **For a text that both modes accept, one thing differs**: an int literal in a float's place is a float in one and an int in the other, which shows where it is printed, in `type()` and in `//`.

### 5.2 Where the mode is said

- **[Decided]** The modes are part of the language's specification and are named `snakehead` and `python`. A module has its mode; what a build says is only the default for code that says none.
- **In the module**: the comment `# snakehead: mode=python` (or `mode=snakehead`) among its first lines. It is the place of record: a file read alone says what language it is in.
- **For files that say nothing**: `mode = "python"` in an `[[overrides]]` of the project file (`snakehead.toml`), for the modules its `module` names, then `mode` in `[build]`, then `--mode` of `check`, `build`, `run`, `vm`, `vm --module`,
  `test` and `prebuild`, then the default, **`snakehead`**. None of these can contradict a file.
  `--config build.mode=` stands for the `mode` of `[build]`, and has its place in this order.
- **The REPL**: `repl --mode=...`, and **`python`** where nothing is said: the prompt is where names are bound again by hand. What is typed is a module of that mode; `repl --typed` is `--mode=snakehead`.
  **[Decided]** A source that the REPL imports directly and that says no mode in its text is taken in the REPL's mode (the project file, where it names the module, comes first, as above).
- A library that was built beforehand, the standard library among them, has the mode of each of its modules in what is kept of it. An image of the VM says its mode.
- The mode is in the key of everything kept of a module (section 10); the tree as it was read, hints included, is the same for both and is kept once.

## 6. Numbers in `snakehead`: integer literals take the type of their place

**[Decided]** (lines 9 to 11, and 13 for names without hints): an integer literal is of the type of the place it is put in, as Go's untyped constants are; an int *value* given to a `float`, and a bool given to
an `int`, fail the build. In `python` every value stays what CPython makes it. The rules below spell that out and are **[Proposed]** where the lines do not reach.

**What a literal is here.** An *integer constant*: an int literal, or `+`, `-`, `~`, `+ - * // % ** << >> & | ^` and parentheses over integer constants alone, computed as Python computes it, with ints of any
size (`2**40 - 1`; `7 // 2` is `3`). A name is never one, whatever it was given: `N = 0` makes `N` an `int`, as a Go `var` is typed and unlike a Go `const`. `True` and `False` are no integer constants, and
`1 / 2` is a float by Python's own rule and needs none of this.

**The rule.** An integer constant has no type until it is put somewhere. Where its place wants a `float`, it **is** that float; where nothing is wanted, or an `int` can be had, it is an `int`.

| Place | `float` is wanted, so `0` is `0.0` |
|---|---|
| a variable or a field with a hint | `x: float = 0`; later `x = 1`; `self.w: float = 0`; a dataclass's `w: float = 0` |
| an argument, a default | `area(2)` of `def area(r: float)`; `def f(r: float = 1)`; by keyword too |
| a result | `return 0` in a function with `-> float`; `yield 0` for an `Iterator[float]` |
| an item | `xs: list[float] = [0, 1]`; `xs.append(0)`; `d["a"] = 0` of a `dict[str, float]`; `p: tuple[float, float] = (0, 0)`; nested alike |
| a display with floats in it | `[0, 1.5]` is a `list[float]` (today an error) |
| the branches of a conditional, `or`, `and` | `x: float = v if ok else 0`: each branch is put in the place by itself |
| **a name without a hint** | **[Decided]** `total = 0`, and elsewhere `total += price` of floats: `total` is a `float` and starts as `0.0` (today an error that says to write `0.0`). With ints alone, or alone: an `int` |
| a place whose type is a union or a type parameter | `int \| float`, `object`, `Any`: an `int`, since an int fits. `float \| None`, `float \| str`: a float. `T` bound by other arguments to `float` (`max(0, ratio)`): a float; bound by nothing else: an `int` |
| an overloaded function | the overload that takes an `int` first; one that takes a `float` if none does |
| a fixed width | `x: i32 = 5`: as today, an error if it does not fit |

- **Operators need no rule.** `x * 2`, `x + 1`, `x < 0`, `x == 0` of a float `x` are computed by Python's own rule for an int and a float, and give what CPython gives. So do `n * 1.5` and `n / 2` of an int
  *value* `n`: an operation is not a place.
- **Exact or refused.** The constant must be a float exactly (every int up to `2**53`, and those above that are); `x: float = 2**53 + 1` fails the build. A float never shows other digits than were written.
- **The other way is an error**: `n: int = 2.0`, though Go allows it; Python's `2.0` is a float that somebody wrote.
- **[Decided]** (2027-01-01, in place of the two lines below and of what section 8 says: 「暗黙な型変換の禁止はpedanticオプションに移す」) **An int value for a `float`, and a bool for an `int`, are converted; with `pedantic` they fail
  the build.** The measure is mypy `--strict`: what it lets pass is converted (「mypyが許すものは許す」), a bool for a `float`, an `f32` for a `float` and an
  `i32` for an `int` among it; what it refuses stays an error (an int for an `i32`, a `list[int]` for a `list[float]`). The list is in [language-modes-plan.md](language-modes-plan.md), 4.5. Proposed: as `pedantic` is of the build, a border converts as the program runs with it too, so that no result hangs on the option.
- **Before that**: **an int value for a `float`** (`x: float = n`, `area(len(xs))`, a `list[int]` for a `list[float]`): the build fails and says `float(n)`. **A bool for an `int`** (`n: int = flag`, `count(ok)`, `True` itself):
  the build fails and says `int(flag)`. `n + flag` and `sum(flags)` are operations and stay. An int for a `bool`: fails, as today.
- **At a border** (section 8), where the value comes as the program runs: an int given to a `snakehead` `float`, or a bool to an `int`, was to be a `TypeError`, and is converted since the line of 2027-01-01. There is no literal there, with one exception:
- **[Decided] A literal that a `python` caller gives to a `snakehead` `float` parameter** is converted to a `float`, where the compiler knows the callee: `geometry.area(2)` at a `python` prompt passes `2.0`. This is an
  exception to line 10's 「互換は 0 のまま」. An int *value* (`n = 2; area(n)`) stays a `TypeError`.
- **What is seen.** `x: float = 0; print(x)` prints `0.0` in `snakehead` and `0` in CPython and in `python`. That is this rule's meaning and the `snakehead` mode's one listed difference in what this note
  covers (SPEC.md 8.1 item 14, now of literals alone); the warning `cpython-diff` can name each place. The differences of today that came from converting values (the bool that printed as `1`, the int above
  `2**53` that lost digits) are gone.

## 7. Declarations that are not claims

A line with a colon is a **declaration** where CPython itself reads it or where it chooses what is computed, and a **claim** where it only says what the values are. The modes differ in what a claim does; a
declaration is what it says in both.

| Declarations | Claims: types in `snakehead`, comments in `python` |
|---|---|
| that a dataclass, `NamedTuple` or `TypedDict` has a field of that name; `ClassVar`; `Final` | the type of that field |
| a host's stubs, a `cdef`, `Annotated[ffi.CData, ...]`: the value is the C side's | the hints of parameters, results, variables and fields of the program's own code |
| a fixed width (`i32`): it wraps | |

A fixed width is the one **hint that changes a result**: under CPython `x: i32 = 2**31` holds `2**31`. So a `python` module that has one fails its build. The clean form would be a value of a type (`i32(n)`,
a class that CPython can run too) and no hint; that is [integers.md](integers.md)'s question (section 13).

## 8. Borders

**[Decided]** (line 8) Inside one `snakehead` build nothing is tested for a hint. One rule for the rest (P5): **a `snakehead` module's hints are tested where a value enters from a place that its build did not
check.**

| From | Into a hinted place of a `snakehead` module | |
|---|---|---|
| `snakehead` code of the same build | checked by the build | a misfit fails the build |
| a `python` module of the same build | the build knows the set of types that the value can have, or not | no type of the set fits: the warning `always-raises` at the call, and a `TypeError` as it runs (CPython would run that far too, and a `python` module's build does not fail for a hint). Else a test, and a `TypeError` |
| a module loaded while the program runs, a plug-in | not known to the program's build | a test, and a `TypeError` |
| the same, compiled as `snakehead` with what the program gives out before it (`app.exports`, check-cache.md, 8) | known to the **plug-in's** build | a misfit fails that build. **[Decided]** for 0.5 that is all: the errors are found, the calls stay as they are. Later (section 13): the image carries the digest of each name it uses, and a name that differs is an `ImportError` |
| a host | the C++ types of the glue | a misfit fails the C++ build |

- **[Decided]** (2027-01-01) **An int that comes to a `float`, and a bool that comes to an `int`, are converted at this border**, as inside `snakehead` code (section 6): no `TypeError`.
- **Into a `python` module** nothing is ever tested, from wherever.
- **A call from `snakehead` code into a `python` module**: the result has the type of the callee's hint and is tested as it comes back, since nothing inside that module held it to the hint; without a hint it
  is an `Any`, which `snakehead` code narrows.
- **[Decided]** (line 13) **What a `snakehead` unit shows outside its build has written hints**: to plug-ins and hosts (`register=`), and to other units. A public parameter, result, variable or container
  without one fails the build there. So no inferred type is ever a `TypeError` as the program runs, inference is a matter inside a unit, and P8 holds. "A container without a hint behaves as CPython's"
  (loading.md, 13, decided) is true by there being none on the `snakehead` side of such a border: a container that is to take anything is written `list[Any]`, and `snakehead` code narrows what it reads from
  it. Open containers, `--open-exports` and the module that changes its kind are not needed.
- **A `python` unit shows boxes**: its names take anything; inside, and in a release build that sees the program whole, they are held as what is proved (P4).
- **Containers are shared and never copied** (a copy is seen by `is` and by a later `append`). One made by `snakehead` code refuses, at the store, a value that a `python` module or a plug-in gives it and that
  does not fit: a `TypeError`. One made by `python` code and given to a `snakehead` `list[int]` is tested there, item by item, and refuses misfits from then on, as today's dicts do; today's lists are copied
  and "given back" at the call's end (differences.md), which is proposed to end (section 13).
- **[Decided]** (later on 2027-01-02, for 0.5.0) **The rules of lists between the modes are in [list-item-types.md](list-item-types.md), and take the place of the lines below where they differ**: a list of `python` code goes to a `list[int]` as the same object
  where all that it holds now is an int, whatever it held before; `python` code's numbers in lists, dicts and sets are never converted, a literal written in the call neither (a `TypeError`); section 6's literals are of `snakehead` code alone, but for a number by itself (`area(2)`).
- **[Decided]** (2027-01-02, for 0.5.1 or later; it takes the place of the line above for lists) **A list goes by the type that it has as the program runs, and is never copied at this border.** The owner's words, as they were
  passed on: 「snakeheadからpythonのデータ扱うときはtypeerrorにしてよいのでは」, 「実行時の形情報で判断するのがた出しいのでは？」 (by its type as it runs), and of a `list[Any]` that holds ints alone: 「TypeErrorでよい」.
  - A list that is a `list[int]` as it runs is the same list in a `list[int]` of `snakehead` code. Any other, a `list[Any]` of ints alone too, is a `TypeError`. Its items are not looked at.
  - `snakehead` code that takes lists of `python` code as they come says `list[Any]` or `Any`, and asks each item with `isinstance`.
  - A list of `snakehead` code goes to `python` code as it is: it stays a `list[int]` whatever a hint there says, and refuses a str with a `TypeError`.
  - A list that `python` code makes is a `list[int]` where that can be known: 「なるだけリストイントにしてほしい」, by its hint, and a passing one (`f([a, b])`) where all that goes in is proved to be ints. What the program does in `python` mode stays CPython's: where
    another value may go in, the list is a `list[Any]` (so the coordinating session reads it).
  - **[Decided]** (2027-01-02) **A list written in the call itself is made with the parameter's type**: 「リテラルで渡されたら、list floatになってほしい」. `[1, 2, 3]` for a `list[float]` is `[1.0, 2.0, 3.0]` from the start, for the standard library
    and for a user's `snakehead` function (so the coordinating session reads it). It is section 6's literal, in a list, and is so today. What counts as written in the call, and where CPython's result differs, are in language-modes-plan.md, 2.1.
  - **[Decided]** (the same day) **So is every literal**: 「リテラルは自動で型変換して」. A dict, a set, a tuple, a nested one and a value by itself are made with the type of the place that takes them, by the conversions decided
    before (int to float, bool to int; `pedantic` as it was); a value that a variable holds is not (so the coordinating session reads it). For 0.5.1 or later.
  - **[Decided]** **The standard library works from both modes**: 「標準ライブラリはどちらのモードでも動くようにして」. What CPython runs runs from `python`, and what mypy `--strict` passes runs from `snakehead`; no misfit of a list's type stops such a call. What
    fails today and how it is to be mended are in [language-modes-plan.md](language-modes-plan.md), 2.1.
  - **[Decided]** **Dicts and sets stay as they are**: shared, and tested as they are read. A list that is read out of a shared dict is copied today, and a change to the copy is lost in silence; **[Decided]** that is mended in 0.5.1, and 0.5 lists it as a known difference; **[Proposed]** by the rule for lists.
- **The standard library** is of both kinds: its typed modules are `snakehead`, and 49 of its modules are dynamic code today, 1,359 of their 1,809 functions without a hint (check-cache.md, measured), which
  makes them `python` modules. So a `snakehead` program that uses one of those gets `Any`s from it until its public functions have hints (today the program's own calls type them, which a unit built beforehand
  cannot have). And a `python` program meets a `TypeError` of a hint where it gives a `snakehead` module of the library a value that its hint refuses; each place where CPython's own function takes more is
  a fault of that hint, to be mended there.
- `register=` stays, with one meaning: these names can be reached from outside what is compiled. `refuse=` is not about types and stays.

## 9. The REPL: a module keeps the mode it was built in

**[Decided]** A module has one mode, wherever it runs. The REPL's mode is that of what is typed at its prompt. Between the two is section 8's border, as between any two modules.

The owner had asked first that the REPL run everything in its own mode (section 12, lines 7 and 13), for which an image was to carry its tree and be lowered again. Then: 「バイトコードは共通にできない？」, and 「共通化を調べて、だめならモジュールのビルドに合わせる」. The study is
[shared-bytecode.md](shared-bytecode.md): one bytecode for both modes would have to be the `python` one, and `snakehead` modules would take 2.3 times as long on the VM. So the second half of that line holds.

| Image | Prompt | What happens |
|---|---|---|
| the prompt's mode | | the code as it is. At a `snakehead` prompt what is typed is checked against the image's shape as each line is compiled |
| `snakehead` | `python` | the code as it is. Its functions refuse what their hints refuse, a `TypeError`; its lists refuse a misfit. What it gives back is used freely |
| `python` | `snakehead` | the code as it is, never checked as `snakehead`: the import does not fail for its types. A result has the type of its hint and is tested as it comes back; without a hint it is an `Any`, which the prompt narrows |

- **An image carries no tree**, and nothing is lowered a second time. The tree (H1) is a part of layer 1 alone (10.2), which the compiler reads.
- **The standard library** keeps its modules' modes (line 15). That is this rule now, and no exception.
- **A program on the VM, its plug-ins, and a program compiled to C++ that holds the VM** ([loading.md](loading.md), 10) follow the same rule.
- **What is given up**: trying a `snakehead` module at a `python` prompt with values that its hints refuse. Its source can be built as `python` for that, where its text does not say `mode=snakehead`.
- **[Proposed]** The `TypeError` says that the module is `snakehead`, and the REPL shows a module's mode when asked.
- **[Decided]** A source that says no mode and that the REPL imports directly is taken in the REPL's mode (5.2). An int literal that `python` code gives to a `snakehead` module's `float` parameter is converted to a `float`
  (section 6).

## 10. Libraries and the build

The owner's lines: 「型検査の結果を含めて検査の結果を保存できるようにする / ライブラリはあらかじめビルドできるようにしておく / C++のコードをいつ生成するかは検討」. This section is the shape; the mechanism is check-cache.md, whose section 11
the owner decided the same day, and SC under it. Where they speak of the same thing, they are the ones to follow.

### 10.1 What is wrong today

- A program is checked whole at each build, the standard library and installed packages from source with it. Kept between builds are C++ objects, not what the checker found. `.snki` is written and never read.
- What a program means **may depend on where it is cut** (SC 6): an unhinted public function is a template that each user specialises, an error at the user's call where its body does not fit, a class that
  asks for a hint.
- A "library" is five things with five forms: the standard library, an installed package, a module loaded while the program runs, a C library, a host's API.
- `libs=` is about C libraries and `modules` about C++ modules, in a tool whose users say "library" and "module" of Python's.

### 10.2 What is kept, in layers

| Layer | Holds | Depends on |
|---|---|---|
| 1. **checked** | the tree as read (H1); the unit's shape; the checked bodies (H2); facts; **every finding** with its tag, before any level is applied | the unit's sources, the shapes of what it imports, each module's mode, `int=`, threads, the target where it decides an import, the compiler |
| 2. **image** | the VM's code, without the tree (section 9) | layer 1 |
| 3. **native** | C++ and objects | layer 1, the profile, the toolchain, the collector, the build options; in release, the program |

- Diagnostics options are in no key: `pedantic` and the tags' levels choose which kept findings are shown and which stop the build (P7). A library checked once answers every program and every level.
- **A unit's shape holds written hints alone.** For a `snakehead` unit they are all there (section 8); for a `python` unit a public name is "no hint", and what inference found for it is kept beside the shape,
  for reports and for speed, where an edit of a body does not reach the unit's users.
- One form for a unit, whatever it is called: an entry of the cache, the standard library beside the compiler, a module loaded while the program runs. They differ in when they are bound and in who made them.
- The unit is SC 3's (a directory with its modules; cycles joined); that it is the directory is still open there.

### 10.3 When the C++ is written

**[Decided]** (check-cache.md, 7 and 11): a library's build ends at layer 1, with no C++; for **dev** a unit's C++ and objects are made once for a toolchain, as if nothing were known of its users, at the first
use or by `snakehead prebuild --objects`, and shared by all programs; for **release** all C++ is made with the program seen whole. Dev may be at most 10% slower for it.

- `check` never writes C++, and layers 1 and 2 need no toolchain: the VM runs tests and development without one.
- **Inference across units is for speed alone** (P8), so release may prove more than dev: "what is specialised for speed may differ between dev and release, what is specialised for meaning may not"
  (check-cache.md, 6). With section 8's rule on what a unit shows, nothing is specialised for meaning at all.
- Proposed: a unit built beforehand is **always open**, and "this program loads modules" or "has a host with threads" is in no key of it; check-cache.md's step 1 is where that is tried.

### 10.4 How a library is given

| Form | Has | Bound |
|---|---|---|
| **source** | the text | at the build; checked into the user's cache on first use, or by `snakehead prebuild` |
| **shipped with Snakehead** (the standard library) | layers 1 and 2, for two configurations | at the build |
| **loaded** (today's `.shbc`) | layer 2 | as the program runs |

- **[Decided]** A third party's package comes as source alone. A checked tree is read from the user's own cache and from beside the compiler only, and never across versions of the compiler, until there is a
  verifier for it (check-cache.md, 4 and 5).
- A program with `register=` writes what it gives out (`app.exports`: the shapes of the registered modules, nothing private, no body), which is what an author of plug-ins gets.
- A C library and a host's API stay what they are: declarations (section 7), not units.

### 10.5 How a build is said

The project file is TOML: `snakehead.toml`, or `[tool.snakehead]` of a `pyproject.toml` (`claude/05-options`, its `docs/options.md`). Its tables that matter here are
below; sections 2, 3 and 11 name the calls of the file it replaces, `snakehead.build`. `mode` takes the place of its `dynamic`.

| Table | Says | Takes |
|---|---|---|
| `[build]` | what the program is built as and what its code means, the default mode among it | `mode`, `int`, `threads`, `gc`, `profile`, `pack`, `paths`, ... |
| `[bin.NAME]` | a program of the project: its first file, and keys that win over `[build]`'s | `path`, and the keys of `[build]` |
| `[[overrides]]` | for the modules that its `module` names (`["kit.io", "plugins.*"]`): the default mode, and the diagnostics | `module`, `mode`, `lints`; in place of the lists in `dynamic=`, `open_containers=`, `ignore_hints=` |
| `[lints]` | the levels of the diagnostics, for the program | `pedantic`, a level for each tag |
| `[host]`, `[exports]`, `[load]` | the host, and what it and loaded modules reach | what `register=`, `refuse=`, `host_threads=`, `host_shares=`, `host_enters=` said |

- For options (not the mode) the order is as now: command line, the module's comment, the project file, the default.
- Proposed: **`libs=` becomes `c-libs=`** and **`modules` / `no-modules` become `cxx-modules=on|off`**, so that "library" and "module" mean Python's everywhere.

## 11. The options and words, each

| Kind (P7) | What there is afterwards | Said in |
|---|---|---|
| **The language mode** | `mode=snakehead\|python` | the module; defaults from the project file and the command (5.2) |
| **Meaning, of the program** | `int=big\|native\|64\|32`, `threads=racy` | as today: the main file, and a demand in an imported module |
| **Diagnostics, of a module** | `pedantic`; `TAG-warnings=error\|warn\|off`; `# snakehead: ignore[TAG]` on a line | comment, project file, command line |
| Build, profile, machine | as [source-options.md](source-options.md), with `host-enters` | |
| Tools | `check --show-inferred`, `check --show-options`, `annotate [--diff\|--check]`, `prebuild [--objects]` | commands |

| Today | | Why |
|---|---|---|
| `dynamic` (comment, `--dynamic[=...]`, `build(dynamic=)`) | **becomes `mode=python`** | with the difference that hints do not bind there |
| "ordinary module" | **becomes `mode=snakehead`**, the default | |
| `ignore-hints` (decided 2026-12-28, not built) | **merged into `mode=python`** | a module whose hints are wrong is a module whose hints are comments; "inferred again, and an error where no type is found" was a way to compare, which `check --show-inferred` does |
| `open-containers`, `build(open_containers=)`, `--open-exports` | **gone** | section 8: what a `snakehead` unit gives out is written; a `python` module's containers take anything |
| `--trust-hints` | stays dropped | |
| `snakehead.hints` | **gone** (proposed, section 13) | a hint that gives way is no hint |
| `repl --typed` | **`repl --mode=snakehead`** | |
| the hint rules of the prompt and of `vm --module` | **gone** | the mode decides, as everywhere |
| `int=` | stays | |
| `no-bigint`, `build(bigint=)` | **gone** | `int=native` |
| `threads=racy` | stays | not this note's |
| `pedantic` | stays, for both modes, with `always-raises` and `unused-ignore` | |
| `no-pedantic`, `no-TAG-warnings` | **gone** | `pedantic=off`, `TAG-warnings=off` |
| `TAG-warnings=`, `ignore[TAG]` | stay | |
| tags `untyped`, `unchecked-any` | stay as reports for `python` modules (names held as boxes); in `snakehead` what they named is an error of the language, and `pedantic` no longer raises them | |
| tag `cpython-diff` | stays; of types it has section 6's literal left | |
| tag `any-container` | **gone** | no module changes its kind |
| tag `never-called` | stays, in `snakehead` | |
| `register=`, `refuse=` | stay | |
| `host_threads`, `host_shares`, `host_enters` | stay | facts about the host, not about types |
| `libs=`, `modules` / `no-modules` | **renamed** (proposed, 10.5) | |
| `--show-inferred`, `annotate` | stay | `annotate` writes no record |

## 12. The owner's lines of 2026-12-30

In the order they came, as relayed (words that the dictation got wrong are written as they were meant).

1. 「cpythonに挙動を合わせる」
2. 「型ヒントを書いたときはTypeErrorにするのがよさそうだけど、オプションでCPythonと挙動を合わせたい」
3. 「コンパイルのオプションで制御、デフォルトは引き続き厳しくする」
4. 「型ヒントがない場合は表面上は公開されるものはAnyとして扱うが、型推論の結果で型付けをしてコンパイルする / 型が合わない値が入っても、型ヒントはないならTypeErrorにはしない」
5. 「境界をまたいで動的ライブラリを読み込んでいてもAOTのときはmypy strict同様に型が合わなければコンパイル失敗でよいのでは」
6. 「CPythonとの互換モードと静的型付けモードは分けたい」
7. 「AOT でビルドしている場合は、CPython との互換モードと静的型付けのモードをどちらも選べる。静的型付けにしている場合は、型ヒントと型が合わなかった場合はビルドの失敗をさせる。VM で動かしている場合、同様にビルドのモードを
   指定できるようにしたい。ただし、REPL を起動している場合、バイトコードがどちらのモードでビルドされていたとしても、インタープリターのモードに合わせて動いてほしい。」
8. 「型ヒントと、値の型がずれたとき、互換モードではタイプエラーにしない。静的型付けのモードでは、通常ビルド時にタイプエラーになるはずだが、動的にライブラリをインポートするなど、プラグインを読み込んだりと、ビルド時に
   決定しない場合のみ、(実行時の) タイプエラーにする。」
9. 「int と float、bool の扱いについては非常に悩ましいが、リテラルを代入した場合、例えば float の変数に 0 を代入した場合、0.0 を代入した場合、いずれも float として扱われてほしい。」
10. 「互換は 0 のまま」
11. 「int を float に、bool を int に入れたときは、静的型付けモードの場合は、エラーにしてよい。ただし、先ほど言った通り、リテラルの整数は、Go のように、代入される側の値に合わせる。」
12. To "the modes are language modes, named `snakehead` and `cpython`?": 「OK。」
13. To the six questions then open: 「提案どおりにする」. That is: only the REPL builds an image again in its mode; the REPL's default is `python`, every other `snakehead`; a `python` image that does not pass
    in a `snakehead` REPL fails its import; images carry their tree; what a `snakehead` unit shows outside has written hints; a name without a hint that is given `0` and floats is a float.
14. On check-cache.md's section 11: when the C++ is made is the mixture (10.3), dev at most 10% slower; the standard library's kept units are shipped for two configurations; third parties' packages as
    source alone; `snakehead prebuild`; `check`'s comparison with `ast` off by default; `app.exports` finds errors alone in 0.5.
15. On the standard library in a `python` REPL: 「snakehead のまま」.
16. On one bytecode for both modes: 「バイトコードは共通にできない？」, then 「共通化を調べて、だめならモジュールのビルドに合わせる」. The study says no ([shared-bytecode.md](shared-bytecode.md)), so a module keeps the mode of its build. **This replaces the last sentence of line 7, and of line 13 the
    parts on building an image again, on a `python` image that does not pass, and on trees in images.**
17. 2026-12-31, on the name of the mode `cpython`: 「pythonに変えて」. **The mode is named `python`**, and there is no alias; where the lines above say `cpython` of a mode, it is this one. "CPython" is the implementation, as before.
18. 2026-12-31, on what each mode is to be compatible with: 「cpythonモードはpypyと同程度の互換性」, 「snakeheadはmypy strictが通ればコンパイルできる程度の互換性」, both for 1.0. An int value for a `float` and a bool for an `int` stay errors in `snakehead`: 「エラーのままでよい」. On the rest: 「残りは推奨どおりで進めて」. So in
    `snakehead` an `Any` or an `object` **is used without narrowing**, and tested as the program runs. **This replaces "narrowed before use" wherever this note has it**, and adds the use of an `Any` to the places of line 8's `TypeError`. The whole list is in [language-modes-plan.md](language-modes-plan.md), section 4.
19. Then, of `snakehead`: 「高速動作のためにmypyより多少厳しくても良い」. The list looked at again by that, line 18's use of an `Any` among it, is that page's 4.4, decided: 「推奨どおりで進めて」. **An `Any` or an `object` that is not narrowed may not have a method called whose name no built-in type has, nor an attribute assigned**; all other uses are line 18's.
20. 2026-12-31: 「非公開の指定は0.6で、Finalはpythonモードで強制しない」. **So in `python` neither `Final` nor `@final` is held to**, which replaces section 7 there; a `snakehead` module's `Final` cannot be changed from `python` code either.
21. 2026-12-31, on dialects: 「推奨どおりで」, 「kernelはgpu, simd用」. **The mode is one value of one axis**: `python`, `snakehead`, `system`, `kernel`, `staged` (`dialects-plan.md` on `claude/05-dialects-design`). A build's default can be the first two alone; the others are said in the file.

How the earlier lines read now: 1 and 4 are the `python` mode, 4 word for word. 2, 3 and 5 are the `snakehead` mode, with line 8 saying that its `TypeError` is the border's alone, and line 5's "dynamic
library" a module that is loaded. An earlier form of this note had one language with a switch for hints (`hints=checked|cpython`) and a group of diagnostics (`typed`), with tests as the program runs wherever
an unknown value met a hint; lines 6 to 8 replaced it.

## 13. Still open, with what is proposed

None is urgent, and the owner confirms them together before anything is built. The first five are this note's; the rest belong to notes it leans on.

| | Question | Proposed |
|---|---|---|
| 1 | `snakehead.hints`: a hint that `annotate` wrote and that gives way when calls change | it goes; what `annotate` writes are hints. In `snakehead` a hint that is the name's type cannot also be a guess |
| 2 | A list made by `python` code and given to a `snakehead` `list[int]` | tested there and held to it from then on, never copied (section 8), as dicts are today |
| 3 | Release proving more than dev across units | yes: with section 8 nothing of meaning rests on it. trust-hints.md, 5, forbade it to keep results equal, which they now are without it |
| 4 | `libs=` and `modules` renamed `c-libs=` and `cxx-modules=` | yes |
| 5 | The library's 49 dynamic modules | they are `python` modules; their public functions get hints one by one, so that `snakehead` programs get types from them. No decision needed, but it is work that the modes make visible |
| 6 | A plug-in compiled against `app.exports`, after 0.5 | hints kept and calls made without a search by name, the image carrying the digest of each name it uses (check-cache.md, 8) |
| 7 | Fixed widths as hints (section 7) | left as a declaration that wraps in `snakehead` and fails a `python` module's build; whether they become values of a type is integers.md's |
| 8 | The unit is a directory (SC 12.2) | yes; with section 8 it is also what decides which names must have written hints, so it should be settled before those errors are built |
| 9 | A unit built beforehand is always open (10.3) | yes, if check-cache.md's step 1 finds the library's text to be one for all programs |

Settled by section 8, and no longer open in SC: its 12.1 (an unhinted public class) and its 6 (instances of unhinted public functions on the using side).

## 14. What would change elsewhere

Not changed by this note.

- **SPEC.md**: two languages over one grammar. Section 3 as it is becomes the `snakehead` mode (3.1's baseline and 3.2's rules for `Any` stand for it; 3.2's "dynamic code, opt-in per module" becomes the
  `python` mode, a section beside it); 3.3 and 8.1 item 14 take section 6's literal, and item 38 and the conversions of bools go; 3.5 loses the record and gains "what a unit shows is written"; 8.1 lists
  differences by mode; 7.6 (the driver) and section 10's steps.
- **docs/**: options.md and source-options.md (the tables of options; the order for the mode), no-hints.md (dynamic code becomes the `python` mode), differences.md (the rows on bools, ints and lists that cross
  between typed and dynamic code; the REPL's hints), usage.md (loaded modules, `--open-containers`), build.md (the cache).
- **Design notes**: loading.md 9 and 13 (a loaded module has a mode and its hints; open containers), trust-hints.md 1, 5 and 7, SC 3, 6 and 12, pedantic.md 2.7, 2.8 and 4 (the two tags), check-cache.md
  3, 4, 6 and 12 (done on its branch with this; so are its 3 and 8 since section 9 changed: no H1 in an image, a loaded module in the REPL).

## 15. The questions of `claude/05-loading`

That session asked five things of this design (its message of 2026-12-30), from what it built for loading.md, 13:

1. **"Compiled with the inferred types" and "no `TypeError` without a hint", both**: that is the `python` mode. A name whose every writer is seen is held as what is proved; one that a loaded module can write
   is held as what was seen so far and widened when another value comes. Its own idea, a fast path and a path for boxes, is this. In `snakehead` the question does not arise: what is given out is written.
2. **A module that cannot be made dynamic code** (it imports `Generic`): no module is made anything by the compiler. It is in the mode it says, and the fallback "compiled as before, with a note" goes.
3. **An int stored in an attribute without a hint that held floats**: in `python` it stays an int. In `snakehead` the build decides: an int literal there is a float (section 6), an int value fails.
4. **A method without hints that a loaded class overrides**: a method that a `snakehead` unit gives out has hints, and what the override returns is tested where it comes back, as now; a `python` class's
   method takes and gives boxes.
5. **Finding a misfit at the border when compiling**: yes, a plug-in is compiled with `app.exports` before it; for 0.5 that finds errors alone (section 8).

Two things it found are faults in either mode: an unhinted parameter of an exported function is an `Any` in C++ and an `int`, with a `TypeError`, on the VM; and `count = 0` of an exported module refuses a str
as the program runs. Both are a type that nobody wrote, tested as the program runs.
