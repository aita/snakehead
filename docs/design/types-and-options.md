# Types, hints and their options: one model

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-30). Sections 11 and 12, on libraries and the build, were added the same day at the owner's word. A design alone: nothing here is built, and SPEC.md and the other notes are as they were. The owner asked for the handling of types to be looked at again and the options put in order,
judged **by how clean the design is, not by what the change costs**; so no row below is kept because it exists, and none is weighed by the work of leaving it.
**[Decided]** marks the owner's lines of today (section 8 has them word for word); all else is **[Proposed]**.

Read for it: `compiler/ocaml/src/syntax/options.ml`, `diag.ml`, `semantic/project.ml`, `cli/main.ml`; SPEC.md 3.1, 3.2, 3.5; [docs/options.md](../options.md), [no-hints.md](../no-hints.md),
[differences.md](../differences.md), [types.md](../types.md), [usage.md](../usage.md); [trust-hints.md](trust-hints.md), [source-options.md](source-options.md), [pedantic.md](pedantic.md),
[flow-types.md](flow-types.md), and [loading.md](loading.md) with its section 13 as `claude/05-loading` has it. The findings of `claude/05-infer-compat` (results that differ in typed code and not in dynamic code)
are used as that session reported them; its branch was not pushed when this was written.

## 1. In short

**Revised the same day** by three further lines of the owner (section 13 has them): the compiler has **two modes that are kept apart**, and sections 4 to 7 and 9 below are an earlier form that section 13
replaces where it says so. Sections 2 and 3 (what exists, what is wrong) and 11 (libraries and the build) stand.

Today the question "what does this hint do?" has eight answers and "what does a name without a hint do?" has four, chosen by the kind of module, by where the module is loaded, by a file beside the program
and by three options. The options are named after mechanisms (`dynamic`, `ignore-hints`, `open-containers`), and each moves several answers at once.

The model proposed has **one switch with two answers**, `mode=snakehead|cpython`:

- **`snakehead`**: a statically typed program. Every name has a type, written or inferred. A value that does not fit is a **failure of the build**. A `TypeError` for a hint comes as the program runs only where
  the build could not decide: at the border to what is bound later (a module that is loaded, a plug-in, a host) or to a unit of the other mode.
- **`cpython`**: CPython's behaviour. A hint is a comment, a name takes any value, nothing is converted and no `TypeError` comes from a hint. Types are still inferred, for speed alone, and cannot be seen.

The mode is said for a build, by the same word for a program compiled to C++, for the VM and for a library; a unit keeps the mode it was built in, and one rule holds where two meet. The REPL alone runs what it
loads in **its own** mode, whichever the image was built in, for which an image keeps its tree (13.6).

`dynamic`, `ignore-hints`, `open-containers`, `--open-exports`, `repl --typed`, the record `snakehead.hints`, the warnings `any-container` and `never-called`, and the special rules of the REPL and of loaded
modules go (section 7.2, with 13.8).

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
   the cases `claude/05-infer-compat` collects under "differs: typed"). Nobody wrote the type that does it. The owner's line of today says the opposite (section 8, line 4).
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

- **P1. Three outcomes.** A program gives CPython's result, or does not compile, or raises a `TypeError` where a value contradicts a hint. It never goes on with another value in silence. (The differences that
  are not about types, SPEC.md 8.1, are not this note's.)
- **P2. A hint is a contract; no hint is no contract.** The unit is the declaration: a parameter, a result, a variable, a field. A module has no kind.
- **P3. Inference cannot be seen.** It decides how a value is held and which code is written for it; never whether a program is accepted, and never a result. What it proves is used without a way back; what
  it only expects is behind a test, with the general operation beside it (trust-hints.md, 8, says this of a written `Any`; here it is the rule for every name without a hint).
- **P4. One rule at every border.** A border is a place where a value whose type the compiler does not know meets a hint. What is on the two sides (a module with hints and one without, a loaded module, a host)
  changes how much the compiler knows, not the rule.
- **P5. Static where it is known, dynamic where it is not.** The same contract is a compile error or a `TypeError` by what the compiler can see at that place, as trust-hints.md, 1, has it for dynamic code.
- **P6. An option answers one question, and its kind says what it may do.** *Meaning*: it may change what an accepted program does. *Diagnostics*: it may refuse a program or report on it, and an accepted
  program is the same with it and without. *Build*, *profile*, *machine*: as source-options.md has them. One spelling for each answer.
- **P7. A hint is never dropped in silence.** It is checked, or the option that makes hints comments is on, or it is an error that says why it cannot be checked.

## 5. The model

### 5.1 A name with a hint

- The hint is the name's type, in every module, at the prompt and in a module that is loaded.
- A value given to it: a **compile error** where no type that the value can have fits (what the checker knows, or the solver's closed set: the rule built in `hint_conflicts.ml`); a **test as it runs** where some
  fit or the set is open, a `TypeError` that names both types; **nothing** where both sides are known.
- The test is made by the side that holds the unknown value, before the call, so a function with a written signature has one body and no tests of its own (trust-hints.md, 3).
- A hint that the compiler cannot check (2.1 row 2's "say nothing") is an error that says so and offers `Any` (P7). A bare `list` is `list[Any]`, as CPython and mypy read it; the diagnostics of 5.6 report it.

### 5.2 A name without a hint

- It takes any value. `setting = 80`, then `setting = "eighty"`, runs as in CPython, in every module.
- Inference runs as today (implicit templates, the solver's sets, variants, Protocols: trust-hints.md, 4) and holds the name as the narrowest form that it can **prove**: one type, a variant, a box. A proof needs every
  place that writes the name to be seen. A name that code outside the compilation can write (what `register=` names, what a host is given) has an open set by that fact, with no rule about "public" names
  beside it.
- What is not proved is never an error. The program is slower there, and `check --show-inferred` and the tag `untyped` say where.
- A function without hints that nothing calls is compiled, for boxes. The warning `never-called` and its error are gone with the reason for them.
- `snakehead annotate` writes hints, which are then hints like any other: contracts. There is no record beside the program, and no hint that gives way.

### 5.3 A written `Any`

- `x: Any` is a hint whose contract every value meets. Using it (arithmetic, attributes, calls) does what CPython does, the operation found as it runs. Where it is given to a hinted name it is tested (5.1).
- "Narrow before use" (SPEC.md 3.2) is no rule of the language any more but a diagnostic (`unchecked-any`, in the group `typed`).

### 5.4 Numbers: an int for a `float`, a bool for an `int`

Today both are converted, which P1 forbids. Three ways, of which the owner chooses (section 9, 2):

| | An int given to `x: float` | By P1 | Cost |
|---|---|---|---|
| A | becomes a float, with the warning `cpython-diff` (today) | a listed exception to P1 | none |
| **B** | **a compile error where it is seen (`write 2.0`), a `TypeError` where not** | holds | stricter than mypy, which takes an int for a `float`; a program that reads `2` from JSON into a `float` has to write `float(v)` |
| C | stays an int: `float` means `float \| int`, as the typing specification reads it | holds | a `float` is a double only where that is proved; a `list[float]` that is not proved holds two forms |

**B is proposed**: it is the owner's own rule for a value that does not fit a hint, applied to the two cases that were left out of it, and it keeps a hinted `float` a double. With `hints=cpython` the int stays an int, as in C.

### 5.5 Declarations that are not claims

A line with a colon is a **declaration** where CPython itself reads it or where it chooses what is computed, and a **claim** where it only says what the values are. `hints=cpython` (5.7) is about claims alone.

| Declarations: always what they say | Claims: contracts, or comments under `hints=cpython` |
|---|---|
| that a dataclass, `NamedTuple` or `TypedDict` has a field of that name; `ClassVar`; `Final` | the type of that field |
| a host's stubs, a `cdef`, `Annotated[ffi.CData, ...]`: the value is the C side's | the hints of parameters, results, variables and fields of the program's own code |
| a fixed width (`i32`): it wraps | |

A fixed width is the one **hint that changes a result**, which P2 has no place for: under CPython `x: i32 = 2**31` holds `2**31`. The clean form is a value of a type (`i32(n)`, a class that CPython can run too),
not a hint. That is a question of [integers.md](integers.md) and is only named here; until it is settled, a module with a fixed width cannot have `hints=cpython` (an error).

### 5.6 Error, or accepted

| | Default | With `hints=cpython` for that module | With `typed` for that module |
|---|---|---|---|
| a value that cannot fit a hint, seen when compiling | **compile error** | accepted, CPython's result | compile error |
| a value that does not fit, found as it runs | **`TypeError`** | accepted | `TypeError` |
| an int for a `float`, a bool for an `int` | 5.4 (B: as the two rows above) | kept as it is | as default |
| a name without a hint that holds several types, or none that is proved | accepted | accepted | **error** `[untyped]` |
| a written `Any` used before it is narrowed | accepted | accepted | **error** `[unchecked-any]` |
| a bare `list`, an untyped decorator | accepted (`list[Any]`) | accepted | **error** `[untyped]` |
| a hint that cannot be checked | error | accepted: a comment | error |
| a function without hints that nothing calls | compiled | compiled | error `[untyped]`, as its parameters have no type |
| `eval()`, what the language lacks | error | error | error |

The middle column changes what a program does; the last one never does.

### 5.7 `hints=cpython`

- **[Decided]** that there is such an option and that the default is the strict one. **[Proposed]**: its name, and that it is the only one.
- For a module: its claims are comments. Nothing is refused for them and no `TypeError` comes from them. The compiler may still read them as what a value is *likely* to be (P3: behind a test), so a module whose
  hints are right loses a test at each use and one whose hints are wrong loses nothing but speed.
- It is about the hints **written in that module**. A call from such a module of a function in a checked module is checked by that function's hints, as any call is.
- It takes the place of `ignore-hints` (a module whose hints are wrong), of `open-containers` (a container that a loaded module fills with other values) and of the rule that a loaded module's hints are not read.
  A program that wants one container open and its other hints kept writes that: `items: list[Any] = []`, or no hint.
- It is a module's meaning, so in an imported module of the program it counts for that module; `stdlib/` and installed packages keep what they say themselves.

## 6. Borders

One rule (P4, P5): **a value is tested where it enters a hinted place from a place where its type is not known; where both are known when compiling, a misfit is a compile error and no test is made.**

| Border | What is known when compiling | So |
|---|---|---|
| hinted and unhinted names of one program (what "typed and dynamic modules" was) | everything; the solver's sets for the unhinted side | compile error where no member of the set fits, a test where some do |
| a module with `hints=cpython` calling a checked one | the same | the same: the callee's hints bind |
| a **loaded module**, compiled with the program's interface before it (`vm --module` given the `.snki` of what `register=` names) | the hints of everything the module can reach, and the module's own text | **[Decided]** a misfit is a compile error of the module, "as mypy strict". Its own hints are checked as any module's are (2.1 row 4 goes). The image says which signatures it was checked against, and loading it into a program where they differ is an `ImportError`. Values whose type only the run shows are tested at the program's hints, as now |
| a loaded module compiled without the interface | its own text | its own hints are checked; everything that crosses is tested as it runs. (Whether this form should exist at all: section 9, 5) |
| a method of a loaded class that overrides a hinted one of the program | the program's hints | its result is tested where it comes back (as now) |
| the **host** calling the program by name (`register=`) | the C++ types of the glue | a misfit is an error of the C++ build; a function without hints takes boxes, and is no error (SPEC.md 3.5 asks for hints there today; `typed` still does) |
| the program calling the host, C by `snakehead.ffi` | the stubs, the `cdef` | declarations (5.5): always checked, under every option |

**Containers** are shared, never copied (P1: a copy is seen by `is` and by a later `append`). **[Decided]** (loading.md, 13): one with a hint refuses a value of another type; one without behaves as CPython's.

- A container **made under a hint** (`xs: list[int] = []`) carries the contract of its items, and every writer is held to it, whichever module it is in: `xs.append("a")` is a compile error or a `TypeError`.
- A container **made without one** carries none and takes anything. Its items are held as what is proved, and where writers are out of sight as what was seen so far, widened when another value comes (the list
  kinds of `claude/05-list-kinds`). No module changes its kind for it, and nothing depends on an attempt that failed (2.2 row 3 goes).
- A container made without a hint that **enters a hinted place** is tested there, item by item, and carries the contract from then on, as today's dicts do. Today's lists are copied and "given back" at the call's
  end (differences.md), which P1 rules out.

`register=` stays, with one meaning: these names can be reached from outside what is compiled. That inference proves less about them follows from 5.2. `refuse=` is not about types and stays.

## 7. The options, reassembled

### 7.1 What there is afterwards

| Kind (P6) | Options | Said in |
|---|---|---|
| **Meaning, of a module** | `hints=checked\|cpython` | the module's comment; the project file; the command line, for the program's own modules |
| **Meaning, of the program** | `int=big\|native\|64\|32`, `threads=racy` | as today: the main file, and a demand in an imported module |
| **Diagnostics, of a module** | the groups `typed` and `pedantic`; `TAG-warnings=error\|warn\|off`; `# snakehead: ignore[TAG]` on a line | comment, project file, command line |
| Build, profile, machine | as [source-options.md](source-options.md) | |
| Tools | `check --show-inferred`, `check --show-options`, `annotate [--diff\|--check]` | commands |

- **`typed`** is a group of tags as `pedantic` is: `untyped` (a name, a parameter or a result without a proved type; a bare generic; an untyped decorator) and `unchecked-any`. With it a module is what an ordinary
  module is today, and the program of such modules passes `mypy --strict`. `repl --typed` is this word.
- `pedantic` keeps `always-raises` and `unused-ignore`, and no longer has the two tags of `typed`: "likely broken" and "fully typed" are two questions.
- **A module's options in the project file are said one way**: `module("plugins.api", "kit.*", hints="cpython", typed=True, warnings={...})`, in place of a list as the value of `dynamic=`,
  `open_containers=` and `ignore_hints=`, each with its own reading. On the command line an option of a module is for all modules of the program's own; one module is named in its file or in the project file.
- Which wins is one rule, as now: command line, comment, project file, default.
- For the cache of checks (`claude/05-check-cache`): a meaning option is part of the key of a module's code and of its checks; a diagnostics option of its reports alone, since by P6 the code is the same.

### 7.2 Every word of 2.3

| Today | | Why |
|---|---|---|
| `dynamic` (comment, `--dynamic[=...]`, `build(dynamic=)`) | **gone** | what it allowed is the rule for every name without a hint (5.2, 5.3); what it did to hints is `hints=cpython` or an error (P7) |
| "ordinary module" | **becomes `typed`** | a diagnostic group; the default is without it (section 9, 1) |
| `ignore-hints` | **merged into `hints=cpython`** | the same question; "inferred again, and an error where no type is found" was a way to compare, which `check --show-inferred` does |
| `open-containers`, `build(open_containers=)` | **gone** | no hint: the rule (section 6). A hint: `hints=cpython`, or `list[Any]` in the source |
| `--trust-hints` | stays dropped | |
| `snakehead.hints` | **gone** | a hint that gives way is no hint (P2) |
| `repl --typed` | **merged into `typed`** | |
| the hint rules of the prompt and of `vm --module` | **gone** | one rule (5.1) |
| `int=` | stays | |
| `no-bigint`, `build(bigint=)` | **gone** | `int=native` |
| `threads=racy` | stays | not this note's |
| `pedantic` | stays, without the two tags that go to `typed` | |
| `no-pedantic`, `no-TAG-warnings` | **gone** | `pedantic=off` (as `build(pedantic=False)`), `TAG-warnings=off` |
| `TAG-warnings=`, `ignore[TAG]` | stay | |
| tag `untyped` | stays, for every module, wider (7.1) | |
| tag `unchecked-any` | stays, in `typed` | |
| tag `cpython-diff` | stays; with 5.4's B it has no case of types left | |
| tag `any-container` | **gone** | no module changes its kind |
| tag `never-called` | **gone** | such a function is compiled (5.2) |
| `register=`, `refuse=` | stay | |
| `host_threads`, `host_shares` | stay | not about types |
| `host_enters` | stays | not about types; a fact about the host, as the two above |
| `--open-exports` | **gone** | as `open-containers`: what is exported without a hint is open by the rule |
| `--show-inferred`, `annotate` | stay | `annotate` writes no record |

What is left that touches types: `hints=` and `typed`, beside `int=`, the tags and `register=`.

## 8. The owner's lines of today

1. 「cpythonに挙動を合わせる」
2. 「型ヒントを書いたときはTypeErrorにするのがよさそうだけど、オプションでCPythonと挙動を合わせたい」
3. 「コンパイルのオプションで制御、デフォルトは引き続き厳しくする」
4. 「型ヒントがない場合は表面上は公開されるものはAnyとして扱うが、型推論の結果で型付けをしてコンパイルする / 型が合わない値が入っても、型ヒントはないならTypeErrorにはしない」
5. 「境界をまたいで動的ライブラリを読み込んでいてもAOTのときはmypy strict同様に型が合わなければコンパイル失敗でよいのでは」

They fit the model: 2 and 3 are P2's first half with 5.7; 4 is P2's second half with P3; 5 is P5 at the border of section 6; 1 is P1. Where they contradict one another or what is written, or can be read two ways:

- **a. Line 3 against line 4.** "The default stays strict" holds for hints. For names without hints the default *gets looser*: an ordinary module refuses `setting = "eighty"` today, and by line 4 it runs. If
  "strict" was meant for those too, the default is `typed`, and line 4 describes what is had by leaving `typed` off.
- **b. Line 5's "as mypy strict" against line 4.** `mypy --strict` refuses a function without hints and every implicit `Any`; line 4 accepts them. Read here as: where hints are written, a misfit that can be seen is
  an error, also across a border. A value of an unknown type passes mypy and is tested here as it runs.
- **c. Lines 4 and 5 against SPEC.md 3.1 and 3.2**, both **[Decided]**: "the baseline is mypy `--strict`: every program the compiler accepts passes", "what inference cannot decide is rejected", "`Any` only where
  it is written", "narrow before use". With line 4 they describe a module with `typed`, no longer the language.
- **d. Line 1 against the conversions** of 5.4: they are neither CPython's behaviour nor line 2's `TypeError`. No line of today says which they become.
- **e. Line 2 against fixed widths** (5.5): `i32` is a hint that CPython's behaviour cannot be matched for by ignoring it. The same holds for `int=64`, which line 1 leaves standing as an option away from CPython.
- **f. "動的ライブラリ" in line 5** is read as a module loaded while the program runs (loading.md's B). If a module with `# snakehead: dynamic` was meant, the answer is section 6's first row and was already so
  (trust-hints.md, 1). And "compile failure" is read as that of the module being compiled against the program; the program itself is compiled before any such module exists.
- **g. "公開されるもの" in line 4.** Read here as no rule of its own: every name without a hint is an `Any` to what the program does, and inference binds none of them. That a name reachable from outside is
  proved less often is a consequence (5.2). If it was meant that names that are *not* public may be bound by what is inferred (an error or a conversion there), P3 does not hold for them and 2.2 row 1 stays for
  private names.
- **h. Line 5 and modules that are shipped apart.** A loaded module is compiled once and loaded by programs of other versions, so the compile error does not replace the tests as it runs; section 6 keeps both
  and adds the `ImportError` between.
- **i. Speed is no longer guarded by an error.** Today an ordinary module that compiles has a type for every name. By line 4 a name can become a box and nothing says so unless `untyped` is asked for.

## 9. For the owner to decide

1. **The default for names without hints**: accepted and an `Any` to the eye, in every module (line 4 as read here; `typed` is asked for), or `typed` by default and left off where wanted (8a). Proposed: the first.
2. **An int for a `float`, a bool for an `int`** under checked hints: A (converted, as today), B (an error or a `TypeError`), C (kept). Proposed: B.
3. **That SPEC.md 3.1's baseline and 3.2's rules for `Any` become the description of `typed`** and no longer of every program (8c).
4. **One option, `hints=checked|cpython`, for a module**, with `ignore-hints` and `open-containers` in it, and no way to open containers alone but the source. And its name.
5. **Loaded modules**: that their own hints are checked as any module's; that `vm --module` is given the program's interface and a misfit is its compile error; whether a module may still be compiled without
   an interface (8f, 8h).
6. **`dynamic` goes as a word**, with no alias; a module is marked only for `hints=cpython` or `typed`.
7. **`snakehead.hints` goes**: what `annotate` writes binds from then on.
8. **Fixed widths as hints** (5.5): left as a declaration that `hints=cpython` refuses, or moved to values in integers.md.
9. **A container without a hint that enters a hinted place keeps the contract afterwards** (section 6), in place of the copy.
10. **A library that is built beforehand is a product**, given without its source if its maker wants (11.5), against separate-compilation.md, 12.6.
11. **When C++ is written** (11.4): for a unit by itself in dev and for the program whole in release, never when a library is only checked. And that a unit built beforehand is always built open.
12. **Release may prove more than dev** (11.4), now that no proof can be seen: trust-hints.md, 5, forbade it.
13. **The names** `c-libs=` and `cxx-modules` for today's `libs=` and `modules` (11.6).

## 10. What would change in SPEC.md

Not changed by this note. If the above is taken: 3.1 (the baseline, the sentence on inference that rejects), 3.2 (`Any` only where written, narrow before use, dynamic code as a kind of module, "written or
inferred"), 3.5 (joins that are errors, the record, the function never called), 8.1 items 14 and 38 and the rows of differences.md on bools, ints and lists that cross between typed and dynamic code, the option
tables of docs/options.md and source-options.md, loading.md 13, trust-hints.md 7.
Also, if section 11 is taken: 7.6 (the driver), separate-compilation.md 6, 10 and 12, docs/build.md's cache, loading.md 3.

## 11. Libraries and the build

Added at the owner's word of the same day: 「ライブラリとビルドの扱いも一緒に考えさせて」, with behind it 「型検査の結果を含めて検査の結果を保存できるようにする / ライブラリはあらかじめビルドできるようにしておく /
C++のコードをいつ生成するかは検討」. This section is the shape: what a library is, what is kept of it, when code is made, how it is said. The mechanism (keys, files, what is checked again after an edit) is
`claude/05-check-cache`'s `docs/design/check-cache.md`, which was not pushed when this was written and is not read here; [separate-compilation.md](separate-compilation.md) is, and most of it stands.

### 11.1 Today

- A program is checked whole at each build: its own modules, `stdlib/` and installed packages, from source. Kept between builds are C++ objects (`std/<module>-<key>/`, the build cache of docs/build.md), not what
  the checker found. `.snki` is written and never read.
- What a program means **depends on where it is cut**, in separate-compilation.md's own words (section 6 there): an unhinted public function is a template that each user specialises, an error at the user's call
  where its body does not fit, a class that asks for a hint. That follows from 2.2 row 1: inferred types bind, so a border has to say whose inference counts.
- A "library" is five things with five forms: the standard library (source beside the compiler), an installed package (source), a module loaded while the program runs (`.shbc`, compiled alone, with
  `build(register=)` naming what it may reach), a C library (`libs=`, `ffi_library(...)`), a host's API (stubs).
- "Shipping units: not planned. The cache is a cache; a package comes as source" (separate-compilation.md, 12.6).
- `libs=` is about C libraries and `modules` about C++ modules, in a tool whose users say "library" and "module" of Python's.

### 11.2 Principles

- **P8. A border between units is section 6's border.** A unit shows others its hints, which are contracts, and for a name without a hint nothing but that it takes anything. So an interface is written from
  the unit's own text, a misfit with a hint is an error at the user's place from the interface alone, and **what a program does is the same wherever it is cut**, in one unit or forty.
- **P9. What is kept is layered by what it depends on**, and each layer has a key of exactly that:

  | Layer | Holds | Depends on |
  |---|---|---|
  | 1. **checked** | the interface (shape, hints, which modules have `hints=cpython`, facts); the checked bodies; **every finding** with its tag, before any level is applied | the unit's sources, its imports' interfaces, the meaning options (`hints=`, `int=`, `threads=`), the compiler |
  | 2. **image** | the VM's code | layer 1 |
  | 3. **native** | C++ and objects | layer 1, the profile, the toolchain, the collector, the build options; in release, the program |

  Diagnostics options are in no key: `typed`, `pedantic` and the tags' levels choose which stored findings are shown and which stop the build (P6). So "the results of checks, those of types too, are kept"
  (the owner's line) is layer 1, and a library checked once answers every program and every level.
- **P10. One form for a unit, whatever it is called**: an entry of the cache, the standard library beside the compiler, a package built beforehand and a module loaded while the program runs are the same three
  layers. They differ in when they are bound (at the build, or as the program runs) and in who made them.
- **P11. Inference across units is for speed alone**, so it may differ between dev and release, between a cold and a warm cache, between one cut and another: by P3 nobody can tell. The rule of trust-hints.md, 5
  ("the types do not depend on the profile") was there to keep results equal; results are now equal without it, and release may prove more.

### 11.3 The unit, and what a border costs

- The unit is separate-compilation.md's (a directory with its modules; cycles joined). A library is one or more units with a name.
- **A hinted public function**: called as it is. Nothing of its body is read by a user.
- **An unhinted public function**: to another unit it takes boxes and gives a box, in dev. Inside its unit it is whatever inference proves for the unit's own calls, behind the same entry. In release the program
  is seen whole from the stored bodies, and it is specialised where that pays. No error can come of either (P3), so separate-compilation.md's "ask for a hint" (its 12.1), its error at the user's call "with the
  place in the body", and its instances as part of an interface are not needed.
- **An unhinted public class**: its fields take anything; held as what the unit proves, widened where a user stores another value.
- A function of a library that fails to compile for a reason that is not a type's (what the language lacks) is kept in `failed` and is an error where it is reached, as separate-compilation.md, 4, has it.

### 11.4 When C++ is written

The owner left this open. The proposal follows from the layers:

| When | What is made | Why then |
|---|---|---|
| a unit is **checked** (`check`, an editor, building a library with no toolchain named) | layers 1 and 2 | they need no toolchain and are the same for every user. The VM runs layer 2: tests and development need no C++ at all |
| a unit is first needed by a **dev** build for a toolchain | layer 3 for that unit alone, **open**: public methods virtual, unhinted public names as boxes, no fact read across the border (separate-compilation.md, 5 and 7) | it depends on nothing of the program, so it is made once and shared by every program of that toolchain and profile; a library's maker may make it beforehand for the toolchains they name |
| a **release** build | layer 3 for the program whole, from the stored bodies | this is where whole-program proofs pay, and where it may take long |

- So C++ is never written by `check`, and never for the whole program in dev.
- **A unit built beforehand is always open**: it is not built again for "this program loads modules", "this program has a host with threads" or what else a program is. Only the meaning options that the whole
  program must share (`int=`, `threads=racy`) give another copy, and a library says which it was built for, as an imported module's comment demands today.
- An open unit in a release build that has only its layer 3 (no bodies given: 11.5) is linked as it is.

### 11.5 How a library is given

| Form | Has | Bound |
|---|---|---|
| **source** | the text | at the build; checked into the cache on first use |
| **built** (one file, say `kit.snklib`) | layer 1 always; layer 2; layer 3 for the toolchains its maker chose; the source or not | at the build |
| **loaded** (today's `.shbc`) | layer 2 and the digest of the interfaces it was checked against | as the program runs |

- The standard library is the built form, made when Snakehead is (separate-compilation.md, step 3).
- A built library **without bodies** can be used and not specialised; without source it gives tracebacks by name and line only. Whether that is offered is the owner's (section 9, 10): separate-compilation.md, 12.6,
  said no. By P10 it costs no second form, which is the reason to propose it.
- A loaded module is a library that is bound late: compiled against the interface of what it may reach (section 6), carrying that digest, refused at loading where it does not match. `register=` is then one
  half of a general statement, "these units are open to what is bound later", and an interface file is what the program gives a plug-in's author.
- A C library and a host's API stay what they are: declarations (5.5), not units.

### 11.6 How a build is said

The project file states three kinds of thing, one call each, and the command line overrides as today:

| Call | Says | Takes |
|---|---|---|
| `build(...)` | the program: its first file, what it is built as, the meaning of the program, the profile's defaults, the host | `main=`, `kind=`, `pack=`, `int=`, `threads=`, `release=`, `gc=`, `register=`, `refuse=`, `host_threads=`, `host_shares=`, `host_enters=`, ... |
| `library("kit", ...)` | a library that is made here (`sources=`, `toolchains=`, `bodies=`), or one that is used (`path=` to a source tree or a built file) | new |
| `module("kit.io", "plugins.*", ...)` | the options of a module: `hints=`, `typed=`, `pedantic=`, `warnings=` (7.1) | in place of the lists in `dynamic=`, `open_containers=`, `ignore_hints=`, and of `warnings(...)` |

- `snakehead build` with a `library(...)` that is made here builds it; a program names the libraries it uses by `paths=` as now or by `library(path=)`.
- Two names are changed so that "library" and "module" mean Python's everywhere: **`libs=` becomes `c-libs=`** and **`modules` / `no-modules` become `cxx-modules=on|off`**.
- `separate-methods`, `static-cxx`, `no-eager-free`, `assert-ranges`, `hash-seed=`, the profile and the machine's options are as they are; none is about types or libraries.

### 11.7 Where this differs from what is written

- **separate-compilation.md, 6 and 12.1**: replaced by 11.3. Its sections 3, 4, 5, 7, 8 and 9 stand, and its remedy S (specialise on the using side) becomes a matter of release alone.
- **separate-compilation.md, 3**: "a configuration is part of every key", with `host_threads` and "whether the program loads modules" in it. With 11.4 a unit built beforehand has neither.
- **separate-compilation.md, 12.6** and the owner's line on libraries built beforehand: 11.5.
- **trust-hints.md, 5**: "fewer types in dev than in release: what is tested would not be what ships" is not proposed there. With P3 what ships gives the same results; what differs is speed, which a
  release build is measured for anyway.
- **docs/build.md, the cache, and SPEC.md 3.5**: `snakehead.hints` is one of a build's inputs. It goes (5.2).
- **check-cache.md**: 11.8.

### 11.8 Held against check-cache.md (`claude/05-check-cache`, `c620b960`)

Read after the above was written. It is the mechanism under this section, and where the two say the same thing it is the one to follow: what is kept ends at the checked tree (its H2), with no toolchain and no
profile in it; findings are kept with their tags whether shown or not, so that no option of diagnostics is in a key; for dev a unit's C++ is made once, open, for a toolchain, and for release with the program
whole; the standard library is shipped checked. "What is specialised for speed may differ between dev and release, what is specialised for meaning may not" (its section 6) is P11.

Where they differ:

| check-cache.md | Here | |
|---|---|---|
| the key has `dynamic`, `ignore-hints`, open containers and `snakehead.hints` (its section 4) | those are gone; the key has the module's `mode`, `int=`, threads | follows from section 13 |
| the key has "whether the program loads modules"; its section 12 fears a configuration of its own for programs with dynamic code | a unit built beforehand is always open (11.4), and a module's mode is its own, not the program's | to be held against its step 1: whether the library's text can be one for all programs |
| "the usual configurations are two", some 30 MB shipped | 13.6 asks for the library's modules **in both modes**, for a REPL in `cpython`: four, or the library is left out of 13.6's rule | **a cost that 13.6 did not state**; question 9 of 13.9 |
| the rule stays that "what a program means may depend on where its units' borders are"; an unhinted public function is instances and a template (H1), an unhinted public class an obligation (its section 6) | 13.7 proposes that what a `snakehead` unit shows is written, and a `cpython` unit shows boxes: no meaning depends on a border, and those two rows are not needed | the owner's, 13.9 question 5 |
| a package of a third party comes as source alone: a checked tree from outside is not read until there is a verifier for it, and no file is read across versions of the compiler | 11.5 offered a built library as a product, without source | **check-cache.md is right**: 11.5's built form is for what this compiler wrote on this machine, and for what is shipped with it, until the verifier exists. Section 9's question 10 waits for that |
| a plug-in is compiled against `app.exports`, the shapes of the registered modules; the image carries **the digest of each name it uses**, so that a program that only adds names still takes old plug-ins | section 6 and 13.5 said "the digest of the interface" | check-cache.md's is the better form; taken |
| a plug-in's code "stays dynamic code" at first | a plug-in is built in the mode its author names (13.4) | the first is a step on the way to the second |
| an image has no tree | 13.6 has an image carry its tree for the REPL: that is its **H1** (names resolved, not yet checked), which does not depend on the mode | to be added to ir-layers.md's form if 13.6 is taken |
| 49 modules of the standard library are dynamic code, and 1,359 of their 1,809 functions have no hint (**measured** there) | 13.5 said the library is written in the `snakehead` mode | **wrong here, and mended in 13.5** |

## 12. The questions of `claude/05-loading`, answered by the model

That session asked five things of this design (its message of 2026-12-30), from what it built for loading.md, 13:

1. **"Compiled with the inferred types" and "no `TypeError` without a hint", both**: a name whose every writer is seen is held as what is proved; one that a loaded module can write is held as what was seen so
   far and widened when another value comes (section 6). Never refused. Its own idea, a fast path and a path for boxes, is this.
2. **A module that cannot be made dynamic code** (it imports `Generic`): no module is made anything. The unit is the name (P2), so the fallback "compiled as before, with a note" goes with the question.
3. **An int stored in an attribute without a hint that held floats**: stays an int (P3).
4. **A method without hints that a loaded class overrides**: allowed. Its parameters and result are boxes at that border; a method with hints is tested where its result comes back, as now.
5. **Finding a misfit at the border when compiling**: yes, `vm --module` is given the interface of what `register=` names (sections 6 and 11.5).

Two things it found that the model calls faults, whatever else is decided: an unhinted parameter of an exported function is an `Any` in C++ and an `int`, with a `TypeError`, on the VM; and `count = 0` of an
exported module refuses a str. Both are inference that can be seen.

## 13. Two modes, kept apart

### 13.1 The owner's further lines

6. 「CPythonとの互換モードと静的型付けモードは分けたい」
7. 「AOT でビルドしている場合は、CPython との互換モードと静的型付けのモードをどちらも選べる。静的型付けにしている場合は、型ヒントと型が合わなかった場合はビルドの失敗をさせる。VM で動かしている場合、同様にビルドのモードを
   指定できるようにしたい。ただし、REPL を起動している場合、バイトコードがどちらのモードでビルドされていたとしても、インタープリターのモードに合わせて動いてほしい。」
8. 「型ヒントと、値の型がずれたとき、互換モードではタイプエラーにしない。静的型付けのモードでは、通常ビルド時にタイプエラーになるはずだが、動的にライブラリをインポートするなど、プラグインを読み込んだりと、ビルド時に
   決定しない場合のみ、(実行時の) タイプエラーにする。」

(As relayed; two words that the dictation got wrong are written as they were meant.) All three are **[Decided]**; what is built on them here is **[Proposed]**.

### 13.2 What is replaced

The earlier form had one language with a switch for hints (`hints=checked|cpython`) and a group of diagnostics (`typed`). Its default was a middle: hints checked, names without hints free, with tests as the
program runs wherever a value of unknown type met a hint. Line 8 leaves no place for that middle: in the `snakehead` mode a misfit inside a build is the build's failure, and a `TypeError` is for the border alone.

| Earlier | Now |
|---|---|
| P2, "a hint is a contract; no hint is no contract", for every module | the first half is the `snakehead` mode's; the second half the `cpython` mode's |
| P3, "inference cannot be seen", everywhere | in `cpython`. In `snakehead` inference binds, and is seen only as an error of the build, never as the program runs |
| `hints=checked\|cpython` | `mode=snakehead\|cpython`: it also decides what a name without a hint is |
| the group `typed` | gone: it is the `snakehead` mode |
| a test as the program runs where an unknown value meets a hint, anywhere | only at a border of 13.5 |
| a written `Any` used freely everywhere (5.3) | freely in `cpython`; in `snakehead` narrowed before use, as SPEC.md 3.2 has it, which is what leaves no test inside a build |
| P1, P4 to P7, sections 2, 3, 5.4, 5.5, 11 | stand |

### 13.3 The two modes

| | `snakehead` | `cpython` |
|---|---|---|
| What it is | a statically typed subset of Python: an accepted program passes `mypy --strict` with its inferred hints written in, and gives under CPython what it gives here (SPEC.md 3.1, unchanged) | CPython's behaviour for every program of the language that Snakehead has |
| A hint (a claim, 5.5) | the name's type | a comment. It may guide what the compiler expects, behind a test |
| A value that does not fit a hint | **the build fails**. No test is left in the program | accepted, as in CPython |
| A name without a hint | inferred (SPEC.md 3.5); where no one type, written union or base class fits, the build fails with the hint that settles it | takes anything. Held as what is proved, else as what was seen and widened, else a box; never an error |
| What inference finds | binds within the build | cannot be seen (P3) |
| `Any` | only where written; narrowed before use | any name may be one; used freely |
| An int **literal** where a `float` is wanted | **[Decided]** it is the float: `x: float = 0` holds `0.0` (13.10) | **[Decided]** stays the int `0`, as in CPython |
| An int **value** for a `float`, a bool for an `int` | **[Decided]** the build fails (`write float(n)`, `int(flag)`); at a border a `TypeError`. Today it is converted | kept as it is |
| A bare `list`, an untyped decorator, a hint that cannot be checked | the build fails | accepted |
| A function without hints that nothing calls | has no type: not compiled, a warning (as today) | compiled |
| Declarations (5.5): a dataclass's fields, `Final`, a host's stubs, `cdef` | as they say | as they say |
| A fixed width (`i32`) | wraps | the build fails: no result of CPython's to match (5.5) |
| A `TypeError` for a hint as it runs | only at a border (13.5) | never for its own hints; at a `snakehead` unit's border (13.5) |
| `eval()`, what the language lacks | the build fails | the build fails |

- **What differs between the modes for a text that both accept** is then one thing: an int literal in a float's place is a float in the `snakehead` mode and an int in the other, which shows where it is printed, in
  `type()` and in `//`. It is the one listed difference of the `snakehead` mode from CPython in what this note covers (SPEC.md 8.1 item 14, made narrower), and the warning `cpython-diff` can name each place.
- **What `cpython` is of today's**: `# snakehead: dynamic`, taken to its end (hints do not bind either). **What `snakehead` is**: an ordinary module.
- The owner's line 4 of section 8 (no hint: an `Any` to the eye, inferred to compile, no `TypeError`) is the `cpython` mode word for word. In the `snakehead` mode it holds in the weaker sense that no `TypeError`
  comes as the program runs from a type that nobody wrote (13.5's rule on exports sees to it); a name that holds two types fails the build there. Section 9's question 1 is settled so, if this is what was meant.

### 13.4 Where the mode is said, and its unit

**[Decided]** by the owner (2026-12-30): the two are **language modes**, part of the specification of the language, named **`snakehead`** and **`cpython`**. A module has its mode; what a build says is only the
default for code that says none; the REPL runs in its own; and options of speed or of diagnostics stay options that change no meaning. (Sections 13.2 to 13.9 were written with the name `static` and are
renamed; "static" is left where it means "when compiling".)

- So SPEC.md describes two languages over one grammar: section 3 as it is becomes the `snakehead` mode, and a section beside it the `cpython` mode, which is CPython's behaviour less what Snakehead lacks. A
  difference from CPython is listed for a mode (SPEC.md 8.1): 13.10's literal is the `snakehead` mode's alone.
- A module says its mode in its text, `# snakehead: mode=cpython`, which is the place of record: a file read alone says what language it is in. The project file's `module(...)` and the build's `mode=` give
  the default for files that say nothing, and so cannot contradict a file.

- **The word**: `mode=snakehead` or `mode=cpython`. `--mode` for `check`, `build`, `run`, `vm`, `vm --module`, `test`, `repl` and for building a library; `build(mode=)` in the project file. One word for the
  program compiled to C++ and for the VM (line 7).
- **The unit is the module**: the mode says how a text is read. A build gives it to the program's own modules; `module("legacy.*", mode="cpython")` or the comment `# snakehead: mode=cpython` gives one module
  another. A library that was built beforehand, the standard library among them, keeps the mode of each of its modules in its interface. An image of the VM says its mode.
- **The default is `snakehead`** (line 3 of section 8: "the default stays strict"). For the REPL see 13.9, question 3.
- It is an option of meaning (P6): in the key of layers 1 (the check), 2 and 3 of section 11. The tree as it was read, with its hints, is the same for both modes and is kept once (13.6).

### 13.5 Where two modes meet, and what is bound later

One rule: **a `snakehead` module's hints are tested where a value enters from a place that its build did not check.** Inside one `snakehead` build nothing is tested.

| From | Into a hinted place of a `snakehead` module | |
|---|---|---|
| `snakehead` code of the same build | checked by the build | a misfit fails the build |
| a `cpython` module of the same build | the build knows the set of types that the value can have, or not | no type of the set fits: the warning `always-raises` at the call, and a `TypeError` as it runs (CPython would run that far too; the build of the `cpython` module does not fail for a hint, by line 8). Else a test, and a `TypeError` |
| a module loaded while the program runs, a plug-in | not known to the program's build | a test, and a `TypeError` (line 8) |
| the same, compiled in the `snakehead` mode with the program's interface before it (`vm --module`, 11.5) | known to the **module's** build | a misfit fails that build. The image carries the digest of the interface; loading it into a program whose interface differs is an `ImportError`. What only the run shows is tested |
| a host | the C++ types of the glue | a misfit fails the C++ build |

- **Into a `cpython` module** nothing is ever tested, from wherever.
- **What a `snakehead` unit shows to what is bound later** (`register=`, a host that drives it) **has written hints**: a parameter, a result, a variable or a container without one fails the build there. So no
  inferred type is ever a `TypeError` as the program runs, and "a container without a hint behaves as CPython's" (loading.md, 13, decided) is true by there being none on the `snakehead` side of such a border: a
  container that is to take anything is written `list[Any]`, and `snakehead` code narrows what it reads from it. Open containers, `--open-exports` and the module that changes its kind are not needed.
- Containers are shared and never copied. One made by `snakehead` code refuses, at the store, a value that a `cpython` module or a plug-in gives it and that does not fit. One made by `cpython` code and given to a
  `snakehead` `list[int]` is tested there, item by item, and refuses misfits from then on (section 6).
- **A call from `snakehead` code into a `cpython` module**: the result has the type of the callee's hint and is tested as it comes back, since nothing inside that module held it to the hint; without a hint it is
  an `Any`, which `snakehead` code narrows.
- The standard library is of both kinds: its typed modules are `snakehead`, and 49 of its modules are dynamic code today, most of their functions without hints (check-cache.md, 6), which makes them `cpython`
  modules. So a `snakehead` program that uses one of those gets `Any`s from it until its public functions have hints (today the program's own calls type them, which a unit built beforehand cannot have). And a
  `cpython` program meets a `TypeError` of a hint where it gives a `snakehead` module of the library a value that its hint refuses; each place where CPython's own function takes more is a fault of that hint.

### 13.6 The REPL: what it loads runs in its mode

Line 7: whichever mode an image was built in, in the REPL it behaves as the interpreter's mode. (Outside the REPL an image keeps its mode and 13.5 holds; question 2 of 13.9 asks whether that is meant.)

**Why an image's code cannot simply be run the other way.**

- *Built `snakehead`, REPL in `cpython`.* The code holds a hinted or inferred `int` as a machine word, calls a method by its slot, reads a field at its place. A str given to `def f(n: int)` must now run the
  body as CPython would, and the code has no form for it. A test at the entry would refuse it, which is the `TypeError` that this mode must not give.
- *Built `cpython`, REPL `snakehead`.* The code is right for any value, but the mode asks that misfits be failures and that names have types. The hints are comments to that code, and whether the text is a `snakehead`
  program at all was never asked.

**What an image has to carry**: the **tree** of its modules as they were read, hints included (layer 1's part that does not depend on the mode), beside the code of the mode it was built in. Three ways to use it:

| | How | Cost |
|---|---|---|
| **(i) lowered again at loading** (proposed) | the REPL, which has the compiler, checks and lowers the tree in its own mode the first time, and keeps the second code beside the image | the tree in the image (not measured; its size is of the order of the source's); the first load compiles (the front end's time for that module, the library's units being there already in both modes); the compiler must be in the process, which the REPL's is |
| (ii) both codes in every image | made at the build | images and builds twice as large, for every user, of whom few open a REPL; a text that is no `snakehead` program has no second code anyway |
| (iii) `snakehead` code with a second, general body for each function, entered where a test fails | made at the build | (ii)'s size, and two layouts of one class alive at once; nothing gained over (i) |

**What follows, case by case.**

| Image | REPL | At `import` | Then |
|---|---|---|---|
| `snakehead` | `snakehead` | the code as it is | 13.5's borders: what is typed at the prompt is checked against the image's interface as each line is compiled |
| `cpython` | `cpython` | the code as it is | |
| `snakehead` | `cpython` | lowered again from the tree as `cpython` | **always possible**: what was accepted in `snakehead` runs, and more is accepted. Results are the `cpython` mode's, which differ from the `snakehead` build's only where an int literal stood for a float (13.10): `0` is then `0`. Slower: names are held as what is proved or seen, not as what was written |
| `cpython` | `snakehead` | checked as a `snakehead` program | it passes: it runs as `snakehead` code. **It does not pass: the import fails**, an `ImportError` that carries the build's errors, as a build of that text would fail. A text written for `cpython` that gives a name two types is no `snakehead` program, and no mechanism makes it one |
| either, **without its tree** (a firmware's bundle, an image made with the tree left out) | the other mode | an `ImportError` that says the image was built for the other mode and has no tree | |

- The standard library: 13.9, question 9. Proposed is that its modules keep their mode in the REPL too, as part of the interpreter; the other way it is shipped twice.
- State is never carried over: the choice is made when a module is first imported, so no object of one form meets code of the other.
- A program compiled to C++ that holds the VM to load modules (loading.md, 10) is no REPL: its images keep their mode.
- `repl --typed` is `repl --mode=snakehead`.

### 13.7 Libraries and the build, with modes

Section 11 stands, with this: layer 1 is the tree (the same for both modes) and, for each mode it was asked in, the check's findings and the interface; layers 2 and 3 are of one mode. A library built
beforehand says for which modes it has code. A release build of a program may lower a library's `cpython` modules again with the whole program in sight; it never changes a module's mode.
11.3's "an unhinted public function takes boxes" is the `cpython` mode's; in the `snakehead` mode a unit's public names have types, written or inferred inside the unit, and separate-compilation.md, 6, is needed
again for what is public and inferred. Cleaner, and proposed: **what a `snakehead` unit shows to another unit is written**, as for what is bound later (13.5); inference is then a matter inside a unit, and 11.2's
P8 holds in both modes.

### 13.8 The options, again

Section 7's tables stand with these changes:

| | |
|---|---|
| `hints=checked\|cpython` | **`mode=snakehead\|cpython`** |
| the group `typed`; the tags `untyped` and `unchecked-any` as errors | gone: they are what the `snakehead` mode is. `untyped` stays as a report for `cpython` modules, of names held as boxes |
| `dynamic`, `ignore-hints`, `open-containers`, `--open-exports` | `mode=cpython` for the first two (a module that needed `dynamic`; a module whose hints are wrong); the other two gone (13.5) |
| `repl --typed` | `repl --mode=snakehead` |
| tag `never-called` | stays, in the `snakehead` mode |
| `pedantic` | stays with `always-raises` and `unused-ignore`, for both modes |
| `snakehead.hints` | gone in both modes: what `annotate` writes are hints |

### 13.9 For the owner to decide, anew

Settled by the owner's lines: section 9's questions 1, 2, 3, 4 and 6 (1 as 13.3 reads it; 2 by 13.10). Left, and new:

1. **Does only the REPL run an image in its own mode**, as line 7 says and 13.6 has it, or every program on the VM? Proposed: the REPL alone; a program and its plug-ins each keep their mode, with 13.5 between.
2. **The REPL's default mode**: `snakehead` like every command, or `cpython` as today's prompt is. Proposed: `cpython` for the REPL alone, as it is where names are bound again by hand.
3. **A `cpython` image imported into a `snakehead` REPL that is no `snakehead` program: the import fails** (proposed), or it stays a `cpython` module behind 13.5's border, which line 7 seems to rule out.
4. **Images carry their tree** unless it is left out on purpose (13.6, i), at the cost of their size.
5. **What a `snakehead` unit shows outside its build has written hints** (13.5, 13.7): to plug-ins and hosts, and (proposed) to other units.
6. (Settled: the names are `mode=snakehead` and `mode=cpython`, as language modes.)
7. **Integer literals** (13.10): that a name **without a hint** which floats are also written to is a float (`total = 0`, then `total += price`), where today it is an error that says to write `0.0`; and that an
   int literal too large to be a float exactly fails the build.
9. **The standard library and 13.6**: shipped in both modes, so that a REPL in `cpython` has no `snakehead` module in it (twice the size, 11.8), or the library's `snakehead` modules stay `snakehead` there, as built-in
   functions are what they are. Proposed: the second; the library is the implementation's.
8. Section 9's 5 (a loaded module is compiled against the program's interface), 7 (`snakehead.hints` goes), 8 (fixed widths), 9 (no copies of containers) and 10 to 13 (libraries and the build) stay open as they were.

**Decided since by the owner, on check-cache.md's section 11** (`6c79dce7`): when the C++ is made is the mixture of 11.4 (a unit once for dev, the program whole for release), with dev at most 10% slower
across borders; the standard library's kept units are shipped for two configurations; a third party's package comes as source alone; `snakehead prebuild`; for 0.5 `app.exports` only finds errors when a plug-in
is compiled. So section 9's questions 10 and 11 are settled (10: no; 11: yes), question 9 above has its answer in the two configurations (the library keeps its modes in the REPL) unless the owner says
otherwise, and 11.5's built form without source is not offered.

### 13.10 Numbers in the `snakehead` mode: integer literals take the type of their place

**[Decided]** by the owner (2026-12-30): 「リテラルを代入した場合、例えばフロートの変数に0を代入した場合、0.0 を代入した場合、いずれもフロートとして扱われてほしい」; 「互換は 0 のまま」; 「int を float に、bool を int に入れたときは、
静的型付けモードの場合は、エラーにしてよい。ただし…リテラルの整数は、Go のように、代入される側の値に合わせる」. The rules below spell that out and are **[Proposed]**. All of it is the `snakehead` mode's; in `cpython` every value
stays what CPython makes it.

**What a literal is here.** An *integer constant*: an int literal, or `+`, `-`, `~`, `+ - * // % ** << >> & | ^` and parentheses over integer constants alone, computed as Python computes it, with ints of any
size (`2**40 - 1`; `7 // 2` is `3`). A name is never one, whatever it was given: `N = 0` makes `N` an `int`, as a Go `var` is typed and unlike a Go `const`. `True` and `False` are no integer constants, and
`1 / 2` is a float by Python's own rule and needs none of this.

**The rule.** An integer constant has no type until it is put somewhere. Where its place wants a `float`, it **is** that float; where nothing is wanted, or an `int` can be had, it is an `int`.

| Place | `float` is wanted, so `0` is `0.0` | |
|---|---|---|
| a variable or a field with a hint | `x: float = 0`; later `x = 1`; `self.w: float = 0`; a dataclass's `w: float = 0` | |
| an argument, a default | `area(2)` of `def area(r: float)`; `def f(r: float = 1)`; by keyword too | |
| a result | `return 0` in a function with `-> float`; `yield 0` for an `Iterator[float]` | |
| an item | `xs: list[float] = [0, 1]`; `xs.append(0)`; `d["a"] = 0` of a `dict[str, float]`; `p: tuple[float, float] = (0, 0)`; nested alike | |
| a display with floats in it | `[0, 1.5]` is a `list[float]` | today an error |
| the branches of a conditional, `or`, `and` | `x: float = v if ok else 0` | each branch is put in the place by itself |
| a place whose type is a union or a type parameter | `int \| float`, `object`, `Any`: an `int`, since an int fits. `float \| None`, `float \| str`: a float. `T` bound by other arguments to `float` (`max(0, ratio)`): a float; bound by nothing else: an `int` | |
| an overloaded function | the overload that takes an `int` first; one that takes a `float` if none does | |
| a fixed width | `x: i32 = 5`: as today, an error if it does not fit | |
| **a name without a hint** | `total = 0`, and elsewhere `total += price` of floats: `total` is a `float` and starts as `0.0`. With ints alone, or alone: an `int` | today an error; question 7 |

- **Operators need no rule.** `x * 2`, `x + 1`, `x < 0`, `x == 0` of a float `x` are computed by Python's own rule for an int and a float, and give what CPython gives. So do `n * 1.5` and `n / 2` of an
  int *value* `n`: an operation is not a place.
- **Exact or refused.** The constant must be a float exactly (every int up to `2**53`, and those above that are); `x: float = 2**53 + 1` fails the build. A float never shows other digits than were written.
- **The other way is an error**: `n: int = 2.0`, though Go allows it; Python's `2.0` is a float that somebody wrote.
- **An int value for a `float`** (`x: float = n`, `area(len(xs))`, a `list[int]` for a `list[float]`): the build fails and says `float(n)`. **A bool for an `int`** (`n: int = flag`, `count(ok)`, `True` itself):
  the build fails and says `int(flag)`. `n + flag` and `sum(flags)` are operations and stay. An int for a `bool`: fails, as today.
- **At a border** (13.5), where the value comes as the program runs: an int given to a `snakehead` `float`, or a bool to an `int`, is a `TypeError`, as any misfit is. There is no literal there.
- **What is seen.** `x: float = 0; print(x)` prints `0.0` here and `0` in CPython and in the `cpython` mode. That is this rule's meaning, not a leak: it is listed (SPEC.md 8.1 item 14, now of literals alone),
  and the differences of today that came from converting values (the bool that printed as `1`, the int above `2**53` that lost digits) are gone.
