# Compatibility with CPython: where the work stands

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: stopped at a good place on 2027-01-01**, to be taken up again later. What is missing is listed in [language-gaps.md](language-gaps.md), with the
packages of PyPI and what stops each. This note is for whoever goes on.

## The language modes

| Stage | Done | Left |
|---|---|---|
| 0: the modes by name | a table of them (`syntax/dialect.ml`), held by module in the project, the caches' keys and the HIR (`mode`) | `mode=` in the comment, the project file and the command; an installed package is `python` by itself |
| 1: hints say nothing in `python` | in a program of dynamic code alone ([no-hints.md](../no-hints.md), "Hints in dynamic code"); private names of other modules | a program with typed code, with a host, with `build(register=...)`, and the prompt; fixed-width types as an error; functions that nothing calls are compiled |
| 2: the border | nothing | all of it; `configparser.getfloat`'s fallback and `TimeoutExpired.timeout` make an int a float until then (`tests/infer_compat`) |
| 3 to 5 | nothing | the VM's images and the prompt, `snakehead` mode's own rules, the rest |

SPEC.md 3.2 says since 2027-01-01 that a `float` hint of dynamic code converts nothing. What it says beside that and a program of dynamic code alone no longer
does, left for a decision: that a value which fits no hint is a compile error, or a `TypeError` as it runs; that annotated names keep their types; that a
list with the hint `list[int]` refuses another value; that a hint whose type cannot be made is named by `--report=types` (none is read now, but a field's).

## How stage 1 works

- `Front.load_program` loads a program without its hints first (`Syntax.Plain_hints`). A module that is no dynamic code raises `Typed_code`, and the program is
  loaded as before, its hints read.
- The hint of a dataclass's, a NamedTuple's or a TypedDict's field is a guess (`Plain_hints.guessed`): what gives the field a value is looked at as for a type
  that inference found, and the first value that does not prove it drops the hint (`Dropped_hints`). A program that the guesses leave without types is loaded once more without them.
- A method whose class must fit a Protocol of typed code keeps its hints: the load fails without them, and is done again (`Plain_hints.kept`).
- The warnings `untyped` and `unchecked-any` are those of the program with its hints: where one of them is asked for, a load with the hints finds them first
  (`Plain_hints.looking`).
- A program that dynamic code does not compile is no longer taken by typed code's rules there, which converted an int without an error.
- `SNAKEHEAD_PLAIN_HINTS=0` reads the hints as before, to compare the two.

**Speed** (the register VM, the 33 of some 1200 typed test programs that take 30 ms or more, run with `--dynamic`): `tests/cases/dict_tables.py` takes 2.7 times as long,
the others at most 1.4 times, most the same. Not measured: the public benchmarks, and the C++ path but for `nbody` and `bintrees` (the same).

## To do first

1. A `TypeVar` that only hints read goes with them, and a module that imports it from there finds no such name (`semver`, `itsdangerous`): a fault of
   `Plain_hints.without_unread`.
2. Typed test programs run with `--dynamic` that did before stage 1 and do not now: 18, most with an error that says why. Two print something else:
   `genexp_stop_consumer` (a `StopIteration` from `__bool__` in `any()`) and `yield_from_iterators` (`iter(d.keys())` held as a value is a generator).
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
