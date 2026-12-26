# Hint-free programs without dynamic code: survey, proposals, experiments

Written 2026-12-26. Marks: **[m]** measured here today, **[e]** an estimate (its ground is given), **[l]** from the
literature. A source is marked *(checked)* where a search today found it, *(memory)* where it is cited from memory
and the link was not opened. Nothing in any repository was changed. Files of this study:

- `proto/flow.py`: a 206-line prototype of the solver of proposal 1, and `richards.out`, its output for Richards;
- `w/x/`: the small programs `a.py` … `f.py`, `v0.py` … `v2.py`;
- `w/awfy/`: `t_richards_df.py`, `t_bounce_r.py` and the copies they were made from.

Compiler used: the built `wrev4` (inference branch, 0.4 merged in), clang 18, `--release`. Machine shared, load 3 to 5
during the runs, so a time is the best of 5 to 40 iterations and moves by some 5%. Build output is deleted.

## 0. The answer in short

1. **The matter is the analysis, not the code that is generated.** Typed code of the shape the compiler already
   writes beats PyPy on Richards (75 ms against 123 **[m]**). What loses the types is that inference is driven by the
   checker's errors in program order. A flow analysis that is order-independent (inclusion constraints, least fixed
   point) finds every name of Richards in 65 ms, with no name unknown **[m, prototype]**.
2. **Generic classes are not needed for Richards.** One class whose field holds "one of these four classes", narrowed
   where a closure reads a field that only one of them has, runs as fast as `Task[D](TaskBase)` (58–76 ms against
   79–81 on the small copy, PyPy 79–82 **[m]**). The typed Richards that beats PyPy is already written that way
   (`assert isinstance(dr, _DeviceTaskDataRecord)`). Inferring type parameters is worth it only for container-like
   classes (Vector, Dictionary), and there it is worth 14% on a small case **[m]**.
3. **A test with a typed copy behind it is not enough where the call itself stays dynamic**: entry tests alone give 22%
   (300 to 234 ms **[m]**). The boxed call and the `Any` result dominate. So closed sets first, speculation last.
4. **Bounce has no `Any` at all** (0 of 44 names **[m]**): its 1.5 times PyPy is the int representation. With the
   ranges of four fields known it takes 44 ms against PyPy's 48 **[m]**.
5. **A program with no `Any` left is 710–840 KB of code smaller** (text 1,107 KB to 397 KB on the small copy,
   1,279 to 439 on Richards **[m]**). So a proof is worth more than a guard on small devices: a guard's fallback keeps
   the whole dynamic runtime linked in.
6. Recorded-run builds should **not** come forward; the recorder should, as a test oracle.

## 1. Experiments

### E1. The Richards shape, five ways (`w/x/a.py` … `f.py`)

100 tasks in a chain, alternately a `W` record with `wf` and an `H` record with `hf`, run 100,000 times: 10 million
calls through `self.fn` with `self.handle`. Milliseconds, best of 5, two runs **[m]**:

| variant | what the compiler would have to do | ms |
|---|---|---:|
| `a` hint-free, today (16 of 29 names `Any`) | nothing | 300–304 |
| `f` as `e`, with `if f is wf:` before the call | (not a fair model: `wf` as a value makes an object each time) | 336 |
| `e` fields hinted, each closure tests its arguments and calls a typed body | tested entries (dynamic-speed.md, 5) | 234 |
| `d` one class, `handle: W \| H` (a variant), `isinstance` in the callee | small union as std::variant | 99–102 |
| `b` `class Task[D](TaskBase)`, `Callable[[int, D], int]` | infer generic classes with a base | 79–81 |
| `c` one class, `handle: Rec`, a tag for the function, direct calls after a class test | lambda set + closed class set | 58–76 |
| PyPy 8.1.1 | | 79–82 |
| CPython 3.14 | | about 1,700 |

What it says: (1) `b` and `c` are equal within the noise, and `c` needs no class to be split. (2) `d` shows that a
std::variant is the wrong representation for a set of classes: a pointer whose class is compared costs less (99 against
58–76). (3) `e` shows that speculation at function entries leaves three quarters of the loss in place.

### E2. Richards itself (`w/awfy/`, inner count 50)

| | ms **[m]** | text |
|---|---:|---:|
| hint-free, the built inference branch (141 of 141 names `Any`) | 893–897 | 1,279 KB |
| typed: one class, `_handle: _RBObject`, each closure begins `assert isinstance(dr, <its record>)`, the function a `Callable` field | 75.3–75.5 | 439 KB |
| the same, the function a tag and `run_task` a chain of four direct calls (`t_richards_df.py`) | 72.6–72.7 | 440 KB |
| PyPy | 122–125 | |

So base class + class test is 0.61 of PyPy, and replacing the function value by a switch gains 4% more. The claim
"typed by hand: 38 ms against 60–77" is confirmed in ratio (other inner count).

### E3. Bounce (`w/awfy/`, inner count 1500)

| | ms **[m]** |
|---|---:|
| hint-free (0 names `Any`) | 72.3 |
| typed by hand | 74.1–74.8 |
| typed, the four fields of `Ball` and the seed as `i32`, the arithmetic on plain ints (`t_bounce_r.py`) | 44.4 |
| typed, `--no-bigint` | 40.4–41.5 |
| PyPy | 47.8 |

Types do nothing for Bounce; field ranges give 0.93 of PyPy.

### E4. A container class used with two element classes (`w/x/v0.py` … `v2.py`)

| | ms **[m]** |
|---|---:|
| hint-free today (11 of 24 names `Any`) | 218 |
| `Vector` with elements `Node \| Edge`, a class test where an element is used | 44 |
| `class Vector[T]` | 38 |
| PyPy | 41 |

The prototype of E5, which does not split classes, gives `Edge.a: Edge | Node` here: a wrong member spreads from the
shared `Vector` into every field filled from one. That spreading, more than the 14%, is the reason for proposal 5.

### E5. A prototype of the solver (`proto/flow.py`)

Python's `ast`, 206 lines: sets of concrete classes for every parameter, result, local, field (by the object's own class)
and list (by the place that makes it); functions and bound methods are values in the sets; only reached functions are
looked at; a call of `o.name(...)` takes a method of the class, else what the field `name` holds; a read `d.x` lets
through only the classes for which some reached store or the class gives an `x` (kept until `d` is assigned or the
branch ends). Run to a fixed point by repeating over all reached functions.

Richards (`benchmark.py`, `richards.py`, entry `Richards().inner_benchmark_loop(50)`) **[m]**:

- 65 ms, 12 rounds; 48 of 50 functions reached (the two not reached are the abstract base's);
- 173 names: 88 of one type, 70 a type or None, 12 "classes of one base", 3 sets of functions, **none unknown**;
- `_TaskControlBlock.function` = the four closures; `._handle` = the four record classes;
- six narrowings, all in the closures: `data_record` from four classes to the closure's own at its first field read; in the
  idler first to `{Idle, Worker}` at `data_record.count` (both have it) and to `Idle` at `.control`: the "count is in two
  subclasses" case;
- with the narrowing off: 187 names, 14 of them fields that do not exist (a store through the four-class name makes a
  field in each). So narrowing has to be part of the solving, not a step after it.

The compiler today: `check` takes 2.2 s and gives 141 of 141 `Any`; its first error is "`_TaskControlBlock` has no method
`function`".

What the prototype does not have: dicts, tuples, generators, exceptions, operators of classes, default arguments that
are not constants, modules as separate name spaces, several versions of one function. It is an experiment, not a start
of the pass.

### E6. Code size

`size` of the executables **[m]**: any `Any` in the program: text 1,107–1,279 KB; none: 393–440 KB. The typed variants
`b`, `c`, `d` differ by 4 KB among themselves.

## 2. The techniques, one by one

For each: what it is; what it would do here; verdict (**take**, **part**, **later**, **no**).

### 2.1 Whole-program analyses of types

| technique, source | here | verdict |
|---|---|---|
| **Cartesian product algorithm** (Agesen, ECOOP 1995, *(memory)*): a function is analysed once for each tuple of concrete argument classes | It is what `Implicit` already does ("checked once per tuple of argument types"). Its weakness is known: precise for functions, blind for data: one field or one list has one type for all its objects | have it; keep for numbers |
| **k-CFA** (Shivers 1988/1991, *(memory)*), **object-sensitive analysis** (Milanova, Rountev, Ryder, TOSEM 2005; Smaragdakis et al., "Pick your contexts well", POPL 2011, *(memory)*) | k-CFA by call string is exponential in the worst case and buys little for object code; object sensitivity (context = the place that made the receiver) is what separates two `Vector`s. Needed only for container-like classes | **part**: proposal 5 is one level of it, with merging |
| **Agesen's/Plevyak's class splitting**, **Shed Skin's iterative class duplication** (Plevyak and Chien, OOPSLA 1994, *(memory)*; Dufour's thesis 2006 and Shed Skin's documentation, *(checked)*: "iterative object contour splitting, where each iteration performs the cartesian product algorithm"; its documentation says it does "not scale very well beyond several thousand lines") | Splitting every class by the types its constructor gets is the "one class a tuple of constructor types" the earlier study already rejected. Repeating CPA after each split is what made Shed Skin slow | **part**: split by groups of making places, once, with a cap |
| **Starkiller** (Salib, MIT thesis 2004, *(memory)*): CPA for Python with data polymorphism by making place, to C++ | Same family as Shed Skin; it gave up on `exec`, `eval` and loaded code rather than fall back. Its lesson is the list of what Python lets a program do behind the analysis's back | nothing new |
| **RPython's annotator** (Ancona et al., DLS 2007, *(memory)*) — *added* | The nearest relative: whole program, one type a variable, joins by nominal base, forward flow to a fixed point, hundreds of thousands of lines. It refuses what it cannot type; Snakehead falls back | the model for proposal 1 |
| **Dart's ahead-of-time "type flow analysis"** — *added*. Sources read today *(checked)*: its call specialiser makes a call direct only on proof, and the type propagator leaves speculation on class tests to the JIT | A shipping whole-program AOT compiler chose proof without speculation, for size and predictability | supports the order: proof before guards |
| **GraalVM native image's points-to analysis with saturation** (Wimmer et al., OOPSLA 2019; "saturation" PLDI 2024, *(memory)*) — *added* | A set past a few members is given up at once instead of tracked. Take the rule: a set over 8 classes is "any object" | **take** the cap |
| **RTA, CHA, VTA** (Bacon and Sweeney, OOPSLA 1996; Dean, Grove, Chambers, ECOOP 1995; Sundaresan et al., OOPSLA 2000, *(memory)*) | CHA/RTA answer "which methods can `o.m()` reach" from the classes that exist or are made; `Unreached` is RTA already. VTA is flow per variable without contexts: that is proposal 1 | subsumed |
| **Andersen / Steensgaard with making places** (Andersen's thesis 1994; Steensgaard, POPL 1996, *(memory)*) | Andersen (subset constraints) for what a name may hold; Steensgaard (unification) for which objects share a layout: lists and container classes that meet in one place become one group, as program-ranges.md already does for lists | **take** both, each for its half |
| **Demand-driven analysis** (Heintze and Tardieu, PLDI 2001; Sridharan and Bodík, PLDI 2006, *(memory)*) | Answers one question without solving all. At 65 ms for 400 lines there is nothing to save; of use later for the editor | no |
| **Recency types / recency abstraction** (Balakrishnan and Reps, SAS 2006; Heidegger and Thiemann, ECOOP 2010; TAJS, SAS 2009, *(memory)*) | The newest object of a making place is tracked exactly until another is made, so `self.x = None` then `self.x = Node()` in `__init__` can be a strong update | **part**: only "the fields of `self` in `__init__` before `self` escapes": the None of such a field is not in its set |
| **Soft typing** (Cartwright and Fagan, PLDI 1991; Wright and Cartwright, TOPLAS 1997, *(memory)*) — *added* | Infer, and put a run-time check where inference fails: the present marker's meaning. Its history says that the checks cluster where data come in from outside | have it |
| **HM with rows, MLsub, Simple-sub** (Dolan and Mycroft, POPL 2017; Parreaux, ICFP 2020, *(memory)*) | They do cure the order problem (constraints first, solution after). But principal types need a fixed meaning for `x.f` and `a + b`; in Python both depend on the class at run time. What is left of MLsub without principal types is lower and upper bounds on a graph: that is a flow analysis | **no** as a type system; the solving order, yes |
| **Occurrence / flow typing** (Tobin-Hochstadt and Felleisen, ICFP 2010, *(memory)*) | `Narrow` has it for `isinstance` and `is None`. New here: a successful attribute read is a test too (E5) | **take** the extension |
| **Hybrid type inference** (Hackett and Guo, PLDI 2012, *(checked)*): static may-sets, with "type barriers" checked at run time where the static set would become wide | The idea that a read from a wide place is checked against the narrow set its users want. Without a JIT the barrier's failure needs a general copy | **later**, as proposal 7 |

### 2.2 Functions as values

| technique, source | here | verdict |
|---|---|---|
| **MLton's defunctionalisation** by control-flow analysis (Cejtin, Jagannathan, Weeks, ESOP 2000, *(memory)*); **lambda sets** in Roc; **Morphic / lambda set specialisation** (Brandon, Driscoll, Dai, Berkow, Milano, PLDI 2023, *(checked)*, DOI 10.1145/3591260) | A function value's type is the set of functions it can be. Two parts: (a) the *types*: the parameters of a function used as a value come from its call places instead of being `Any` (dynamic-speed.md 3, row 4); this is all of Richards's first cause. (b) the *call*: a switch with direct calls instead of an indirect one | (a) **take**, inside proposal 1; (b) **later**: 4% on Richards, 5–25% on the small copy **[m]** |
| **Typed closure conversion** (Minamide, Morrisett, Harper, POPL 1996, *(memory)*) | A closure as an object of an anonymous class with a call method: the generated C++ does that already (`wf_closure_0`). So a set of closures is a set of classes, and proposal 2 covers calls of them | have it |

### 2.3 Copies and generics

| technique, source | here | verdict |
|---|---|---|
| **Whole-program monomorphisation with polyvariance** (MLton; Rust; C++ templates) | Functions: have it. Classes: only where the copies differ in layout or in a hot method, else size is paid for nothing | **part** |
| **Swift**: witness tables and value witnesses, specialised where the optimiser sees the caller (*(memory)*) | The unspecialised form is an indirect call for each operation of `T`: slower than a class test | no |
| **Go**: one body for each "GC shape", plus a dictionary (design documents *(checked)*: https://go.googlesource.com/proposal/+/master/design/generics-implementation-gcshape.md and `...-dictionaries-go1.18.md`) | The size rule to take: all instances of a generic class whose parameters are object pointers share one body where the body never looks into `T`. In C++: the template over a pointer type forwards to one `<py::Object*>` instance | **take** with proposal 5, for size |
| **Rust**: full monomorphisation, `dyn` by table | as C++ | have it |
| **Customisation** (SELF: Chambers and Ungar, PLDI 1989, *(memory)*): a copy of each method for each receiver class | Gives the exact class of `self` in inherited methods. C++ gives the layout already; it would only help calls of overridden methods on `self` | no (size) |
| **Selective argument specialisation** (Dean, Chambers, Grove, PLDI 1995, *(memory)*): copy only where a profile says the copy removes dispatches that run often | The budget rule for every copy made here. Without a profile: weight by loop depth and by the count of removed tests | **take** as the rule |
| **Message splitting, extended splitting** (Chambers and Ungar, PLDI 1990, *(memory)*); **tail duplication on type tests** | After a class test, the code behind is copied for each outcome so that the fact is not lost at the join. Needed in the idler closure of Richards (two narrowings in a row) | **take**, in proposal 2, capped |
| **Polymorphic inline caches compiled ahead** (Hölzle, Chambers, Ungar, ECOOP 1991, *(memory)*) | 0.4's class tests at calls. With a closed set known when compiling, the cache becomes a test against constants, which clang folds and inlines through (the earlier study measured this: Bounce 789k to 484k instructions) | have it; proposal 2 makes it static |
| **Type feedback** (Hölzle and Ungar, PLDI 1994, *(memory)*) | A recorded run. See 2.6 | later |
| **Julia**: a copy of a function for each tuple of argument types, union splitting for small unions, "world age" to drop compiled code when a method is added (Bezanson et al., SIAM Review 2017; OOPSLA 2018, *(memory)*) | The first is CPA at run time. Union splitting (a branch for each member of a union of up to four) is proposal 2. World age needs a compiler at run time | **take** union splitting |
| **Crystal**: every variable's type is the union of what is assigned, methods are compiled for each combination, no `Any` (language reference, *(memory)*) | The closest existing design to what is proposed: a closed program, sets as types, dispatch by test. Its known cost is compile time and code size on wide unions; hence the cap | the model for proposal 2 |

### 2.4 Versions of code chosen at run time, without a JIT

| technique, source | here | verdict |
|---|---|---|
| **Lazy basic block versioning** (Chevalier-Boisvert and Feeley, ECOOP 2015, *(checked)* arXiv 1411.0352; interprocedural, ECOOP 2016, *(checked)* arXiv 1511.02956) | Versions of a block for each set of known types, made when first reached. Lazy making needs a compiler at run time | idea only |
| **Static basic block versioning** (Melançon, Feeley, Serrano, ECOOP 2024, *(checked)*: https://drops.dagstuhl.de/entities/document/10.4230/LIPIcs.ECOOP.2024.28): the same ahead of time, with a bound on versions and a merge rule so that it ends | The right form of "tail duplication" for this compiler. Its two problems are the paper's own: ending, and which contexts are worth a version | **take**, as the mechanism of proposal 2's splits and of proposal 7 |
| **Hopc** (Serrano, "JavaScript AOT compilation", DLS 2018, *(checked)*, DOI 10.1145/3276945.3276950; "Of JavaScript AOT compilation performance", ICFP 2021, *(checked)*): no heavy analysis; guess the likely type from the uses ("hint types"), compile the best code for it behind a guard, keep the general code | Uses as *hints for which copy to make*, never as proof: the same line the earlier study drew. For places whose set is open | **later**, proposal 7 |
| **Speculation with side exits to the general version of the same function** | A JIT rebuilds the interpreter's frame; here both versions are C++ in one function, and the exit is a jump to the same statement of the general copy, which needs every local declared at the top and a label a statement. Readability suffers | **part**: only at loop heads and function entries, where 0.4 has it |
| **Whole-loop / region versioning** | 0.4's loops written twice | have it |
| **Trace-guided AOT** | a recorded run that also says which path is hot. No more than type feedback gives unless whole traces are compiled, which is size | no |
| **Copy-and-patch** (Xu and Kjolstad, OOPSLA 2021, *(memory)*; CPython's JIT) | A fast way to make machine code at run time from templates. Ahead of time the C++ compiler does better | no (the VM's JIT may use it) |
| **Truffle / partial evaluation, first Futamura projection** (Würthinger et al., Onward 2013; PLDI 2017, *(memory)*); **PyPy's meta-tracing** (Bolz et al., ICOOOLPS 2009, *(memory)*) | Both specialise an interpreter to a program *with what was seen at run time*. Ahead of time and without a profile, partial evaluation of an interpreter gives the dynamic code that is there now | no |

### 2.5 Representations

| technique, source | here | verdict |
|---|---|---|
| **Hidden classes / maps** (Chambers, Ungar, Lee, OOPSLA 1989, *(memory)*) | Classes have fixed layouts found when compiling; `Site`/`Answer` are the cache. Nothing to gain | have the equivalent |
| **Storage strategies** (Bolz, Diekmann, Tratt, OOPSLA 2013, *(memory)*): a list of only ints is stored unboxed until something else is stored | For a list whose element set is open (JSON, a host's values). Each store tests the strategy; a change converts the list. In a closed program the solver gives the element type for nothing | **later**, with proposal 7 |
| **Field representation tracking** (V8), **type-stable properties** (HHVM), with a guard on stores and invalidation | Invalidation means throwing compiled code away. Ahead of time the nearest form is: typed field, and a flag of the class that every typed *read* tests once a dynamic store has broken the type. One load and a predicted branch against 14 instructions for a dynamic read | **later** (proposal 8): only for classes that loaded modules or computed `setattr` reach |
| **HHVM's RepoAuthoritative mode and its whole-program inference (hhbbc)** (Adams et al., OOPSLA 2014; Ottoni, PLDI 2018, *(memory)*) | The industrial precedent for "the program is closed, so infer": it types the properties whose every store it sees (private ones) and return types, and leaves the rest to guards from a profile. The same split as proposals 1 and 7 | supports the order |
| **Escape analysis, scalar replacement** (Choi et al., OOPSLA 1999; partial escape analysis, Stadler et al., CGO 2014, *(memory)*) | There (SPEC 5.1). It gets better with proposal 1 without work: a call that is direct can be looked into | have it |
| **Unboxed fields and tuples** (Leroy, POPL 1992, *(memory)*); value classes | There for typed code | have it |
| **Tagged unions (std::variant) in place of `Any`** | E1: for classes a variant is slower than a base pointer with a class test (99 against 58–76 ms). Right only for mixes of primitives: `int \| float`, `int \| None`, `int \| str` | **part**: proposal 6 |

### 2.6 Compilers for Python and its neighbours

| system | what it does | lesson here |
|---|---|---|
| **mypyc** (*(memory)*) | compiles annotated Python, checks types at boundaries, boxes ints as tagged | needs hints; its tagged ints cost what Bounce shows |
| **Cython** | typed where `cdef` says, CPython's objects else | dynamic-speed.md 9 has its figures: slower than the VM on hint-free code |
| **Pythran** (Guelton et al., *(memory)*) | numeric kernels, types from the exported signatures, templates all the way | CPA from typed entries; refuses classes |
| **Codon** (Shajii et al., CC 2023, *(checked)*: https://commit.csail.mit.edu/papers/2023/cc_Codon.pdf) | HM-style bidirectional inference with monomorphisation, no run-time type information; ints of 64 bits, no dynamic fallback | fast because it changes the language; proof that monomorphised Python reaches C speed, and that the price is the semantics |
| **Numba** (Lam et al., 2015, *(memory)*) | a JIT at function entry, by argument types | CPA at run time |
| **Nuitka** | CPython's objects, local type shapes | gains little: no whole-program types |
| **Static Python** (Cinder; Lu et al., "Gradual soundness", 2023, *(memory)*) | sound hints, checks at the border to untyped code, typed entry points beside the checked ones | the two entries of proposal 7 |
| **LPython** | typed subset to LLVM | needs hints |
| **TypeScript to native: Static Hermes** (*(memory)*) | sound typed subset beside untyped code | needs hints |
| **Sorbet's compiler for Ruby** (abandoned, *(memory)*) — *added* | compiled typed Ruby to native calls into the VM | gained little while each operation stayed a runtime call: the same finding as E1's `e` |
| **YJIT** (Chevalier-Boisvert et al., *(memory)*) — *added* | lazy block versioning in production | versions with a cap work at scale |
| **SpiderMonkey dropped its global type inference** (2020, *(memory)*) — *added* | whole-heap type sets with invalidation were replaced by per-place caches | a warning for proposal 8: global facts that can break at run time are costly to keep right. Facts that cannot break (a closed program) are another matter |
| **GraalPy, PyPy** | see 2.4 | section 6 |

### 2.7 Gradual typing and recorded types

| technique, source | here | verdict |
|---|---|---|
| **Sound gradual typing's cost** (Takikawa et al., POPL 2016, *(memory)*); **transient checks** (Vitousek et al., POPL 2017; Reticulated Python, *(memory)*); **nominal guards** (Muehlboeck and Tate, OOPSLA 2017, *(memory)*) | A tag test at each entry and each read is cheap when the test is nominal (a class pointer); wrappers are what is dear. The entry tests of 0.4 are transient checks. Lists crossing by copy (`FieldList`, `Lend`) are the wrapper cost, and the solver removes crossings rather than making them cheaper | have it; use transient checks as a *test build* (below) |
| **MonkeyType, PyAnnotate** (*(memory)*) | types recorded in test runs, written as hints | as an oracle: every recorded type must be in the solver's set. As an input to the build only behind guards (proposal 9) |

## 3. Proposals, ranked

Gain is the factor on the hint-free time unless said otherwise; "PyPy" columns are time over PyPy's.

| # | idea | which programs, how much | sound when | code size; readable C++ | cost | needs | makes needless |
|---|---|---|---|---|---|---|---|
| 1 | **Flow solver**: sets of concrete classes for every place, least fixed point, reached code only, narrowing by successful reads inside the solving; functions are values | Richards: all 173 names found **[m, prototype]**; with 2, 893 to about 75 ms, 7.1 to 0.6 of PyPy **[m by hand]**. duum: 1,264 of 1,269 names are `Any` today; the solver should leave those that come from file data **[e, not run]** | every way a value can reach a place is modelled, or the place is open: 4.1 | smaller: up to -840 KB where no `Any` is left **[m]**; C++ becomes the typed code | medium-large (about 2,500 lines of OCaml **[e]**: the prototype's 200 are a fifth of the constructs) | none | `Anys.widen` and the reloads; "a function as a value has `Any` parameters"; the fields "not known yet" |
| 2 | **Closed class sets with splits**: a place of several classes of one base is the base pointer plus the member list; an operation only some members have is a class test, typed code behind it, CPython's error (or the general operation) for the rest; None is a member like any other | Richards needs it (the closures); E1 300 to 58–76 ms **[m]**; Vector case 218 to 44 **[m]** | the set is closed: solver's condition | + a test and a cold branch per split; versions capped at 4 a block | medium | 1 | generic classes for Richards-like code; most tested entries; the None test of dynamic-speed.md 2 |
| 3 | **Ranges of fields and elements over the program, a field held in a local over a body without calls** | Bounce 72 to 44 ms, 1.51 to 0.93 of PyPy **[m by hand]**; Permute, Queens, Towers, Sieve, List by the earlier study's 64-bit column (-22 to -61% instructions) | program-ranges.md's rules; a store moved to the end of a body is kept before every raise and call | smaller; plainer C++ (`std::int64_t`) | medium (step 1 of program-ranges.md is built) | 1 for which places are ints | — |
| 4 | **Test build `--check-inferred` and the recorder as oracle**: an assertion at every inferred place; recorded CPython types must lie in the solver's sets | no speed; it is what makes 1, 2, 5 safe to ship | — | test builds only | small | 1 | hand-made soundness arguments per feature |
| 5 | **Container classes split by groups of making places** (a `Vector` of nodes and one of edges are two layouts; groups that meet in one place are merged; one class for Python) | Vector case 44 to 38 ms (14%) **[m]**; stops wrong members spreading (E4); DeltaBlue, CD, Havlak, Json: 5–20% **[e]**, not measured | as 1; the class is not open (4.1) | + one layout and the methods that touch it per group, shared by shape for pointer parameters; C++ is a template, as written generics are | medium-large | 1, 2 | "generic classes with a parameterless base"; decision 21's difference could go the same way |
| 6 | **Small sets of primitives as their own types**: `int \| float` (the "int that reaches an inferred float"), `int \| None`, `int \| str`: a tag and a word, operations switched inline | NBody-like code where one int slips into floats; duum's `unpack` results; no `Any` left means -710 KB | closed set | + a switch an operation; readable (`py::Num`) | small-medium | 1 | the dynamic runtime in such programs |
| 7 | **Two entries for a function that open code can reach, and versions after a test by use** (Hopc's hints, static BBV) | only what 1 leaves open: values from files, hosts, loaded modules. E1's `e` says entry tests alone give 22% **[m]**; with the call typed too it is the 58–76 ms of `c` | always (a failed test runs today's code) | + a copy per versioned function; keeps the dynamic runtime | medium (0.4 has entry tests and loop copies) | 1 to say where it is needed | — |
| 8 | **Typed fields of open classes behind a flag** read by typed code | programs with computed `setattr`, `vars()`, loaded modules | always | + a test per read of such a field | medium | 7 | — |
| 9 | **Recorded-run builds**: the class to test for where 7 has no hint; the order of tests | megamorphic places, data-dependent types | always (only behind tests) | as 7 | medium | 7 | — |
| 10 | **A switch with direct calls for a function field of at most four members** | Richards 4% **[m]**, E1 up to 25% **[m]** | closed set | + a few lines a call place | small | 1, 2 | — |
| 11 | **Allocation: a nursery, the short inline path** (earlier study, steps 4 and 6) | Havlak, Storage, DeltaBlue: what types cannot give | — | — | large | — | — |

**Sounds good, not worth it here**: inferring `Task[D](TaskBase)` for classes that are not containers (E1: no gain over
2, and it duplicates methods and adds a base); std::variant for class unions (E1 `d`); entry tests on `Any`
parameters as the main road (E1 `e`); k-CFA; iterating CPA with class splitting to a fixed point (Shed Skin's
compile times); MLsub or HM as the type system; hidden classes; partial evaluation; copy-and-patch for compiled code;
SELF's customisation of every method; side exits in the middle of statements (labels through the generated C++);
recorded runs before the solver; more work on dynamic operations for closed programs (the earlier note: "no part of
the runtime that a cache could shorten is 3%").

## 4. Designs for the best four

The example for all four (`plan/st/rg.py`, 30 lines; the 15 that matter):

```python
class Rec: pass
class W(Rec):
    def __init__(self): self.count = 0
class H(Rec):
    def __init__(self): self.work = 5
class Task:
    def __init__(self, link, handle, fn):
        self.link = link; self.handle = handle; self.fn = fn
    def run(self):
        f = self.fn
        return f(self.handle)
def go():
    def wf(d):
        d.count = d.count + 1
        return d.count
    def hf(d):
        d.work = d.work + 2
        return d.work
    t = Task(None, W(), wf); t = Task(t, H(), hf)
```

Today: 17 of 21 names are `Any`; `run` is `py::dyn::call(f, {py::box(this->handle)})`, `wf` three `py::dyn::getattr/add/setattr`.

### 4.1 Proposal 1: the flow solver

**Pass.** A new module (say `semantic/flow.ml`) run from `Front.load_program` after parsing, `Unreached` and
`Const_params`, before `Infer`. It works on the syntax tree, as those do. Its result is a table from slot (the keys
`Infer` already uses: a parameter by place, a result, a local by statement, a field by class and name, a module variable,
an element group) to a set, and it writes into the tree what `Infer` would have been asked for:

| set | written as | note |
|---|---|---|
| one class or primitive | that type | |
| that and None | `T \| None` | |
| several classes with a base in the program | the base, and the member list in a side table (proposal 2) | until 2 is built: `Any`, as today |
| functions, bound methods, classes used as values | `Callable[[...], R]` from the members' parameters and results | the members' parameters then get types from the calls through it |
| `{int, float}` or another mix of primitives | left to the present engine (forms with constraints; else `Any`) | proposal 6 later |
| empty (nothing reaches it) | nothing: the function is unreached, as D7 has it | |
| over the cap (8 classes), or open | nothing: the present engine decides, so today's result is the floor | |

The checker stays the judge. A hint the solver wrote and the checker rejects is taken out again, the present engine
goes on from there, and a counter of such faults is held at zero by the tests.

**Data.**

- *Values*: primitives; an object of class C; a function or closure (by its def); a bound method (class, def); a class
  as a value; a list, dict, set or tuple *group* (union-find over making places, merged when two reach one place, as
  program-ranges.md has for lists; a tuple has a set for each position).
- *Places*: parameter, result, local web (a local split at assignments that kill it: the "variable split at its
  assignments" of the earlier proposal), field keyed by **the object's own class** and name, module variable, class
  attribute, element of a group, the exception caught by an `except` of a class.
- *Edges*: assignment, call (arguments to parameters, result back), store and load of fields and elements, `return`,
  `raise` to the handlers that can catch, `yield`/`send`, iteration (`__iter__`, `__next__`), operators to the class's
  special methods (both sides, reflected ones), `with`, decorators that only wrap, defaults, `*args`. For a standard
  library function that calls back (`sorted(key=f)`, `map`, `functools.partial`): a summary that says which arguments
  reach which parameters; a function with no summary given a function value opens that value's parameters.
- *Lookup of `o.name`*, for each class in `o`'s set: a data descriptor or property of the class; else an instance field
  with a reached store; else a method or class attribute by the MRO; `__getattr__` if the class has one. This order is
  what ends "a function kept in a field is taken for a method".
- *Narrowing in the solving*: after a read or call `d.name` that completes, `d` holds only the classes for which the
  lookup finds something, until `d` is assigned; dropped at the end of a branch (kept if both branches have it). A class
  with `__getattr__`, or open (below), passes always. The filter only grows as stores are reached, so the least fixed
  point exists and does not depend on order (E5 has the measurement of what happens without it).
- *Several versions of a function*: none by default. A function whose parameter set mixes primitive kinds (`add(1, 2)`
  and `add(1.5, 2.5)`) is solved once for each tuple of kinds, at most 8, as `Implicit` checks it; so numbers keep the
  present forms and the solver does not smear `int | float` over every caller.
- *Open things*: the rows of dynamic-speed.md 3, unchanged. A class is **open** when a computed `setattr`/`getattr`,
  `vars()`, `__dict__`, `dir()`, a host, `register=` or a module loaded at run time can reach it: its fields and its
  methods' parameters take "anything" as a member. A function whose value flows to an open place likewise. In the REPL
  everything is open.
- Sets are bit sets over the program's classes; a set over the cap becomes "any object".

**The C++ for the example** after 1 alone (2 not built): `link: Task | None`, `fn: Callable[[Rec], int]`,
`W.count: int`, `H.work: int`, results `int`, `s: int`; `handle` and `d` stay `Any` since "W or H under Rec, with a use
only one has" cannot be said in a hint yet. So proposal 1 alone gives the facts' "second cause mended": little speed
(47–51 to 48 ms in earlier figures). **1 pays only together with 2**; alone it still removes the reloads (2.2 s
to well under 0.1 s of solving for Richards **[m, prototype]**) and the dependence on order.

**How it falls back.** By construction: what the solver does not write is decided as today.

**`type()`, `isinstance`, `==`, `vars()`, `setattr`, loaded modules.** No class is copied or changed, so `type()`,
`isinstance` and `==` are untouched. `vars()`, a computed `setattr` and loaded modules open the classes they can reach
(above): correct, and slower there. `setattr(o, "x", v)` with a constant name is a store. `del o.x` removes nothing from
a set (sound: sets are upper bounds on what can be there).

**Tests.** (a) The oracle: a recorder under CPython (`plan/goal/rec.py` is one) over tests/corpus, tests/cases and
are-we-fast-yet: every recorded type of every name is in the solver's set. (b) Proposal 4's test build. (c) Order: the
program's definitions and modules shuffled give the same sets (where the shuffle keeps the program's meaning).
(d) The fault counter at zero. (e) `--show-inferred` golden files; `infer_roundtrip_test`. (f) `dynamic_random_test`'s
generator, extended with functions in fields and classes that share a field name.

### 4.2 Proposal 2: closed class sets and splits

**Pass.** In the checker: a new type, "one of C1…Cn under base B" (in messages and `--show-inferred`: `W | H`; in
`snakehead annotate` it is written as the base, with `assert isinstance` lines not added: the hint-free program stays
the source). An attribute read, store or method call on it that only some members answer is accepted in a dynamic
module, and lowered to a new HIR node, `Split { name; members that pass; rest }`. After it the name has the narrowed
type (the existing `Narrow`). A HIR pass after inference (the place the earlier study gave for block versions, so the
VM gets it too) copies what follows a split inside the block for each outcome while the copies stay under a size limit
and four versions; past the limit the rest goes to one general path. None is a member: `x.f` with `x: T | None` is a
split whose None side raises CPython's `'NoneType' object has no attribute 'f'`.

**The C++ it would write** (with 1; closures have no captures here, so they are plain functions):

```cpp
// L6: class Task:
struct Task : py::Object {
    Task* link;                      // Task | None
    Rec* handle;                     // W | H
    py::fn<Int(Rec*)> fn;            // wf | hf
    ...
};

// L9: def run(self):
SNK_SMALL Int Task::run()
{
    SNK_DEF("run", 9, Int);

    py::fn<Int(Rec*)> f = this->fn;
    // L11: return f(self.handle)
    return f(this->handle);
}

// L13: def wf(d):                  d: W | H
Int wf_closure_0::operator()(Rec* d)
{
    SNK_DEF("wf", 13, Int);

    // L14: d.count = d.count + 1   only W has count
    W* d_w = py::exact<W>(d);
    if (d_w == nullptr) [[unlikely]] {
        return py::no_attribute<Int>(d, "count");     // 'H' object has no attribute 'count'
    }
    d_w->count = d_w->count + 1;
    // L15: return d.count
    return d_w->count;
}
```

`py::exact<W>(d)` is one comparison of the object's descriptor with a constant (clang folds two of them and inlines
through, which it cannot do with the cache of a `Site`). For a member list that is a whole subtree of the hierarchy the
test is the existing `isinstance` range test. `py::no_attribute` does what the dynamic read would: in a closed set it
raises CPython's AttributeError; where a member has `__getattr__` or attributes of its own (`dyn_attrs_`), the rest
branch is today's `py::dyn::getattr`.

In the idler closure of Richards (`count` in two classes, then `control` in one) the first split is a two-way test whose
both sides are typed field accesses at different offsets, and the tail is copied: the `Idle` copy is all typed, the
`Worker` copy ends in the AttributeError at `.control`. The second test may **not** be moved before the first statement:
for a `Worker` record CPython runs line one and may return before the failing read.

**How it falls back.** A set over the cap, or open: the name is `Any` and the operation dynamic, as today.

**`type()` …** Unchanged: the test reads the same descriptor `type()` reads. `isinstance` on such a name narrows it as
on a base today. `==` on it dispatches to `__eq__` by the same split, or by the virtual call that exists. Open classes
never enter a closed set. A subclass made by a loaded module is not in any list: its base is open by the rule of 4.1.

**Tests.** Each split against CPython for every member, the failing ones included (class, `args`, message of the
error; the order of effects before it); the size limit by a golden of the C++; the VM through the same HIR.

**What E1/E2 predict**: Richards 0.6 of PyPy; the small copy 58–76 ms against 300.

### 4.3 Proposal 3: ranges of fields and elements

The design is docs/design/program-ranges.md; two additions from this study.

1. **Which places are ints comes from the solver**, on the same graph of places (the earlier study's "one graph, two
   passes").
2. **A field of `self` is held in a local over a body without calls.** Bounce's `self._x += self._x_vel` stores a value
   out of the final range, which the next lines clamp; as a field it has no invariant, as a local it has one at the
   end of the body. An `Opt` pass on HIR: within a region where the effects analysis shows no call and no other
   store that could touch the field, reads become reads of a local, and the store is done once at the region's end and
   before any operation that can raise. Then the range pass sees `x` in `[-300, 800]` inside and `[0, 500]` at the
   store, `x_vel` in `[-300, 300]` (`abs` of a bounded value), the seed in `[0, 65535]`.

**The C++** for `Ball.bounce` (today each field is a `py::Int`, a tagged word that may be a pointer and is a root):

```cpp
// L20: def bounce(self):
bool Ball::bounce()
{
    std::int64_t x = this->_x;            // 0..500
    std::int64_t x_vel = this->_x_vel;    // -300..300
    bool bounced = false;
    x += x_vel;                           // -300..800
    if (x > 500) { x = 500; x_vel = -std::abs(x_vel); bounced = true; }
    if (x < 0) { x = 0; x_vel = std::abs(x_vel); bounced = true; }
    this->_x = static_cast<std::int32_t>(x);
    this->_x_vel = static_cast<std::int32_t>(x_vel);
    ...
    return bounced;
}
```

**Falls back**: a place without a range stays `py::Int`. **`type()` …**: an int is an int; a computed `setattr`, `vars()`
or a loaded module that can reach the class makes its fields unbounded (the writers table of program-ranges.md). With
threads: another thread may see the field only at the points where it is stored; dropping an intermediate value is one
of the schedules CPython allows only if the body has no point where CPython could switch and the other thread read
the field. **This needs a decision** before it is built: either the pass is limited to programs without threads that
share the object, or the difference is listed. **Tests**: program-ranges.md's, and the recorder with value ranges.

**Measured upper bound**: Bounce 74 to 44 ms (PyPy 48).

### 4.4 Proposal 5: container classes split by groups of making places

**When.** After 1 and 2, for a class C where the solver finds a field (or the elements of a list in a field) whose set
is wide *and* is narrow for each making place of C taken alone. Richards's control blocks do not qualify: all are made
at one place and meet in one table. `Vector` in Havlak, CD and DeltaBlue does.

**Pass.** In the solver, objects of such a class are kept apart by making place (for a class made inside a helper such
as `vector_with(elem)`, by the helper's call place: one level, no more). Two groups that reach one place are merged
(union-find); so every place holds one group and **no base class and no virtual call is added**. Groups whose solved
field types are equal are one. More than 8 groups after merging: the class stays one, with wide sets (proposal 2).

**Data.** For each split class: its groups, each with its field types. The class is written as a class template over
the types that differ, exactly as a written `class Vector[T]` is today, and each place has the instance's type.

**The C++** for `nodes = Vector(); edges = Vector()` of E4:

```cpp
Vector<Node*>* nodes = py::init(py::make<Vector<Node*>>());
Vector<Edge*>* edges = py::init(py::make<Vector<Edge*>>());
...
s = s + nodes->at(i)->weight();
```

For size, instances over object pointers share the bodies of the methods that never look into `T` (Go's shape rule):
`Vector<Node*>::at` forwards to `Vector<py::Object*>::at` and casts.

**`type()`, `isinstance`, `==`.** This is where a silent difference would arise, and decision 21 lists it for written
generics. For inferred ones it must not exist: the user wrote one class. So every instance's descriptor names one
*family*, and `type(x)`, `x.__class__`, `isinstance`, `issubclass`, `type(a) is type(b)`, the class's name, repr and
hash use the family; only layout, tracing and the `Answer`s of dynamic places use the instance's descriptor. (The same
would remove decision 21's difference for written generics.) `==` is unchanged: it is the class's `__eq__`, compiled
for each instance.

**`vars()`, `setattr`, loaded modules.** An open class is never split: code the compiler does not see could make a
`Vector()` and hand it to typed code that expects one group's layout. An object of a split class that flows into an
`Any` keeps its instance's descriptor, and dynamic code reads its fields through that.

**Falls back**: no split.

**Tests.** `type(a) is type(b)`, `isinstance`, `repr`, `pickle`-like reflection across two groups; groups that meet late
(`x = nodes if c else edges`) merge and give the same output; the oracle and the test build.

**Measured**: 44 to 38 ms on E4. The larger programs are **not** measured.

## 5. Sequence, with the experiment that decides each step

| step | experiment before it (cheap) | go on if | then build |
|---|---|---|---|
| A | **done here**: the prototype on Richards. Next: grow `flow.py` to the constructs of the 14 programs and duum (dicts, tuples, exceptions, operators; about 600 lines **[e]**) and compare with the recorder | at most 5% of names unknown for a reason other than an open place, and no recorded type outside a set | proposal 4's recorder harness in the tests, then 1 in OCaml |
| B | hand-typed Richards in the shape of 2 (**done**: 0.61 of PyPy). Next: write by hand the C++ of one split with `py::exact` in the generated Richards and count instructions | the split costs at most 3 instructions over the typed read | 2: the type, the `Split` node, then the copies |
| C | Bounce with `i32` fields (**done**: 0.93 of PyPy). Next: the same by hand for NBody's and Mandelbrot's loop counters and for Permute | Bounce under PyPy | 3 (it can run beside A and B: other files) |
| D | DeltaBlue and Havlak with the suite's typed files twice: `Vector[T]` as they are, and `Vector` over a base with class tests | the generic form wins by more than 10% on one of them | 5; else stop at 2 |
| E | after A–C: count the names still `Any` in duum and what makes them so | more than a tenth of the frame time is in dynamic operations on values the program computes (not reads from files) | 6, then 7 |
| F | after E: a recorded run of duum beside the solver's sets | the record names a class for most of the places 7 could not guess | 9 |

**Stop doing**:

- growing the set of `Any`s from checker errors (`Anys.widen`) and loading the program again: keep it only as the floor;
- inferring generic classes with a parameterless base for classes that are not containers;
- tested entries for `Any` parameters as a goal of their own (22% in E1; dynamic-speed.md 5 measured the same on duum);
- testing element types at entries (already dropped there);
- giving a function used as a value `Any` parameters when all its callers are seen;
- shortening dynamic operations for closed programs;
- more kinds of copies by constant argument than `struct` formats and `getattr` names need.

## 6. What these techniques cannot reach

Where a hint-free ahead-of-time program must stay behind a tracing JIT, or beside it:

1. **Types that are data.** Values from JSON, a file format read by a format string that is itself read, `getattr(o, name)`
   with a name from input, `exec`, the REPL, modules loaded at run time. PyPy specialises on what arrives; a compiler can
   only test and fall back (7, 9), and each fallback keeps the dynamic runtime (700–840 KB **[m]**).
2. **Places that many classes reach but one dominates in a run.** A trace follows the common one and inlines through it.
   Only a recorded run tells an ahead-of-time compiler which.
3. **Ints.** PyPy keeps machine ints in a trace and leaves it on overflow. Here an int with no proven range is a tagged
   word and a root; Bounce is the measure (1.51 without ranges, 0.93 with). Counters with no bound (`_count += 1`) and
   values computed from input stay tagged. A copy of a whole function for "all small" is possible only at entries and loop
   heads, at the price of code.
4. **Allocation.** PyPy removes objects that do not leave a trace and has a nursery. Havlak (1.27), Storage (1.08),
   DeltaBlue (1.08) are that, not types: Havlak's own module has 60 of 180 names `Any` **[m]**, all through the shared
   containers, and the facts say allocation dominates. Proposal 5 helps the containers; the rest is proposal 11.
5. **Deep chains of small dynamic calls on one hot path** (iterators over iterators, generators): a trace is one
   straight line through all of them; ahead of time each copy costs size for every path, hot or not.
6. **Dicts used as records with mixed values**: PyPy's maps and strategies; here `dict[str, Any]`.

Where the compiled program stays ahead: start-up and warm-up, memory, programs that are closed (the seven small
are-we-fast-yet programs already), and anything the VM's JIT is given.

**Should recorded-run builds come forward? No.** For closed programs the solver gives what a record gives (the earlier
census: 90–100% of names have one type in a run, the rest are `T | None`, a base's subclasses, or a container class
used with several types: the cases 1, 2 and 5 handle), and it gives it as a proof: no test, no fallback, no dynamic
runtime, and no dependence on which run was recorded. A record is the right tool for exactly the first two items of
this section, and it needs proposal 7's versions to be of use. What should come forward is the **recorder**, as the
oracle of proposal 4: it is small, and it is the only cheap way to find a flow the solver does not model.

## 7. What could not be checked

- **duum** was not run or analysed; every statement about it is from the earlier notes, and its gain is an estimate.
- **Havlak, DeltaBlue, CD, Json** with types, and proposal 5 on them: not measured (E4 is a 40-line case).
- The **prototype** covers Richards's constructs only; its 65 ms says nothing certain about 3,400 lines with dicts and
  exceptions, and the 2,500 lines of OCaml are a guess.
- The **C++ of section 4** is written by hand in the generator's style and was not compiled; `py::exact`,
  `py::no_attribute` and the family descriptor do not exist. The timings stand in for it through typed Python that the
  present compiler turned into C++ of the same shape (class test by `isinstance`, a raise where the fallback would be).
- The fallback branches in those stand-ins raise instead of running general code, so the **size of real fallbacks** is
  not in the size figures.
- **Threads** against proposal 3's held fields, and **loaded modules** against every proposal: reasoned, not run.
- Variant `f` of E1 is not a fair model of a test on a function's identity; the 4% of E2 is the better figure.
- Sources marked *(memory)*: authors, venues and years are as remembered. The PLDI 2023 programme page gave other
  speakers for the lambda-set paper than its DOI record gives authors; the record's are used.
- One machine, shared: times within 5%, ratios near 1 (Havlak, NBody, DeltaBlue, Storage) are not resolved by it.

## 8. Step A carried out, step D, and three questions (added later the same day)

Files: `proto/flow3.py` (the solver, 322 lines), `proto/rec.py` (the recorder), `proto/cmp.py` (one program: counts and
the comparison), `proto/poll.py` (wrong members), `proto/all_d0.txt`, `proto/all_d2.txt`, `proto/rec_*.txt`; the typed
programs of step D in `w/hav_g`, `w/hav_b`, `w/cd_g`, `w/cd_b`; `w/awfy/t_bounce_h.py`. All under
``. The machine's load was 4 to 12 during these runs.

### 8.1 A correction to section 1 (E5) and section 4

E5 said that each of Richards's four closures narrows `data_record` to its own class. Three do. The device closure does
not: its last statement *stores* `data_record.pending`, and a store makes the attribute in CPython, so through the
four-class name the solver gives all four record classes a `pending` (three of them never get one in a run). That is
sound, and no narrowing follows from the read above it. What it costs: a slot in three classes, and the read is typed
without any test because every member has the field with one type (it can sit in the common base). Keeping objects apart
by the place that makes them does not remove it (the four control blocks are made at one place). So section 4.2 needs
one more rule than it gave: **a field that every member of a set has, with one type, is read and written through the
base**; a split is only for a field some members lack.

### 8.2 The solver on the 14 programs

The prototype now has modules (one name space, checked for clashes), default and keyword arguments, lambdas, `nonlocal`,
tuples, slices, Enum classes, list and str methods, bound methods as values, and, as an option, **contexts**: an
object is kept apart by the place that makes it and by the object whose method made it (depth 2), a method is solved
once for each such receiver, a module function once for each call place. The 14 programs have no dict displays, no
generators, no `try` and no operators of classes, so those are **still not in it**.

Counts are by name of the source (a parameter but `self`, a result, a local, a field by class, a module variable or
class attribute), the union over contexts. "set" = several classes; "mixed" = classes with a primitive, or classes of
no common base but `object`.

Without contexts:

| program | functions reached | names | one type | with None | set | functions | int/float | mixed | unknown | splits (bodies) | ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 48 of 50 | 165 | 107 | 47 | 8 | 3 | 0 | 0 | 0 | 6 (3) | 31 |
| DeltaBlue | 104 of 135 | 332 | 219 | 51 | 40 | 1 | 1 | 20 | 0 | 9 (9) | 71–116 |
| Json | 62 of 101 | 126 | 113 | 3 | 7 | 0 | 0 | 3 | 0 | 0 | 59–88 |
| CD | 57 of 77 | 254 | 161 | 38 | 0 | 2 | 0 | 53 | 0 | 19 (12) | 95–105 |
| Havlak | 89 of 113 | 313 | 233 | 30 | 0 | 4 | 0 | 46 | 0 | 10 (9) | 76–92 |
| Bounce | 7 of 9 | 23 | 22 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| List | 10 of 12 | 25 | 13 | 12 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| Permute | 6 of 8 | 16 | 15 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| Queens | 8 of 10 | 26 | 22 | 4 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| Sieve | 4 of 6 | 13 | 13 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1–6 |
| Storage | 7 of 9 | 17 | 17 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2–8 |
| Towers | 11 of 13 | 31 | 25 | 6 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| Mandelbrot | 3 of 8 | 21 | 21 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 3–15 |
| NBody | 13 of 18 | 63 | 63 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 10–13 |

With contexts (depth 2; depth 3 gives the same counts), the five that change or could:

| program | function × context | with None | set | mixed | splits (bodies) | ms |
|---|---:|---:|---:|---:|---:|---:|
| Richards | 58 | 47 | 8 | 0 | 6 (3) | 28–48 |
| DeltaBlue | 294 | 79 | 26 | 6 | 0 | 220–365 |
| Json | 90 | 3 | 8 | 2 | 0 | 64–79 |
| CD | 167 | 56 | 26 | 9 | 11 (8) | 214–271 |
| Havlak | 173 | 71 | 3 | 2 | 0 | 166–201 |

No name is unknown in either. What stays "mixed" with contexts is the container classes' own code (`Vector.append`'s
`elem`, `Entry.value`), which really is used with several types, and in DeltaBlue one `int | float` field. Nine of the
14 programs need nothing but one type or None for every name.

**The compiler today** (`wrev4`, `check --show-inferred`, all modules of the program but the standard library, the
harness's `Run` included, so the name counts are larger):

| | names | `Any` | s |
|---|---:|---:|---:|
| Richards | 163 | 163 | 3.0 |
| DeltaBlue | 363 | 152 | 2.0 |
| Json | 148 | 95 | 0.7 |
| CD | 284 | 157 | 1.7 |
| Havlak | 318 | 132 | 1.4 |
| Queens | 50 | 35 | 0.4 |
| Storage | 43 | 2 | 0.3 |
| Bounce, List, Permute, Sieve, Towers, Mandelbrot, NBody | 392 | 0 | 0.2–0.4 each |

First causes, from `SNAKEHEAD_DYNAMIC_WHY`: Queens "the branches have different types: bool and int" and the abstract
base's result; Json "a list of None is not supported" and "`at`/`get` is called by nothing seen"; Richards as in section 1.

### 8.3 The recorder

`sys.setprofile` under CPython 3.14: at each call the types of the arguments, at each return the result's type, every
local's, and the fields of `self` by `vars()`; every event of a function's first 200 calls, then one in 97. Inner count 1
(CD 10: with 1 the program itself fails). Compared by name with the solver's sets, with and without contexts:

| | names compared | recorded types outside a set |
|---|---:|---:|
| Richards 147, DeltaBlue 265, Json 98, CD 234, Havlak 311, Bounce 23, List 25, Permute 16, Queens 26, Sieve 13, Storage 17, Towers 31, Mandelbrot 21, NBody 60 | 1,287 | **0** |

The first runs listed 19; all were faults of the comparison, none of the solver: 18 were free variables of a nested
function (CPython shows them among the inner frame's locals; the solver keeps them with the outer function), one was
the `__class__` cell that `super()` makes. Not compared: elements of lists and tuples, and which function a function
value is. A recorded run sees fewer types than the solver allows, so this test finds a missing flow and never a set that
is too wide.

### 8.4 Wrong members from shared containers

A member is counted wrong when it is in a name's set without contexts and not in it with them.

| program | fields | fields with wrong members (members) | names with wrong members (members) |
|---|---:|---:|---:|
| DeltaBlue | 38 | 8 (16) | 39 of 334 (105) |
| CD | 31 | 8 (42) | 44 of 254 (193) |
| Havlak | 54 | 11 (41) | 51 of 313 (265) |
| Json | 25 | 0 | 1 of 128 (1) |
| Richards and the nine small ones | | 0 | 0 |

Examples: Havlak's `_BasicBlockEdge._from` gets `Set, Vector, _BasicBlockEdge, _SimpleLoop, _UnionFindNode` beside the
`_BasicBlock` it holds; DeltaBlue's `_Variable.walk_strength` gets `int`; CD's `_Aircraft.call_sign` gets five classes.
With the wrong members, DeltaBlue's `strength.stronger(...)` is a call on "`_Strength` or int".

So **keeping objects apart by making place is needed in the analysis** for three of the 14, whatever is decided about
layouts: it takes the wrong members away (Havlak 46 mixed names to 2, splits 10 to 0), and it costs about 2.5 times the
solving time. It is not the same thing as proposal 5's split of the class in the generated code (8.5).

### 8.5 Step D: generic container classes against one class over a base

Typed by hand, same compiler, the typed programs of `plan/fable-calls/src/typed`. "Generic": as they are
(`class Vector[T]`, `IdentitySet[T: Key]`, CD's `_RedBlackTree[K: _Ordered, V]`). "Base": `Vector` holds `Obj`, a new
empty base of the element classes, every use narrows by `isinstance` (15 places in Havlak, 9 in CD); containers of
ints are a class of their own (`IntVector`), CD's tree stays generic in its value only (`Obj` or `bool`).

| | generic | base | PyPy | text, generic / base |
|---|---:|---:|---:|---:|
| Havlak, inner 15, 2 × 5 runs, seconds | 1.65–1.91 | 1.13–1.54 | 0.98–1.11 once warm | 633 / 575 KB |
| CD, inner 100, 3 × 12 runs, best / median ms | 77.7–78.9 / 79–84 | 55.1–56.0 / 55.5–57 | 165 / 189 | 545 / 497 KB |

**Generics do not win; they lose by 20 to 40%.** The reason is not generics as such: `T | None` of a type parameter is
`Optional<T>`, which is `std::variant<T, std::monostate>` (core.hpp), so `Vector[T]`'s storage is a list of 16-byte
variants, while `Obj | None` is a pointer that may be null (`list<Obj*>`). With that mended, generics should be level
or a little ahead (E4, which has no None, had them 14% ahead). By the rule (build the split only if generics
win by more than 10%) **the split of layouts is not to be built**. Two things follow that are worth doing instead:
`Optional` of a pointer as a null pointer in generic code too (it would make the written generics of Havlak and CD
about as fast as the base form, an estimate), and the contexts of 8.4 in the analysis.

**DeltaBlue was not done**: no typed copy of it exists at hand and typing its 800 lines by hand did not
fit; CD was taken in its place. Typed Havlak still loses to PyPy (1.13 against 0.98 at best): allocation.

### 8.6 Question 1: the two rules being built, against the full solver

The rules: (R1) functions that meet in a field are a group, and a call through it votes for the parameters of all;
(R2) an attribute that one class defines, or several with one type, gives the type of what it is read from. Neither was
run here (they are not in the built compiler); this is what the prototype's data say about them.

| programs | what the solver needed | R1 + R2 |
|---|---|---|
| the nine small ones | one type or None for every name; no set, no function set, no split | nothing to add: they do not apply. What Queens (35 `Any`) and Storage (2) lack today is neither rule: an `if` expression of bool and int, the abstract base's result |
| Richards | 3 function sets, 8 class sets, 6 narrowings: 5 to one class by one attribute, 1 to two classes with the same `count: int` | **all of it**: R1 is the function sets, R2's first half the five, its second half the sixth. The reported 17–22 ms against 10 typed is then not a matter of types found |
| CD | 19 narrowings without contexts: 14 to one class, 5 to several | R2 types the 14 uses; the 44 names with wrong members stay wide, since most are only stored and passed |
| Havlak | 10 narrowings, all to one class; 51 names with wrong members | R2 types the 10 uses; the 51 stay wide |
| DeltaBlue | 9 narrowings: 2 to one class, 7 to several; 39 names with wrong members | least: `stronger`, `weaker`, `execute`, `is_satisfied` are defined by several classes, so R2 gives nothing for 7 of 9 |
| Json | no narrowing; 7 class sets of one base (the JSON value classes) | not needed |

So: R1 and R2 are the whole gain for Richards and are a *use-driven* cure, so they also repair the uses behind a
polluted container without knowing why it is polluted. What they cannot do is what a use does not show: the type of a
field that is only stored and handed on (Havlak's edges, CD's entries), `T | None` where the order of the fixed point
decides today, results of functions "called by nothing seen", and attributes several classes define. On the 14 that
is 134 names in three programs (8.4), and the `Any`s of Json and Queens. An estimate, not measured: the two rules
bring Richards to the typed time's neighbourhood and leave DeltaBlue, CD, Havlak and Json about where they are.
Whether that matters for speed there is doubtful in any case: Havlak typed still loses to PyPy.

One caution on R2 as stated: "one class defines it" is a fact about the program's text, and it is right as a *guess
for a test*. As a proof it needs the solver's condition (no store through a wide name makes the attribute elsewhere:
8.1 is exactly such a case, and there R2 alone would type `pending` as the device record's while three other classes
can get one).

### 8.7 Question 2: size and risk in the OCaml compiler, and a first week

Ground for the size: the prototype is 322 lines of Python for perhaps a third of the language's constructs; the syntax
tree has 68 constructors; `Ranges`, the nearest existing pass (places, a fixed point over the program), is 1,250 lines,
`Unreached` 158, `Infer` 1,287.

| part | lines of OCaml (estimate) |
|---|---:|
| values, places, sets as bit sets, the worklist | 300 |
| expressions and statements (68 constructors; calls, attribute lookup in CPython's order, unpacking, comprehensions, `with`, `try`/`raise`, generators) | 900–1,100 |
| classes: MRO, special methods and operators, properties, `super`, class attributes, Enum, dataclasses | 350 |
| narrowing inside the solving (attribute reads, `isinstance`, `is None`) | 200 |
| contexts (8.4) | 250 |
| summaries of built-ins and of standard-library functions that call back or return what they are given | 300, and it grows |
| open things (dynamic-speed.md 3), hosts, loaded modules | 150 |
| writing the result as hints (through `Infer`'s writer), `--show-inferred`, the fault counter | 300 |
| **sum** | **2,750–2,950**, tests apart |

Risks, largest first:

1. **A flow that is not modelled** (a built-in that calls back, a special method reached by an operator, an exception's
   path). It gives a type that is too narrow, and the checker does not see it. Guard: the recorder over the corpus in
   the tests from the first day, and the test build of proposal 4. This is the only risk that can produce a wrong
   program.
2. **Two engines disagreeing** (the solver's hint rejected by the checker). Harmless by design (the hint is dropped),
   but each case is work; hold the counter at zero on the corpus before the solver's hints are used by default.
3. **The standard library**: its modules are typed code; the solver must take their hints as given and only needs
   summaries for what calls back. The count of such functions is the unknown in the estimate.
4. **Build time**: 0.03–0.4 s here for 400–800 lines with contexts in Python; duum is five times larger and not
   measured. Contexts are the part to cap (a class gets them only if a field of it would otherwise be wide).
5. **Widening by a cap** makes results depend on a number; keep the cap out of the hint record's key.

**A first step of about a week (600–700 lines) that is useful alone**: the solver without contexts, without narrowing
and without sets, used for three things only, each written as an ordinary hint, everything else left to the engine
that exists:

- which functions are reached, and for `o.name(...)` whether `name` is a method or a field holding functions (ends
  "has no method `function`");
- the parameters and result of a function used as a value, from all the calls that can reach it (R1 without the need
  for the functions to meet in one field: a function passed as an argument, as in `for_each`, is covered too);
- a field's and a result's type as the join of everything stored or returned, None included, where that join is one
  class, `T | None` or a nominal base (ends the dependence on order and "called by nothing seen").

With it comes the recorder test. It decides nothing about code generation, so it cannot make a program slower or
larger; on the 14 it would by the prototype's counts settle the nine small programs' remaining `Any`s but Queens' `if`
expression, and prepare Richards for R2.

### 8.8 Question 3: proposal 3, threads, and whether the field must be held

**Bounce's gain holds with the ranges alone.** `t_bounce_r.py` (section 1, E3) never held the fields: each statement
reads and stores the `i32` field. A second copy that loads the four fields into locals and stores them once at the end
(`t_bounce_h.py`):

| best of 15, two rounds, ms | |
|---|---:|
| typed, plain ints | 74.7 |
| fields with ranges, read and stored at each statement | 44.9 |
| fields with ranges, held in locals over the body | 50.4–51.1 |
| PyPy | 48.9 |

Holding gives nothing (clang keeps the fields in registers itself). So the store need **not** be moved, and the part of
4.3 that moved it, with its question about another thread seeing fewer stores, falls away.

What is still needed is the *proof* of the range, and that is where threads come in. A range over all stores does not
exist for `_x`: the first statement stores `_x + _x_vel`, so the range of the stores grows without end unless the
analysis knows that at the method's entry `_x` is in `[0, 500]`. That is an invariant of the object between calls of
its methods: every method that writes the field restores it before it returns or calls out, and inside it the field
passes through `[-300, 800]`. The rule:

1. the field's **representation** is sized for the widest value any statement stores (here `[-300, 800]`), so nothing
   that is read is ever outside its storage, whoever reads it;
2. the **invariant** (`[0, 500]`) may be assumed at a read only (a) in a method of the class, before its first store
   to the field, or (b) anywhere, if no body that breaks the invariant contains a call or a point where another
   thread could run;
3. **with threads**: 2 holds for a class whose objects one thread at a time can reach: the program starts no thread
   (it imports neither `threading` nor jobs: the whole program is seen), or the owner analysis
   (docs/design/threads-owner.md) shows the object is not shared, or every such body runs under the object's lock.
   For any other class the field has no range and stays a `py::Int`, as today. Under CPython a second thread can see
   `_x` at 800, add its own velocity and store 1,100: no range is true of that program, so none may be assumed.

Nothing here changes what a program prints: the rule only decides where the plain-int representation may be used.
The decision asked for in 4.3 is therefore smaller than it was: not "may a store be moved", but "is the owner
analysis's answer good enough to carry a range", and for programs without threads there is nothing to decide.

### 8.9 Not done, not checked (this section)

- **duum**: a hint-free copy exists (`dm/dynamic/duum/engine.py` at hand) but it uses `struct`, bytes,
  dicts and file data, none of which the prototype has. Left.
- **DeltaBlue typed** (8.5). **R1 and R2** were reasoned about, not run (8.6).
- The recorder ran with inner count 1 and samples after 200 calls a function.
- The prototype without contexts reports Queens with one type for every name where the compiler stops at an `if`
  expression of bool and int; the prototype's reading of that expression was not checked against the source.
- The claim that `Optional<T>` is the whole of the generics' loss rests on reading the generated header and
  `core.hpp`, not on a build with it changed.
