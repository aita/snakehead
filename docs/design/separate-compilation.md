# Separate compilation by package

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed for 0.5** (2026-12-27). Of it, built since: the dev build's C++ of the standard library as one text for all programs, and checks of packages beside each other by `snakehead prebuild`; [check-cache.md](check-cache.md), section 0, has both, and why the units of one program are not checked in parallel. The goal and the points of section 1 are the owner's; the rest is **[Proposed]**.
Marks: **measured** (elsewhere in these pages, linked), **read** (in the code at `d23feb18`), *est.* (a guess, to be measured).

The goal: large programs, types inferred, compile faster than Rust and in about the time Go takes.

**In short.** A package is checked, inferred and compiled once, and what it is to others is kept on disk. A unit is compiled as if it did not
know who uses it; what it cannot know is assumed at its worst, specialised on the using side, or left to a final pass. A dev build stays
with that; a release build loads the same checked trees and analyses the program whole, as today. This removes the libraries' cost and makes
the front end's work follow the edit. **It does not by itself reach the goal for the first build of a program's own code**: most of that time is the C++ compiler's
(section 2), which needs steps 6 and 7, or the register VM for development.

It takes the place of what is left of S6b in [build-speed.md](build-speed.md). S6b caches the state of modules in a program that is still checked
whole, so its keys must hold every fact that came from elsewhere. Here a unit's result depends on less.

## 1. The points agreed, held against the code

| point | holds? |
|---|---|
| The unit is a package | In part. Many programs have none: `core.py`, `game.py` beside each other. And one large package would be checked whole at each edit. Section 3 defines the unit |
| `.snki` is written and not read | Yes (**read**, `driver/summary.ml`). It is also not enough to read: a type is its printed name, a default may be `<list[int]>`, escapes are by name |
| Types are settled from the defining side; what is undetermined becomes `Any` or gets a version on the using side | Only the second, in typed code. SPEC.md 3.5: an unhinted function is a template, typed by its **callers**, and inference never writes `Any` outside a module with `# snakehead: dynamic`. Section 6 |
| Type sets may grow without rebuilding; the flow solver only grows | The solver's sets do (**read**, `flow.ml`). What is made of them does not: a set of one type is a hint, of two an `Any` or a base class. And the solver does not run at all where the program is not seen whole (`Front.whole_program`). Section 5 |
| Unused functions go at the end; one that cannot be compiled is an error only if reached | Not today: `Front.reach` runs **before** the checker, which never sees the rest. So whole libraries would be checked for the first time; how many of their functions fail is not known (step 1 counts them) |
| Dev builds instantiate common types once | Not built: S4 of build-speed.md, a prototype not begun. Generic code is C++ templates, instantiated in every C++ file that uses them |
| Whole-program analyses work from summaries | Possible: `Callgraph` already separates edges from bodies, and `Facts` records what a lowering read. But each has a default today that is right only for a whole program |

Two things exist already that this builds on:

- **The open world.** A program that loads modules while it runs is compiled for callers and classes nobody has seen: `Effects.loads` (a function value
  may raise anything), `Class_consts.open_ended`, `Hold.unseen_classes`, `Early_reads.open_to_loaded`, `modules` in `[exports]`. They cover dynamic code and what is registered; a unit needs the same for all that is public.
- **`std/<module>-<key>/`** in the shared cache: a standard module's object, shared by programs whose C++ of it is the same ([build.md](../build.md)). The front end still
  runs over it each time, and its text still depends on what the program reaches.

## 2. Where the time goes

| what | time | |
|---|---|---|
| 100 modules, about 9.5k lines, Windows, 16 logical cores: `check` / clean dev build, warm cache | 0.39 s / 12.4 s | **measured**, build.md |
| the same, Rust debug, chain / wide: clean | 7.4 s / 4.8 s | **measured**, build.md |
| an edit of one function, 100 modules (wide), Windows: front end 0.52, key plan 0.13, clang 0.29, link 0.21 | 1.35 s | **measured**, build-speed.md, S6b |
| `check` of a program that imports `json`; `re`; `argparse` | 0.2; 0.5; 2.3 s | **measured**, [flow-types.md](flow-types.md), 9 |

So a library can cost more than the program's front end, and clang costs more than both. The two generated programs have hints everywhere;
inference is not in those figures. Go has not been measured.

**Figures of the measuring session** (compile time by stage at 1k to 100k lines), to be filled in; nothing below rests on a guess of them:

| lines | hints | parse | infer | check | analyses | lower, emit | clang | link | peak memory | Rust | Go |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1k | | | | | | | | | | | |
| 10k | | | | | | | | | | | |
| 100k | | | | | | | | | | | |

They decide the order of steps 3 to 7 (section 11), and whether inference inside one large unit is a problem of its own (S6b's "inference without a fixed cap of runs").

## 3. The unit

- **A directory with its own modules is a unit**, as in Go: `app/net/*.py` is one, `app/net/tls/*.py` another. A module that lies in no package (beside the program's first file) is a unit by itself.
- **Units that import each other are one unit**: the strongly connected components of the import graph over units. Imports inside functions and under `TYPE_CHECKING` count. A package's `__init__.py` that imports
  from its subpackages, which import from it, joins them; `--explain` names the import that did.
- Inside a unit all is as today: types from all its callers, any import cycle, the solver, `Unreached` for private names.
- The program's first module is a unit whose users are none, so it is compiled closed.
- Units with no path between them can be checked at the same time. The checker's state is global tables ([internals.md](../internals.md), "Global state"), so a worker is a process, not a domain.

**A configuration** is part of every key, since it changes the checked tree or the C++ itself (**read**): `--int`, threads (`Syntax.Threads.on` rewrites trees, and is on when any
module imports `threading`), which of the two executors a program has (`Pools`), `host_threads`, whether the program loads modules, the compiler's executable. The C++ adds the toolchain, profile, collector, debug information and defines. A unit is found in the configuration of the program that asks;
two programs that differ in one have two copies.

## 4. What is kept

In the shared cache, `units/<name>-<key>/`; for the standard library, in a read-only directory beside the compiler.

| file | what | read by |
|---|---|---|
| `unit.snki` | **shape**: public names; functions with parameters, defaults, kinds, overloads, claims; classes with bases, fields in order, method slots, flags, special methods; type parameters with bounds; constants; Enums; module variables; the modules' imports and order. **facts**: per function its edges, raises, allocates, escapes, touches, whether it counts its depth, polls, may collect; what it makes function values of. **obligations** (section 5). **failed**: functions that did not compile, each with its error. **warnings**, to be given again | every user, first |
| `unit.snkb` | **bodies**: the checked tree of each function, before the rewrites (`Opt`), with an index by name. For a template (unhinted, or generic) its syntax tree too | who specialises one function: that one. A release build: all |
| `*.hpp`, `*.o` | the C++ and its objects, one set for each toolchain and profile | clang, the linker |
| `unit.shbc` | the VM's image | `snakehead build --vm`, bundles |
| `unit.key` | the fingerprint's parts, one a line, so that `--explain` can say which one changed | the driver |

**The format.** Build-speed.md chose `Marshal` for S6b. It is wrong here for two reasons: 0.5 ports the compiler to Python, which cannot read it, and a marshalled graph is read whole, where most users
want an interface and no body. Proposed: **the schema of [hir-json.md](hir-json.md)** (tables of records with indexes; `write.ml` fails to build when `Hir` gains a constructor it does not have), in a binary encoding with an index, with two additions:

- **references out of the unit**, which that format does not have ("an index means nothing across two documents"): by unit, module and name (`func_key` without its line, `meth_key`, a class's qualified name; an instance by its class and arguments). Loading must give the **same record** for the same name, as the compiler compares classes by identity;
- **a base for numbers**: statement ids, allocation sites and variables are counters of one process. A unit's begin at 0 and are moved when it is loaded.

JSON itself stays the form for people and tests (`snakehead interface FILE`): decoding it costs a printer as much as its printing (**measured**, [self-hosting.md](self-hosting.md)). Today's text of `.snki` becomes that command's output.
A file that does not read back is a miss, never an error.

## 5. Decisions that later code can undo

The rule: **a unit's result may rest only on what is in its sources, its imports' interfaces and its configuration.** What today rests on more is a decision that is not monotone. Five remedies:

- **O**, open: the assumption that is right whatever comes. Costs speed, never an answer.
- **S**, specialise on the using side, from the unit's bodies.
- **T**, a table or function made in an object of its own, linked in where asked for.
- **G**, an obligation: the check is stored as data and done again on the using side, where the error is given.
- **J**, join: the two units, and those between them, are built as one for this program, by today's path. Always right, and slow; `--explain` says why.

| decision (**read**) | what a later unit does | remedy |
|---|---|---|
| a method is not `virtual`; what a call of it may do (`mvirtual`, `moverrides`; effects, escape, touches over overrides) | overrides it | O: a public method of a public class that is not `@final` is virtual, and a call through it may do anything its signature allows. `@final` and private classes stay closed. The VM has a slot for every method already |
| a class's layout: `init_skipped`, `maybe_unset`, the bits of `fields_set_` | derives from it and does not always call its `__init__` | J (O would put the bits in every class) |
| a constant of a class body is `static constexpr` (`Class_consts`); a module variable no function rebinds is stable (`Cpp_shape`) | assigns it from outside | O for what is public and not `Final`: read where it is used |
| "a class with subclasses" as a dict key, in `<`, in `astuple()`: refused; `is`-tests, `hasattr()` answered from the classes below | derives from it | G for the refusals (`Closed_world` keeps closures: they become data); O for the answers |
| `printed`, `compared`, `hashed`, `ordered`: `repr_`, `eq_`, `hash_key` are written where used | prints or compares one | T: all that can be written are |
| what a type parameter's values run (`Type_args`); `Numeric`'s types, which hold `Decimal` only where it is loaded | gives its own class | facts of a generic function name its parameters ("raises what `T.__eq__` raises") and are filled in at the use; the body is S |
| what a function value or a generator may raise, by type (`fn_raises`, `any_generator_raises`); what is recursive | makes such a function; closes a cycle through an override or a callback | O: raises `BaseException`, counts its depth, may collect |
| a name's type from its callers; a function nothing calls is not compiled | calls it with another type | S, section 6 |
| which names of dynamic code are `Any`s. A field is keyed by its name in **every** class (`Anys.Field`); `o.x = v` on an `Any` makes each `x` one | does so to a field of the unit's | O: the types stay, and the class's table converts at the border, as `modules` in `[exports]` does. A list whose copy would show is a difference to look at (section 12) |
| an attribute that one class alone has tells the object's class (`Whose`) | has a class with that attribute | O: a proof of private names alone; else the test of the class at the use |
| copies of functions for constants and for types (`Const_params`, `Type_copies`) | passes another constant, another type | S |
| value classes, ranges of fields, parameters and results, classes and variables of one thread, lists lent (`Value_classes`, `Field_ranges`, `Thread_types`, `Thread_vars`, `Given`) | anything | dev: only for what is private to the unit; release: whole, as today |
| whether the program reflects (`reflects`: classes keep member tables) | imports `snakehead.reflect` | T |

J must rebuild every unit that depends on the joined ones, so it is for what is rare. Step 1 counts it over the tests; a row that is not rare gets another remedy.

## 6. Inference across the border

- **All parameters and the result hinted**: nothing changes, and nothing of the body is read. This is the fast path, and most of the standard library.
  Such hints are final in dynamic code too, but for unedited ones of `snakehead annotate`: [trust-hints.md](trust-hints.md).
- **An unhinted private function**: its callers are in the unit. As today.
- **An unhinted public function of typed code** is a template to others. The unit compiles it for its own callers' types and gives those instances in its interface. A user whose types match one calls it. Another checks the body again from
  `unit.snkb`, in the defining module's names, and holds the instance, keyed by function and types; two users' equal instances are one at the link. The result's type is the instance's.
  - The hints of today are one signature that joins all callers (`T | None`, a base class, a type parameter). Across a border it is one instance for each tuple of types, not a join. What can be told apart: `is` and `==` of two uses of the function as a value. The value is therefore made by the defining unit where it has one form, and is refused otherwise.
  - A body that fails for the user's types is an error at the user's call, with the place in the body.
- **An unhinted class of typed code** cannot be specialised: `Box(1)` in one unit and `Box("a")` in another are one class. If the unit's own code settles its fields, those are its types and another use is an error at the call. If nothing in the unit makes one, the error is at the class and asks for a hint, as SPEC.md 3.5 already
  asks of a module that a host drives. It is an obligation: given only where the class is used.
- **Module variables and results** (`CACHE = {}`) take their type inside the unit, or ask for a hint.
- **Dynamic code** (`# snakehead: dynamic`): its unhinted public parameters are `Any`, as those of a function nothing calls are today (`Implicit.run_unseen`), and its results what the body gives. The unit's own calls are no evidence, or an edit in one of them would change the interface. The using side may still make a typed
  instance: worth it only for release, and decided by the solver over the using unit.
- **The solver** runs over one unit. What crosses the border holds anything, by the rules of flow-types.md, section 3; a hinted result holds its hint.

**What the program means then depends on where its units' borders are, and never on the profile, the cache or the order of builds.** Release takes the same types as dev; only analyses that no program can see
are whole there.

## 7. The whole-program steps

| step today | then |
|---|---|
| `reach`, `Unreached`, before the checker | a **final pass** over the edges in the facts, from the main guard, module tops, `modules` in `[exports]`, C's callbacks and what is found by name. A reached function that is in `failed` gives its stored error. The linker drops the rest (`--gc-sections`, and archives for the units). It grows with the program, but reads edges and no bodies |
| claims `@noalloc`, `@noraise` | judged in the final pass on exact facts, over the overrides the program has. A body under a claim is compiled with the facts of what it calls (its frame objects depend on them), and its unit's key then holds those facts |
| raises, recursion, safe points | dev: **a call into another unit reads no fact**: it may raise, allocate, collect, keep its arguments and change what it can reach. The caller has one more test after the call. Release: exact |
| escape | dev: an argument given to another unit escapes. Release: exact |
| relations (`Touches`) | dev: what is proven of an index does not outlive a call into another unit. The standard library's proofs, left out by `check` today, are made once |
| what a job reaches (`Jobs_check`) | the walk runs over the facts, which hold each function's module variables and classes met |
| import cycles, `cycle_guards` | inside a unit, as cycles are |
| warnings that need the program (never called, recursion) | the final pass; the others are in the interface |

**That dev reads no facts is the main safeguard**: a fact that is lost then cannot make wrong code in dev, and an effect that changes in a library recompiles nobody.

Release: loads all interfaces and bodies, sets the overrides again, runs `Passes.analyse`, `Opt` and the lowering as now. Private and unreached functions are out, methods without overrides are direct calls again, and nothing should run slower than today but what section 6 types otherwise.
Inlining across units is the linker's (ThinLTO), so no body is kept for it; the C++ compilers without it keep the header form's rule.

## 8. What is built again

A unit's key: its sources (and the listing of its directory), the configuration, its project options and hint record, and of each direct import the digest of its **shape**. A shape holds the digests of the shapes whose types it names, so direct imports are enough, as in Go.
Then:

| edit | dev | release |
|---|---|---|
| a body, the shape the same | the unit; no user | the unit's front end; the whole program's analyses; the C++ whose text changed |
| a body of a template or a generic function | the unit, and the users that hold an instance (the key lists the bodies read, by digest) | the same |
| a function may now raise | the unit, and those with a claimed body that calls it | the C++ of its callers |
| a public signature, a field, a new method | the unit and its users; theirs only if their own shape changed | the same |
| a private function | the unit | the unit |
| the compiler | all; the standard library comes with it | all |

An unhinted public result is in the shape, so an edit of the body may change it: that is inference's price, and `snakehead annotate` ends it. Lines are not in the shape, but tracebacks and warnings hold them: they are in the objects and in `facts`.
Inside a unit, compiling only the C++ files whose text changed stays as it is.

## 9. The two back ends

**C++, dev.** Users include the unit's headers, as now. Two things reduce clang's work, which is most of a build:

- **Instances once** (S4): `list`, `dict`, `set`, `Optional` and the unit's generic functions at `int`, `float`, `str`, `bool` and `Any` are instantiated in the runtime's or the defining unit's object and declared `extern template`. Of one 200-line module's 180 functions 122 were such instances (**measured**, build-speed.md). For classes of the program one body over `Object*` may serve where the operation neither compares, prints nor
  makes a type's record; how much of the containers' code that is has to be looked at (*est.*: most of `list`, little of `dict`).
- **One C++ file for a small unit's modules** in a first build (S5), split again once a module is edited.

**The VM.** The easier half, and the fast way to run while developing: no clang. An image is linked by name to those loaded before it (**read**, `vm.cpp`), and the REPL's chunks do so today. Missing:

- a list searched from its end for each name (`find_named`): with hundreds of images it must be a table;
- a second definition of a name means "defined again" and replaces the first (`relink`): two units' equal instances need a mark that says they are one;
- field and method numbers are fixed when an image is made, from the bases' layouts: they are in the shape, and the loader compares its digest;
- a construct the VM lacks is an error of the function, recorded in `failed` for this back end.

Boards and `--vm --standalone` make one image of the program from the bodies, as now: a firmware holds only the instructions and natives its program uses.

## 10. What gets weaker

| | dev | release |
|---|---|---|
| calls between units | virtual where not `@final`, a test after each, no frame object passed | as today |
| field ranges, value classes, one-thread proofs | private to a unit | as today |
| templates' types | one instance a tuple, no join | the same |
| unhinted public classes | a hint may be asked for | the same |
| dynamic code used across units | more `Any`s | the same, but for typed instances |
| size | whole libraries compiled, dropped at the link | as today |

The speed of dev programs is not known; step 1 measures it without any cache built. Release must not lose more than noise on are-we-fast-yet and pyperformance; those are nearly all one unit, so they say little, and a program of several units is needed beside them (duum).

**Refused programs.** Something that compiles today may ask for a hint (section 6). If step 1 finds more than a handful in the tests, section 6 is looked at again before anything is built on it.

## 11. Steps

Each is measured before the next begins. Gains are *est.* unless marked, and wait for section 2's table.

| | step | gain | risk |
|---|---|---|---|
| 1 | **Open borders, no cache.** An option that compiles a program by sections 3, 5, 6 and 7 in one process, as today otherwise. Counts what it refuses, joins, and makes `Any`; library functions that fail; dev's run time. The test below | none; it says whether the design holds | middle: many places read whole-program tables. Nothing depends on it yet |
| 2 | **The format**: write, read back, references between units, numbers moved. Every unit through it in the tests | none | middle: identity of records; tables beside the HIR that nobody listed (`hirjson/read.ml` restores those it knows) |
| 3 | **The standard library**, checked when Snakehead is built, its interfaces and bodies shipped for the usual configurations. Objects at first use for a toolchain, since they are clang's, then shared by every program | `check` with `argparse`: 2.3 s (**measured**) to 0.2 s | low: it changes only with the compiler |
| 4 | **The program's and third-party units** in dev: keys, final pass, several processes, `failed`, stored warnings | the front end of an edit at 100 modules: 0.52 s (**measured**) to 0.1 s, and no longer growing with the program | high: invalidation |
| 5 | **VM images by unit** | an edit runs with neither clang nor a link; not estimated | low |
| 6 | **`extern template`** (S4) | clang's code generation for a module from 213 to 90 ms (build-speed.md's estimate) | middle: MSVC; shared bodies over `Object*` |
| 7 | **The first build of own code**: units as one C++ file (S5), or a code generator of our own for dev (S7), decided on the figures | what is needed for the goal: today's clean build is 1.7 to 2.6 times Rust's (section 2) | high for S7 |
| 8 | **Release from the stored trees** | a release build's front end but the analyses | middle |

Steps 1 to 4 are one piece of work and useful only together with 3 at the least; 5 and 6 are independent of each other.

**What an edit should come to** after 4 (the edit of section 2, *est.*): front end 0.1, clang 0.29, link 0.21, so about 0.6 s in place of 1.35. **A clean build** gains the libraries alone until 6 and 7. To say "as fast as Go" of clean builds before those are measured would be a promise without a ground.

**The test.** A lost fact is wrong code, so all of these, over the tests' programs of several modules and generated ones:

1. **From nothing and from the cache**: the same C++, images, errors and warnings, byte for byte, after each of a random row of edits, reverts and moved files. Against today's cache test, which looks only at what is compiled.
2. **Every assumption covers the truth**: `Facts` records each fact a lowering read and its value (B6, part 3). The program is analysed whole too, and each recorded value must allow at least what the whole analysis finds (more exceptions, not fewer). It first needs the facts that `Facts` lacks: `is_rebound`, constants, `runtime_text`, reflection.
3. **The output** of dev, release and the VM against CPython's, with the tests cut into units at random borders.
4. **The test is tested**: a fact left out of the summary, or a part left out of the key, on purpose, must make 1 or 2 fail.

## 12. To decide

1. **An unhinted public class** whose fields its own unit does not settle: ask for a hint (proposed), or make its fields `Any` in typed code too, which SPEC.md 3.5 rules out today.
2. **The unit is a directory** (proposed), or the whole top-level package, which types more without hints and builds more at each edit.
3. **Which compiler gets it first.** 0.5 also ports the checker and the lowering to Python. Proposed: the OCaml one, as the reference, and before the port reaches `Front`; the format is written so that both read it. Doing both at once would move the target of the port.
4. **A list of typed code that an `Any` reaches from another unit**: today the field becomes an `Any` so that no copy shows. With the unit fixed, it goes by reference with the test of what is stored (as a hinted `list[int]` does), and where that is not possible is a TypeError.
5. **Public and private**: `_name` and `__all__` decide what is public, as for the C++ modules now. Dynamic code reaches `obj._x` of another unit by name; the table of its class has it.
6. **Shipping units** (a package given as `.snki` and objects, without source): not planned. The cache is a cache; a package comes as source.
