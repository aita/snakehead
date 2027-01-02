# Compatibility with CPython: where the work stands

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: stopped at a good place on 2027-01-01**, to be taken up again later. What is missing is listed in [language-gaps.md](language-gaps.md), with the
packages of PyPI and what stops each. This note is for whoever goes on.

## The language modes

| Stage | Done | Left |
|---|---|---|
| 0: the modes by name | built: `mode=` in the comment, `[build]`, `[[overrides]]` and `--mode`, which wins where ([options.md](../options.md#the-language-mode)); an installed package is `python` by itself; `dynamic` and `repl --typed` are gone | |
| 1: hints say nothing in `python` | in every program without a host ([no-hints.md](../no-hints.md), "Hints in dynamic code"), with typed code in it too (`Semantic.Border`); private names of other modules; `Final` and `@final`; a fixed width as a hint is an error | hosts. Where typed code needs hints to know what a name is (generic classes, decorators, class attributes, overridden methods), those of the names that cross bind (`Syntax.Crossing_names`), as decided. A program with a C++ host keeps them all. Functions that nothing calls are not compiled |
| 2: the border | what typed code gets of a dynamic module is tested by its hint; a value known not to fit a hint of typed code is the warning `always-raises` and a `TypeError` | an int where a `float` is wanted and a bool where an `int` is are still converted there. The library's own `float` hints change nothing that a program prints (`tests/modules/std_numbers`). Where the last way is taken (every name an Any), `subprocess.run([...], timeout=1)` has no overload for its `list[Any]` |
| 3: the VM and the prompt | the prompt is in python mode, its imports take its mode, `%mode`; `--open-exports` is gone, for `mode=python` in the module | the mode in an image (below, "For 0.5.1"). In 0.6: a `TypeError` that names the typed module. A module that a program loads is in python mode whatever it says, with a warning; in 0.6 one that says `mode=snakehead` is held to its hints, its code dynamic code's still |
| 4 (0.6) | nothing | `snakehead` mode's own rules |
| 5: the rest | the options' names; a `Final` of constants computed as the program is compiled (`Semantic.Final_values`) | lists between the modes (B6; below, "For 0.5.1"). Hints as guesses for speed are left out: inference finds nearly all of what they say |

SPEC.md 3.2 has the two modes as decided, and what of them is built.

## For 0.5.1

Stages 0 to 3 and 5 are in `claude/05-next` since 5492c0133a, with fixes up to 96bb42e245. Two things are left, both for 0.5.1. The plan is
`docs/design/language-modes-plan.md` of `claude/05-language-modes`: section 2.

**The mode in an image.** An image does not say which mode each of its modules is in. The plan wants it there by name and not as a bool, as in the cache's keys and in the HIR's JSON.
It is a new version of the image, whose number (38) is in four files that change together: `write_image` of `compiler/ocaml/src/vm/vmgen.ml`, `runtime/vm/vm.hpp`,
`compiler/python/vm/image.py`, and `backend/snkpy/image.py` (its first lines and `VERSION`). The checker knows a module's mode by `Types.dialects`. `tests/selfhost_test.py` compares the
images of the compiler and of its port in Python. Nothing of it is written yet. What waited for it: one list on both sides of a loaded module, which is in (002816d717, 45e83f1694).

**B6, lists between the modes** (decided on 2027-01-02, for 0.5.1 or later; 0.5 stays as it is). The whole of it is in section 2.1 of the plan, the rules in section 8 of
`docs/design/types-and-options.md` there. A list goes by the type that it has as the program runs, and its items are not looked at:

- a `list[int]` is the same list on both sides. One of typed code stays a `list[int]` in python mode and refuses a str;
- any other list, a `list[Any]` of ints alone too, is a `TypeError` where it is given to a `list[int]` of typed code. Typed code that takes such lists says `list[Any]` or `Any`;
- a list that python mode makes is a `list[int]` as far as that can be known, by its hint or by what the flow of types proves, a passing one too. Where another value may go in it is a
  `list[Any]`, and what python mode's own code does stays CPython's (this sentence, and that the border copies no list, are how the decision is read, not its words).

Now such a list is copied. A call that gives the list back changed writes it back at its end (`Semantic.Given`), and where typed code keeps the list, a later change of either is a `TypeError`.
Between the program's own modules both go. So programs that run now will stop: a `list[Any]` of ints that typed code only reads, or changes and gives back, and a `list[int]` that goes to a
`list[float]`. What `tests/modules/dynkept` (`dynkept.py`, `handed.py`) expects changes with it. Found by running small programs on the VM (89c866cfd4): a generator given to a parameter
`Iterable[int]` is a `TypeError`, where CPython runs it, and a `list[Any]` of lists given to a `list[list[int]]` is an error of the compiler.

Asked and not decided: whether the standard library's own parameters stay as they are, and whether dicts and sets do (they are not copied now). The plan proposes yes to both: otherwise
`statistics.correlation([1, 2, 3], [2, 4, 7])`, whose parameters are `list[float]`, is a `TypeError`.

To start from: `Semantic.Given`, `Semantic.Border` and `compiler/ocaml/src/lower/dyn_conv.ml` for where a value goes between the two kinds of code; `Dropped_hints` for the hints of lists that
python mode left out; de9342971c and `tests/loading/shares_app.py` for the lists of a loaded module. The plan's 1,200 to 2,500 lines were for holding lists in another way: to be estimated
anew. The speed of `snakehead` mode must stay as it is.

**Types that have their items' types** (decided on 2027-01-02, for 0.5.1 or later): in both modes the other containers and the generic classes have them too as the program runs, as lists do, and there will be a
way beside `isinstance` to ask whether a value is a `list[int]`. The design is `docs/design/runtime-types.md` of `claude/05-language-modes`; the form (`is_type(x, list[int])`, `narrow(list[int], x)`), the order
and the release of each part are proposed there. What it means for the two above:

- the order proposed is the types' arguments first (the `Descriptor` of C++, a type for each container's in the VM), then B6, then `is_type`: B6 cannot tell a `list[C]` or a `list[list[int]]` without them;
- the image's version goes up once, for these types and for the mode together;
- a list whose hint says `list[int]` and whose values are not known starts as one, and is made a `list[Any]` by a value that does not fit. `loosen` (`runtime/src/dynamic.cpp`) and the VM's `LooseList` do that
  now, with two limits. Only a list that an `Any` holds can change so: a name that the compiler has as a `list[int]` cannot. And what typed code has been given stays strict for good (`loose` and `lent` are not
  set back), as nothing says when typed code lets it go: "while typed code holds it" is "from then on".

An error to mend with it: `xs: list[int] = []` with a value of `json.loads()` appended, which typed code keeps, is a copy in spite of its hint, and the next `append` is a `TypeError` that says to give the variable that hint.

Left for 0.6, as decided: stage 4, and the other half of B2. Known and left: `tests/import_types_test.py` with all its uses finds 3 programs whose types an import changes, as before the modes (what CI asks of it
finds none).

## How stage 1 works

- `Front.load_program` loads a program without the hints of its python modules first (`Syntax.Plain_hints`). What typed code is told of them is kept apart
  (`Plain_hints.shown`), and `Semantic.Border` tests each call, field and variable of such a module by it in the checker, so that both back ends have one rule. Where the
  program has both kinds of code and that fails, it is loaded again with the hints of the names that cross to typed code (`Syntax.Crossing_names`): classes and generic or
  decorated functions first, then all that cross. `SNAKEHEAD_DYNAMIC_WHY=1` names them, and says why ("the hints of ... bind, for"). Of 110 typed programs with one module put in
  python mode, 22 need them.
- The hint of a dataclass's, a NamedTuple's or a TypedDict's field is a guess (`Plain_hints.guessed`): what gives the field a value is looked at as for a type
  that inference found, and the first value that does not prove it drops the hint (`Dropped_hints`). A program that the guesses leave without types is loaded once more without them.
- A method whose class must fit a Protocol of typed code gets a bridge of the Protocol's types (`Types.want_bridge`, `Decl.protocol_bridges`): the program is loaded again with it.
- The warnings `untyped` and `unchecked-any` are those of the program with its hints: where one of them is asked for, a load with the hints finds them first
  (`Plain_hints.looking`).
- A program that dynamic code does not compile is no longer taken by typed code's rules there, which converted an int without an error.
- `SNAKEHEAD_PLAIN_HINTS=0` reads the hints as before, to compare the two.

**Speed** (the register VM, the 33 of some 1200 typed test programs that take 30 ms or more, run with `--mode=python`): `tests/cases/dict_tables.py` takes 2.7 times as long,
the others at most 1.4 times, most the same. Not measured: the public benchmarks, and the C++ path but for `nbody` and `bintrees` (the same).

## To do first

1. Typed test programs run with `--mode=python` that print something else than CPython: `genexp_stop_consumer` (a `StopIteration` from `__bool__` in `any()`),
   `yield_from_iterators` (`iter(d.keys())` held as a value is a generator) and `numeric_bound` (`i32(n)` given to a function without hints no longer wraps).
2. A list that dynamic code made with a hint and that typed code keeps is no longer one list (`tests/modules/dynkept`), until B6 (above), which makes it a `TypeError` where it is given unless it is a `list[int]`.
3. A function of dynamic code with many calls in `try` needs more than the VM's 256 registers sooner than with its hints read, and is refused
   (`e` and the names that the compiler makes for a call's arguments take one each, for the whole function): names of parts that never
   run together could share one.
4. `print(x, file=o)` writes the text and its end in one `o.write()`, CPython in two.
5. The small stops of the packages, then the survey again (`tests/cpython_survey.py`), with its row in language-gaps.md.

6. `tests/cases/dyn_typed_*.py` were about dynamic code that gives typed code a value its hint does not have. Of dynamic code alone, they
   check now that the value stays. What the hints refuse wants programs of two modules.
7. An `Enum` in a function whose class cannot be made (an `_order_` that is not its members') raises at the module's top and not where the function runs: a
   `try` around the call does not see it.
8. At the REPL's prompt a class with a module as a value (`lib = json`) is a TypeError of `module_of()`, a name that two modules of `stdlib/` have.

## Tools

- `python tests/pypi_packages.py`: the 30 packages (the network is needed).
- `python tools/reduce_program.py`: the smallest program that still shows a silent difference.
- `SNAKEHEAD_DYNAMIC_WHY=1`: each error that made names `Any`s.

## Known costs

`itertools.accumulate` and `takewhile` of dynamic code take about twice as long as before this work, `zip_longest` three times: they go on after an exception as CPython's do.

The inference looks again at some programs more often (`tests/check_counts_test.py`, whose bounds were raised): `dynamic_paths_files` is loaded 18 times and not 15, and
`dynamic_library` has a sixth more statements checked.
