# mypy compiled with Snakehead: what is missing, and would it be faster

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a study** (2026-12-31). mypy does not compile yet. Two small faults that it showed are repaired; the rest are proposals.

Marks: **[m]** measured, **[e]** estimated. Sizes: small is within a day, medium some days, large more.

## 1. Answer

- **No, not today.** Of mypy 2.5.0's modules, unchanged, almost none compiles that imports another of mypy's: the core is one import cycle, and
  it stops at the first `Generic` visitor. With about 60 kinds of workaround in a copy, `mypy.nodes` and what it imports (`types`,
  the visitors, `expandtype`...) still stop, now mostly for how `Any` spreads and less for a missing form.
- **It could pay.** A small program in mypy's style (types, visitors, `expand_type`, `is_subtype`) runs 9 times as fast as CPython and
  1.6 times as fast as mypyc, when every type is known **[m]**.
- **Only if the types survive.** A part of mypy that compiles unchanged, but as `Any`s, is 2 times *slower* than CPython **[m]**. One
  `setattr()` with a computed name, of which mypy has seven, made the small program 6.6 times slower **[m]**; since then it costs
  the objects that it is used on alone ([dynamic-speed.md](dynamic-speed.md), "Names that are computed").
- **The parser is outside.** mypy 2.5.0 parses with a Rust extension (`ast_serialize`) and reads and writes its cache with a C one (`librt`). A compiled
  mypy needs both by another way (section 5).

## 2. What was studied, and how

- **mypy 2.5.0** from PyPI, the source archive (sha256 `98b7f06a...6ad6`): 143 files, 116,162 lines without tests and typeshed. mypy 1.18.2, the
  last looked at without a C or Rust dependency of its own, gives the same first errors. Neither is in the repository.
- **The compiler** is `claude/05-language-compat` (`94e1430a`) with the two repairs of section 6: several bases, classes below built-in types and the
  whole of `enum` are there, and mypy needs them. Tried first, on both engines: a `@unique` Enum with methods, a class below `dict` as mypy's `SymbolTable`, a mixin with
  `super()`, as CPython prints them. `claude/05-next` without that branch refuses the same program.
- Everything was checked with `--dynamic`. In typed code mypy stops sooner: `# type: ignore`, `Set`, and every loop over a set.
- **Counts** come from the source's syntax trees; those about types from mypy itself, run on its own source with its types kept.
- **Past the first error**: a script made a copy of mypy with one kind of workaround for each error and counted the places, so that the next error
  could be seen. The copy was for checking only; it was not run, and nothing says that it still behaves as mypy does.

## 3. Language and types, by the number of places

| What | Places | Files | Size | Note |
|---|---:|---:|---|---|
| **A generic method that is overridden**: `accept(self, v: Visitor[T]) -> T` | 126 `accept`, 1720 `visit_*` | 48 | large | "a C++ member template cannot be virtual". The one form that all of mypy stands on. A copy of the method for each `T` in the program would do (section 7) |
| `None` as a type argument: `Visitor[None]` | with the row above | | medium | |
| `Generic[T]` in a program that needs `Any`s anywhere | 7 classes, 35 below one | 27 | medium | typed code has it; dynamic code refuses the import |
| `Sequence`, `Iterable`, `Mapping`, `Set` as a result, a field, a variable, or a parameter of `__init__` | 257 hints | 57 | medium | the hint is dropped and the name is an `Any` |
| **A loop over a set** whose type is known | 126 | about 25 | small to decide | an error in dynamic code too ("write sorted(s)"), though the same set in an `Any` is looped over. mypy's own counts: 67 `for`, 43 comprehensions, 11 `list()`, 5 `extend()` and `join()` |
| `__slots__` after a docstring | 111 classes | 4 | done | section 6 |
| A class method overridden with a narrower result: `read(cls) -> Type`, then `-> Instance` | 90 | 8 | medium | plain methods have a bridge for it |
| `cast(T, x)` to a class below, or of an `Any` | 77 calls | 26 | small | in dynamic code it could check, as a hint does |
| `X: TypeAlias` where `TypeAlias` has another name | 68 | 24 | small | `import TypeAlias as _TypeAlias`: mypy has a class of that name |
| `# type: ignore`; a comment that starts with `type:` | 46 | 24 | small | dynamic code could pass over them |
| `isinstance(x, T)` where `T` is a parameter of the hint: `TypeGuard[T]` | 11 | 5 | small | could be `bool` |
| `@overload` with a `Sequence`, a `Mapping` or an `Any` | 34 | 9 | medium | |
| `self.x: Final = v` of an instance; `x: Final[T]` without a value; `self.x: T` without a value | 30 | 9 | small | |
| A union with both `int` and `bool`, or `int` and `float`; an alias that names itself | 5 aliases | 3 | medium | the values of a `Literal`, JSON |
| Several bases, one generic | 6 classes | 6 | medium | step 2b of [multiple-inheritance.md](multiple-inheritance.md) |
| Several bases, one of another module that is not the last | 3 classes | 3 | medium | the same |
| `setattr()` with a computed name | 7 | 6 | done | section 4 |
| `with (a, b):` with no `as` | 4 | 4 | small | |
| Hints of `mypy_extensions`: `@trait`, `@mypyc_attr`, `i64`, `u8` | 51 | 16 | small | could be left out, and be `int` |
| `globals()` read once for the module's classes | 2 | 2 | medium | |
| `NewType` of a class; an import in one branch of a function that another branch repeats; `defaultdict` where the hint is `dict`; `__getattribute__`; a class below `Iterator[T]`; `len()` in a conditional expression after `isinstance` | 1 to 3 each | | small each | |

After the workarounds, 158 places in nine files still make names `Any`s (some of them because of the workarounds, which make the visitors' results
`Any`s and leave the overloads out). In order: a typed list, dict or set that would be copied on its way
into an `Any` (30), a value of the base class where the class below is expected (24), an `Any` where one type was seen (18) or where a typed container is
expected (17). They are one problem: **one `Any` takes the types of its neighbours with it.**

Each load of the program mends the names of a few errors and starts again. The check of these first modules took 40 to 110 loads, 1 to 2 minutes, before it
gave up or was stopped **[m]**; the whole of mypy is several times larger.

## 4. Speed

Best of 5 processes, in ms, 4 shared cores, each process the best of 10 to 40 runs (the last two rows of the first table: of 3 processes); all variants printed the same. Release build, clang 18, CPython 3.13.18,
mypyc 2.5.0 with `-O3`.

**The small program** is about 400 lines written for this study in mypy's style; it is no part of mypy. "One result" has a visitor class and an `accept`
for each result type, what a compiler would make of the generic ones.

| | ms | against CPython | against mypyc |
|---|---:|---:|---:|
| CPython 3.13, generic visitors | 14.53 | 1 | |
| mypyc, generic visitors | 2.55 | 5.7 | 1 |
| mypyc, one result | 2.28 | 6.4 | 1.1 |
| Snakehead, one result, typed (dynamic is the same) | 1.57 | 9.3 | 1.6 |
| Snakehead, results are `Any` (it compiles today) | 1.79 | 8.1 | 1.4 |
| Snakehead, one result, in a dynamic module, one name an `Any` | 1.63 | | |
| ... and one `setattr(o, name, v)` that runs once | 10.84 | 1.3 | 0.2 |

The last row: once a program stored by a name it makes as it runs, every method might have been replaced on every object, so each call was a look-up, and
every field might hold anything. This is mended: another program of the kind (330 lines; the text of this one was not kept) goes from 1.29 to 0.12 ms, what it takes without the
`setattr()`, and to 0.56 where nothing says which object is stored to **[m]**.

**`mypy.graph_utils`** (strongly connected components and the topological sort of the imports; 6000 modules):

| | ms | against CPython |
|---|---:|---:|
| CPython 3.13 | 45.8 | 1 |
| the wheel (mypyc) | 35.1 | 1.3 |
| Snakehead, only the base `Iterator[...]` of a class taken out | 92.5 | 0.5 |

Its sets, frozensets and dicts are all of `T`, so all are `Any`s (45 of 49 names). Its first function alone, with `T` written as `str` and its nested
generator taken out, gives 6.9 against 7.1 of the wheel and 9.0 of CPython: a nested generator and hashes of strs, where neither compiler gains much.

**The whole of mypy**, for scale: `mypy --no-incremental` of a file of 5 lines takes 2.5 s in CPython and 0.63 s with the wheel, 4 times as fast **[m]**. For Snakehead
there is no such number.

## 5. The standard library and extensions

Of 511 names that mypy takes from the standard library, 236 are there. By the files that miss them:

| Module | Files | Names | Size | Needed to check a file? |
|---|---:|---|---|---|
| `sys` | 16 | `version_info` as a value, `setrecursionlimit`, `executable`, `exc_info`, `getsizeof`, `modules` | small each | yes |
| `typing` | 6 | `TypeGuard`, `get_origin` | small | yes |
| `os` | 5 | `dup2`, `sched_getaffinity`; `fork`, `kill`, `waitpid` | small | the first two |
| `types` | 5 | `ModuleType`, `MethodType` as values | small | no |
| `platform`, `gc` | 4 each | `python_implementation`, `machine`; `set_threshold`, `callbacks` | small | yes, trivially |
| `inspect` | 4 | 22 names | large | one function that copies an object |
| `ast` | 3 | the parser and about 100 classes | large | only for the old parser |
| `warnings`, `sysconfig`, `resource`, `pkgutil`, `tokenize`, `traceback.TracebackException` | 2 each | | medium | no |
| `ctypes`, `_winapi`, `socket`, `select`, `signal`, `multiprocessing` | 1 to 3 | | large | no: the daemon and the workers |
| `importlib.resources`, `contextlib.ExitStack`, `gettext`, `abc.ABCMeta`, `curses`, `xml.sax.saxutils`, `urllib.request`, `operator.attrgetter` | 1 each | | small | the first three |

`concurrent.futures` is refused in dynamic code (its `Future` is generic).

The extensions:

- **`librt.internal`**, the buffers of the cache and of the parsed tree: 14 functions. For the study 13 of them were written in 150 lines of typed Python, the
  same bytes as the C on 20,000 random records. Small.
- **`ast_serialize`**, the parser in Rust, gives mypy a tree as bytes. It is made for CPython; its crate would need a plain C interface for
  [`snakehead.ffi`](../ffi.md). Medium, and partly not in our hands. mypy's other parser needs CPython's `ast`. For a trial, the bytes can come from a CPython process.

## 6. Repaired

Both in dynamic code, on both engines, with a case each in `tests/vm/cases`:

- `__slots__` in a class with a docstring, or of a field that the class's body declares (`x: int`), was refused (`dynamic_slots_documented.py`).
- A program with a `@contextmanager` method and a `setattr()` with a computed name was refused: the generator that the compiler makes of
  the method was taken for an attribute that may be stored over (`dynamic_contextmanager_stored.py`).

Seen, not repaired:

- With `--dynamic`, an error found while an imported module's text is read names the file that imports it, with the line of the other
  (`nodes.py`'s line 4493 as one of `semanal_enum.py`).
- `x.update(y)` of a `set[str]` is "not supported yet" where both types are known, and works on `Any`s.
- `@unique` of an Enum makes `NAME: Final = E.A` an error in dynamic code.

## 7. Proposals, in order

1. **`setattr()` with a computed name without the price**: done, by the flow of types and by a test of the object at the call ([dynamic-speed.md](dynamic-speed.md), "Names that are computed").
2. **Hints of `Sequence`, `Iterable`, `Mapping` and `Set` everywhere** (medium). In a field, a result or `__init__` too, as types of their own. To read them as `list` and `dict`
   is no way out: with that in the copy, 155 places made names `Any`s before the checker first gave up, and 109 without it **[m]**.
3. **A loop over a set in dynamic code** (small; a decision for the owner, since the order is not CPython's). Today it depends on whether the compiler knows the type.
4. **Generic visitors** (large). `accept[T]` as one virtual method for each `T` that the closed program uses: mypy has a handful (`Type`, `None`, `bool`, `str`, lists). This includes
   `None` as a type argument and `Generic` in dynamic code. Until then the results are `Any`s, which costs little (1.79 against 1.57 above).
5. **The small rows** of sections 3 and 5 (some two weeks together **[e]**).
6. **An `Any` that holds a typed list, dict or set itself**, not a copy (large): the most frequent reason that one `Any` spreads, and the condition for the whole. [any-lists.md](any-lists.md) has a part of it.
7. **The parser** by C, or for a trial by a CPython process.

A first aim that would show whether to go on: `nodes`, `types`, the visitors, `expandtype` and `subtypes`, which read a tree that CPython wrote, against the wheel. That needs 2 to 5, and perhaps 6.
Until 6 there is no ground to promise that the whole will be faster than the wheel: by section 4 it can as well be slower than CPython.
