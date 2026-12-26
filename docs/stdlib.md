# Standard modules

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

Which parts of CPython's standard library Snakehead supports is decided. A
supported module is Snakehead source shipped with the compiler in `stdlib/` (`Stdmods`):

- **Found as the program's own modules are.** `stdlib/` is the last directory of the search
  path (after the program's directory, snakehead.build's `paths=` and `SNAKEHEADPATH`), found upward
  from the executable (or the current directory) as the runtime is, or given by
  `SNAKEHEAD_STDLIB`. A module of the program named like a standard module comes first, as it does
  for CPython (its script directory is first on `sys.path`). Its C++ is generated and compiled
  with the program's, only what the program reaches; the build cache keys it as any module's
  (its file is among the inputs, its directory among the search path's).
- **Typed for mypy --strict** (`tests/mypy_test.py` checks `stdlib/` as a package of its own:
  mypy refuses a top-level `abc`), and the same signatures as CPython's or narrower, never
  `Any`. They raise CPython's C code's exceptions and messages as any module may (Raising a
  built-in fault, below). A standard module may write one thing user code may not yet
  (`Stdmods.in_std_module`): `Iterable[T]` parameters, which are iterators: a call passes a
  list's, a tuple's or a str's iterator, as CPython's C code calls `iter()` on what it is given.
  A call of a standard module's function also passes an int (or a bool) where it takes a
  float, and a bool where it takes an int, converted (`math.sqrt(2)`, `math.floor(True)`,
  `math.nextafter(1, 2, steps=True)`), as CPython's C code converts it, and without a warning:
  CPython converts there too, so nothing differs. A user function's float parameter takes an
  int too since (mypy's promotion), but with a cpython-diff warning (CPython keeps the int,
  which prints as `2`, not `2.0`; `tests/warnings/std_float.py`). A list literal for an
  `Iterable[T]` parameter of ints or floats has each item converted as above
  (`math.fsum([1, 2.5])`, `math.fsum([True, 2])`, `math.dist([1, 2], [4, 6])`), a list of ints
  or bools (`math.fsum(ints)`) is passed as a copy of its items as floats, and a fixed tuple (a
  literal or a local: `math.dist((0.0, 1.0), p)`) as a list of its items, each converted. Still
  compile-time errors, where CPython iterates: a set or a frozenset for an `Iterable` parameter
  (`math.fsum({1.0, 2.0})`: a set's order is CPython's hash order, which compiled code does not
  reproduce), a dict, and a generator expression. Known gap: a standard function
  called through a value (`f = math.sqrt; f(2)`) converts its int with the warning a user
  function's gets, as the value no longer says where the function is from.
  **Overloads are tried in order** (as mypy does) and an int is accepted where a float is, so
  an overloaded standard function (`floor`, `ceil`, `trunc`, `log`) declares its
  int overload before the float one (`stdlib/math.py` says so where the first is): the other
  way round every int would take the float one.
- **Functions of the runtime's** (`Stdmods.externs`). A standard module declares a function
  whose body is C++ of the runtime's with `@cpp` (`from snakehead.pragma import cpp`, the decorator of
  host stubs) and a body of `...` (mypy's `empty-body` is disabled in such a module):

  ```python
  @cpp("snakehead::math::erf", raises=False, pure=True)
  def erf(x: float, /) -> float: ...
  ```

  Its signature is checked as any function's; a call of it is the C++ function's call itself,
  with the arguments in parameter order (a `Builtin Runtime` with the facts the decorator gives:
  `raises`, default True: whether it may raise; `pure`, default False, otherwise its calls keep their order among
  themselves, as the clocks' do), and the function as a value is a function whose body is that
  call. It is neither generic, a generator nor async, and takes no `*args`. A runtime function
  that can fault is inline (`SNAKEHEAD_INLINE`, in `runtime/include/snakehead/modules.hpp`), so
  the fault is reported at the caller's line as for a built-in; the others are in
  `runtime/src/math.cpp` and `modules.cpp`. Only a standard module may write `@cpp` on a
  function; user code meets C++ through host APIs.
- **`@contextmanager`** (C7, `Syntax.Ctxmgr`) is rewritten right after the module is
  parsed, before its imports are resolved: the decorated function (found by the module's own
  `from contextlib import contextmanager` or `import contextlib`) becomes its generator
  `_contextmanager_f` (with a number after it where the module spells that name already), with
  the same parameters and no defaults, annotated `Generator[Y, None, None]` for `Iterator[Y]`
  or `Generator[Y]`, placed first and at the decorator's place (the generator of a nested
  function is a closure the wrapper calls; warnings are keyed by place), and a function `f` of
  the same parameters that returns `_GeneratorContextManager[Y](_contextmanager_f(...))` (a
  method: `self._contextmanager_f(...)`), the class imported under a hidden name (`$...`) and
  `Generator` under its own. A `Generator[Y, S, R]` whose S or R is not None is a compile-time
  error naming it (typeshed takes any `Iterator[T]`; CPython sends None and drops the return
  value, but the class takes a `Generator[T, None, None]` until None can be a class's type
  argument). `Iterator[None]` gives
  `_GeneratorContextManagerNone`, a copy of the class for None (None as a type argument is not
  supported yet), and `nullcontext()` with no argument is `_NullContext()` for the same reason.
  stdlib/contextlib.py's `__exit__` is CPython's: the body's exception is thrown into the
  generator (`throw()`) and what comes back is compared by identity. Those classes are in its
  `__all__`, which CPython's does not list, since only names in `__all__` are exported from a
  C++ module. `contextmanager` used otherwise than as a decorator, on an async def, with other
  decorators, on a function without a yield (CPython fails when it is entered) or without its
  result annotated (inference would need the yield type before the rewrite) is a compile-time
  error. The generator is never dropped unfinished once entered (its `__exit__` finishes or
  closes it), so the warning of 8.1 item 1 is not given for it (the rewrite records it,
  `Ctxmgr.is_generated`). An exception class used as a
  value (`suppress(KeyError)`) is its type object, a `type[BaseException]`, and `issubclass()`
  of such values compares them at run time (`snakehead::is_subtype`).
- **Module constants** may be `float("inf")`, `float("-inf")`, `float("nan")` (`math.inf`,
  `math.nan`), in any module (`INF: Final = float("inf")`).
- **A module's namespace** is its dotted C++ module name under the program's root namespace
  `snk` (`Hir.namespace_of`: `::snk::geometry::vec::Vec`), so that a namespace at global
  scope cannot meet the C library's names (`dup2` in `<unistd.h>`, a macro such as `errno`).
  `snk` holds no `__` (C++ reserves those names) and is not the runtime's `snakehead` (a module
  named `str` would be `snakehead::str`, the runtime's class). The standard module `time`
  (`::snk::time`) and a module of the program named `time_.py` (`::snk::time_`) are two
  namespaces. The C++ module and its files keep the module's Python name (`dup2.cppm`,
  `export module dup2;`), but for `main.py`, the C++ module is `snk_u_main` (the entry point's
  file), and for `snakehead_impl.py`, `snk_u_snakehead_impl` (the runtime's implementation unit
  is built to `snakehead_impl.o`, and the module's object was the same file before); their
  namespaces are `snk::snk_u_main` and `snk::snk_u_snakehead_impl` (`Names.escape`, which
  reserves nothing since; before, the module name was `__snk_u_main`). clang keeps
  `-Wno-reserved-module-identifier` for a module named `std` and digits (`std2.py`), which clang
  reserves for the standard library's modules and Snakehead does not rename.
- **A fault inside a standard module** is reported at its line in `stdlib/` (CPython's heapq,
  bisect, itertools and functools are C, so its traceback names the caller's line instead);
  the exception type is CPython's (`tests/expect/stdlib`). This is a
  documented difference.
- **Licence notices**. The default is Snakehead's own code that
  follows CPython's documented behaviour; CPython's code may be taken where it fits the subset.
  A module that takes or closely adapts it says so at the end of its docstring: the CPython file
  and version, the copyright lines of that file, "Copyright (c) 2001 Python Software Foundation;
  All Rights Reserved", the licence by its repository path (`snakehead/stdlib/LICENSE-CPYTHON`,
  CPython's whole LICENSE) and a short list of the changes. The docstring travels into the
  generated C++, so the notice does too (hence a path, not "beside this file"). The runtime
  does the same in comments (`runtime/LICENSE-CPYTHON`, and `runtime/LICENSE-UNICODE` for the
  Unicode tables, which `tools/unicode_tables.py` writes with the notice); code CPython itself
  carries under another licence (MT19937, csiphash, unicodeobject.c's Secret Labs notice) keeps
  that notice verbatim. `runtime/THIRD-PARTY-NOTICES.txt` lists the modules
  and the runtime's files that do (below). The public functions and classes of every standard module
  carry CPython 3.14's docstrings (with a "Snakehead:" line where the module is narrower than
  the text says), so abc, operator, statistics and time carry the notice for those alone.
- **The collector, for a program that draws frames** (`from snakehead.runtime import heap_info, collect_for`; `stdlib/_snakehead_heap.py`,
  which that import is read as): `collect_for(us)` does nothing under a host that drives the program and returns False,
  as the host's references are in no root then (the host calls `snakehead_collect_within` between frames); a `while` with
  it in the condition gets a `cpython-may-diff` warning. In a stand-alone program it does the collector's work for about
  `us` microseconds at most, and returns True when nothing was left to do as it ended. Of a million live objects, 600
  frames with 50, 200 and 1000 microseconds to give took at most 51, 201 and 1001.
  - `heap_info()` gives a `HeapInfo` of the calling thread: `live_bytes` (after the last collection), `used_bytes`,
    `collections`, `last_pause_us`, `longest_pause_us` (since the thread began). A pause is one uninterrupted piece of
    work, whoever asked for it: a step at a safe point, one the program or the host asked for, a whole collection.
  - **With several threads**: `shared_bytes` is what their shared heap held after its last cycle and what came to it since (an
    upper figure, as some of that is dead), `shared_collections` its cycles. What a thread shared of its own objects is
    in both `live_bytes` and `shared_bytes`: they are not to be added. A pause is also a stop of all threads (one met at
    the end of a wait too, the wait itself not), and 10 microseconds or more of tracing a shared container that the
    thread changes while a cycle marks: a store into a list of a million can take tens of milliseconds. Not counted: the
    wait for a lock, which is mostly for other threads' operations, and making a large structure shared, which is no
    collection. `collect_for` takes a part of the shared cycle too, and may then take longer than `us`: a stop waits until
    each thread comes to a safe point, a long C call included, and where the program outran the cycle the stop marks
    the rest.
  - Under CPython the byte figures and the shared ones are 0 (it does not say them), the others are its `gc` module's, and
    `collect_for` returns True.
- **`gc`** (`stdlib/gc.py`; `snakehead::heap::hold`, `held` and `collect` in `runtime/src/core.cpp`): `collect`, `enable`,
  `disable` and `isenabled`.
  - `gc.disable()` holds the automatic collections off, in all the program's threads: no safe point takes a step of the
    collector's until `enable()`. What is asked for still collects: `gc.collect()`, `collect_for()` and a host's own calls.
    CPython goes on freeing what no reference is left to, and holds only the search for cycles; here **everything** the
    program lets go of stays, so a call is a `cpython-may-diff` warning. With the mini collector (a board, the VM) an
    allocation that finds no room takes more memory first, and collects only where there is none to take: the program would
    end otherwise.
  - `gc.collect(generation=2)` is a whole collection whichever generation is named (`ValueError` for one that CPython does not
    have). It is a statement of its own: CPython returns how many objects its reference counts left over, a number Snakehead
    does not have, and a use of the value, or of the function as one, is a compile error. The REPL shows no number after it.
    Under a host that drives the program, where a reference may be in no root, it is made at the next safe point where none may.
    A generator it finds dropped is closed as after any collection (SPEC.md 5.2 A8), not before `collect()` returns.
  - A job (`InterpreterPoolExecutor`) may not use the module, as `random`: its heap is its own, and collects while the
    program's is held.
  - `gc.freeze()` collects, then keeps what is alive until `gc.unfreeze()`; `gc.get_freeze_count()` counts the collector's objects, so its number is not
    CPython's. In a board's compiled program no collection looks at what is frozen ([design/freeze.md](design/freeze.md)); elsewhere nothing else changes.
    Use it once a large scene is made of which a frame changes little: where nearly all of its objects are changed again and again, collections take as long as
    without it, or longer.
  - Refused, each with its reason: `get_count`, `get_stats`, the thresholds, `get_objects`, `callbacks`,
    `garbage` and the rest, which say how CPython's own collector works.
- **The log library** (`from snakehead import log`, or names of it `from snakehead.log import Record`; `stdlib/_snakehead_log.py`, which
  that import is read as; the runtime's part `runtime/include/snakehead/log.hpp`; under CPython `cpython-compat/snakehead/log.py`, which
  writes the same bytes). Its design, with why each thing is as it is: [design/log.md](design/log.md).

  ```python
  log.info("loaded", path=path, items=n)          # also debug, warning, error; log.log(level, ...)
  net = log.bind(peer=addr)                       # a Logger with values of its own; log.logger("app.db") under another name
  log.configure(level=log.DEBUG, levels={"app.db": log.WARNING}, sink=log.Json(sys.stdout), redact=[...], values={"service": "shop"})
  with log.capture() as cap:                      # this thread's records in cap.records; log.to(sink): to another sink
  ```

  - **Without any setup** records from INFO up go to stderr: text for a person where it is a terminal, JSON lines elsewhere. A logger is
    named after its module (the main module after its file, a package's `__main__` after the package). `SNAKEHEAD_LOG=debug`,
    `SNAKEHEAD_LOG=info,app.db=debug,json`: what the variable says of a name holds for every name under it, over any `configure()`; a level
    alone holds for all. A stand-alone program reads it; under a host the host decides (hosts.md, "A host's log").
  - **A sink** is any function of a `log.Record`: `records.append`, a lambda, a bound method, a def, or one that `stderr()`, `Text(stream)`,
    `Json(stream)`, `tee((level, sink), ...)` or `pipe(sink, f, ...)` makes. A stream is `sys.stdout`, `sys.stderr` or an object with
    `write(self, s: str, /) -> int`. A function of a `pipe` gives the record, another one, or None, which drops it; where one raises, the
    record is not written.
  - **Values** are converted at the call, only where the record is wanted: None, bools, ints, floats, strs, lists, tuples and dicts of str
    keys as data; an exception as its type, message and frames; an Enum's member by its name; `datetime`'s classes as ISO 8601 (a
    `timedelta` as seconds); anything else by its `repr()`. A value under a key of the redact list (`password`, `secret`, `authorization`,
    ...) is `"***"`, at any depth.
  - **What the compiler does** (`Log_calls`, `Check.log_call`): the arguments are evaluated as Python does, then
    `if (snakehead::log::on<"app", 20>())` tests one byte, and the values are converted and written inside. So `log.info` is no function
    value (write a lambda). A call allocates and may run a sink: it is not accepted under `@noalloc`; it raises nothing, and is under
    `@noraise`.
  - **Compile-time errors**, where CPython's side raises: a key of a record's own (`level=`, `msg=`, `time=`, ...), a set, a dict whose keys
    are no strs. And, where CPython's side takes them: `**d`, a TypedDict, an object known only by a Protocol, one without a `__repr__` that
    can be compiled, an Enum with a `__repr__` of its own.
  - **`log.File(path, text=False, max_bytes=0, keep=3)`** is a sink that adds lines to the end of a file, JSON or text, each one write.
    With `max_bytes` a line that would make it larger starts it anew: what it held is in `path.1` then, up to `path.keep`. The call raises
    `open()`'s `OSError`; a write that fails later is one line on stderr, and the program goes on. The file stays open: for `logrotate`,
    `copytruncate`.
  - **Not yet**: spans, `traced`, `on_error`, `adopt_logging` (0.4; [design/log.md](design/log.md), section 15).
- **THIRD-PARTY-NOTICES.txt**. A program contains the runtime and the standard modules
  it imports, so it carries their notices: `snakehead build` writes `THIRD-PARTY-NOTICES.txt`
  beside every executable (and beside a WebAssembly build's `.js`), on every build. It is the
  runtime's `runtime/THIRD-PARTY-NOTICES.txt` followed by the project file's `notices(...)`
  files (a host's own). `from snakehead.runtime import third_party_notices`
  gives a program the same text for a credits screen (compiled: the runtime's part, then what
  each host added with `snakehead::add_third_party_notices`; under CPython: the runtime's part,
  the copy in the `snakehead` package). `runtime/THIRD-PARTY-NOTICES.txt` is
  edited by hand and names every adapted piece with its source and changes; `tools/notices.py` puts it
  into `runtime/src/notices.cpp` and the package. `tests/notices_test.py` checks that they are current,
  `tests/spdx_test.py` that the files named and the files' own licence lines agree. Whoever ships
  a program keeps the file with it (the licences ask for the notices in binary
  distributions).
- **The modules** (`tests/cases/std_*.py` against CPython):
  - `math`: all of CPython 3.14's `math` but `sumprod`; `prod()` of no floats is 1.0, where CPython gives the int 1. The float functions are
    libm's through the runtime (`snakehead::math`; libm's differences are accepted
    environment differences; `gamma` and `lgamma` are CPython's own, over libm's `exp`, `log`, `pow` and `sin`), with mathmodule.c's errors and 3.14's messages: a ValueError for
    a domain error (`expected a nonnegative input, got -1.0`, `math domain error`), an
    OverflowError for a result too large (`math range error`); the special values as CPython
    handles them itself (`pow`, `fmod`, `ldexp`, `frexp`, `modf`, `gamma` and `lgamma` at
    their poles). `floor`, `ceil` and `trunc` of an int give the int itself (overloads), of a
    float an int (CPython's errors for an infinity and a nan; with an int of a fixed size, `--int`, past it an OverflowError, as
    any conversion to int). `hypot` and `dist` are CPython's `vector_norm` (`hypot` of two or three coordinates written out in the call makes no tuple of them), `fsum` its exact sum (Shewchuk's
    partials and its round-half-even correction), `isclose`, `degrees` and `radians` CPython's
    formulas; `factorial`, `gcd`, `lcm`, `isqrt`, `comb` and `perm` are written in the module
    with CPython's argument checks and exact results; with an int of N bits (`--int`), past that CPython's wrapped modulo 2**N
    (`comb` by Legendre's formula, no division of a wrapped product; `lcm` exact for two
    arguments; SPEC.md 8.1 items 11 and 20; design/integers.md). `fma` is 3.13's (`tests/cases/std_math_fma.py`, `# python: >= 3.13`).
    Narrower: `dist` and `fsum` take lists, tuples (fixed or `tuple[float, ...]`) or iterators
    of floats; `floor`, `ceil`, `trunc` and `log` (overloaded: `log(x)` and `log(x, base)`)
    cannot be used as values yet (a compile-time error, as for any overloaded function). A fault
    of a function written in the module (`fsum`, `factorial`, `floor` of a float) is reported at
    its line in `stdlib/`, as for heapq; so is a fault of an `@cpp` function used as a value
    (`f = math.sqrt; f(-1.0)`), at its `def` line in `stdlib/math.py`, where called directly
    it is reported at the caller's line. `log`, `log2` and `log10` take an int of any size, one
    no float holds too, and an int not above zero is CPython's `expected a positive input`,
    without its value; `log2` and `log10` as values are their float forms.
  - `time`: `perf_counter`, `perf_counter_ns`, `monotonic`, `monotonic_ns` (one monotonic
    clock, C++'s steady_clock, as CPython's on Linux), `time`, `time_ns` (the system clock) and
    `sleep` (blocking, with CPython's errors: a ValueError for a nan or negative length, an
    OverflowError for one whose nanoseconds pass 64 bits, about 292 years, infinities included;
    CPython's texts, the same on Linux and Windows: `timestamp out of range for platform time_t`
    for a float, `timestamp too large to convert to C PyTime_t` for an int, which is checked as
    one, not through a float: `sleep` is one `@cpp` function taking `int | float`, so a fault
    is reported at the caller's line). A WebAssembly build has the same `sleep`: it blocks the thread
    that calls it.
  - `datetime` (CPython 3.14's `_pydatetime.py`, typed): `date`, `time`, `datetime`, `timedelta`,
    `timezone`, `tzinfo` (a program's own subclasses), `UTC`, `MINYEAR`, `MAXYEAR` and
    `IsoCalendarDate`, with the C module's messages: isoformat(), fromisoformat() (as the C
    parser reads, its quirks included), arithmetic, comparisons, hash(), repr(), str(),
    strftime() (the module's own, the C locale's names, glibc's flags and widths), now(), today(),
    fromtimestamp(), timestamp() and astimezone() (the C library's local time: two functions of
    the runtime, `snakehead::time::local_offset` and `local_name_of`; a microcontroller has UTC).
    What differs, each a compile-time error unless said:
    - `datetime` is not a subclass of `date`: a datetime is not passed where a date is expected,
      and `isinstance(d, date)` is False of one (no error). An override may not change the
      signature of the method it overrides, and datetime's `replace()`, `+` and others do.
    - The module does not use overloaded methods or reflected operators yet: `d1 - d2` takes two
      dates (or two datetimes), so `d - delta` is written `d + -delta`; `delta + d` is written
      `d + delta`, and `2 * delta` `delta * 2`; of timedeltas, `//` takes an int (and gives a
      timedelta) and `/` a timedelta (and gives a float).
    - No `sorted()` of tuples with one of them in it.
    - `==` of a `timedelta | None` (what `utcoffset()` gives) and a timedelta: narrow it first.
    - Dynamic code passing an int to a `int | float` parameter (`timedelta(microseconds=n)`)
      gives it a float: past 2**53 it is rounded.
    - Not yet: `strptime()`, `timetuple()` and `utctimetuple()` (there is no
      `struct_time`), pickling and `__replace__`; `utcnow()` and `utcfromtimestamp()`
      (deprecated) are left out.
    strftime() works the same everywhere, glibc's specifiers and flags included (`%-d`, `%e`,
    `%h`, `%D`); CPython on Windows raises ValueError for them, so they are not compared with it
    (`tests/expect/stdlib/datetime_strftime.py`).
    Tests: `tests/cases/std_datetime.py`; 227 of the 507 tests of `datetimetester.py` that run
    (`tests/cpython_lib_test.py datetime`, the others named with their reasons).
  - `random` (CPython 3.14's `random.py`, typed): the module's functions use the runtime's
    MT19937 (`random()` is the C++ function's call itself, as before), a `Random` of one's own
    keeps its state in the module. `seed(n)` takes an int of any size; without a seed the runtime
    seeds from the clocks, so two runs differ. `choice`, `shuffle`, `sample`, `choices` are
    generic over a list's items; a `range(...)` or a tuple given to `sample` is a list first
    (CPython takes a range as it is, so a huge one costs memory here).
    Dynamic code finds a `Random`'s generic methods by name too: a generic method of a standard
    module's class has an instance for Anys in a program with dynamic code
    (`Decl.dynamic_instances`, `tests/vm/cases/dynamic_generic_methods.py`). Tests:
    `tests/cases/std_random.py`; 26 of the 73 tests of `test_random.py`
    (`tests/cpython_lib_test.py random`, the others named with their reasons).
  - `struct` (the layout, checks and messages of CPython 3.14's `_struct.c`): `Struct`'s `format` and `size` too, every format code and byte order, native sizes and
    alignment the target's. The reads and writes of one item are the runtime's
    (`snakehead::structs`), for the calls a constant format is compiled to. What typed and dynamic code
    may do is in [the table](#what-names-and-where-it-stands). Tests: `tests/cases/std_struct.py`.
  - `colorsys` (CPython 3.14's, typed): the six conversions, of floats (an int argument is
    converted, where CPython's arithmetic keeps it an int in a few results).
    `tests/cases/std_colorsys.py`; the 7 tests of `test_colorsys.py`.
  - `keyword`: `kwlist`, `softkwlist`, `iskeyword` and `issoftkeyword` of a str.
    `tests/cases/std_keyword.py`; 6 of the 11 tests of `test_keyword.py`.
  - `binascii`: `hexlify`/`b2a_hex` (a str `sep`), `unhexlify`/`a2b_hex`, `b2a_base64`,
    `a2b_base64` (with `strict_mode`), `a2b_qp`, `b2a_qp` and `crc32`, of bytes only; `Error` and `Incomplete`; the
    messages of CPython 3.14's `binascii.c`. `tests/cases/std_binascii.py`; 8 of the 24
    tests of `test_binascii.py`'s class of bytes.
  - `base64` (CPython 3.14's, typed): base64 (standard, URL-safe, `altchars`, `validate`), base32,
    base32hex, base16, base85, `encodebytes` and `decodebytes`. Bytes only: a str is not decoded
    (write `s.encode()`), a bytearray not taken, and empty `altchars` or `map01` stands for None
    (the module takes no `bytes | None` yet). `tests/cases/std_base64.py`; 16 of the 41 tests of `test_base64.py`.
  - `posixpath`, in a program without files (one that runs under a host): the functions that read the
    string alone, of str paths (`join`, `split`, `splitext`, `splitroot`, `splitdrive`, `basename`,
    `dirname`, `normpath`, `normcase`, `isabs`, `commonpath`, `commonprefix`) and the constants
    (`stdlib/nofiles/posixpath.py`; `tests/modules/nofiles/`). `os.path` is not a name such a program has
    (write `import posixpath`). With files it is the whole module, below; `tests/cases/std_posixpath.py`
    is of both. `join` (which takes `*p`) cannot yet be called from dynamic code on the C++ path
    (`snakehead vm` runs it).
  - `getopt` (CPython 3.14's, typed): `getopt`, `gnu_getopt` and `GetoptError` (`msg`, `opt`).
    A program has no environment (`POSIXLY_CORRECT` is not read); an option string beginning with
    `-` raises ValueError; `longopts` is a list; `except getopt.error` does not compile (name
    `GetoptError`). `tests/cases/std_getopt.py`; 3 of the 7 tests of `test_getopt.py` (the others
    call private functions). Dynamic code cannot call `getopt` on the C++ path yet (its pairs are
    a list of tuples; `snakehead vm` runs it).
  - `urllib.parse` (CPython 3.14's, typed, of str): `quote`, `quote_plus`, `quote_from_bytes`,
    `unquote`, `unquote_plus`, `unquote_to_bytes`, `urlencode` (a dict of str, int, float or bool
    values), `parse_qs`, `parse_qsl`, `urlsplit`, `urlparse`, `urlunsplit`, `urlunparse`,
    `urljoin`, `urldefrag` and the result classes (with `hostname`, `port`, `username`,
    `password` and `geturl()`). `tests/cases/std_urllib_parse.py`; 9 of the 77 tests of
    `test_urlparse.py` (most others pass bytes to the parsing functions). On the C++ path dynamic
    code cannot yet read an attribute of a result (`snakehead vm` runs it).
  - `csv`: CPython 3.14's `_csv.c` behaviour, over any iterable of lines, with the `QUOTE_*` constants and the dialects
    `excel`, `excel-tab` and `unix`; what else is there and what differs is in
    [the table](#what-names-and-where-it-stands) (a `csv.Error` where CPython would give None, floats or a list of
    extra fields: `tests/expect/stdlib/csv_*.py`). `tests/cases/std_csv.py`; 14 of the 128 tests of `test_csv.py`
    (`tests/cpython_lib_test.py csv`, the others named with their reasons).
  - `ipaddress` (CPython 3.14's, typed): `IPv4Address`, `IPv6Address` and `ip_address`, with
    the CPython messages and the `is_private`, `is_global` and other properties; no networks or
    interfaces yet. `tests/cases/std_ipaddress.py`.
  - `queue` (CPython 3.14's, typed): `Queue`, `LifoQueue`, `SimpleQueue`, `Empty`, `Full` and
    `ShutDown`, between threads; it needs `threading`, so the register VM does not run it.
    `tests/cases/std_queue.py`.
  - `quopri` (CPython 3.14's, typed): `encodestring` and `decodestring` of bytes, over
    `binascii`'s `a2b_qp` and `b2a_qp`. `tests/cases/std_quopri.py`; 7 of the 11 tests of
    `test_quopri.py`.
  - `logging` (dynamic tier; CPython 3.14's behaviour, a part of it): loggers and their
    hierarchy, levels, `StreamHandler`, `NullHandler`, `Formatter` with `%(name)s`,
    `%(levelname)s`, `%(levelno)d`, `%(message)s`, `%(asctime)s`, `basicConfig`, `disable`, to
    stderr by default. `tests/cases/std_logging.py`.
  - `traceback` (E3, SPEC.md 4.2): `format_exception`, `format_exc`, `print_exception`,
    `print_exc`, `format_tb` and `extract_tb`, with `FrameSummary` (`filename`, `lineno`, `name`,
    `line`), written in the module after CPython 3.14's `StackSummary.format` and
    `TracebackException` (the chain from the first cause or context, `_seen`, the notes a line
    each, `[Previous line repeated N more times]`). The entries are the exception's
    `__traceback__`; a frame's name, file and source line come from the runtime (`@cpp`:
    `traceback_name`, `traceback_filename`, `traceback_source`), as a script cannot read
    `tb_frame`, and `str(e)` is `exception_report_str` (the class's own `__str__`,
    `<exception str() failed>` when it raises). The text is CPython's less SPEC.md 8.1 item 4 (no
    caret lines, the paths the build names, one line of a statement over several), with a
    `cpython-may-diff` warning once per module at the first call (`tests/warnings/traceback_text`).
    Narrower than typeshed: `format_exception(exc, /, *, limit, chain)` and `print_exception`
    take the exception (or None) alone, not `(type, value, tb)`; no `file=` (they write to
    stderr; `print_exc`'s `chain` is keyword-only so that a positional `file` is not taken for
    it); `extract_tb` gives a `list[FrameSummary]`; `sys.tracebacklimit` is not read; a
    `FrameSummary` a script makes without a line has `""` (no linecache; None without a
    lineno), a given line is its first line stripped, as CPython's `line`; two compare equal by
    filename, lineno and name (CPython's `__eq__`, the locals always None) and are unhashable.
    Each part left out is a compile-time error "... is not supported by Snakehead yet (SPEC.md
    4.2)": the module's other names (`print_stack`, `StackSummary`, ...; `Front.no_name`),
    `file=`, the `(type, value, tb)` form, `StackSummary.format` on `extract_tb`'s list,
    `end_lineno`, `colno`, `end_colno` and `locals`, unpacking or indexing a `FrameSummary`, and
    comparing one with a tuple (Snakehead's `__eq__` takes its own class). Tests:
    `tests/cases/std_traceback.py`, `tests/rejects/traceback_*.py`,
    `tests/reports/rep_traceback_module.py`, `rep_tb_reread.py` and `rep_tb_shared.py` (dev and
    release; print_exc's stderr compared by the report normaliser).
  - `heapq`: `heappush`, `heappop`, `heapify`, `heapreplace`, `heappushpop`, `nsmallest`,
    `nlargest` (of any iterable, without `key=`), `merge` (without `key=`; CPython's heap of
    `[value, order, ...]` entries, so equal values keep their iterables' order), and 3.14's
    `heappush_max`, `heappop_max`, `heapify_max`, `heapreplace_max`, `heappushpop_max`
    (`tests/cases/std_heapq_max.py`, which `corpus_test.py` skips under an older CPython: its
    first line `# python: >= 3.14`), CPython's sift algorithms. `nsmallest` and `nlargest` take
    CPython's paths: `min()` (`max()`) for `n == 1`, `sorted()` for `n` at least the length,
    else CPython's heap of `(element, order)` entries (indices on `merge`'s sifts), compared by
    value as SPEC.md 4.3 row 8 decides: the elements unless they are equal (`==`), then the
    orders; the entries are sorted at the end through float ranks (an entry whose element is
    not equal to itself, a nan, keyed by a nan), which makes the comparisons CPython's
    `result.sort()` makes, with the same outcomes. Known gaps, with a nan: on the heap path
    CPython takes the same nan object in two entries as equal (identity first) and compiled code
    takes it as unequal, so a nan that is one object several times in the input (one `nan`
    variable appended twice) may come out elsewhere; distinct nan objects come out as CPython
    puts them (SPEC.md 8.1 item 13, row 8); an
    iterable with no `len()` (a generator) takes `sorted()` where `n` is at least its length,
    where CPython takes the heap path, so with a nan the order may differ; `merge` compares its entries'
    values with `==` and then their order, where CPython compares `[value, order, ...]` lists,
    which take the same nan object as equal (identity first) and a different nan as unequal,
    so a nan that is one object in several inputs may come out in another order (compiled
    code has no identity of floats).
  - `collections` (`stdlib/collections.py`; `collections.abc` stays the compiler's own, and
    importing it does not bring this module in): `deque`, `defaultdict`, `Counter`,
    `OrderedDict` and `ChainMap`, with CPython 3.14's messages and reprs, but for the KeyError of a `ChainMap`'s `del` and `pop()` ([the table](#what-names-and-where-it-stands)).
    - `deque`: every method, `maxlen`, `+ * += *=`, `==`, `in`, indexing, `reversed()`, and
      RuntimeError when it changed while iterated (a count of the changes, as CPython's
      `state`: `rotate(0)` is one, `d[i] = x`, `reverse()` and `extend([])` are not). It is two
      lists, the items before some point last first and those after it in order, so each end is
      the end of a list; an end whose list is empty takes half of the other's. A push or a pop
      costs O(1) amortised (one in a while moves half the items, where CPython's blocks never
      move any), indexing O(1) anywhere (CPython's O(n) in the middle), and no removed item is
      kept alive. `d.extend(d)` takes the items d had (the compiler calls `_iter_of` for an
      argument of the receiver's class). Not yet: `< <= > >=`. Dynamic code has one of its own
      (`stdlib/_dyn_collections.py`), with items of any types and the order.
      `bench/collections/deque_bench.py`, nanoseconds per operation, the release build and
      CPython 3.14.6 in brackets, the best of 18 runs each on one (noisy) cloud machine, clang
      18: queue 9.2 (40.0), fill_drain 15.4 (61.8), both_ends 10.2 (37.4), window 10.2 (17.6),
      iterate 28.5 (39.3), index 5.5 (32.1), rotate 4.8 (0.3), objects 11.7 (53.5). A rotate by
      100 of 1000 items is there counted per item moved: it moves them one by one, CPython a
      block at a time, and is the one row that is slower.
    - `defaultdict`, `Counter` and `OrderedDict` are dicts in CPython; here each is a class that
      holds one, since a class cannot derive from `dict[K, V]` yet. What the class does not
      define (`get`, `keys`, `items`, `pop`, `setdefault`...) is called on the dict it holds, through
      its `_dict()`; `dict(d)`, `d == {...}` and a method taking a mapping read its `_as_dict()`
      (`Dunders.as_dict`). An iterable and a mapping given to a constructor, `update()` or
      `subtract()` are typeshed's overloads: `Check.mapping_args` passes a mapping, or the
      keyword arguments of `Counter(a=1)`, as the parameter `_mapping`; the two in one call are
      not supported yet. A class given as the factory is shown in the repr
      (`Check.shown_class`), also after `d.default_factory = ...`. Two of different classes
      compare as dicts (`OrderedDict(a=1) == Counter(a=1)`); `|` and `|=` of a `defaultdict` or an
      `OrderedDict` take a dict or one of these classes, not an iterable of pairs. `popitem()` is
      O(1) amortised (`dict.popitem()`, which plain dicts have too).
    - One that holds itself shows itself as CPython's does (`deque([M([...])])`,
      `defaultdict(..., {...})`, `...` in an `OrderedDict`).
    - `OrderedDict` is CPython's Python version: a linked list of the keys beside the dict, so
      `move_to_end()` and `popitem()` are O(1) at both ends; `keys()`, `values()` and `items()`
      give live views (`odict_keys`...: iterated, `len()`, `in` but for items, `reversed()`, repr;
      no set operators). `Counter.most_common(n)` sorts all the counts.
    - An argument for their `Iterable` parameters may be a list, a tuple, a str, a dict (its keys),
      a dict view, an iterator, `range(...)`, an object with an `__iter__`, and for a constructor a
      generator expression, taken whole before the object is made (`d.extend(x for x in xs)` is an
      error, as a set is, whose order is CPython's hash order).
    - Tests: `tests/cases/std_deque.py`, `std_counter.py`, `std_defaultdict.py`,
      `std_ordered_dict.py`, `std_collections.py`, `std_collections_more.py`, `tests/rejects/deque_*.py`.
  - `bisect`: `bisect_left`, `bisect_right`, `bisect`, `insort_left`, `insort_right`,
    `insort` (lists, without `key=`).
  - `itertools`: `count` (ints), `cycle`, `repeat`, `chain`, `islice`, `accumulate`,
    `pairwise`, `batched`, `takewhile`, `dropwhile`, `filterfalse`, `compress`, `tee`,
    `product`, `permutations`, `combinations`, `combinations_with_replacement`, with CPython's
    argument checks when the function is called. The combinatoric ones give `tuple[T, ...]`.
    `groupby` (of `snakehead.types.Ordered` elements, a key giving their type; a group ends when
    groupby advances, CPython's id check), `zip_longest` (two iterables of one type) and
    `starmap` (a function of two arguments, over pairs): narrower than CPython's, which
    [the table](#what-names-and-where-it-stands) lists. A call of one written where all its elements
    are taken at once (`list(itertools.islice(xs, 2))`, `sorted(permutations(xs))`) takes them as
    a call through a variable does: a function giving an iterator is an iterator argument
    (`Check.iterator_arg`; `tests/cases/std_itertools_inline.py`).
    `groupby` compares keys as CPython does, the same object first and then `==`: a key is
    the same object as the group's only while no element was read since the group began, so
    a nan key ends its group as in CPython. Known gap: a list holding one nan object several
    times in a row is one group in CPython (identity) and one group per element compiled; the
    same holds when the key function returns one shared nan object (`key=lambda x: nan`).
  - `functools`: `reduce` (`initial` by position or, as in CPython 3.14, by keyword), `cache`, `lru_cache`, `total_ordering`
    and `@wraps(f)` (the table).
  - `reduce` and `islice` count their optional arguments with `*args` (no value
    of the argument type stands for "not given"). typeshed gives them overloads, so mypy
    rejects a call of the wrong arity; `Check.std_counted_args` rejects it too when the call
    writes every argument out, with CPython's TypeError text. With a `*` argument the count is
    known only when the call runs, and the function raises CPython's TypeError (mypy accepts
    such a call). `tests/cases/std_counted_args.py`, `tests/rejects/reduce_arity*.py`,
    `islice_arity_*.py`.
  - `operator`: `lt`, `le`, `eq`, `ne`, `ge`, `gt`, `add`, `sub`, `mul`, `truediv`, `floordiv`,
    `mod`, `neg`, `pos`, `abs`, `and_`, `or_`, `xor`, `invert`, `lshift`, `rshift`, `index`,
    typed for the values snakehead's operators take; `contains`, `countOf`, `indexOf` (CPython's
    ValueError), and `getitem`, `setitem` and `delitem` of lists. Known gap: `contains`,
    `countOf` and `indexOf` compare
    with `==` alone, where CPython also matches the object itself, which only a nan shows
    (`operator.contains([x], x)` of a nan `x` is True in CPython and False compiled).
    A module of dynamic code has `stdlib/_dyn_operator.py`: the same functions and the rest of
    CPython's operator (`itemgetter`, `attrgetter`, `methodcaller`, `pow`, `concat`, `is_`, `not_`,
    `iadd`, ...), of any values; `length_hint`, `matmul`, `imatmul` and `call` are left out.
  - `abc`: `ABC` and `@abstractmethod` (the compiler knows the decorator). Instantiating a
    class that leaves an abstract method unimplemented is CPython's TypeError at compile time,
    with its message (the names sorted); as mypy, whether or not the class derives from ABC.
    An abstract method's body may only say that it is abstract (`...`, `pass`, a docstring,
    `raise NotImplementedError`); compiled, it is a NotImplementedError fault.
  - `string`: the constants, `capwords` and `Template` (the default pattern; Standard modules).
  - `statistics` (a `stdlib/` module; Standard modules): the averages (`mean`, `fmean`,
    `geometric_mean`, `harmonic_mean`, `median`, `median_low`, `median_high`, `median_grouped`, `mode`,
    `multimode`), the spread (`quantiles`, `variance`, `pvariance`, `stdev`, `pstdev`) and
    `covariance`, `correlation`, `linear_regression`, of floats, and `NormalDist`; `tests/modules/std_statistics_spread/`, `std_statistics_normal/`.
  - `textwrap`: CPython 3.14's `wrap`, `fill`, `shorten`, `TextWrapper`, `dedent` and `indent`, the
    words split by hand as its regular expressions split them.
  - `re` ([design/re.md](design/re.md)): CPython 3.14's module. The parser and the compiler of patterns
    are ported (`re/_parser.py`, `re/_compiler.py`), their code CPython's word for word
    (`tests/re_test.py`), and so is the matching engine (`re/_engine.py`, from `sre_lib.h`).
    `Pattern` and `Match` are generic over str and bytes, with typeshed's types: what a group
    holds is a `str | Any` (types.md, "T | Any"), `group()` and `m[0]` a str. `findall()` gives
    `list[Any]`, as typeshed says, but for a pattern written in the call, or bound once to a name
    (`re.compile()` of one too), the compiler counts the groups (`Re_groups`) and it gives a
    `list[str]`, or a `list[tuple[str, ...]]` with two groups or more; `split()` of one without
    groups gives a `list[str]`. A variable or a result annotated with another type mypy accepts
    (`list[tuple[str, str]]`) takes it, each item tested. Dynamic code has functions, a `Pattern` and a
    `Match` of its own (`stdlib/_dyn_re.py`), which are of str or of bytes as it runs. `tests/cases/std_re.py`,
    `std_re_types.py`.
  - `concurrent.futures`: `ThreadPoolExecutor`, `Future`, `wait` and `as_completed` over `threading`
    ([concurrency.md](concurrency.md), "Thread pools"), or `InterpreterPoolExecutor` (Jobs, there): one of the two in a program.
  - `threading`: `Thread` (`target=`, `args=` a tuple written at the call, of up to six, `name=`;
    `start`, `join`, `is_alive`, `run` overridden in a subclass), `Lock`, `RLock`, `Condition`,
    `Event`, `Barrier` (with `BrokenBarrierError`), `get_ident`, `TIMEOUT_MAX`, on real threads (SPEC.md 5.3). The program ends when its
    last thread does, or at Ctrl+C while it waits for them, as in CPython. A thread's default name has
    the target's name as it is written at the call (`Thread-1 (work)`; CPython reads `__name__`,
    which differs for a function held in a variable). `args=` follows `target=` at once when it
    evaluates more than names and constants. A `Thread` made through another name of the class takes
    a `target=` alone. What `collections` has here is Python code over lists and dicts: one operation
    of a `deque`, a `Counter` or an `OrderedDict` is several atomic ones, so a deque that several
    threads use needs a `Lock`, which CPython's does not. Not `daemon=`, `kwargs=`, `current_thread()`, `local`, `Semaphore`,
    `Timer` or `excepthook`; not on WebAssembly, with `--gc mini` or in the VM.
  - `io`: `open()`, `FileIO`, `BufferedReader`, `BufferedWriter`, `BufferedRandom`, `BytesIO`,
    `TextIOWrapper`, `StringIO`, their base classes and `UnsupportedOperation`. The mode is a literal,
    which chooses the class, as typeshed's overloads do (a computed one is an error). A path is a
    str, and a binary file's `write()` takes a bytes.
    - The encodings are utf-8 (the default on every system), utf-8-sig, latin-1 and ascii, with the
      error handlers of the codecs ([builtins.md](builtins.md), "bytes and bytearray").
    - `input()`, `sys.stdin`, `sys.stdout` and `sys.stderr` are io's too (`Syntax.Implicit_import`):
      the last two write through the output `print()` writes to, so their order is kept and a host's
      line sink sees them. They are read, not assigned.
    - `print(..., file=f)` calls `f.write()` once, with the whole text; `flush=` in a statement of
      its own.
    - `typing.TextIO` and `IO[str]` are `io.TextIOBase`, `BinaryIO` and `IO[bytes]` the class above
      the files of bytes.
    - Narrower: `newlines` raises TypeError for a text with line ends of several kinds (CPython gives
      a tuple); `reconfigure()` changes the buffering alone; no `detach()`, `opener=` or memoryview.
    - Tests: `tests/cases/io_*.py`, `tests/io_test.py`; `bench/files/`.
  - `os`: `environ`, `getenv`, `putenv`, `unsetenv`; `getcwd`, `chdir`, `listdir`, `scandir`, `walk`,
    `mkdir`, `makedirs`, `rmdir`, `removedirs`, `remove`, `unlink`, `rename`, `renames`, `replace`,
    `link`, `symlink`, `readlink`, `stat`, `lstat`, `fstat`, `chmod`, `access`, `utime`; the
    descriptors' `close`, `read`, `write`, `pread`, `pwrite`, `lseek`, `fsync`, `ftruncate`, `isatty`, `dup`, `pipe`;
    `getpid`, `getppid`, `umask`, `urandom`, `cpu_count`, `strerror`, `get_terminal_size`, `fspath`,
    `fsencode`, `fsdecode`, `_exit` and the constants (`sep`, `linesep`, `name`...).
    - A path is a str or an `os.PathLike[str]`, never bytes. `stat_result` and `terminal_size` are
      classes read by their fields, not tuples. No `dir_fd=`, `follow_symlinks=`, processes or users.
    - `os.path` is `posixpath` or `ntpath` (CPython's code, both of them importable), chosen as the
      program runs, since one compiled module serves both. All of CPython's functions but `isdevdrive`;
      `commonpath()` and `commonprefix()` take strs. `expanduser` knows `~`, not `~user`.
    - `os.pread` and `os.pwrite` are not on Windows, as in CPython: a call there raises the
      `AttributeError` (CPython raises it where the name is read, an ImportError at `from os import pread`).
    - `os.open` takes the `O_*` flags every system has and POSIX's (0 on Windows); `os.fdopen` is
      `open`.
    - `errno` has the common names; `stat` the modes and `filemode`.
    - Tests: `tests/cases/os_*.py`.
  - `fnmatch` and `glob`: CPython's but `dir_fd=` (and `translate()`'s `seps=` is a
    str). `snakehead_glob` matches a pattern itself, in time linear in the name for a `*`.
  - `shutil`: `copyfileobj` (two files of bytes or two of text), `copyfile`, `copymode`, `copystat`
    (the mode and the times), `copy`, `copy2`, `copytree`, `ignore_patterns`, `move`, `rmtree`,
    `disk_usage`, `get_terminal_size`, `which`.
    - A function that gives its destination back gives the str. `copy_function=` takes a function of
      two strs: `lambda a, b: shutil.copy(a, b)`, as `shutil.copy` itself has another parameter.
    - `rmtree()` removes the tree in C, by descriptors as CPython does, and calls `onexc` for each
      failure after it. An `Error` of `copytree()` holds the text of its list of reasons.
  - `tempfile`: `mkstemp`, `mkdtemp`, `mktemp`, `NamedTemporaryFile`, `TemporaryFile`,
    `TemporaryDirectory`, `gettempdir`, `tempdir`. What nothing closes is removed at a collection or
    when the program ends (`tests/io/left_behind.py`).
  - `pathlib`: `PurePath`, `PurePosixPath`, `PureWindowsPath`, `Path`, `PosixPath`, `WindowsPath`.
    - A `Path` is a `Path` on every system, and is shown as the `PosixPath` or `WindowsPath` it is in
      CPython; `isinstance(p, PosixPath)` of one is False. `parents` is a tuple.
    - A path is taken where a `str | os.PathLike[str] | PurePath` is expected. `isinstance()`, `narrow()`
      or a pattern that asks such a union for a `PurePath`, or a class below it, is a compile error: one
      held as the `PathLike` would not be seen. `str | PurePath` has no such limit.
    - `rename()`, `copy()` and the others that give a path back give one of the object's class.
    - `glob()` and `rglob()` yield CPython's paths, without a regular expression (`snakehead_glob`).
    - Not here: `owner()`, `group()`, `from_uri()`, `is_reserved()`, `info`, `bytes(p)`, and `min()`,
      `max()` and `sorted()` of a set of paths. `as_uri()` is `PurePath`'s too.
    - Three hooks of the checker, for `stdlib/` alone, stand for what the language lacks: a module's
      function `_snk_method_NAME` is an overloaded method (`Path.open`), a property `_snk_narrow_NAME`
      the narrower type a subclass gives it (`Path.parents`), and `_snk_sort_key` what `sorted()` and
      `sort()` compare.
    - Tests: `tests/cases/std_pathlib.py`.
  - `subprocess` ([design/subprocess.md](design/subprocess.md)): `run`, `call`, `check_call`, `check_output`, `getoutput`,
    `getstatusoutput`, `list2cmdline`, `Popen`, `CompletedProcess` and the exceptions. On
    Windows and WebAssembly its import raises ImportError when it runs, for now ([differences.md](differences.md), "Not yet").
    - `text=`, `encoding=`, `errors=` and `universal_newlines=` choose `str` or `bytes`, as typeshed's overloads
      do: a `text=` that is computed is a compile error.
    - The command is a str, a path or a `list[str]`, `env` a `dict[str, str]`, `pass_fds` a `list[int]`.
    - Not here: `preexec_fn=` (`start_new_session=`, `process_group=`, `umask=` and `cwd=` are), `user=`, `group=`,
      `extra_groups=`, and a class derived from `Popen`.
    - Two hooks of the checker, for `stdlib/` alone: the overloaded function `_snk_new_Popen` is what a call of the
      generic class means, and `_snk_class_Popen_str` and `_snk_class_Popen_bytes` are the classes that `Popen[str]`
      and `Popen[bytes]` name (`Types.maker`, `given_class`).
    - Tests: `tests/cases/std_subprocess.py`, `std_subprocess_types.py`, `std_subprocess_failed.py`, `threads_children.py`; `tests/io/interrupted_child.py`,
      `reaped_child.py`, `many_children.py`.
  - `mmap` ([design/span.md](design/span.md), section 4): the class with all its methods but `resize()`, `ACCESS_*`, `PROT_*`,
    `MAP_SHARED`, `MAP_PRIVATE`, `MAP_ANONYMOUS`, `MAP_POPULATE`, `MADV_*`, `PAGESIZE` and `ALLOCATIONGRANULARITY`. A constant that a system
    has not is 0 (`MADV_HUGEPAGE`: -1) instead of missing. No slice with a step, no `tagname=` or `trackfd=`.
    - `m[i]`, `m[a:b]` and the methods copy, one locked call of the system layer each. `memoryview(m)` reads and writes the memory itself.
    - `close()` raises `BufferError` while a view is in use, as CPython's. Views that were all released (`release()`, `with`) are counted;
      for others it makes a whole collection, to know whether the program still has them.
    - Written for Windows too, and not tried there yet.
    - Tests: `tests/cases/std_mmap.py`, `mmap_unix.py`, `mmap_two_maps.py`, `mmap_views_dropped.py`, `threads_mmap.py`.
  - `sys`: `platform`, `byteorder`, `maxunicode`, `float_info`, `getdefaultencoding()`,
    `getfilesystemencoding()` and `exit` as a value are `snakehead_sys`'s, imported as `open` is, in
    a build without files too. `sys.version_info` is 3.14: it is compared with a tuple of literal
    ints, or its `major` and `minor` are read; it is no value (`tests/cases/std_sys.py`). `sys.path` is a
    list that starts empty, for `importlib.import_module` ([usage.md](usage.md), "Modules loaded while a program runs").
- **C functions of the system.** `stdlib/` has one cffi build file of its own,
  `snakehead_system_build.py` ([hosts.md](hosts.md), "snakehead.ffi"), which only its modules can
  import: no project names it, and a module of the program with that name is another one. A result
  below zero is an error (`-errno`). The functions of `stdlib/` have no safe point of their own, so one
  that calls the system again after a signal interrupted it takes one first
  (`snakehead::check_signals`). On the register VM the same C is built into a desktop's `shvm`
  (`runtime/vm/system.py`), a native per function.
- **Files** ([design/files.md](design/files.md)): `open()` is `io.open`, which a module that uses the
  name imports by itself (`Syntax.Implicit_import`). A program with a generated main has files;
  one that runs under a host has none unless `snakehead.build` says `build(files=True)`, and
  `build(files=False)` takes them from any program: an error at the import of `io`, `os`, `errno`,
  `ntpath`, `glob`, `shutil`, `tempfile`, `pathlib`, `subprocess` or `mmap`, or at the call of `open()`. `fnmatch` is there without
  files, and so is `posixpath`, with the functions that read the string alone, and `gzip`, `bz2`, `lzma` and
  `compression.zstd`, with what is of bytes alone (`stdlib/nofiles/`).
- **Engines.** The dev profile does not optimise, which a module that is a loop over a program of its own
  pays many times over: those listed in `Stdmods.engines` (today `re._engine`) are built with `-O1`
  there (clang, GCC and Emscripten; not MSVC), without the precompiled header, which clang takes
  only at the optimisation it was made with: `re` is then 2.8 times CPython's time instead of 8, and a
  program's first build takes about 4 seconds more.
- **The dynamic tier.** A module whose speed does not matter is CPython's own `Lib/*.py`, nearly
  unchanged, as dynamic code (`# snakehead: dynamic`, SPEC.md 3.2;
  docs/design/microcontroller.md 9.8, "What library code asked for"). Its public signatures carry
  typeshed's types where Snakehead can write them, so a typed caller stays typed; where typeshed
  has a type parameter the signature says `Any`, which the caller narrows (`snakehead.types.narrow`).
  An `Any` parameter of such a module takes from a typed caller what dynamic code boxes: a tuple,
  a function or a lambda, and a typed list, besides what every `Any` takes.
  A typed list, an argument or one in a field of an object, is held by reference: a change made
  there is one of the list itself, and a value that its hint does not take is a TypeError
  (docs/differences.md). In dynamic code a slice (`x[a:b]`, its assignment, its `del`) of a dict or of an
  object with `__getitem__`, `__setitem__` or `__delitem__` is a TypeError that says so: there are no slice
  objects.
  `tests/mypy_test.py` leaves these modules out, as it does every module of dynamic code.
- **CPython's own tests** of the modules ported run with
  `python tests/cpython_lib_test.py [MODULE...] [--cpp]`. It fetches the test files of the CPython
  running it (or takes them from `--lib DIR`), makes a program of dynamic code of each test
  method, with the assertions of `tests/cpython_lib/unittest.py`, and runs it on the register VM
  and, with `--cpp`, through the C++ path. A test that is not run is named there with its reason.
- **CPython's own tests of the files' modules** (`posixpath`, `ntpath`, `glob`, `pathlib`, `pathlib.posix`,
  `pathlib.windows` and `shutil` of that script) run on the register VM alone, and leave out the checks of
  bytes; the files that `pathlib`'s and `shutil`'s tests write are made of text. Those of `io`, `os`, `stat`
  and `tempfile` are not taken: they are mostly of bytes, mocks and modules as values.
- **Unsupported modules**: importing `socket`,
  `signal`, `asyncio`, `multiprocessing`, `ctypes` or `concurrent`
  but `concurrent.futures` (at the top or inside a function) is an error
  that says what to use instead: what Snakehead offers (`concurrent.futures.InterpreterPoolExecutor`
  (Jobs), `async def` and `await` of a host API's
  awaitables, `snakehead.ffi` for `ctypes`), or a host API, a stub named in snakehead.build, for the
  network. It names no host: Snakehead depends on none. The loader and the checker know nothing of these modules; the driver replaces their
  error at such an import with that one (`Stdmods.explain`). A module of the program named like
  one of them is an error too (CPython imports its own os and io before the program runs).

What the modules needed of the language, generally available now:

- `collections.abc.Iterable[T]`, `Sequence[T]` and `Mapping[K, V]`, the type of a parameter of a module's function or a method, alone or
  with None, or the bound of its type parameter (`def f[S: Sequence[int]](xs: S) -> S`). The function is written once for each type a call
  may give there (`Syntax.Read_params`): a list, a `tuple[T, ...]` and, for an Iterable, an iterator; a dict for a Mapping. So a body that reads
  a list twice does; a str, a dict, a range or a view, given as an iterator, is an error where the body names the parameter
  more than once. The body may only read it. One of the functions whose body does not check for its type is left out, and
  an error at a call that needs it. Not yet: `__init__` with one, a default other than None, a `list[Derived]` for a `Sequence[Base]`, a
  set for an Iterable. Tests: `tests/cases/read_params.py`, `tests/modules/readmain`, `tests/rejects/read_param_*.py`.
- `snakehead.types.Numeric`, the bound of a type parameter of a function, a method or a class (`def poly[T: Numeric](x: T) -> T`,
  `class Vec[T: Numeric]`): int, float and `i8` ... `u64`. The body is checked once for each (`Check.monomorphise`), and the program keeps
  those its calls and its instances of the class ask for (`Numeric_args`); one whose body does not check is an error at the call, or where the
  instance is named. `decimal.Decimal` and `fractions.Fraction` are of them in a program that loads their module, which is then checked before every
  module that names Numeric (`Front.numbers_first`). Not yet: a class with a type parameter that is no list of types beside it. Tests:
  `tests/cases/numeric_bound.py`, `numeric_class.py`, `tests/modules/numdecimal`, `numeric_decimal`, `numeric_fraction`, `tests/rejects/numeric_*.py`.
- `snakehead.types.Closable` (`close()`) and `Seekable` (`seek(pos, whence=0)`, `tell()`), Protocols: bounds, and the types of parameters,
  fields and elements. The compiler reads their import as one of `stdlib/_snakehead_protocols.py`. Files, `StringIO`, `BytesIO` and a
  program's classes meet them. Tests: `tests/cases/types_closable.py`, `types_closable_files.py`.
- `collections.abc.Hashable`, a type parameter bound (`def unique[T: Hashable](xs: list[T]) -> list[T]`): what a call gives must be
  usable as a dict key (`Passes.hashed_type_args`). `hash(x)` of a `T`, bound or not, takes what `hash()` takes; an object needs a
  `__hash__` of its own. `class Key(Ordered, Hashable, Protocol)` is both bounds (`Types.traits_of`); neither is the type of a
  plain parameter. Tests: `tests/cases/hashable_bound.py`.
- `snakehead.types.Ordered`, a type parameter bound (`def smallest[T: Ordered](xs: list[T]) -> T`): the
  types `sorted()` orders (int, float, str, bool, fixed-width numbers, tuples of int, float,
  str and bool), compared with `< <= > >= == !=` (C++'s operators, which order them as CPython
  does); `sorted()`, `sort()`, `min()`, `max()` and sort keys take such a parameter. Under
  CPython and mypy it is a Protocol with `__lt__`, `__le__`, `__gt__`, `__ge__`. It admits classes of the
  program too: with those four methods, `@dataclass(order=True)`, a NamedTuple (`Types.ordered_class`).
  Two values are then compared by the class's method, the right one's first where its class derives from
  the left's (`snakehead::param_lt`, core.hpp); `sorted()`, `sort()`, `min()` and `max()` of a `T` call it too, and
  stay the built-in types' own in a function no class is given to (`Ordered_args`). Not for a class yet, each with an error that says
  what to write instead: the text of a `T` (take a `text: Callable[[T], str]`), `sorted()` of a `set[T]`, an order of lists of `T`, and the
  standard modules' functions but bisect's and operator's; heapq has functions of its own for
  objects. `f(1, "a")` is an error, which mypy accepts and CPython answers with TypeError. Tests:
  `tests/cases/ordered_objects.py`, `ordered_sorting.py`, `tests/rejects/ordered_*.py`.
- A generic call reads its type parameters' bounds in the callee's module (a bound the caller
  does not import was an unknown type).
- `X | None` parameters of generic functions may default to None (typed at each call); `T |
  None` of a type parameter is a union; `Callable[...] | None` is a null `snakehead::fn`, and a
  lambda or a generic function may go where one is expected.
- A generic parameter that is a union with None (`T | None`, `list[T] | None`, `C[T] | None`)
  binds its type parameter from the argument's member that is not None; a None argument binds
  nothing, and an argument that is itself a union with None binds its other members (`int |
  str | None` gives T = `int | str`). A type parameter bound to a union, an optional or
  an object makes `T | None` one flat union, as Python's is (`int | str | None`, `Node | None`);
  the C++ template's parameter is `std::variant<T, std::monostate>`, so the call passes the
  argument nested (`snakehead::nest_union`) and takes a `T | None` result back flat
  (`snakehead::flat_union`). This is done for a parameter or result that is `T | None` itself,
  of a generic function (not a method). Elsewhere, with T bound to a union, an optional or an
  object, `T | None` is a compile-time error at the call (`Check.none_of_flat_unions`;
  CPython runs it): nested in another type (`tuple[T | None, int]`, `list[T | None]`,
  `Callable[[T | None], int]`), and anywhere in a generic method's parameters or result
  (`tests/rejects/generic_none_union_nested.py`, `generic_method_none_union.py`,
  `generic_method_none_object.py`).
- A lambda whose parameter types are still open, and a generic function given as a value, are
  checked after a generic call's other arguments, which may fix them
  (`takewhile(lambda x: x < 5, xs)`, `reduce(operator.add, xs)`); evaluation order is
  unchanged.
- str module constants (`NAME: Final = "..."`, literals and str constants joined by `+`): read
  as the literal where they are used, so they need no C++ object.

## What names, and where it stands

Each function names under "Already partly supported", Tier 1 and Tier 2 was compiled as a
small program of its own (`snakehead run`, clang, dev profile) and its output compared with CPython
3.14's; every probe program passes mypy --strict (with the heapq, itertools,
operator, string and textwrap additions above). **works**: the same output as CPython; **narrower**: works
for the types given; **stdlib**: can be written in `stdlib/` as the language is; **compiler**:
waits on the compiler (what for, in brackets). The probes used ordinary values: none gave other
output than CPython's, but that does not make every row exact. The known gaps above give other
output or fault where CPython does not: heapq's `merge` with a nan that is one object in several
inputs, `nsmallest` and `nlargest` with a nan that is one object several times on CPython's heap path, `groupby` of one nan object repeated,
operator's `contains`, `countOf` and `indexOf` with a nan (all from CPython's identity checks,
which compiled floats have no twin of), and `dataclasses.replace()`, `asdict()` and `astuple()`
beyond the supported part ("Not yet" in differences.md), which are rejected at compile time. The reports of exceptions that nothing catches
are compared by `tests/expect/stdlib`.

`sys.maxsize`, `operator.setitem`/`delitem` of lists, traceback's
`format_exception_only`/`format_list`/`print_tb`/`print_list`, `closing` keeping its argument's
type (a type parameter bounded by a Protocol), and a `stdlib/statistics.py` with `median_low`,
`median_high`, `mode`, `multimode`, `fmean` and `StatisticsError` are in (`mean`, `variance`,
`median`, `quantiles` and the others followed, of floats: the table); mode and multimode take the
values a dict keys on, not every hashable value. A type parameter's bound is now walked by
reachability (`W.names_in_stmt`), so a class named only as a bound is declared; before, an
imported module's generic function or class with such a bound was "unknown type" unless its
module was the root.

| Module | Works | Narrower | Missing: compiler (what for) | Missing: stdlib |
|---|---|---|---|---|
| `typing`, `dataclasses`, `enum`, `collections.abc` | the language-support parts (their own sections), `Flag` | `replace`, `asdict`, `astuple` (of a variable, of a class without subclasses; `asdict` of fields of one type, `astuple` of no lists, dicts or other objects: Dataclasses, beyond the supported part) | `types.SimpleNamespace` (no class for it) | |
| `math` | every function and constant but `sumprod` (a `stdlib/` module, libm through `@cpp`) | `dist`, `fsum` (floats); `prod` (ints or floats) | `sumprod` (an int or a float result by the arguments' types: generic overloads); `floor`, `ceil`, `trunc`, `log` as values (an overloaded function as a value) | |
| `random` | the module's functions and `Random`: `seed(int)`, `random`, `getrandbits`, `randbytes`, `randint`, `randrange`, `choice`, `shuffle`, `sample`, `choices` and the distributions (a `stdlib/` module; the same sequences as CPython's for an int seed) | `choice`, `shuffle` and `choices` take a list (`random.choice(list(s))` for a str), `sample` any iterable (a range is made into a list first) | `choice` of a str (generic overloads), `sample`, `choice` from dynamic code (generic methods) | `seed()` of a str or bytes (it needs SHA-512), `getstate`/`setstate`, `SystemRandom`, `counts=` of `sample` |
| `datetime` | `date`, `time`, `datetime`, `timedelta`, `timezone`, `tzinfo`, `UTC` (a `stdlib/` module; 227 of the 507 tests that run) | `datetime` is no subclass of `date`; `d - delta` is `d + -delta`, `delta + d` is `d + delta`; no `sorted()` of tuples with one of them | overrides with another signature | overloaded and reflected operators, `strptime`, `timetuple`, pickling |
| `decimal` | `Decimal` (from an int, a str, a float, a Decimal or `as_tuple()`'s form, `from_float`, `from_number`), `+ - * / // %` and `divmod`, comparisons, `hash`, `round`, `str`, `repr`, `quantize`, `normalize`, `to_integral_value`, `to_integral_exact`, `compare`, `compare_total`, `max`, `min`, `**`, `sqrt`, `exp`, `ln`, `log10`, format specifications (`f"{d:,.2f}"`), `as_tuple`, `fma`, `scaleb`, `shift`, `rotate`, the logical and `next_*` operations and the rest of its methods; `Context` (`prec`, `rounding`, `Emin`, `Emax`, `capitals`, `clamp`, `flags`, `traps`, its operation methods), the signals, `getcontext`, `setcontext`, `localcontext`, one context a thread (a typed `stdlib/` module with `_pydecimal`'s arithmetic, the results, flags and exceptions CPython's C `decimal` gives: 34,179 cases of CPython's `decimaltestdata` and random operations agree; 30 of the 99 tests of `test_decimal`'s classes that are tried; 1000 additions, multiplications and divisions of 28 digits take 0.28, 0.35 and 0.54 ms in a release build, CPython 3.14's C module 0.07, 0.08 and 0.12 on the same machine) | in dynamic code `ctx.prec = 5` and `ctx.traps[Inexact] = True` are errors; an exception has one base (`DivisionByZero` is no `DecimalException`, `Overflow` no `Rounded`, `FloatOperation` no `TypeError`); `flags` and `traps` are no dicts; `localcontext(prec=...)` takes no `flags` or `traps`; needs ints of any size (not `--no-bigint`) |  | `pow()` of three arguments (`Context.power` has it), `Decimal()` of a list, `from_float` of a subclass (it gives a `Decimal`) |
| `array` | `array` of the typecodes b B h H i I l L q Q (`array[int]`) and f d (`array[float]`): the constructor from an iterable, bytes or another array, items, slices, `+`, `*`, comparisons, `in`, `append`, `extend`, `insert`, `pop`, `remove`, `index`, `count`, `reverse`, `byteswap`, `clear`, `tolist`, `fromlist`, `tobytes`, `frombytes`, `typecode`, `itemsize`; `typecodes` (built in: `Array_check`, `snakehead::array`; design/array.md) | the typecode is a constant, since the type of the items is told by it when compiling | `fromfile`, `tofile`, `buffer_info`; an array as `Any`, or given to a job | `u` and `w` (text: keep a str) |
| `struct` | `pack`, `unpack`, `unpack_from`, `pack_into`, `iter_unpack`, `calcsize`, `error` and `Struct` (a `stdlib/` module). In typed code a format is a constant, which the compiler reads (`struct_expand.ml`): `unpack("<4sI", b)` is a `tuple[bytes, int]`, its bounds tested once and its items read where they lie, and a wrong count or type of `pack`'s values is a compile-time error. `unpack_from("<I", b, i)[0]` makes no tuple: one test and one load, and the load alone where the place is proven. The buffer of `unpack`, `unpack_from` and `pack_into` may be an `array`, whose bytes they are, in typed code. Dynamic code takes any format, when it runs | the format is written in the call or is a module variable assigned once (`HEADER = struct.Struct("<4sI")`); `iter_unpack` reads its records at once | `Struct` in a local or a field, `*values`, `l`, `L`, `n`, `N` and `P` in native mode (the target's sizes; `=l` works), a format without items unpacked, more than 255 items of one code, `iter_unpack` of a bytearray or an array, an array in dynamic code (no `Any` holds one) | |
| `colorsys` | the six conversions | floats | | |
| `configparser` | `ConfigParser`, `RawConfigParser`, `SectionProxy`, basic and extended interpolation, `read`, `read_string`, `read_file`, `read_dict`, `write`, the getters with `fallback=`, `defaults=`, `optionxform()` overridden in a subclass, the errors (a typed `stdlib/` module; CPython's parser) | a value is a str: `get()` of an option without one (`allow_no_value`) is a TypeError; `defaults=`, `read_dict()` and `config[s] = {...}` take strs only; `keys()`, `values()`, `items()` without a section are iterators; an exception's `args` are its message; needs files | | `converters=`, `dict_type=`, `UNNAMED_SECTION`, `clear()`, `update()`, `setdefault()`, `pop()` |
| `keyword` | `kwlist`, `softkwlist`, `iskeyword`, `issoftkeyword` | of a str | | |
| `binascii` | `hexlify`, `b2a_hex`, `unhexlify`, `a2b_hex`, `b2a_base64`, `a2b_base64`, `crc32`, `a2b_qp`, `b2a_qp`, `Error`, `Incomplete` | of bytes only | str and bytearray arguments | uu, `crc_hqx` |
| `bz2` | `compress`, `decompress`, `BZ2Compressor`, `BZ2Decompressor`, `BZ2File`, `open` (the C library itself: [design/native-libs.md](design/native-libs.md); 83 of the 102 tests of `test_bz2.py`, the others named with their reasons in `tests/cpython_lib_test.py`) | of bytes only (`bytes(b)` of a bytearray); the files as `gzip`'s | the command line | |
| `compression.zstd` | `compress`, `decompress`, `ZstdCompressor`, `ZstdDecompressor`, `ZstdDict`, `train_dict`, `finalize_dict`, `get_frame_info`, `get_frame_size`, `CompressionParameter`, `DecompressionParameter`, `Strategy`, `ZstdError`, `ZstdFile`, `open`, the versions (the C library itself: [design/native-libs.md](design/native-libs.md); 75 of the 119 tests of `test_zstd.py`, the others named with their reasons in `tests/cpython_lib_test.py`) | of bytes only (`bytes(b)` of a bytearray); `options` is a `dict[int, int]`, so that a key of the wrong Enum is not refused; the files as `gzip`'s | the other modules of `compression` | |
| `gzip` | `compress`, `decompress`, `BadGzipFile`, `GzipFile`, `open` (over `zlib`, whose C library the program then needs; 40 of the 75 tests of `test_gzip.py`, the others named with their reasons in `tests/cpython_lib_test.py`) | of bytes only (`bytes(b)` of a bytearray); `open`'s mode, a literal, chooses the class of the file, as `io.open`'s does; a file is a str, an `os.PathLike[str]` or a file of `io`'s; one that is not closed is not finished ([design/files.md](design/files.md)); in a program without files the module has `compress`, `decompress` and `BadGzipFile`, and the three modules like it no files either | a file's name as bytes or a descriptor; the command line | |
| `hashlib` | `new`, `md5`, `sha1`, `sha224` to `sha512`, `sha3_224` to `sha3_512`, `shake_128`, `shake_256`, `blake2b`, `blake2s` with their parameters, `pbkdf2_hmac`, `file_digest`, `algorithms_guaranteed`, `algorithms_available` (HACL\*, which CPython carries too: [design/native-libs.md](design/native-libs.md)) | of bytes only; each hash is a `_Hash`; `blake2b` and `blake2s` are functions; `algorithms_available` is `algorithms_guaranteed`; without the instructions that OpenSSL uses, SHA-1 and SHA-256 are about three times slower than CPython's | the other hashes of OpenSSL, `scrypt` | |
| `hmac` | `new`, `HMAC`, `digest`, `compare_digest` (over `hashlib`) | keys and messages are bytes; `digestmod` is a name or a function (`hashlib.sha256`; `blake2b` and `blake2s` by name) | a module as `digestmod` | |
| `lzma` | `compress`, `decompress`, `LZMACompressor`, `LZMADecompressor`, `is_check_supported`, `LZMAError`, `LZMAFile`, `open`, the constants (the C library itself: [design/native-libs.md](design/native-libs.md); 87 of the 121 tests of `test_lzma.py`, the others named with their reasons in `tests/cpython_lib_test.py`) | of bytes only (`bytes(b)` of a bytearray); `filters` is a `list[Any]` of dicts; the files as `gzip`'s | | |
| `sqlite3` | `connect`, `Connection` and `Cursor` (`execute`, `executemany`, `executescript`, the fetch methods and iteration, `commit`, `rollback`, `with`, `isolation_level`, `in_transaction`, `row_factory`, `getlimit`, `setlimit`, `interrupt`), `Row`, the exceptions with SQLite's codes, `complete_statement` (the C library itself: [design/native-libs.md](design/native-libs.md); 171 of the 362 tests of five files of `test_sqlite3`, the others named with their reasons in `tests/cpython_lib_test.py`) | a row is an `Any`, as typeshed has it: typed code says what it is, then what each value is (`if isinstance(row, tuple):` or `sqlite3.Row`, `name = row[0]`, `if isinstance(name, str):`; the module's docstring has the example), and `for (a, b) in cur:` is an error that says so; `connect()`'s options are keywords; a cursor dropped in the middle of its rows holds its lock until the collector finds it ([differences.md](differences.md)); `sqlite_errorcode` is 0 in an error that is not SQLite's own; threads that share a connection do not disturb each other's cursors | `text_factory`, `factory=`; a slice of a `Row`; adapters, converters and `detect_types`; what has SQLite call Python (`create_function`, collations, hooks); `autocommit=`; `Blob`, `backup`, `serialize`, `iterdump`; a path that is no str | |
| `zlib` | `compress`, `decompress`, `compressobj`, `decompressobj` and their objects, `crc32`, `adler32`, the constants, `error` (the C library itself: [design/native-libs.md](design/native-libs.md); 60 of the 76 tests of `test_zlib.py`, the others named with their reasons in `tests/cpython_lib_test.py`) | of bytes only (`bytes(b)` of a bytearray); an empty `zdict` is none; the objects' classes are `_Compress` and `_Decompress`, typeshed's names; deflate's bytes are those of the library found, which may be another version than CPython's | a bytearray; an object with `__index__` as an int | |
| `base64` | `b64encode`, `b64decode`, the standard, URL-safe, base32, base32hex, base16 and base85 forms, `encodebytes`, `decodebytes` | of bytes only; empty `altchars`/`map01` for None | `bytes \| None`, str or bytearray arguments (not yet written) | `a85encode`, `a85decode`, z85, `encode`/`decode` of files, the command line |
| `posixpath` | all of CPython's functions but `isdevdrive` (as `os.path`, above); in a program without files `join`, `split`, `splitext`, `splitroot`, `splitdrive`, `basename`, `dirname`, `normpath`, `normcase`, `isabs`, `commonpath`, `commonprefix` and the constants | a path is a str or, with files, an `os.PathLike[str]`; `commonpath` and `commonprefix` take strs, without files a list of them | | `bytes` paths |
| `getopt` | `getopt`, `gnu_getopt`, `GetoptError` | `longopts` is a list; `GetoptError` by that name | an alias of a class in `except` (`error`) | return in order (a leading `-`), `POSIXLY_CORRECT`, translated messages |
| `urllib.parse` | `quote`, `unquote` and their forms, `urlencode`, `parse_qs`, `parse_qsl`, `urlsplit`, `urlparse`, `urljoin`, `urldefrag`, `urlunsplit`, `urlunparse` | of str; `urlencode` takes a dict with values of one type among str, int, float, bool; a result is a `NamedTuple`, which does not compare equal to a plain tuple | a dict or a list of pairs in one parameter (a union of containers of a type variable) | `urlencode` of a list of pairs and `quote_via`; bytes URLs; the deprecated `split*` functions; `urllib.request` and the others |
| `csv` | `reader` (with `line_num`, `dialect`), `writer`, `DictReader` (with `fieldnames`, `line_num`), `DictWriter`, `Dialect`, `excel`, `excel_tab`, `unix_dialect`, `Sniffer`, `register_dialect`, `get_dialect`, `list_dialects`, `field_size_limit`, `Error` | some 1 to 3 times CPython's time (reading quoted fields 2.4x, `writerow` of each row 1.5x to 2.8x); a dialect is a name or an instance (`MyDialect()`, not the class); a field is a str (no float or None by the quoting); `writer.writerows` takes lists of strs; a short row without `restval`, a long row (no `restkey`), and reading with `QUOTE_NONNUMERIC`, `QUOTE_STRINGS` or `QUOTE_NOTNULL` are `csv.Error` where CPython gives None, a list or floats; `DictWriter` takes values of one type among str, int, float, bool; `has_header` takes for a number what `float()` takes | a method returning a dict iterator beside dynamic code (C++); a class as a value in a union with its instances | |
| `ipaddress` | `IPv4Address`, `IPv6Address`, `ip_address`, `AddressValueError` | no `int()` of an address and no `__format__`; a result of `ip_address` (a union) is narrowed with `isinstance` before `+` or sorting | operators of a union of classes (below) | `IPv4Network`, `IPv6Network`, the interfaces, `ip_network`, `summarize_address_range`, `collapse_addresses` |
| `http` | `HTTPStatus`, `HTTPMethod`, their members, `phrase`, `description`, `is_success` and the other classes of codes (a `stdlib/` module) | an enum class is not a value (no `in`), but the iterable of a loop or a built-in (`list(HTTPStatus)`) | `http.client`, `http.server`, `http.cookies`, `http.cookiejar` (a program has no network) | |
| `queue` | `Queue`, `LifoQueue`, `SimpleQueue`, `Empty`, `Full`, `ShutDown` (compiled programs; not the VM) | `LifoQueue` is no subclass of `Queue`; no class derives from one | | `PriorityQueue` (use `heapq` under a `Lock`) |
| `quopri` | `encodestring`, `decodestring` | of bytes | | `encode` and `decode` of files |
| `logging` | `getLogger`, the levels, `debug` to `critical`, `exception`, `log`, `basicConfig`, `StreamHandler`, `NullHandler`, `Formatter`, `disable`, `addLevelName`, `getLevelName` | a format with other fields (`%(lineno)d`, `%(funcName)s`) is a ValueError; `extra=`, `stack_info=`, `stacklevel=` and file arguments are NotImplementedError; a logger's attributes are Anys to a typed caller; the "--- Logging error ---" report has no traceback | a typed list or dict of other than Anys as a message argument (`str()` it); the caller's line for a record | `FileHandler` and the other handlers, filters, `LoggerAdapter`, `logging.config`, `logging.handlers` |
| `time` | `perf_counter`, `perf_counter_ns`, `monotonic`, `monotonic_ns`, `time`, `time_ns`, `sleep` | | | |
| `sys` | `argv`, `maxsize`, `stdin`, `stdout`, `stderr`, `exit` (a value too), `platform`, `byteorder`, `maxunicode`, `float_info`, `getdefaultencoding`, `getfilesystemencoding` | `maxsize` is `2**63 - 1`, or the largest int of a fixed size (`--int 32`: `2**31 - 1`); `version_info` compared with a literal tuple, or its `major` and `minor`; `float_info` is no tuple | `modules`, `settrace` and the rest that needs an interpreter | |
| `os`, `os.path`, `errno`, `stat`, `io`, `fnmatch`, `glob`, `shutil`, `tempfile`, `pathlib` | (Standard modules, above) | paths are str or `PathLike[str]` | | processes (`subprocess` has them), `dir_fd=` |
| `collections` | `ChainMap`, `deque` | `deque` without its order; `defaultdict`, `Counter`, `OrderedDict` as classes of their own, not dicts; a `ChainMap` is of dicts, `get(k, d)` is a `V \| None`, `pop()` takes no default, the KeyError of `del` and `pop()` does not name the key | `deque`'s `<` (an order of an unbounded T), the three as dicts (deriving from `dict[K, V]`), `fromkeys` (class methods), a program's class deriving from one (deriving from a generic class), `namedtuple` (fields by value; `typing.NamedTuple` is supported) | `UserDict`, `UserList`, `UserString` |
| `heapq` | `heappush`, `heappop`, `heapify`, `heapreplace`, `heappushpop`, `nsmallest`, `nlargest`, `merge`, the max-heap functions | | `key=` of `nsmallest`, `nlargest`, `merge` (generic overloads) | |
| `bisect` | `bisect_left`, `bisect_right`, `bisect`, `insort_left`, `insort_right`, `insort` | lists of `snakehead.types.Ordered` | `key=` (generic overloads); tuples and other sequences (a `Sequence[T]` parameter) | |
| `itertools` | `count`, `cycle`, `repeat`, `chain`, `islice`, `accumulate`, `pairwise`, `batched`, `takewhile`, `dropwhile`, `filterfalse`, `compress`, `tee` (indexed: unpacking `tuple[Iterator[T], ...]` waits on the compiler), `permutations`, `combinations`, `combinations_with_replacement`, `product` (one element type) | `groupby` (key of the elements' type), `zip_longest` (two iterables of one type), `starmap` (a function of two arguments) | `chain.from_iterable` (an attribute of a function), `starmap` and `zip_longest` of other arities (variadic types), `product` of several element types, `groupby` with a key of another type (generic overloads), `filterfalse(None, ...)` (truth of a type parameter), `count` of floats | |
| `functools` | `reduce`, `cache` and `lru_cache` (types.md, "Decorators"), `total_ordering` on a class of the module's top with an `__eq__` | | `reduce` with an initial value of another type (generic overloads), `partial` (ParamSpec), `wraps` but as `@wraps(f)` on a nested function (types.md, "Decorators"), `cmp_to_key` (a sort key that is an object with `__lt__`) | |
| `abc` | `ABC`, `abstractmethod` (under `@classmethod`, `@staticmethod` and `@property` too) | | a decorator on a property's setter, `ABCMeta`, `register()` | |
| `mimetypes` | `guess_type`, `guess_file_type`, `guess_extension`, `guess_all_extensions`, `add_type`, `init`, `read_mime_types`, `MimeTypes`, the tables (typed; 11 of the 22 tests of `test_mimetypes` that are tried) | str paths alone; `db.types_map` is a list (`[1]` the strict types) | | the Windows registry, the command line |
| `operator` | the operator functions above | `contains`, `countOf`, `indexOf`, `getitem`, `setitem`, `delitem` (lists) | `itemgetter`, `attrgetter`, `methodcaller` (types from argument values), `pow` (an int to a negative int is a float: a result type of its own), `not_`, `truth` (truth of a type parameter), `is_`, `is_not` (identity), `concat` and the functions of other sequences (overloads), the in-place forms | |
| `string` | the constants, `capwords`, `Template` (the default pattern) | `Template`'s pattern is fixed (it is `@final`, so a subclass overriding `delimiter`, `idpattern`, `braceidpattern`, `flags` or `pattern` is a compile-time error) and its mapping a positional `dict[str, str]` (no `**kws`) | | |
| `contextlib` | `contextmanager` (a decorator the compiler knows, below), `suppress`, `nullcontext`, `closing` (C7) | `closing` takes a `_SupportsClose` (a Protocol whose `close()` returns None, where typeshed's returns object) and keeps its argument's type; a list of exception classes (`[KeyError, ValueError]`) has no type (mypy: `list[type[Exception]]`); `with m as x` where `__enter__` gives None (`suppress`, `nullcontext()`, `Iterator[None]`); a @contextmanager function without its result annotated | `nullcontext[None]` as a type (None as a type argument); `AbstractContextManager`, `ContextDecorator` (function decorators); the decorator's ParamSpec | `ExitStack`, the async forms, `redirect_stdout`, `redirect_stderr`, `chdir`; `suppress` of an ExceptionGroup's members |
| `argparse` | all of `ArgumentParser`: the actions, groups, mutually exclusive groups, subcommands, help and error messages (dynamic tier: CPython's own code; 128 of the 255 tests of `test_argparse` that can be taken, its parser and help tests being made by a metaclass) | call it from dynamic code and hand typed code the values: typed code cannot read a `Namespace`'s attributes, and **its `vars()` of one gives nothing** (compiler's gap); no colour; messages in English; the program's name is `sys.argv[0]`'s | typed code's `vars()` and attributes of a dynamic object | `FileType` is not tested |
| `tomllib` | `load`, `loads`, `TOMLDecodeError`, `parse_float=` (dynamic tier: CPython's own parser; the values of the `dict[str, Any]` are narrowed by typed code; 5 of the 16 tests of `test_tomllib`'s `test_misc` and `test_error`) | `TOMLDecodeError` takes `msg`, `doc` and `pos` only (CPython also warns and takes anything); no cache of the time zones | | |
| `traceback` | `format_exception`, `format_exc`, `format_exception_only`, `format_tb`, `format_list`, `print_exception`, `print_exc`, `print_tb`, `print_list`, `extract_tb`, `FrameSummary` (E3) | the forms taking the exception alone; no `file=` (stderr), `chain` of `print_exc` keyword-only; `format_exception_only` takes an exception, not its class; `format_list` and `print_list` take `extract_tb`'s list; `extract_tb` gives a `list[FrameSummary]` | `StackSummary` (a list subclass), unpacking or indexing a `FrameSummary` | `print_last` (it reads `sys.last_exc`), the stack functions, `clear_frames`, `TracebackException` |
| `calendar` | the functions, `Calendar`, `TextCalendar`, `HTMLCalendar` and the names (dynamic tier: CPython's own code; 47 of its 64 tests, those of the command line apart; no `main`) | `itermonthdates`, `monthdatescalendar` and `yeardatescalendar` give Anys (narrow each with `isinstance`); the C locale's names; a weekday is an int, not a `Day` member; `formatyearpage` gives a str; a `Calendar`'s `firstweekday` is a plain attribute (0 to 6) | `IllegalMonthError` as an IndexError too (a class of two bases) | `LocaleTextCalendar`, `LocaleHTMLCalendar`, `different_locale` (`locale`) |
| `copy` | `copy`, `deepcopy`, `replace`, `Error` (dynamic tier; `__copy__`, `__deepcopy__`, `__replace__`, `__reduce_ex__`; 34 of the 81 tests, most others use the pickle protocol, weak references or classes derived from built-in types) | a typed argument's copy is of its type; an object is copied by its fields (`__getstate__`, `__setstate__` and `__getnewargs__` are `copy.Error`), an exception is not copied (TypeError); two fields that hold one typed list share its copy; a dataclass has no `__replace__` (use `dataclasses.replace`) | what no Any holds (`dict[int, int]`: use its `copy()`), and `deepcopy` of an object with a field of such a type (`dict[str, int]`, `list[list[int]]`: an error when compiling, or a TypeError where only the run shows it); no `dispatch_table`; on the C++ path a typed tuple as the argument, and a field of such a type | |
| `importlib` | `import_module` ([usage.md](usage.md), "Modules loaded while a program runs") | the module it gives is an `Any` | `reload`, `util`, `resources`, `metadata` and the rest | |
| `graphlib` | `TopologicalSorter`, `CycleError` (dynamic tier: CPython's own code; 16 of its 17 tests, the last one starts CPython) | `TopologicalSorter` is not generic: nodes are Anys to a typed caller | | |
| `fnmatch` | `fnmatch`, `fnmatchcase`, `filter`, `filterfalse`, `translate` (typed; a pattern is matched without `re`; 15 of its 24 tests, the others named with their reasons in `tests/cpython_lib_test.py`) | strs, not bytes | | |
| `difflib` | `SequenceMatcher`, `Match`, `Differ`, `ndiff`, `unified_diff`, `context_diff`, `restore`, `get_close_matches`, `diff_bytes`, `HtmlDiff` and the junk tests (dynamic tier: CPython's own code; 31 of its 38 tests, the others named with their reasons in `tests/cpython_lib_test.py`) | `diff_bytes` reads bytes as latin-1 (the same result for the two diffs), and typed code cannot hand it `difflib.unified_diff` (a module's function as a value): call it from dynamic code; `get_opcodes` and `get_matching_blocks` give typed code a copy each time; a `Match` is an object of its own, not a tuple; `get_close_matches` takes strs; the charsets of `make_file` are utf-8, us-ascii and iso-8859-1 | indexing or unpacking a `Match` in typed code (read `a`, `b` and `size`) | |
| `fractions` | `Fraction` of ints, floats, strs, Fractions and what has `as_integer_ratio()` (a Decimal): its operators, comparisons, hash, formats, `limit_denominator`, `from_float`, `from_number` (typed, CPython's arithmetic written with types; 25 of its 50 tests, most others need `decimal`, `complex`, the `numbers` module's classes or classes derived from `int`) | a `**` of a Fraction by a Fraction, and an int to the power of one, are unions to narrow; a negative number to a fractional power is a ValueError (CPython: a complex); no `divmod()` with a float or an int left of one; no `math.floor`, `ceil`, `trunc` of one; no `__slots__`; in dynamic code `from_float` and `from_number` are not reached | two tuple types in a union; `divmod` where both classes have a method; class methods of a typed class in dynamic code | `numbers` |
| `html` | `escape`, `unescape`, `html.entities` (typed; `unescape` without `re`; all of `test_html`), `html.parser.HTMLParser` (typed, over `re`; 53 of the 67 tests of `test_htmlparser`, the others use a test decorator or `unittest.mock`) | in dynamic code, a subclass's `handle_*` takes the method's signature with its annotations, and `HTMLParser.__init__(self)` is written `super().__init__()` | a dynamic class cannot override a typed class's method without the annotations (compiler's gap) | |
| `pprint` | `pprint`, `pp`, `pformat`, `saferepr`, `isreadable`, `isrecursive`, `PrettyPrinter` (dynamic tier: CPython's own code; 13 of its 45 tests, most others print `collections`, dataclasses or classes derived from built-in types) | dicts, lists, tuples, sets and strs are laid out; a dataclass is its `repr()` on one line; no stream is `print()` | what no Any holds (a `dict[str, int]`: build it as a `dict[str, Any]`) | the types of `collections` |
| `re` | all of it but the last columns: the functions, `Pattern`, `Match`, the flags, `PatternError` | `group()` of several and `group(0)`, `findall()` and `split()` are typed by what the call says (above) | `\N{NAME}` (it needs `unicodedata`); in a job (the cache is a module variable); a `Pattern` kept in a module variable is out of a job's reach too | `Scanner`, `template()`; pickling and copying a `Pattern`; the FutureWarning of a possible nested set and the DeprecationWarning of `count` and `maxsplit` by position |
| `shlex` | `split`, `join`, `quote`, `shlex` (dynamic tier: CPython's own code; 16 of its 19 tests) | `split` and `quote` take a str; no standard input to read by default; `sourcehook` opens no file (override it) | a loop over a `shlex` in typed code (its `__iter__` gives an object with `__next__`: call `get_token()`) | |
| `textwrap` | `wrap`, `fill`, `shorten`, `TextWrapper`, `dedent`, `indent` (a `stdlib/` module; 62 of the 68 tests of `test_textwrap.py`) | `wrap`, `fill` and `shorten` take `TextWrapper`'s settings by name (no `**kwargs`); no `wordsep_re` and the other patterns to replace | | |
| `statistics` | `mean`, `fmean`, `geometric_mean`, `harmonic_mean`, `median`, `median_low`, `median_high`, `median_grouped`, `NormalDist`, `mode`, `multimode`, `quantiles`, `variance`, `pvariance`, `stdev`, `pstdev`, `covariance`, `correlation`, `linear_regression`, `StatisticsError` (a `stdlib/` module; computed exactly where CPython is; 17 of the 43 tests of `test_statistics.py`'s classes of these) | the data are floats: of ints a result is a float where CPython may give an int (`mean`, `median`, `variance`, `harmonic_mean` of a zero), ints past 2**53 are rounded first; `mode` and `multimode` take the values a dict keys on; `weights` is a list; a `NormalDist`'s seed is an int and it is not pickled or copied; needs ints of any size (a compile-time error with `--int 64` or `32`) | a result type by the arguments' types (overloads); dynamic code cannot pass a list to an `Iterable[float]` parameter | `kde`, `kde_random`; `Fraction` and `Decimal` data |
| `json` | `loads`, `dumps`, `load`, `dump`, `JSONDecoder`, `JSONEncoder`, `JSONDecodeError` and their hooks (a typed scanner and encoder for plain values, CPython's own code as dynamic code for the rest; 64 of the 81 tests of its files, the others named with their reasons in `tests/cpython_lib_test.py`) | `loads` takes a str, not bytes (decode them first); `load` and `dump` take any object with `read()` or `write()`; `iterencode` encodes the whole object at its first chunk; arrays and objects nest up to 990 deep in `loads`, as in CPython, and up to 490 with a hook and in `dumps` (then RecursionError); no `detect_encoding` | bytes as an Any (`loads` of bytes, bytes keys with `skipkeys`) | |

## Gaps in the compiler met while porting

Programs CPython runs and the compiler refuses, which narrow a module above.

`+` of a union of classes with an `__add__`, as `ip_address()` gives (`isinstance` narrows it; `==`, hashes and dict
keys of such a union work where the classes share a base's `__eq__`):

```python
class Base:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, k: int) -> int:
        return self.n + k


class A(Base):
    pass


class B(Base):
    pass


def make(n: int) -> A | B:
    return A(n) if n else B(n)


print(make(0) + 1)  # error: unsupported operand types A | B and int
```

