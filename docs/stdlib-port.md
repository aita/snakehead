# Porting a module of CPython's Lib

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

How a standard module that is Python in CPython 3.14 and needs no operating system is brought to
Snakehead, what has been done, what comes next, and the traps met. What each module supports is the
table of [stdlib.md](stdlib.md); what dynamic code is, SPEC.md 3.2 and
[microcontroller.md](design/microcontroller.md) 9.8.

## Two tiers

- **Typed**: written for Snakehead, passing `mypy --strict`, for what must be fast: most of `stdlib/`,
  for example `fnmatch`, `html`, `fractions`, and `json`'s scanner and encoder of plain values (`json/_scan.py`, `json/_encode.py`).
- **Dynamic**: CPython's own file with `# snakehead: dynamic` and typeshed's types on the public
  signatures (`Any` where typeshed has a type parameter). `graphlib`, `copy`, `shlex`, `difflib`, `tomllib`, `argparse`,
  `calendar`, `pprint`, `logging`, `hmac`, and the rest of `json` (hooks, `cls=`, `default=`).

A module may have both, as `json` does: the typed part answers for the common case, and gives up
(`_Other`) to CPython's code for the rest.

## What comes next (0.4)

0.3 takes no more modules or ports after `argparse` and the typed `fractions`. What is left:

- **The compiler's gaps the ports met** (each is worked around or documented where it matters):
  - typed code reading a dynamic object: its attributes are a compile error, and `vars()` of it gives
    nothing where `setattr` made the attributes (wrong, not refused): `argparse`'s `Namespace`;
  - `divmod()` through a class's `__rdivmod__`; a union of two tuple types;
    `math.floor`, `ceil`, `trunc` of an object in typed code; `pow()` of three arguments of a class;
  - a class and its instances in one union (`type[D] | D`): `csv`'s dialects are instances;
  - a class method of a typed class from dynamic code (`Fraction.from_float`);
  - a dynamic override must repeat a typed method's signature (`HTMLParser.handle_starttag`);
  - dynamic code's `delattr()`, two base classes;
  - `from module import Type` of `collections.abc.Iterable` in a program; a tuple from dynamic code
    where a union of tuple types is taken.
- **Not written**: `csv`'s `QUOTE_NONNUMERIC` reading, `configparser`'s converters, `logging` over
  Snakehead's own logging library.

## Not ported, and why

Of the modules that need neither `re` nor files:

| Module | Why not |
|---|---|
| `cmath` | there is no complex type |
| `numbers` | it is abstract classes to register against, which the type system does not take |
| `secrets` | left out on purpose: it promises a cryptographic random source |
| `ipaddress`'s networks and interfaces | objects ordered and compared across classes, reflected operators (the addresses are ported) |
| `reprlib` | it dispatches on the name of a value's type |

Of `posixpath` a program without files has only the functions that read the string, and of `gzip`, `bz2`,
`lzma` and `compression.zstd` what is of bytes alone (`stdlib/nofiles/`).

The modules that CPython writes over a C library (`zlib`, `sqlite3`, `hashlib`, `bz2`, `lzma`,
`compression.zstd`) are no ports: they use that library here too ([native-libs.md](design/native-libs.md)).

A module of bytes (`binascii`, `base64`) takes bytes only for now: the parameter
that takes a str or a bytearray too (a union) is not yet written.

What else holds back tests of CPython's in the modules here: objects of generic classes of typed code
(`OrderedDict`, `defaultdict`) as Anys, and classes derived from built-in types.

## Adding a module

1. Copy CPython 3.14's file to `stdlib/`. First lines: the SPDX line (`MIT AND PSF-2.0`), then
   `# snakehead: dynamic`. The docstring keeps CPython's text, then says what differs
   ("Snakehead: ..."), where it comes from, the copyright, `LICENSE-CPYTHON`, and "Changes: ...".
2. Name the file and its changes in `runtime/THIRD-PARTY-NOTICES.txt`, and run
   `python tools/notices.py`, which writes its two copies
   (`cpython-compat/snakehead/THIRD-PARTY-NOTICES.txt` and `runtime/src/notices.cpp`).
3. Compile it (`snakehead vm FILE --run`) and change the forms below. Prefer a fix in the compiler
   or the runtime where other library code would need it too, and then in both engines.
4. Add a `Suite` to `tests/cpython_lib_test.py`. It makes one program of each test method. A test
   that does not pass is named there with its reason, and a named one that passes is an error.
   The programs it makes are left in `build/cpython_lib`.
5. Write `tests/cases/std_<module>.py`: typed code that calls it, since CPython's tests run as
   dynamic code and never cross the typed border. Its goldens: `tests/golden_test.py --update`.
6. Run, besides those: `corpus_test`, `vm_test` and `vm_test --corpus`, `mypy_test`,
   `infer_roundtrip_test` (a hint only a dynamic module's `Any` explains is a known gap,
   `INTO_DYNAMIC`), `dynamic_tables_test`, and `spdx_test` after `git add`.
7. Run `python tools/private_names.py`: it lists the private methods and fields that CPython's classes have not, so that a program's of the same name is another member. In a dynamic module such a name is spelled `_snk_x`.
8. Add its row to the table in stdlib.md: the tests that pass, what differs, what is left out.

## Forms of CPython's code that need a change

- `namedtuple()` whose names are not written in the call: a small class, which is then no tuple.
- `__class_getitem__`: left out. (`__slots__` may stay: dynamic code has it as a class attribute and does not check it.)
- A class deriving from `dict` or `list`, from two classes, or a metaclass.
- A module as a value, `sys.modules`, `__getattr__` of a module, imports inside a function that
  only avoid a cycle.
- A lambda or nested function in a comprehension that reads the comprehension's variable.
- `_x = some_function` tables of defaults (`def f(x, _len=len)`): direct names.
- Operators made by a function (`fractions._operator_fallbacks`): written out.
- `copyreg`, pickling, weak references, `locale`: left out.

## Traps

- **Two engines.** An operation of dynamic code is written twice, `runtime/vm/dynamic.inc` and
  `runtime/src/dynamic.cpp`. Compare each case on CPython, the VM and the C++ path.
- **The border.** Dynamic code holds a typed list by reference, and a value that its hint does not take is a
  TypeError; a list of dynamic code given to typed code becomes a new one, and a list in a typed
  dict or given to a callback refuses every change ([differences.md](differences.md)).
  Test a typed class passed to the module.
- **Typed classes get tables.** Importing one dynamic module gives every plain class of the program
  a C++ table: a type the conversions do not know must give no function, not C++ that fails.
- **CPython's C twin.** `json`, `copy` and others have tests, error texts and positions that follow
  the C code, not the Python file ported here. The oracle is what CPython prints.
- **Text past its end.** `pattern.match(s, end + 1).end()` stops at the end of `s`; an index computed
  by hand does not. `"" in "abc"` is true.
- **Recursion.** Every function call counts towards the limit: one call a level lets `json.loads`
  nest as deep as CPython's.
- **Long displays.** A VM function has 256 registers; displays of more than 64 items are filled in
  item by item.
- **In-class functions** of the runtime's headers are written `inline` (the module form;
  `runtime_test` checks it), and the runtime also builds with `SNAKEHEAD_BIGINT=0`.
