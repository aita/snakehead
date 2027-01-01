# Keeping what the checker found, libraries built beforehand, and when the C++ is made

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided by the owner for 0.5 in the seven points of section 11; built in part** (2026-12-31: section 0 says what, and what is not). What section 11 does not name is **[Proposed]**. The owner's words: 「型検査の結果を含めて検査の結果を保存できるようにする / ライブラリはあらかじめビルドできるようにしておく / C++のコードをいつ生成するかは検討」: the results of the checks, the types among them, can be
kept; libraries can be built beforehand; when the C++ is generated is to be looked at.
Marks: **measured** (here, section 2, or on the page linked), **read** (in the code at `827bbb5d`), *est.* (a guess).

It builds on [separate-compilation.md](separate-compilation.md), called *SC* here, and does not repeat it: the unit (SC 3), the remedies O, S, T, G, J for what later code can undo (SC 5), and the test that
a lost fact is found (SC 11) hold as they are. **Inference across a border (SC 6) does not**: the owner decided two language modes the same day, `snakehead` and `cpython` (`types-and-options.md` (`claude/05-types-design`), called *TO* here), and with them what a unit shows to others; sections 3, 4, 6 and 8 follow that. New here: what exactly is kept now that the HIR is H1 and H2, libraries as something one can build, the choice of when the C++ is made, and figures.
Pages on other branches: `hir-check.md` (`claude/05-hir-check`), `ir-layers.md` (`claude/05-bytecode-design`), and `loading.md` as it is on `claude/05-loading` (its sections 9 to 13).

## 0. What is built

| step of section 10 | state |
|---|---|
| 0 | on `claude/05-speed-misc`, not here |
| 1, 2: units kept in memory, the format | **not built** (below) |
| 3: the library shipped | **its C++ is** (`snakehead prebuild -o`, `library-cpp` beside the compiler), its H2 is not |
| 4: the library's C++ once for dev | **built**, another way than planned (below) |
| 5: the program's units, third-party packages, `prebuild` | `prebuild` is **built**, and what `check` said is kept **for a whole program**; units are not |
| 6: release from kept H2 | not built, as there is none |
| 7: `app.exports` | **built**: `Driver.Given_out`, `build --lib --vm --against` |

**The shared C++ of the library** ([build.md](../build.md#build-speed-the-header-form-by-default)). The plan was to give each analysis an open form (SC, remedy O) and so to have each module's text
come out the same in every program. Built instead: the whole library is compiled once as a program of its own, all of it reached, and its text taken by every
development build. What its users may do comes from a class in that program's first module, whose methods keep what they are given, call what is not known and
raise what they like (`Driver.Shared_library.root_text`): it stands where a type parameter or a Protocol does, so the analyses that see a whole program find the worst by
themselves. Function values raise anything, as in a program that loads modules. Every method that is written on demand is written (remedy T).

What the program's own analyses say of a library function stays true of the shared text, since both compile the same Python; what must agree is the **shape** of the C++:
layouts, signatures, names, virtual functions. That is compared, header against header, for each module and program (`Cppgen.Declared`), and a module that lacks
something keeps the program's own C++, with those that import it (remedy J, for these modules alone). A name that the C++ hides another by is chosen module by
module for this.

**`check` keeps what it said, for a program and not for a unit**: every file read or looked for is noted with the answer (`Syntax.Seen`), so nothing that a check rests on
is left out by oversight, and an edit makes all of the program checked again.

**Why no units of the check.** The inference and the search for names that are `Any`s go over the whole program again and again, with the library in it, and leave their findings in tables that no
module owns; steps 1 and 2 need those taken apart first. For `check` of a program with `re` (0.17 s) the parts that they would save are: loading 0.06, inference 0.03, bodies 0.03, analyses 0.04.

**Units with no path between them at the same time** (SC 3): `prebuild` checks each package in a process of its own, several at once. Within one program it would lose: of 400 modules (3.3 s without the
order of initialisation, which step 0 mends) the check of all modules is 0.36 s, loading 0.47 and the analyses of the whole program 2.43; a process for each unit would have to
send its checked trees back, which takes longer than the 0.36 s.

**Measured** (4 cores, Linux, clang 18, 2026-12-31):

| | |
|---|---|
| `check` of a program that has not changed: `re`; `pathlib`; `argparse` | 0.30 to 0.02 s; 0.32 to 0.02; 1.37 to 0.03 |
| ... of one that has changed | as before: the criterion of step 3 (0.1 s with `re`) is **not met** |
| standard modules' objects that dev builds of 1,023 programs of the tests compiled, by four checkouts | 1,892, now 783 |
| of 111 programs that import something, those whose standard modules are all shared | 101 |
| are-we-fast-yet in dev, 12 programs | the same on average, 6% slower at worst (Havlak) |
| `bench/stdlib` in dev, 102 operations | 1% slower on average. Generic containers are 13 to 37% slower in loops of nothing else: `heapq`, `bisect`, `deque.append`, `ChainMap.get`. Their items may be of any class, whose methods may raise. So a program that imports `heapq`, `bisect` or `collections` itself has its own C++ of them |
| the four texts | 35 s to make, together; 51 MB, not compressed |
| a second program with `re`: in the compiler | over 1 s as before: the criterion of step 4 (0.3 s) is **not met**, as its analyses still take the library with it |
| the first dev build that uses a module | slower, as said in section 7: 15.9 s in place of 9.0 for `re` and `json`; after `prebuild --objects` (some 5 minutes) 3.3 s |

## 1. In short

- **Kept: a unit's shape, its H2, its facts, what it owes later units, and its diagnostics.** No C++ in it, no toolchain, no profile. `check` needs nothing else, and all that comes after starts from it.
- **The standard library first, and alone it is most of the gain.** Of the time of `check` in 88 typed programs of the tests that import something, 60% is the standard library's text, declarations and bodies, and most of the analyses' 28% is of its code too; in 69 programs of dynamic code it
  is 72%. Reading it back took 2 to 10 ms where making it took 0.1 to 0.3 s (all **measured**).
- **It is ready for that**: all 3,394 functions of its typed modules have full hints, and the 4,255 bodies with hints that the check of whole modules met (90 of 94 public modules; four cannot be imported alone) all pass (**measured**). SC's step 1 had that as its open question.
- **The C++: a mixture.** A library's build ends at H2. For `dev`, its C++ and objects are made once for each toolchain, at the first use or when asked for, and shared by all programs. For `release` they are made with the program, which is seen whole, as today.
- **That needs open borders first** (SC, remedy O). Today a standard module's C++ is another in every second program: 490 uses in 176 programs had 309 different texts (**measured**). A cache without this step would mostly miss.
- **Two things cost more than the cache would save, and need none.** `check` compares every file's tree with CPython's `ast`, half of its time for a small program; and one check of the order of initialisation takes 17 to 21 s of the 21 to 25 s at 400 modules (section 2.3). They are step 0.

## 2. Measured

A 4-core Linux container, clang 18, the compiler of `827bbb5d` with timers added in a copy (not in the tree); medians of five runs where a row has seconds of one program, else one run. `check` is run with `-X no-ast-compare` unless said.

### 2.1 Where `check` spends its time

| program | whole | load the library's text | its declarations | its bodies | analyses | the program's own |
|---|---|---|---|---|---|---|
| nothing imported | 0.02 s | | | | | 0.00 |
| `json` | 0.09 | 0.022 | 0.003 | 0.015 | 0.021 | 0.00 |
| `re` | 0.26 | 0.061 | 0.019 | 0.063 | 0.075 | 0.00 |
| `pathlib` | 0.37 | 0.124 | 0.034 | 0.075 | 0.086 | 0.00 |
| 90 modules of the library | | 2.6 | 0.44 | 1.5 | 3.0 | 0.00 |

"Load" is parsing, the passes over the syntax tree and the resolving of imports. Times hold also what is not in a column (the start, the rewrites).

| share of the summed time | 88 typed programs with imports | 69 programs of dynamic code |
|---|---|---|
| the library: load | 35% | 30% |
| the library: declarations | 8% | 12% |
| the library: bodies | 17% | 31% |
| analyses (all modules) | 28% | 10% |
| the program itself: load, declarations, bodies | 5% | 11% |
| the rest | 7% | 7% |

(The typed ones are every fourth such program of `tests/cases` and `tests/corpus`, the dynamic ones every sixth `dyn*.py`.) So the third that was known of is only one of three parts of the library's cost. In dynamic code the inference loads a program again
and again (511 loads for 69 programs), **and the library with it**: 1,767 loads of standard modules. There the gain is there within one process, before anything is written to a disk.

### 2.2 What is kept, in size, and what reading costs

| the library's modules that a program loads | lines | H2 | syntax trees | read | write |
|---|---|---|---|---|---|
| `json`: 5 | 1,685 | 0.28 MB | 0.12 MB | 2 ms | 3 ms |
| `re`: 6 | 4,810 | 0.84 | 0.41 | 7 | 16 |
| `pathlib`: 15 | 7,230 | 0.93 | 0.56 | 10 | 23 |
| 90 imports: 113 | 61,584 | 8.4 | 4.8 | 42 | 159 |

By OCaml's `Marshal`, of today's `Hir` and of the functions the program reaches (so the last row is mostly declarations). With every function of the modules `re` and `pathlib` have 0.85 and 1.18 MB. Over whole modules it is 165 bytes a line, so some 12 MB for all of the library. `Marshal` is not the proposal (section 4), it is the yardstick for one. **JSON is too slow to be it**: `re`'s document is 1.8 MB, and reading and
writing it takes 0.33 s, longer than the check it would save.

### 2.3 Two costs that no cache is needed for

- **The comparison with CPython's `ast`**: `check` on `re` takes 0.53 s with it and 0.23 s without. It tests the parser, on every module of the library each time; `tests/parser/diff_test.py --stdlib` does that already.
- **`Check.check_init_order`** follows, from each statement of a module's top, the bodies it may call through the whole program, again for each set of modules imported so far. On `tools/buildbench.py`'s wide program:

  | modules | `check` | of it `check_init_order` | the bodies' check |
  |---|---|---|---|
  | 100 | 0.7 s | 0.3 to 0.5 s | 0.04 s |
  | 400 | 21 to 25 s | 17 to 21 s | 0.2 s |

  (The ranges are of several runs.) With that call left out the 400 modules take 4.3 s. [build-speed.md](build-speed.md) had 3.2 s for this program, so this came later. It matters here beyond its time: it is a **whole-program analysis inside the checker of bodies**, and reads the bodies of imported modules. It has to work from facts (section 3).

### 2.4 The library's C++ from program to program

`snakehead emit cpp` of 176 programs of the tests that import something (every fourth), comments left out:

| | uses of a standard module's file | different texts | served by each file's commonest text |
|---|---|---|---|
| today: headers | 490 | 289 | 251 (51%) |
| today: sources | 490 | 309 | 227 (46%) |
| every function of the library kept: headers | 476 | 187 | 345 (72%) |
| ... sources | 476 | 228 | 303 (64%) |

(173 programs in the lower rows.) The tests use the odd corners, so ordinary programs will share more; but [build.md](../build.md)'s "the same in every program" is not so. What a program reaches is under half of the reason. The rest, by looking at the differences: a method that is `virtual` in one program, classes whose
`repr` is registered, tables for dynamic code and reflection, a test after a call that may raise only here, an order of fields kept, ranges proven of an index, `SNK_SMALL` on what is called once. Each is a row of SC 5's table.

What clang needs for the library's modules, summed over its jobs; a build on 4 cores took a third of it:

| | dev, what the program reaches | dev, whole modules | release |
|---|---|---|---|
| `re` (6 modules) | 9.3 s | 13.2 s | 11.5 s |
| `pathlib` (15) | 14.2 s | 18.4 s | 19.0 s |

With the library's objects there, a second program with `re` still took 2.6 to 3.2 s: clang 1.2 for its own file, and **1.3 to 1.8 s in the compiler itself**, most of it on the library: analyses 0.3, rewrites 0.3, lowering 0.14 to 0.2, key plan 0.24. That part H2 alone does not remove. It goes when the C++ is not made again.

### 2.5 Step 0, built

In 0.5, on `tools/buildbench.py`'s programs (4 cores, clang 18, one run after another on a quiet machine):

| `check` | before | after |
|---|---|---|
| wide, 100 modules | 1.0 s | 0.4 s |
| wide, 400 | 22.6 s | 2.4 to 3.0 s |
| chain, 400 | 28.9 s | 2.5 s |
| wide, 400, each module with a variable and four statements at its top that call its classes | 38.5 s (without the comparison with `ast`) | 5.2 s |

- `check` compares with CPython's `ast` only with `-X ast-compare`.
- `check_init_order` goes by `Init_facts`: what a body reads and binds, calls, makes and imports, collected once. And it follows a
  function again only where a module is missing on which what it did before rested: a module with nothing to run at its top never is one. That, and not the walk through
  the expressions, was the cost of the wide program: none of its 400 modules has a statement at its top, so that none counted as run, and each function of `core` was
  followed for each of 400 sets of modules.
- The same C++, errors and warnings on 4,214 programs of the tests and on 4,200 random ones of up to seven modules. `tests/check_counts_test.py` counts the functions followed.

## 3. What is kept

Five parts for each unit, in SC's files. What differs from SC 4 is in bold.

| part | what | who reads it |
|---|---|---|
| **shape** | public names, signatures, classes, constants, variables, imports and their order (SC 4), and **each module's language mode**. **Of types it holds written hints alone** (TO 8, 10.2): a `snakehead` unit's public names all have them, or its build fails; a `cpython` unit's public name without one is "no hint" | every user |
| **bodies: H2** | the checked tree of each function and method, with an index by name, **before** the rewrites of `opt/`; for generic functions the one body over `T` | release; who specialises; the VM; later MIR |
| **the tree: H1** | of every module, names resolved and not yet checked: it does not depend on the mode. **No templates**: nothing is typed at the use any more (section 6). **No image carries it**: a module keeps the mode it was built in, in the REPL too (decided 2026-12-30; TO 9 and `shared-bytecode.md`, as `claude/05-shared-bytecode` has them). What is left that reads it is a build of the same source in the other mode, which it saves the parsing; whether that is worth its place is open | a build in the other mode |
| **facts** | by function: edges, raises, what escapes, ...; **what the order of initialisation reads: the module variables a function reads and binds, and the imports it runs** | the final pass; release |
| **findings** | obligations (SC 5, G), functions that failed with their error, warnings, **the types that inference found** | the final pass; `check`, the editor, `annotate` |

**Inference's results** are kept in three forms, for three readers:

1. as the types in H2. **Not in the shape**: a user of the unit reads written hints alone, so an edit of a body never makes a user stale. What inference found for a `cpython` unit's public names is kept with the findings, for reports and for a release build's speed;
2. as a list of places with the hint found, what `--report=types`, `-X emit-annotated` and an editor show (`Infer.report`), so that these need no second run;
3. for `cpython` modules (dynamic code), which names are held as boxes, and why (`Anys_report`).

Not kept is how inference came there (the records of its runs): a unit whose key changed is inferred from nothing. [trust-hints.md](trust-hints.md), row c of its section 5, has the finer grain, a component of functions, and can come inside a unit later.

**What of the HIR is not H2's, and must not be written.** Today's `Hir` has some 60 mutable fields in its classes, functions and variables (**read**). They are of three kinds, and the format has to say of each which it is:

| kind | examples | in the file |
|---|---|---|
| found in the unit, final | types, `fields`, `mbody`, `dataclass`, `deq`, `tparams` | H2 or shape |
| true only of a whole program | `mvirtual`, `moverrides`, `subclasses`, `printed`, `compared`, `hashed`, `raises`, `fails`, `unsafe`, `init_skipped`, `skips_base_init` | **no**: the unit's own contribution goes into the facts, and the field is set after loading |
| for C++ alone (CppIR) | `cname_`, `two_phase`, `raw`, site numbers | **no**, once `hir-check.md`'s stage 8 has taken them out. Until then they are written, and the version of the format goes up with that stage |

So this does not wait for stage 8. It does want stages 1 to 3, H1 and the records on it, which are done on their branch: with 0.4's records the file would hold syntax trees inside the HIR.

**Diagnostics** are of three kinds:

- *Of the unit alone*: kept with tag, place and text, **whether the options show it or not**, and filtered when shown. So `--pedantic` and `[lints]` are in no key. (Today a warning is dropped where it is found if its tag is off, so `Diag.warn` has to change.)
- *Of the whole program* ("never called", recursion, SC's obligations): only the facts are kept, and the final pass says them.
- *Errors*: a unit that fails is kept too, with its error, or a second `check` of a broken program would cost all of it again. Its users are not checked, as today.

Diagnostics hold places and quote the source, so they are out of the shape's digest: a comment added in a library does not touch its users.

## 4. When it is made again, and what may read it

**The key of a unit's check**, in two levels as in SC 8:

| part | why |
|---|---|
| the digest of each source, and the listings of the directories where a module was looked for and **not** found | a new file can shadow one, or make an `except ImportError` untrue |
| of each direct import, the digest of its **shape** | not its body, its places or its facts |
| of each template or generic body that was specialised: that body's digest | SC 8 |
| **what changes H2**: each module's **language mode** (TO 5.2: said in the module, or the build's default for a file that says nothing); `--int`; threads (they rewrite the tree); the target system where it decides an import (`Implicit_import.target`). `dynamic`, `ignore-hints` and open containers are no options any more but the `cpython` mode; the record `snakehead.hints` is proposed to go (TO 13), and is in the key while it exists. **Whether the program loads modules** is proposed to be in no key, a unit being built open always (TO 10.3); step 1 tries that | SC 3; TO 4, P7 |
| the compiler: section below | |

**Not in it**: what is for the C++ alone (toolchain, profile, collector, defines, debug information, `--small`, the rewrites' switches, which run on H2, after it), and the options of diagnostics (`pedantic`, the warnings' settings). These are TO's three kinds: meaning, in the key; build, in the key of the objects alone; diagnostics, in none. A module's mode is its own and no configuration: a library has each module once. That is the reason to end the file at H2: the usual configurations are two, with threads and without, where C++ has that number times every toolchain and profile. An option that
nobody has sorted into one of the two lists should fail the build of the compiler, as a constructor missing from the format's writer does; a list in a text would be forgotten.

**The compiler's version.** Two cases, with two rules:

- *The cache of a user's machine*: the digest of the compiler's executable, as now. A new compiler is a miss, and no thought is needed.
- *What is shipped with Snakehead* (section 5): the same digest, written as both are packaged.

**No promise across versions**: a file of another version is never read, not even with a converter. A shape made by an older checker may be wrong by a fault mended since, so a readable format would not make it right. The source is always there, and a miss costs seconds. The format has a number of its own
all the same, so that a reader refuses with a reason (`--explain`), and because the compiler in OCaml and the one in Python will both read it.

**The form**: the schema of [hir-json.md](hir-json.md) in a binary encoding with an index, as SC 4 says, and the two figures it is held to: reading all of what `re` needs within 20 ms (3 times `Marshal`), and reading a shape without its bodies in a tenth of the bodies' time. **Not `Marshal`**, for SC's reasons. A digest of the content at its end; a file that does not read back is a miss.

**Safety.** The reader checks form, not types, and wrong H2 makes code that breaks memory. `hir-check.md` decided that H2 from outside waits for a verifier. So a file is read from two places alone: the user's own cache, written by this compiler, and the directory shipped with it.

## 5. Libraries built beforehand

| library | who builds it | when | where | what |
|---|---|---|---|---|
| **standard** | we | when Snakehead is packaged | beside the compiler, read-only | shape, H2, facts for `--int big`, with threads and without. No objects |
| ... another configuration | the user's compiler | at the first use | the cache | the same |
| **a user's or a third party's package** | the user's compiler | at the first use, or by a command after `pip install` | the cache | the same, and objects if asked for |

- **One command**, `snakehead prebuild [NAME...]`: builds whole units, all of the packages on the project's paths where no name is given; `--objects` for this project's toolchain and profile too. For CI images, installers, an editor at its start. Without it everything still happens, at the first use.
- **A library is checked whole**, not by what a program reaches. An error in a function that nobody calls is kept as `failed` and given by the final pass if it is reached. `prebuild` prints them: an author wants to see them, and nobody sees them today.
- **A package comes as source**, as SC 12.6 has it. Files made by a third party are not read (section 4), and would be of one version of the compiler anyway. A wheel with a unit in it is possible once the verifier of H2 is there; nothing here shuts it out.
- **Size**: some 12 MB for the whole library's H2 in one configuration (from 2.2's bytes a line, by `Marshal`), so *est.* 30 MB for two with shapes, facts and indexes, before compression (`re`'s JSON packs to a seventh). To be measured in step 2, and a reason to ship two configurations and not ten.
- **The precedent** is on `claude/05-loading`: `Driver.Standard` makes one image of the library for loaded modules, once for each compiler and `stdlib/`, in the cache, or takes one that a package brings (`SNAKEHEAD_STANDARD_IMAGE`). The same rules serve here, and that image can later be made from the units.

## 6. What only the using side knows

| | in the library's unit | on the using side |
|---|---|---|
| **a generic function or class** (499 of the library's 3,394 typed functions, **measured**) | checked **once**, over `T`; one body in H2; facts name `T` ("raises what `T.__eq__` raises") | its instance's type from the shape alone, no body read for `check`. In C++ the template is in the header and clang makes the instance; release and MIR make one from H2 |
| ... of a closed list of types (`Numeric`) | each combination, as today (`mono`) | chooses one |
| **`Callable`, `Iterable`, `Sequence` parameters** | the variants that `Read_params` writes, all | chooses one |
| **an unhinted public function of a `snakehead` unit** | **an error of the unit's build**: what a `snakehead` unit shows outside has written hints (decided, TO 8). Inside the unit, and for private names, inference is as today | nothing |
| **... of a `cpython` unit** (dynamic code: 49 modules of the library; 1,359 of their 1,809 functions lack a hint) | takes and gives boxes, compiled once; the shape says "no hint" | a `snakehead` user has an `Any` from it and narrows; a hinted result is tested as it comes back (TO 8). A typed instance is release's choice |
| **an unhinted public class** | `snakehead`: its public fields need hints, as above (SC 12.1 is settled so). `cpython`: its fields take anything | nothing |
| **special versions for speed**: copies for constants (`Const_params`), ranges, value classes, no test after a call that cannot raise | none in dev | release alone, from H2 |

- **For the standard library this question is nearly empty**: its typed modules have no function without a hint, and its dynamic ones are `Any` by nature. So it can be built first, without SC 6 being settled.
- For users' packages it is settled by the modes (TO 8): **what a program means depends neither on where its units' borders are nor on the cache, the profile or the order of builds.** SC 6's rule, that it may depend on the borders, is not needed. What is specialised for speed may differ between dev and release; nothing is specialised for meaning.
- A `snakehead` library whose public names lack hints is told so by its build; `snakehead annotate` writes them.

## 7. When the C++ is made

Three times are possible:

| | **A. when the library is built** | **B. when the program is built** | **C. mixed** |
|---|---|---|---|
| what is kept of a library | shape, H2, C++, objects | shape, H2 | shape, H2; for dev also C++ and objects, made at the first use |
| made for | every toolchain, profile and configuration, or those guessed | this program | dev: this toolchain, once for all programs. release: this program |
| a first dev build with `re`, 4 cores | the link alone, if the guess was right | 4.6 s of clang (**measured**) | the first program *est.* 5.5 to 6.5 s, whole modules; every other as A |
| the next program in dev | nothing | 1.3 to 1.8 s of the compiler (**measured**), and clang where the text differs: every second module today | nothing |
| release's speed | weaker: calls virtual where not `@final`, tests after calls, no ranges or value classes across the border | as today | **as today** |
| release's time | shortest | as today, less the check | as B; ThinLTO's cache as now |
| what is shipped | objects: a set for each clang, GCC, MSVC, Emscripten, and each profile. 63 module objects of dev and release took 71 MB here | nothing | nothing |
| a header or the runtime changes | all objects void | nothing kept | the cache's objects void, H2 not |
| generic code | templates in headers in every case | the same | the same |
| other back ends (VM, MIR ahead of time) | the kept C++ is of no use | start from H2 | start from H2 |

**Decided: C.** In words:

1. **A library's build ends at H2**, for everyone. This is what `check`, the editor, the VM, release and later MIR need, and what is the same on all machines.
2. **Dev** makes a unit's C++ and objects as if nothing were known of its users (SC, O), so they are one text for one key: the unit's H2, the shapes it uses, toolchain and options. They go to the shared cache, where standard modules' objects are now. They are made at the first use, or by `prebuild --objects`.
3. **Release** makes all C++ from H2 with the program seen whole. Nothing of a library's C++ is kept but what lld keeps.
4. **`check` and the VM never make C++.** (`check` does not today either.)

**Why not A**: the objects are of a toolchain that we do not ship, and release would lose what makes it fast. **Why not B**: the compiler's 1.3 s and more for each program with `re` stays, and clang's share too as long as texts differ. **What C costs**: dev and release differ more than now, a call across a border being slower in dev
(not measured; SC step 1 does), and the first dev build that uses a module compiles all of it, 30 to 40% more clang time than now (**measured**, 2.4).

**If it turns out that dev gets much slower to run**, the way back is B for dev with the texts of today: steps 1 to 4 below keep their worth, as they stop at H2.

A plain consequence for S4 of build-speed.md: the common instances (`list[int]`, `dict[str, int]`) belong into an object of the runtime's or the defining unit's, in dev. C makes a place for them, and does not depend on them.

## 8. Loaded modules (`claude/05-loading`)

With the modes a loaded module is in the mode it says, as any module, and its own hints are read by that mode (TO 5.2, 8); in the REPL too it keeps the mode it was built in, and TO 8's border is between it and what is typed (TO 9, as `claude/05-shared-bytecode` has it). Today a loaded module is compiled alone, as dynamic code with its hints taken off, since "the program's types are not known there" (loading.md, 9, item 2), and the image has no hash of an interface. The shape is what is missing there:

- **What the program gives out**: `snakehead build` of a program with `modules` in `[exports]` writes, beside it, the **shapes of the registered modules**, with nothing private, no body and no facts: `app.exports` (the name is open). It is what an author of plug-ins gets from the program's author, and holds no source.
- **`snakehead build --lib --vm --against app.exports plug.py`** then reads the program's types:
  - *first use, no change of the image's form*: errors are found when the plug-in is compiled: a name that is not there, a wrong number of arguments, a type that never fits. The code stays dynamic code, and conversion at the call stays as it is.
  - *second, later*: calls without a search by name, and hints that are kept. That puts assumptions into the image, so it must carry **the digest of each name it uses** (a function's signature, a class's shape), not of the whole module: a program that only adds something still takes old plug-ins. A digest that differs gives the `ImportError` that loading.md, section 3, planned, or the dynamic way for that name.
- **Safety does not rest on it**: the image's verifier works as now, and the shape only says more, earlier.
- **`app.exports` comes from outside**, unlike all other files here. That is allowed for the first use, where a wrong one gives a wrong error message and never wrong code. It has to be a promise across compiler versions, or a plug-in's author needs the program's exact compiler. So this one file is better the JSON text of `snakehead interface`, with a version and strict reading, than the cache's binary.
- **Adapters** (loading.md, 11): for each class that may be derived from, the compiler writes one below it, and loads the program twice for that. A public class's adapter depends on its shape alone, so it can be kept with the unit; the standard library's are in its image already.
- **C, a compiled module in a development build**, needs "a key" by which program and module fit: that is the key of section 7's objects.

## 9. What `check` gains

| | now (**measured**) | after steps 0 to 3 (*est.*) | what is left |
|---|---|---|---|
| `check` with `re`, as a user runs it | 0.53 s | 0.05 s | the start 0.02, reading 0.01 to 0.02, the program |
| ... with `pathlib` | 0.68 s | 0.06 s | the same |
| the 69 programs of dynamic code, summed | 22 s | 7 to 8 s | their own loads |
| 100 modules of the program's own, nothing changed | 0.7 s | 0.35 s after step 0; 0.1 s after step 5 | reading, the final pass |
| 400 | 21 to 25 s | 4 to 5 s after step 0; not estimated after step 5 | analyses are 2.2 s of it, which work on facts then |

The estimate for `re`: load 61, declarations 19 and bodies 63 ms become reading, and analyses, 75 ms, become reading facts. The first two rows also need the comparison with `ast` gone (step 0), which is 0.3 s of each. It assumes that no analysis walks the library's bodies in `check`; `Relations.standard` is off there already.
**The declarations' share alone** (8 to 12%) would not be worth a format. Loading, bodies and analyses are what pays, and they come only if the whole unit is kept, not only its declarations.

## 10. Steps

Each is measured before the next begins, and each can be the last. The order differs from SC 11 in one way: the library before the format, as within one process there is already something to gain and the hard question, whether a unit's result is free of its users, is answered without any file.

| | step | passes when | waits for |
|---|---|---|---|
| **0** | **The two costs of 2.3.** `check` compares with `ast` only when asked to; `check_init_order` works on what each function reads and binds, collected once | the same errors and warnings on all programs of `tests/hir_same_test.py` (5,046; on `claude/05-hir-check`) and `tests/cycles`; `check` of the wide program: 100 modules under 0.45 s, 400 under 5 s; the time grows no faster than the analyses | nothing; in 0.5, not in 0.4.0 (decided) |
| **1** | **The standard library with open borders, kept in memory.** Its units are checked whole, once in a process, and stay between inference's loads. The unit's result may rest on nothing of the program (SC 5); what it rests on now is listed and gets its remedy | the programs' output, errors and warnings as before on the whole test set; each of the library's units gives **the same H2 in two processes with different programs**, compared as JSON; the 69 dynamic programs in under half of the 22 s | `hir-check` stages 1 to 3 in 0.5 |
| **2** | **The format**: written, read back, references between units by name, numbers moved, the fields of section 3 sorted | writing, reading and writing again gives the same bytes, for every unit of the library and of the tests; a program checked from read units has the same H2 as from sources; a constructor, a field or an option that nobody sorted fails the build; `re` read in 20 ms; a damaged or cut file is a miss | 1 |
| **3** | **The library shipped**, two configurations, and other ones in the cache | `check` with `re` under 0.1 s and `pathlib` under 0.12 s on this machine; a source of the library changed, or another compiler, makes it again (tested by changing each part of the key); a read-only installation, and two processes at once, work; the size in the package is stated | 2 |
| **4** | **Its C++ once for dev** (section 7, C) | over the 176 programs of 2.4, **one text for each module and key**; the second program with `re` spends under 0.3 s in the compiler; dev's run time on are-we-fast-yet no more than 10% worse; release's C++ byte for byte what it was | 1, 3 |
| **5** | **The program's own units and third-party packages**: keys, the final pass, failed units, kept warnings, `prebuild` | SC 11's test, all four parts, with a random row of edits; every part of the key left out on purpose is found by it; the edit of one body at 100 modules: front end under 0.15 s | 2; SC 12.1 and 12.2 decided |
| **6** | **Release from kept H2** | the same C++ as from sources, byte for byte | 5 |
| **7** | **`app.exports`** for loaded modules: first use | an error in a plug-in's use of the program is found by `build --lib --vm --against`; an image made with and without it is the same byte for byte | 2 (the shape), `claude/05-loading` merged |

**The largest risk is step 1**: what the checker leaves in global tables. There are some 700 tables and references in the front end's modules, 175 places that empty one (**read**), and nobody has a list of which belong to a module. A table that is forgotten gives a program that is right alone and wrong after another. The comparison of the same unit
in two processes is there for that, and it is why step 1 has no file: a fault is then one of the split, not of the format.

**With the compiler's move to Python**: steps 1 and 2 touch what is translated. Step 0 is free of it. SC 12.3 asks which compiler gets this first; as `python_of_ocaml` now translates the OCaml (`hir-check.md`, stage 5), what is made in OCaml arrives in Python by itself, so: OCaml, and within what the translator takes.

### Before the units: what was quadratic (2026-12-31, `claude/05-incremental`)

Asked for by the owner as the first part of the units (「先行する」): an edit of one module of a large program, the compiler itself as Python (292 modules, 377,000
lines), took as long as a build of all of it. Before anything was kept in files the time was measured, and most of it was not work that a
unit would have saved but searches whose cost grows with the square of the program. They are mended, which shortens every build, a first one too, and
the compiler in Python as well. `snakehead emit cpp`, 4 cores, seconds, **measured**:

| | before | after |
|---|---|---|
| parsing, imports | 17 | 7 to 8 |
| inference | 25 | 2 to 3 |
| the check that counts | 23 | 9 |
| analyses | 58 | 24 |
| rewrites, and the analyses again | 59 | 25 |
| lowering and printing (by processes) | 45 | 16 to 20 |
| all | 234 | 88 |

- **What it was**: sets of exception classes joined by searching lists, 10 million edges in the call graph (a value of a large tree of classes runs hundreds of
  methods), a function value's type compared with every other at each round, the order of initialisation followed through the whole program for each statement
  of the entry module, and one def without a hint that had every body of 280 modules checked again in each run of the inference.
- **C++ must not depend on a variable's number.** The numbers go through the whole program, so an edit moves those of all later modules. Two orders of
  declarations were a hash table's by these numbers: modules that nobody touched were compiled again by clang. `tests/numbers_test.py` writes each program's C++ from two
  beginnings (`SNAKEHEAD_NUMBERS_FROM`). Anything that is to be kept of a module needs this.
- **A whole dev build after an edit** of one body in a late module (`opt/spread.py`, 11 modules import it): 122 and 130 s (two edits), the first build 530 s. Some 35 s of it are
  clang's and the linker's: the edit added a line, and the bodies of small functions stand in the module's header with their line numbers, so its importers were compiled too.
- **What is left for the units**, of those 88 s, where one body of a late module was edited (*est.*): parsing and the check of the other modules, 15; the analyses, 45, which need the
  summaries of section 13's last list; the C++ of modules for which no fact changed, 12 to 15. No hot spot is left in any of them: the profile is flat.

### For who makes the units

State of `claude/05-incremental`, 2027-01-01, on `claude/05-selfhost-front` at 88143fec6e. The same program translated from that tree: 272 s there, 105 here, the same
C++ and messages byte for byte.

- **Nothing of a program is in files yet**, and no form of a key was chosen. A module's language mode (later its dialect) goes into the unit's key, as section 4 has it; `Library_store.options`,
  for the standard modules, has no place for it yet.
- **Order proposed**: the standard library first (section 13, "What is left"), with `program_state` and `library_store_test` to find a table that was forgotten; then the program's modules.
  Both need the same parts: references in a body found again by name, numbers moved, summaries of the analyses. Whether and when is the owner's to say.
- **What it can rest on**: each load numbers from the same (`Front.first_ids`), what goes by a number starts again with them (`Front.reset_by_id`: a new table by `vid` belongs there), and
  the C++ goes by no number (`tests/numbers_test.py`). `Unchanged.gaps` is of one run and is no form for a file.
- **`Marshal` is of no use to the compiler in Python**: a form that it reads too is a decision to make first.
- **How the time was found**: a clock at each phase, and stacks taken with gdb (perf loses OCaml's callers at each call of C). Sampling favours shallow stacks, so a phase's own clock has the last word.
- **Merging with `claude/05-next`** (d6043aec82): a clone with recent commits alone finds old merge bases and thousands of false conflicts; `git merge-tree --merge-base=4a6f35cfaf` has
  38 files beside the golden ones, 35 of them between `claude/05-selfhost-front` and `claude/05-next` without this branch. Of this branch are four places: `front.ml` (`load_program`'s numbers: both sides' lines),
  `infer.ml` (`Unchanged.order_too := whole` stays), `unchanged.ml` (this side) and `docs/types.md` (this side).

## 11. Decided

By the owner, 2026-12-30, as passed on by the session that coordinates the work: 「OK。」 to the question whether to go as recommended here, with step 0 in 0.5.

1. **When the C++ is made**: mixed (C of section 7). A library's build ends at H2; dev's C++ and objects are made once for each toolchain and shared; release makes its own from the whole program.
2. **Dev may run slower across a library's border** for that, by 10% at most, as step 4 tests it.
3. **Snakehead ships the standard library's units**, for two configurations, *est.* 30 MB before compression.
4. **Third-party packages come as source** and are built on the user's machine, as SC 12.6 has it. Units inside wheels are not planned; they would first need the verifier of H2.
5. **A command to build beforehand**: `snakehead prebuild`.
6. **`check` does not compare with CPython's `ast` by default.** Step 0 as a whole goes into 0.5, not into 0.4.0.
7. **`app.exports` in 0.5, for errors alone**: section 8's first use.

**Settled since by the owner's decisions in TO** (its section 12, lines 12 and 13): how options are sorted (section 4); that a type which inference found is no part of a shape (section 3); what an unhinted public function or class is across a border (section 6, and with it SC 12.1).

**Open**, and needed before step 5: the directory as the unit (SC 12.2), which now also decides which names must have written hints.

## 12. What is not known

- What dev programs lose with open borders. Nothing here ran one.
- Whether the bodies of the library stay the same when a program has `cpython` modules (dynamic code): today's text has copies of functions for `Any`s there (`random`, 2.4). If they cannot be made part of the unit, dynamic programs get a configuration of their own, and the library three or four in place of two.
- The 4,255 bodies were checked within programs that import one module each, not as open units, and the dynamic modules only where another module uses them. That none fails says that their types hold, not that no refusal of SC 5 (G) awaits.
- Windows, MSVC and WebAssembly were not measured, nor users' packages: the programs are the tests'.

## 13. Built: the standard library's files

(2026-12-31, before steps 1 to 3 and beside them: no unit of section 3, and nothing here waits for one.) What made it possible without taking the
checker's tables apart: a program of dynamic code is loaded several times in one process, so there was already what a load takes of a standard module from
the load before (`Front.kept`, with the state that it goes by, `kept_key`), and what a run of the inference need not check again
(`Unchanged`). Both are now written to files by a process that loads the module and nothing else, and read by every program (`Library_store`, `Driver.Library_units`).

- **Kept, for each module**: its tree as the loader leaves it, the names it binds, what its rewriting tells in tables (`Library_store.tables`), and the bodies that pass, whole modules checked.
- **Not kept**: the checked bodies, the analyses' findings, C++. The check that counts and the analyses still go over the library with each program, so `check` with `re` is not yet the 0.1 s of step 3.
- **A program that changes what a module becomes** (it assigns a class attribute of it, dynamic code asks for more of its names as `Any`) makes that module itself, as before, and those that import it.
- **The key**: a digest of the compiler's sources and its OCaml (`cli/compiler_digest.ml`), the names of the files in `stdlib/`, the options and variables of the environment; in the file the source's digest and a stamp of each module that it imports. An option that changes a standard module's
  tree and is in none of them is a fault that `=verify` shows.
- **`Marshal`, against section 4**: these files hold trees of the compiler's own, for the compiler of the same sources alone, and are read as they are; a digest comes first. What section 4 has against it, readers in other languages and formats that last, does not apply. They are of no use to a compiler in Python, which has to write its own.
- **How it is known that no table is forgotten**: `compiler/ocaml/tests/program_state` goes over all that the compiler holds, by the roots of the OCaml program, and `tests/library_store_test.py` compares that with the files and without, for each module of `stdlib/`. It found every table of the list.
- **What another process makes, not the program that needs it**: so no file can hold anything of a program.

**Measured** (4 cores, Linux; the least of nine runs of `check`, in ms, which differ by a tenth from one time to another; the instructions are callgrind's and do not):

| program | without | with | instructions |
|---|---|---|---|
| nothing imported | 16 | 18 | |
| `json` | 87 | 77 | 25% fewer |
| `re` | 247 | 195 | 25% fewer |
| `pathlib` | 272 | 191 | 38% fewer |
| `argparse`, typed | 1,111 | 1,017 | |
| `argparse`, dynamic | 2,158 | 1,838 | |
| `bench/stdlib/b_csv.py`; `b_codec.py` | 563; 579 | 438; 469 | |

Of `re`'s 250 ms loading was 61 and is 10 to 16; inference was 46 and is 27 (what the modules declare is still declared in each run); the check that counts (38) and the analyses (75) are as they were.
The first use of a module: `check` with `re` 0.86 s, once. All of the library beforehand: 28 s, two sets of options of 9.7 MB each, 8.8 MB together compressed.

### What is left: the check that counts, and the analyses (0.6)

Decided by the owner, 2026-12-31: 「段階 C はフロントエンド置き換えの後、0.6 の最初にする」: this comes after the front end is replaced, first in 0.6. What was learnt for it:

- **What it would save** (`check` with `re`, ms, **measured**): the check of the library's bodies 38, the analyses 75, of which raises 15, claims 18 to 20, restrictions 18; for dynamic `argparse` 340 to 380 and 610. A build has more that is the library's: after the rewrites the analyses run
  again (135 for `re`, 300 before section 13's work), lowering 142, writing 67. The last two are the shared C++'s matter (section 0 on `claude/05-check-cache-impl`), not this one's.
- **The bodies** (*est.* 600 to 900 lines). To be kept in a file they need: their classes, functions and fields found again by name in the program that reads them; the numbers of variables, statements and allocation sites moved; the tables that are asked by such a number (`Defassign.covering`,
  `exception_sites`, `Check.flags` ...) kept with them; and none of the fields of section 3's second row. Which tables these are need not be guessed: `program_state` can be called after the check as it is now after the load (`Front.on_loaded`).
- **The analyses** (*est.* 800 to 1,500 lines, most of them in `Effects`). What a library's function raises is not its own: a class of the program that derives from one of its classes, and any function value of the program, change it (`Effects.fn_raises`, `any_generator_raises`). So a summary has to say what it takes from its callers, not a set. This is the hard part.
- **A number is not always one**: the class of a C type is made once for a program, in whichever run of the inference meets it first, and its `__eq__`'s parameter has a number that another variable may have too (`Cdata_check`). It has no body, so nothing goes wrong by it today. Numbers that are moved would have to know of it.
- **Proofs** (`Relations`) are kept within one process only (`Relations.walked`). In a file they would need a key of the body's content, and a key that lacks something takes away the test of an index that is needed. Decided against for 0.5.
- **A front end in Python** cannot read these files, nor write them (`Marshal`, and `Obj` for the tables of several types; both in `Library_store`, and two calls in `Front`). Where `Library_store.compiler` is empty nothing is read or written and every module is made as before, so it can do without; for its own it needs a form of
  its own. What carries over is what is kept and by which key, `kept_key`, the list of the tables, and the two tests. Whether the translator takes `Library_store` as it is was not tried.
- **Not tried** here: macOS and Windows.
