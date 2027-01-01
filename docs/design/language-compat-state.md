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
| 3: the VM and the prompt | the prompt is in python mode, its imports take its mode, `%mode`; `--open-exports` is gone, for `mode=python` in the module | the mode in an image, once one list is one on both sides of a loaded module (`claude/05-module-sharing`). In 0.6: a `TypeError` that names the typed module. A module that a program loads is in python mode whatever it says, with a warning; in 0.6 one that says `mode=snakehead` is held to its hints, its code dynamic code's still |
| 4 (0.6) | nothing | `snakehead` mode's own rules |
| 5: the rest | the options' names; a `Final` of constants computed as the program is compiled (`Semantic.Final_values`) | one list on both sides (B6). Hints as guesses for speed are left out: inference finds nearly all of what they say |

SPEC.md 3.2 has the two modes as decided, and what of them is built.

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
2. A list that dynamic code made with a hint and that typed code keeps is no longer one list (`tests/modules/dynkept`), until B6.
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
