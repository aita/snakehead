# Differences from CPython, warnings and what is missing

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## What you will notice

Most programs meet few of the differences below. The ones to know first:

- An `int` where a `float` is expected becomes a float, and prints as `2.0`.
- A file or a generator that is let go of is closed later than in CPython. Use `with`.
- A set is not iterated in its own order: write `sorted(s)`.
- Printing an object needs `__repr__` or `__str__`.
- A traceback has no `^^^^` lines, and leaves out library frames.

Snakehead warns at the place in your code where it can see a difference (`[cpython-diff]`,
`[cpython-may-diff]`): [Warnings](#warnings), and [Options](options.md#warnings) to set or silence them.

## Differences from CPython (documented)

- An int where a float is expected is converted to a float (SPEC.md 8.1 item 14), with a
  `cpython-diff` warning at the site (Warnings): `x: float = 2; print(x)` prints `2.0` where
  CPython prints `2`; an int above 2**53 loses its low digits, which CPython keeps.
  So is one given to a `deque`, `defaultdict`, `Queue` or another object of the library that holds floats
  (`deque([1.0])`, then `append(2)`). In dynamic code such an object keeps the int, unless a hint says that it holds floats.
  Of ints, `mean()`, `median()`, `variance()` and `pvariance()` of `statistics` give a float in typed code (`mean([1, 2, 3])` is
  `2.0`), without a warning; in dynamic code the int that CPython gives.
- A bool read as an int out of an `Any` (`isinstance(x, int)` holds for it) is a `TypeError`: test
  `isinstance(x, bool)` first (SPEC.md 8.1 item 38).
- A bool that dynamic code passes where a type with `int` is expected (`int`, `int | float`,
  `int | None`: a parameter, a field, a result) becomes the int `1` or `0`, and prints as one,
  where CPython keeps `True` or `False`. The VM keeps the bool in a union. An int there
  stays an int if the union has `int`. Where the union has `float` and no `int` (`float | None`, `float | str`),
  an int and a bool are converted to a float, as for `float` alone.

- Tests of a field that leave no other type (`if isinstance(self.v, int): return ...`, then `if isinstance(self.v, str):
  return ...`) and end a function raise `AssertionError` where a call between them changed the field, so that none holds.
  CPython returns None from it (SPEC.md 4.3 row 10a).

- None in a value of type `T | Any` (`Match.group()`) is a TypeError where the value is passed,
  returned or assigned as a `T`, where CPython goes on ([types.md](types.md#t--any)).

- The module `re` gives CPython 3.14's results, but for these: there is no `FutureWarning` ("Possible nested set")
  and no `DeprecationWarning` (`count` and `maxsplit` by position), whatever the filters of `warnings` are; `\N{NAME}`
  in a pattern is a `PatternError`; the text is a `str` or a `bytes`, a `bytearray` is a compile-time error.

- An int past 64 bits where CPython raises `OverflowError` for the C integer it does not fit:
  `datetime.date()` and `date.fromordinal()`, `hashlib.blake2b(digest_size=...)`, `shake_*().digest()`,
  `pbkdf2_hmac()` and `os.urandom()` of a negative one raise the `ValueError` of a number out of range,
  `struct.unpack_from()` its `struct.error`; and the text of the `OverflowError` of `os.close()`, `os.strerror()`,
  `os.urandom()` and `pbkdf2_hmac(dklen=...)` is another.

- A field of a class that only counts, `self.n += 1`, is held in the C++ as a machine integer without a proof that it stays one: every store of the program
  into it is an int within 2**48, or adds or takes away a constant of at most 256. So is a parameter or a result of plain `int` that is given such values alone: `self.f(n - 1)`, where `n` is
  the function's own parameter, or `return 1 + f(x)`. Where one would pass 2**61 - 1 (or -2**61) the program stops with the fatal error
  "C.n only counts, and passed 61 bits" ("C.f(n)" for a parameter, "C.f(return)" for a result), which no `try` catches; CPython counts on. That takes nearly 2**53 steps at least: at one each nanosecond, more
  than three months. The VM has an int of any size there, as CPython (docs/design/program-ranges.md).

- `(x << n) & m` with a constant mask `m` that is not negative gives 0 for a count so large that CPython
  cannot make `x << n`, which raises there (`(5 << 2**62) & 7`: MemoryError): the shift itself is never made
  (docs/design/integers.md section 9).

- `snakehead.log` under CPython is its twin, which writes the same lines but for times, thread numbers and, in an exception's
  `frames`, what SPEC.md 8.1 item 4 allows. Its keys and values are checked when compiling, where the twin raises ValueError or
  TypeError at the call (stdlib.md, "The log library").
- In python mode, a function without hints given as a sink (`log.configure(sink=f)`) is a compile-time error where the module's types are lost (`got Callable[[Any], None]`): write its hint.

- After `gc.disable()`, a program with the mini collector (a board, `gc = "mini"`) is still collected when its memory is all taken, rather than end. CPython goes on
  freeing by its reference counts and makes no such collection.

- A `for` loop that is left early closes the generator it walks, as CPython does, where the program shows that the loop's iterable
  made it (a generator's call, or a function whose every `return` gives one made there). One from an element (`gens[0]`), a call
  through a function value or a protocol, or a function that also keeps it stays open: something may go on with it. If nothing does,
  it is a dropped generator, as below. In dynamic code that is also so of one that a
  function without hints returns, of one made by a class's `__iter__`, by `zip()`, `map()` and the
  like, and by a generator expression.
- In code without hints, where one function returns a generator on one path and an iterator of a dict's keys, values or items on another, that
  iterator is over once a `yield from` over it was closed or thrown into, as a generator is; in CPython `next()` goes on with it.
- A generator suspended inside `try`/`finally` or `with` and then dropped unfinished runs that
  `finally` (or `__exit__`) later than CPython: without reference counting, Snakehead closes it
  when the collector reclaims it (at `gc.collect()`; between the calls of a host) or at a stand-alone program's end, where CPython
  closes it as its last reference goes (SPEC.md 5.2 A8, 8.1 item 1). **A generator a named
  variable still holds when its function returns** (`g = gen()`, then `break` out of `for x in
  g`) is not closed at that return: its `finally` runs after the collection that finds it
  or at the program's end, and CPython's `Exception ignored in: <generator ...>` report for an
  exception it raises appears at that later point. It is never closed only when the program ends
  first and its end closes nothing (under a host that returns before a collection finds it and
  does not call `snakehead::close_suspended_generators()`; a stand-alone program's fatal error or
  its end's close limit: SPEC.md 8.1 item 1). A `for` loop
  whose only iterator is the generated object (`for x in gen()`) still calls `close()` at once,
  as CPython does (5.2 A8; `tests/cases/generator_scope_exit.py` pins both sides).
- The report of an exception ignored while a loop closes a generator (CPython's
  "Exception ignored while closing generator") gives no address, and for a generator that
  ignored GeneratorExit no line (`tests/expect/generators/ignored_generator_exit.py`).
- A yield's value is the send type `S` (as mypy and ty): resumed with
  None where `S` cannot hold it (`next()`, a for loop, `send(None)`), it raises TypeError where
  the generator resumes ("a yield whose value is a int (the generator's send type) was resumed
  with None, ..."), where CPython goes on with the None and fails at the first operation that
  does not support it (SPEC.md 8.1 item 17; `tests/cases/generator_send_type.py`).
- **A file left open** (named, with no `with` and no `close()`; one never named, as in
  `open(p).read()`, is closed at once, but not in dynamic code where its mode is known only as the program runs or a
  function gives it) is written and closed after the collection that finds
  it unreachable, or at the program's end, where CPython closes it as its last reference goes. Until
  then another reader may see it short of its last bytes, and an error of that last write is lost
  (CPython prints it as ignored). Opening many files asks for a collection, so that a loop that
  drops them does not run out of descriptors (`tests/cases/io_unclosed.py`).
  A file of `gzip`, `bz2`, `lzma` or `compression.zstd` open for writing gets the end of its stream then too.
- **An object of C with a destructor** (`ffi.gc`) that the program lets go of is ended after the collection
  that finds it, or at the program's end, the last made first, where CPython's cffi ends it as its last
  reference goes; `with` and `ffi.release()` end it at once on both sides
  ([ffi.md](ffi.md); `tests/ffi/destructors_end.py`).
- **A C library that `ffi.dlopen` opened** and the program lets go of without `ffi.dlclose` stays open until
  the process ends, where cffi closes it as its last reference goes. A function of a closed one, kept in a variable,
  raises `ffi.error` when it is called, where cffi calls into memory that is gone; on Windows a bare name is
  looked for in the safe directories alone, never the current one or `PATH`
  ([ffi.md](ffi.md)).
- **`sys.path` starts empty**, where CPython's holds the program's directory, `PYTHONPATH` and the standard library:
  `importlib.import_module` finds the modules imported already, the program's own that `modules` in `[exports]` names, and
  then, in a directory that the program added, `NAME.shbc`, not `NAME.py` ([usage.md](usage.md), "Modules loaded while a program
  runs"). There is no `sys.modules`, a program's module is not replaced by a file of its name, and a module that was
  loaded stays until the program ends. A loaded module's functions and classes are not replaced from outside
  (`m.f = g` is an `AttributeError`; its variables are), and a few standard modules are its own: `isinstance(x, defaultdict)` is
  False there for one that the program made (`tests/loading`), as is `isinstance` of a class of the library's of which the program does not import the module itself.
  The library is found before `sys.path`: a file there of a standard module's name does not hide it. The `ImportError` of an import that fails has
  no `name` and no `path` (no exception has: `e.name` is an `AttributeError`). **Its hints are not checked**, neither when it is compiled nor
  at a call, as in CPython; the program's own are.
- `open()` and `TextIOWrapper` take utf-8 where no encoding is given, on every system: CPython 3.14
  under `-X utf8`. Without it CPython takes the locale's, the ANSI code page on Windows.
- `os.stat()`'s result, `os.get_terminal_size()`'s and `sys.float_info` are read by their fields; they
  are not tuples (`os.stat(p)[6]` is a compile-time error).
- `sys.version_info` is 3.14's, and `sys.platform` the system the program runs on.
- `sys.stdout.buffer.write()` comes after the text printed before it, as under CPython's `-u`: CPython
  writes the bytes ahead of text that still waits in `sys.stdout`, unless the program flushes it.
- `shutil.rmtree()` of a link says `Cannot call rmtree on a symbolic link` on every system; CPython's
  text of it on POSIX is `[Errno None] None: 'path'`.
- A path with a NUL raises ValueError `embedded null byte` in every function of `os`; CPython's text names
  the function (`stat: embedded null character in path`).
- The report of an error of the last write of a file without a name (`open("/dev/full", "w").write(s)`), ignored as in
  CPython, has no traceback.
- Threads that share a `BytesIO` or a `StringIO` take turns by a `threading.Lock`, as the GIL hides. Those
  that share a file need none: each line goes to one of them, whole. CPython does not promise that, and may cut a line or give it twice.
- `readinto()` of a bytearray that another thread makes shorter meanwhile is a `ValueError` there; in CPython the other
  thread gets a `BufferError`.
- After a large `read(n)` of a text file opened to read and write, or after a `for` loop over one, a `write()` needs a
  `seek()` first, as C's files do: without it CPython and Snakehead may write at another place.
- After a `BufferedReader.read()` of more than its buffer, `read1()` and `peek()` may find another number of bytes.
- `Popen.communicate()` gives an empty str or bytes for an output that is no pipe, where CPython gives None (typeshed's type
  says a str or bytes); `CompletedProcess.stdout` and `.stderr` raise TypeError then.
- After `sys.stdout.close()` `print()` still prints; CPython raises ValueError (an error of the output is raised at a safe point after
  the `print()`, which may be past the `try` around it).
- What is written to `sys.stderr` goes out at once, also `print("...", end="", file=sys.stderr)`, whatever `reconfigure()` says; CPython
  keeps a text without a newline until one comes, a flush or the program's end.
- A Ctrl+C that ends a `print()` which waits for its reader is raised at the next safe point, as an error of the output is; what is
  printed until there, and what waited, is not written.
- An error of the standard output is raised by `print()`'s next safe point (the loop's next turn, the next
  call), not inside `print()`; one that the program's end finds gives CPython's line and status 120.
- Status 120 is also what a program ends with that caught the error of a `sys.stdout.write()` of a text larger than the
  buffer, where CPython, which keeps nothing of such a text, ends with 0.
- `shutil.rmtree(onexc=...)` calls `onexc` after the rest is removed, not as each failure comes.
- `math.factorial(n)` of an n past 64 bits says "should not exceed 9223372036854775807" on Windows too, where CPython's
  words name 2147483647, the largest C long there.
- `open(fd)` of a descriptor that is not open is `[Errno 9] Bad file descriptor` on Windows too; CPython's
  text there is `[WinError 6] The handle is invalid`.
- The text of `OSError(2, "text", "a", None, "b")` begins with `[Errno 2]` on Windows too; CPython's begins there with
  `[WinError None]`.
- On WebAssembly a file's times have node's precision, a millisecond.
- **Floats are the same on every processor.** Snakehead computes `a * b + c` as two operations, each rounded (`-ffp-contract=off`). CPython's builds for arm64 let the C compiler
  make one of them (a fused multiply-add), which rounds once, in its own C code. There the last digits of `math.gamma()`, `math.lgamma()`, `math.log()` of a large int and
  `statistics.NormalDist.inv_cdf()`, and of the functions of `cmath`, may be others than here: `math.log(10 ** 1000)` is 2302.5850929940457 in CPython on arm64, and 2302.585092994045 in CPython on x86-64 and in Snakehead.
- `x ** y`, `math.pow()` and `math.erfc()` of floats are the C library's, as CPython's are: on WebAssembly, whose C library is another, and
  on Windows, where a program has it linked in and CPython asks the system's, the last digit differs at times.
- `f.name` is the path a file was opened by, a str; of a file opened by a descriptor it raises TypeError
  (CPython gives the descriptor: `f.fileno()`).
- `io.UnsupportedOperation` is an OSError and not a ValueError too: a class has one base.
- `OSError.errno` or `strerror` of another type than typeshed's (`OSError("a", "b").errno`) raises
  TypeError when it is read; CPython gives the value.
- `next(... for k in d, default)` where evaluating the default changes the size of `d`: the loop begins
  after the default, so it walks the changed dict, where CPython raises RuntimeError ("dictionary
  changed size during iteration").
- `any()` and `all()` of a generator expression whose element is an `and`, an `or` or a comparison: they call the
  `__bool__` of the element's value outside the generator, and a StopIteration from that call goes on
  as it is in CPython; here it becomes the RuntimeError of one raised inside the generator.
- `print("a", [x])` where the `__repr__` of an item prints or raises: the `"a "` before it is written after what the `__repr__`
  prints, and not at all where it raises; CPython has written it by then. (A value whose class has a `__str__` is as in CPython.)
- **A recursion gets mostly deeper than `sys.getrecursionlimit()`** in compiled code before it raises `RecursionError`: the limit is one of the
  stack, 8 KiB for each, not of the number of calls (SPEC.md 4.3, 8.1 item 3). An endless one always raises. A program that
  asks how deep it is by the error gets another number, and one that lowers the limit to find a deep recursion finds it later.
- **At the very end of it a call of a function that calls nothing, or only such functions, succeeds**, where CPython raises
  `RecursionError`: such a function tests nothing, so the next call that does raises (SPEC.md 4.3, 8.1 item 3).
- The repr of values nested in one another, exceptions in exceptions' args included, raises
  RecursionError where more than 2000 of them are under way (400 on WebAssembly); CPython's ends where
  its stack does, several times deeper (`tests/cases/exception_text_deep.py`).
- A dict whose value's (or key's) `__repr__` adds or removes a key of it while it is printed raises
  RuntimeError ("dictionary changed size during iteration"), as a loop over it does; CPython's
  `dict.__repr__` goes on over the changed table.
- `__file__` of a build to be moved (`--release`, `--vm`, `--pack`) is where the source would be beside
  the files laid with the program, not where it was compiled ([packaging.md](packaging.md#packing-a-program)). Another
  module's (`m.__file__`) is not supported.
- On the register VM (`snakehead run`) a program that ends in `if __name__ == "__main__": main()` starts at
  `main`, so an uncaught exception's report has no line of `<module>` above it (`tests/build_kinds_test.py`).
- `str(e)` and `repr(e)` of an exception show an object in its args by its class's `__str__` or
  `__repr__`, except a generic class's, and a dataclass's generated `__repr__` where a field has no text
  or leads back to the dataclass, or where the object is in a list or a dict: these show the
  object's class and address.
- A `range()` of an int past 64 bits is an OverflowError in dynamic code; CPython takes any int.
- Of the types of `collections.abc` a parameter may have: a set for an `Iterable[T]` is refused, for its order (write `sorted(s)`, or take
  a `set[T]`); a str, a dict, a range or a view for one that the function names more than once (write `list(x)`); a `str`, `bytes` or
  `range` for a `Sequence[T]` (write `list(x)`); an `__init__` with such a parameter (take a `list[T]`, or make the object in a
  function that takes the `Iterable[T]`); a `list[Derived]` for a `Sequence[Base]` (take a `T: Base` and a `Sequence[T]`).
- `sum()` of objects over a generator expression makes the elements first, then adds them: an `__add__` or an element's
  expression that prints does so in another order.
- `case 3:` on a `K | int` that holds an object with an `__eq__` does not call it: the member the union holds
  decides. On the VM `==` of two dicts asks the keys' `__eq__` with its operands the other way round.
- `collections.defaultdict`, `Counter` and `OrderedDict` are classes that hold a dict, not dicts: one
  is a compile-time error where a `dict[K, V]` is expected (`tests/rejects/counter_as_dict.py`;
  `dict(d)` is one), and `isinstance(d, dict)` is not True of it (in dynamic code it is). In typed code a `defaultdict` whose factory is
  a function or a lambda shows it as `<function>` in its repr, where CPython shows its name and
  address. An iterator that raised "deque mutated during iteration" (or OrderedDict's) is over: a
  `next()` after that raises StopIteration, where CPython raises the RuntimeError again (an iterator that
  is no generator makes a `for` over a deque a fifth slower).
- Reflection (section 6; Reflection): where the member table cannot prove CPython's
  answer, a computed name faults (a class that is not closed, a field that may not be set yet, a
  method's bound method, an InitVar's class default, a dunder name, `setattr` of an unknown name
  or of a value of another type); `vars()` of an object below `Fraction` or a class of `pathlib` has their own fields too, which CPython keeps in slots
  (one of `Fraction`'s set to a value of another type is a TypeError there, where CPython stores it); `o.closed = v` of an object below `io.StringIO` is
  CPython's AttributeError with the text of a property; `vars(e)` of an exception has no `__notes__` after `add_note()`;
  `vars()` is a new dict, not the live `__dict__`, iterated at
  once; `Annotated` extras and metadata are constants. Each is a fault or a rejection, in
  `tests/expect/reflect` and `tests/rejects/reflect_*`.
- The attributes that CPython's own exception classes have are set there, as in CPython (`args`, `__cause__`, `__context__`,
  `__suppress_context__`, `__traceback__`, `value`, `code`, `errno`, `strerror`, `filename`, `filename2`): `self.code = n`
  below `SystemExit` makes no field, so `e.code` is an `int | str | None` in typed code, as mypy has it, and a hint of the program's own on it is a
  compile-time error (`tests/rejects/exception_attribute_annotated.py`). Those that `str()` shows and that are not held here (`msg` below `ImportError`;
  `msg`, `filename` and `lineno` below `SyntaxError`; a `UnicodeError`'s) are refused in an `__init__` (`exception_attribute_shown.py`); in dynamic code, setting them, or
  `name` below `ImportError` or `__notes__`, after `__init__` is a TypeError that says so.
- A class derived from `ExceptionGroup` whose `__init__` takes more than a message and exceptions is made with them; CPython raises a TypeError
  unless the class has its own `__new__`, which is not supported here yet.
- In dynamic code a field that `__init__` may leave unset (first set under an `if`, or in another method) comes in `vars(o)`
  after those that `__init__` always sets: with `if f: self.x = 1` before `self.y = 2`, `vars(o)` has `y`, then `x`, where
  CPython's order is that of the assignments. Fields of the first kind keep theirs among themselves.
- In dynamic code an attribute that the module deletes (`del o.x`, `delattr(o, "x")`) comes after the others in `vars(o)` too. One that only
  another module deletes, or whose class gives it a hint, cannot be deleted: a TypeError that says so. So is one that `__init__` sets and that is
  deleted by a computed name alone (`delattr(o, n)`).
- In dynamic code a class is given no other method in the place of one that its body defines (`C.m = f`), and no new attribute by a name that is
  computed (`setattr(C, n, v)`): a TypeError that says so, as is `parse_args(namespace=C)` of the class itself (`namespace=C()` works). An object takes them: `o.m = f`,
  `setattr(o, n, f)` and `vars(o)["m"] = f` hide the method of its class, as in CPython. A property's name stored through `vars(o)` runs its setter,
  or is the AttributeError of one without a setter; CPython puts it into the dict, where the property hides it.
- Dynamic code's classes of `collections.abc` are asked by what an object has: an object of the program's that has every method of `Mapping`
  is one without deriving from it or being registered, where CPython says no. `keys()`, `items()` and `values()` of a class below `Mapping`
  give a dict's views of the keys and values as they are then. An abstract method that a class leaves out is no error when an object is made.
  `Set` has the comparisons and `isdisjoint()`, not `&`, `|`, `-` and `^`: a TypeError. `MutableSet` has neither, nor `|=` and the like.
- A class of dynamic code with a `__new__` has no decorator, no argument in its class statement and no base that is built in; a class below one of another
  module has no `__init__` of its own: compile-time errors. `copy` and `pickle` refuse its objects, on which CPython calls `__new__` again. `K.__new__` and
  `K.__init__` as values, and called so outside the classes, are an AttributeError, and a traceback through them has one more line, of the class statement.
- `g.__doc__` of a function that several modules define by one name, with other docstrings, is a TypeError where `g` is a variable.
- Dynamic code has descriptors (`tests/vm/cases/dynamic_descriptors.py`), known by the class that the class's body calls (`x = Typed(int)`) or that decorates a
  method (`@Lazy`): by its own name or another (`Int = Typed`), or through a function that returns an object of it made in the function. One in a class under a
  decorator, and a name that the body gives another value too, are compile-time errors, and so is one that the body makes in an `if` without an `else` for the
  name, a loop, a `with` or a `try`. One that comes by any other way (`x = table["typed"]`, `C.x = v`, `setattr(C, name, v)`) is a TypeError where the class
  gets it, which says so; but one that a standard module's function gives, or that a module gives a class which neither defines nor imports a descriptor's
  class, is a plain value of the class, with no word said.
- Where a `__str__`, a `__repr__` or a `__format__` of dynamic code gives an object of a class below `str`, `f"{x}"`, `"%s" % x`, `format(x)` and `"{}".format(x)` give that
  object, as in CPython. Formats with a width, a precision or a name (`"%5s" % x`, `"%(k)s" % d`, `"{x}".format(x=x)`) give a `str`, also where CPython gives the object
  because nothing was added to it.
- `__getattr__`, `__getattribute__`, `__setattr__` and `__delattr__` in a class are compile-time
  errors: attributes are read and set directly, so CPython would call them and compiled code would
  not (`tests/rejects/getattr_method.py`, `setattr_method.py`; a host API stub may declare them,
  and they are not called). Dynamic code has all four (`tests/cases/dynamic_getattr_method.py`, `tests/vm/cases/dynamic_setattr_forms.py`,
  `dynamic_getattribute.py`): the statements and reads of the program's dynamic modules ask the object's class, those of typed modules and of the
  standard library do not, and such a method's `__name__` is Snakehead's own. A dataclass with a `__setattr__` is a compile-time error, but a frozen
  one's `object.__setattr__(self, "x", v)` works. It has too `__init_subclass__`, which is called where a class statement writes its base by the name of the base's own class
  statement or of an import of it (another name is an error). In dynamic code errors too are `x.__class__ = C`, `x.__dict__ = d` and a special
  method taken away by `__iadd__ = None` in a class body (`tests/rejects/dynamic_class_assigned.py`,
  `dynamic_dunder_none.py`).
- `cls(...)` and `-> Self` are checked where mypy trusts the program, a TypeError where CPython goes on
  (SPEC.md 8.1 item 31; [classes.md](classes.md), "Static and class methods, properties" and `typing.Self`).
- An assignment does not narrow a variable that functions share (a module variable that one rebinds
  with `global`, a local that one assigns with `nonlocal`): after `cur = Node(1)` of a `cur: Node | None`,
  mypy takes `cur` as a Node and Snakehead still as the optional
  (`tests/rejects/narrowed_by_assignment_shared.py`). Test it (`if cur is not None:`) or use a local.
  A local that no function shares is narrowed as in mypy (SPEC.md 4.3).
- A field of the type `T | None` in a generic class, given a `T` and read back as one (`self.got = v; return self.got`), raises
  `TypeError` where `T` is a class that may be None (`C | None`) and `v` is None: the compiled program cannot tell that None from a
  field emptied meanwhile. CPython returns None. Keep the value in a local, and return that. With `int | None` and the like it is as in CPython.
- A function whose result is a `TypeIs[T]` is not believed alone (SPEC.md 4.3, row 12a). In typed code a call that narrows its argument
  tests the type too, unless the function's body is that test and no more, and where the two differ it raises `TypeError`; mypy trusts the
  function and CPython goes on. So `def is_short(x: object) -> TypeIs[str]: return isinstance(x, str) and len(x) < 4` raises for a
  long str (`tests/expect/raise/type_is_wrong.py`): its result is a `bool`, not a `TypeIs[str]`. In dynamic code nothing is tested.
- The exit of a loop that has a `break` does not narrow: after `while v is None: ...` with a `break` where `v` was just
  assigned, mypy takes `v` as what both ways out leave, and Snakehead as the union. Test it again after the loop.
- Where a built-in calls the program's code (SPEC.md 8.1 item 32): `max()` and `min()` of an iterator
  with `key=` take all its elements before the first call of the key; `set(d)` hashes the keys again. Each saves a step or an iterator that
  nearly no program can tell from CPython's.
- `list.sort()` of dynamic code whose key or `__lt__` changes the list may call the program's `__lt__`
  another number of times than CPython before it raises "list modified during sort".
- `{**d, ...}` in typed code copies `d` before it is merged in: a key's `__eq__` that changes the size of `d`
  during the merge is not the "dict mutated during update" it is in CPython.
- In dynamic code, the TypeError of a static method given too many arguments counts one more than CPython's
  on both sides ("takes 2 positional arguments but 3 were given"), as if it had a `self`.
- On the C++ path, a frozen dataclass or NamedTuple of a typed module whose fields are all values (ints, floats, bools)
  is held by value: each time it goes into an `Any` of dynamic code it is an object of its own, so `is` and `id()`
  tell two readings of one field apart (`d.p is d.p` is False). `==`, `hash()` and `in` are CPython's.
- `vars(x)` in dynamic code lists the attributes in the order they were first set, as CPython does. Where the paths
  of `__init__` set them in different orders (`if k: self.b = 1; self.a = 2`, and the other way round in the `else`),
  or a class below one that gives only some objects an attribute sets its own after it, it is a `TypeError` that says so.
- `s |= t`, `s.update(t)` and `d.update(e)` of a set or a dict of dynamic code that threads share add one element at a time,
  as the elements may be of any type, whose `__eq__` may run: another thread may see a part of them there, where CPython
  adds numbers and strings all at once; and `s ^ t` reads one after the other. (A list's operations are one step for the others.)
- An OrderedDict changed while dynamic code iterates over it raises a dict's `RuntimeError` ("dictionary changed size
  during iteration"), and `move_to_end()` during the iteration raises none.
- A bool that dynamic code gives to typed code as an `int` (an argument, a field, an item of a `list[int]`) arrives
  as the int 1 or 0: read back, it prints so, where CPython keeps the `True`.
- A bytearray is resized while a `memoryview` of it lives: CPython raises `BufferError`; here it is done and the view
  shows the bytearray as it is then. A program that drops its views before it resizes, as CPython asks, gives the same result. A part keeps its place, and an index past the bytearray's new end is an `IndexError`.
- `mmap.close()` of a map that had views waits, in a program with threads, until each other thread was at a safe point (it may be reading a
  released view). In an `interrupt-checks = false` program a loop that neither allocates nor waits has none, so `close()` waits until the loop ends.
- On the register VM, `mmap.close()` may raise `BufferError` for a view that the program is done with and never released: its collector scans
  registers conservatively. After `release()` it does not; a compiled program knows exactly.
- On WebAssembly a map of a file is a copy of its bytes, which goes back to the file at `flush()` and `close()`: two maps of one file, and a
  map and `read()`, do not see each other's writes before that.
- `x in b` of a bytearray `b` that `x.__index__()` resizes: CPython refuses the resize inside the test and then raises
  TypeError; here it is done, and the test goes on with the resized bytearray. (`b.find()`, `b.insert()`, `b[x]` and
  the others are CPython's.)
- The method `triangular()` of a `random.Random` gives a float where `low == high` too; CPython gives `low` itself, an int if it was one. The function `random.triangular()` does so in python mode.
- The random secret of a str's and a bytes' hash is fixed by `SNAKEHEAD_HASH_SEED`, not by CPython's `PYTHONHASHSEED`, whose values it takes and
  gives the same hashes for. It is read at the first hash of a str or a bytes: a bad value does not stop a program that makes none. A build for a microcontroller or
  WebAssembly has the seed 0 and reads no variable ([Options](options.md#the-seed-of-the-hashes)).
- CPython 3.14 keeps a tuple's hash in the tuple. Here it is made at each use: the `__hash__` of an
  object in a tuple runs again when the same tuple is looked up again (`d[k, 1] += 1` calls it twice).
- In typed code the iterators of `itertools` are over after an exception of what they walk; in dynamic code the next `next()`
  goes on, as in CPython (`stdlib/_dyn_itertools.py`).
- `type(iter(xs)).__name__` is `iterator` for a list, a tuple, a str, a dict, a set or bytes, and for `reversed()` of them, where CPython has a type for
  each (`list_iterator`, `dict_keyiterator`); those of `enumerate`, `zip`, `map`, `filter` and a range have CPython's names. The repr of a
  generator has its function's name on the VM, not on the C++ path.
- `generator.close()` gives what the generator returned in dynamic code (Python 3.13), and None in typed code.
- `subprocess.TimeoutExpired.timeout` is a float in snakehead mode; the text, and python mode, have the number as it was given.
- On the VM, an iterator built-in that takes from another (`map(f, map(g, xs))`) is over where the inner one's function
  raised StopIteration; in CPython a later `next()` asks it again. (The inner one itself goes on, as CPython's.)
- A generator expression given to `any()` or `all()` has no `<genexpr>` frame in a traceback, being a
  loop here (item 33), and a `range()` counter past 64 bits raises `OverflowError` where the loop's
  variable is a machine integer (item 34).
- The VM shows `d.keys()`, `d.values()` and `d.items()` of a dict whose keys are neither ints nor strs
  as plain lists.
- A set display of three constants or more in an imported module prints in the order CPython gives
  when it compiles that module. Loaded again from its cached `.pyc`, whose sets are written sorted,
  CPython may print another (`{17, 9, 1}`, then `{1, 9, 17}`); the main file has no cache.
  And two equal ones written in different orders print each in its own order, where CPython shows
  both in the first's, if an element of one is written as `//`, `%`, `/`, `>>`, `&`, `|` or `^` of an
  int past 64 bits, a true division of ints past 2**53, or an operation on complex numbers.
- A set display of three constants or more with a str that CPython holds already as it compiles the display may iterate and print in another order than CPython's, under
  the same seed too. CPython interns the strs of such a constant, and where one is there before, it builds the set anew from the first one's order.
  Which strs those are depends on the interpreter and on what it has imported: `"date"` is one from the start, so `{"apple", "banana", "cherry", "date"}`
  differs, and with `"datum"` it does not. Sets of ints are not concerned.
- In a release build by MSVC the sign of a zero may be lost where a conditional chooses between a float and another or its negative
  (the compiler's own optimisation, seen with cl 19.44; the value is a zero either way, and the dev profile, clang and gcc have CPython's):
  - An `abs()` written by hand: `x if x > 0 else -x` of 0.0 is 0.0, where CPython has -0.0; so are the forms with `<`, `<=` and `>=`, of the zero
    that they hand on with a minus, and the negative one, `-x if x > 0 else x`, has -0.0. `/fp:strict` does not change it. `abs(x)` is right.
  - `x if x > y else y` and `x if x > 0 else 0.0 - x`, where `x` is a -0.0 that the compiler knows as it compiles (`f(-0.0)`), give -0.0 for 0.0. Of a value
    that the program computes as it runs they are right.
- A nan is found by its bits, as in PyPy, where CPython asks for the same float object: as a key of a dict, in a set, and in a list,
  a tuple or a deque (`in`, `index()`, `count()`, `remove()`, `==` and the order of two containers), as a key of `itertools.groupby()`, and `hash()` of one is made of its bits. One nan gives
  CPython's results (`x` in `[x]`, `{x: 1}[x]`). Two nans made apart with the same bits count as one: `float("nan") in [float("nan")]` and
  `(float("nan"), 1) == (float("nan"), 1)` are True, and `len({float("nan"), float("nan")})` is 1, where CPython has False, False and 2. Nans of
  another sign or payload stay apart, and `==` of two floats is never true of a nan. SPEC.md 4.3 rows 7 to 8a.
- A dataclass held by value (a frozen one, and one that `snakehead check --report=values` names) is the same as another whose fields
  have the same bits: of `K(x: float)`, `K(n) == K(n)` is True of a nan `n` in C++, where CPython, and the register VM, have two objects and False.
- `sum()`, `min()`, `max()` and `frozenset()` of a generator expression in dynamic code, and `bytes()` and `bytearray()` of any iterator, take all its
  values before they use the first: where one raises, or runs code of its own, the later values have been made already. A set or a dict takes them one at a time.
- An operator of an `IntEnum`'s member in dynamic code that raises names the member's value, not its class, and the operator without its `=`:
  `E.A &= 1.5` says `unsupported operand type(s) for &: 'int' and 'float'`, where CPython says `for &=: 'E' and 'float'`. `stdlib/_enum.py` computes with the value.
- In the VM an exception's `args` read twice by dynamic code are two equal tuples (`e.args is e.args` is `False`).
- `open(p)` in dynamic code takes a `str` where the type of `p` is not known when compiling: a `Path`, `bytes` or a descriptor there is a `TypeError`
  (`expected str, got Path`), so `open(str(p))`.
- `g.throw(cls)` in dynamic code where `cls` is a variable that holds a class, and `e.__notes__.append(...)` in dynamic code on the register VM, are a
  `TypeError` that says so: write `g.throw(ValueError)` or `g.throw(cls())`, and `e.add_note(...)`.
- A class defined in a function is one class for all the calls of the function, where CPython makes one in each: of `def f(): class C: ...; return C()`,
  `type(f()) is type(f())` is True, and `isinstance()` in one call takes an object made in another ([classes.md](classes.md), "Classes defined inside functions").
  Where the two classes would differ, dynamic code tells their objects apart, or the second run of the class statement is a `TypeError`
  (`the class C, defined in a function, is made a second time, with other values`), and the class is an error at compile time in typed code. A class of the function
  that is read before its statement ran is found where another class's method reads it, not CPython's `NameError`; and such a dataclass's computed default value is no
  attribute of the class.
- In dynamic code a method read from its class (`C.m`) is another object each time: `C.m is C.m` is False (`==` and a dict's
  key are as in CPython). It takes an object of `C` or of a class below; another object, and a static or class method of a
  class that is a value (`c = C; c.make()` where only the run knows `c`), is a `TypeError` that says so.
- In dynamic code the arguments of `x.m(f())` are evaluated before `m` is looked up in `x`. Where `x` has no `m`, `f` has
  run when the `AttributeError` is raised; CPython raises it first.
- In dynamic code `yield from x` in a generator whose hint is `Iterator[...]` or a `Generator` of no `Any` walks `x`: what is
  sent or thrown there does not reach `x`. Without the hint, or with `Generator[Any, Any, Any]`, it does, as in CPython.
- In a program that a host calls, and for the names that typed code needs the hints of, a value that conflicts with a hint is an error in dynamic code too, where
  CPython checks no hint (no other hint is read: [no-hints.md](no-hints.md), "Hints in dynamic code"): a compile error where nothing that the value
  can be fits (`v = "a"`, then `f(v)` of a `def f(n: int)`), also in a `try` with `except TypeError`; else a `TypeError` when it runs. A name
  hinted `Any` is always tested when it runs.
- Where hints of dynamic code bind (in a program with typed code), None passes where such a hint says another type, as in CPython, also one that is written there (`def f(p: P = None)`, `self.p: P = None`, `f(None)`).
  But a field of a class's body (`class A: c: Color = None`) is refused as one of a `Color | None` is, and at the prompt so is a `None` written for a function of an earlier line.
  These are a `TypeError` where the None comes to the hint (`expected int, got NoneType`): one given to typed code or a standard module;
  one that `setattr()` of a name computed as the program runs puts into a field, where nothing else gives the field a None; and any in a program that does
  not compile with the None let through, of which `SNAKEHEAD_DYNAMIC_WHY=1` says "the hints stay as they are written".
- In dynamic code a function given where a hint says `Callable[[T], None]` gives its caller None, whatever it returns; and one held with others
  whose hints name other classes is another object than the function itself.
- There, a hint with no arguments in dynamic code (`def f(xs: list)`) is checked like any other: a tuple given to that
  parameter is an error, where CPython checks no hint. `dict`, `set` and `frozenset` hold an `Any`, so another value
  there is not noticed.
- A list whose hint gives its items' type (`list[int]`) and that dynamic code (`# snakehead: mode=python`)
  holds is the same list there, and takes no value of another type: `xs.append("a")` is a `TypeError`
  that says so, where CPython, which does not check hints, stores it. A bool stored in a `list[int]`
  is the int, and an int in a `list[float]` the float. A tuple stored in a
  `list[tuple[int, str]]` is checked and converted the same way, item by item.
  This holds for a list in a list or in a tuple too, and for one that a typed function, method, property or
  generator gives; one given to a callback refuses the change with a
  `TypeError`.
- A dict or a set whose hint gives its types (`dict[str, int]`, `set[str]`) and that dynamic code holds is the same one there, and takes no key or value of
  another type, a `TypeError` that says so; `None` only where the hint has `| None`. A bool in a `dict[str, int]` is the int, an int in a `dict[str, float]` the float. One made by dynamic code and given where a
  hint says such a type is that one from then on, for dynamic code too; where the hint would make floats of its ints, or other typed code holds it as another type,
  it is a `TypeError`. In the VM a dict whose values are ints, floats, bools or
  tuples (`dict[str, int]`) is no dynamic code's at the prompt and in a program that loads images of modules, a `TypeError` ([design/typed-tables.md](design/typed-tables.md)); one of objects, strs, lists or such dicts takes no value of another type there too,
  but in a `dict[str, int | None]` and the like such a value is the `TypeError` of the typed code that reads it.
  In the VM a list in a tuple that a typed field holds as a union (`self.g: tuple[list[int], int] | int`) refuses it too:
  `b.g[0].append(9)` in dynamic code is a `TypeError` (`'append' of a 'list' is not supported in dynamic code yet`), where
  CPython appends. Reading it shows what the list has now. On the C++ path reading such a field is already the `TypeError`.
- A list made by dynamic code and given where a hint says `list[int]` (an argument, a field, an item of a
  `list[list[int]]`) cannot become a list of ints in place: typed code has a new one. By what typed code does with it:
  - it only reads it: no difference;
  - a function changes it and does not keep it (`sort_it(xs)`): its changes are in the caller's list when the call
    ends, also by an exception;
  - it keeps it (`Stack(xs)`, a generator's argument): a later change of `xs` by dynamic code is a `TypeError`, where
    CPython changes both. Reading `xs` stays allowed;
  - it changes it, and the list could be seen meanwhile or is not what it was: a `TypeError` where it is given. So where
    the function keeps it too or may run dynamic code, where dynamic code calls it by a name of any type, where the same
    list is given twice, where its items are lists, and where an int in it became a float of a `list[float]`.

  Not in the dynamic code of a program that loads modules, where the hint of a list that such a module may have counts as none ([no hints](no-hints.md#hints-in-dynamic-code)): there this is so where typed modules are given such a list.

  Each error says what to do: give the variable the hint (`xs: list[int] = ...`), or give typed code `list(xs)`.
  These refuse programs that no difference would have shown in: the compiler does not know that nobody looks at `xs` again.
  Without an error: a change that typed code makes in a later call to a list it kept (`s = Stack(xs)`, then `s.push(1)`:
  `xs` does not have the 1), and one that it makes to a list a dynamic function returned, if that function's module holds
  the list too.
  A change that dynamic code makes to typed code's new list (`s.items.append(1)`, or the list a typed function gave
  back) is a `TypeError` as one of `xs` is, whatever has the list in it, and so is `xs is s.items`, which CPython
  answers with `True`. The error may come where the loop with the change begins, before its first turn. A list written where typed
  code is given it (`s.items = [1]`, `s.rows.append([2])`, `f([3])`) is nobody else's, and there is no error; one with a
  name first is (`t = [1]`, `s.items = t`), though `t` is not used again.
  `s.items = [0] * x` counts as written there too: where `x` is an object whose own `__rmul__` gives back a list that it
  holds, a later change of `s.items` does not reach that list, without an error.
- **A dict of python mode given to a function of snakehead mode that changes it is a `TypeError` where a list in it would be a copy.** The function's hint gives the
  items' type (`x: dict[str, list[int]]`, or `list[float]`, `list[str]`), and the list is not known as one of that type when the program is built: it comes from `json.loads()`, or has
  ints where the hint says `float` (`{"a": [1]}` for a `dict[str, list[float]]`):

  ```python
  def app(x: dict[str, list[int]]) -> None:   # snakehead mode
      x["a"].append(9)

  d = json.loads('{"a": [1]}')    # python mode
  app(d)    # TypeError: typed code changes this list, which it takes as list[int]: it would change a copy
  ```

  So are a function that only adds a key (`x["b"] = [3]`) and one that puts a changed list back (`x["a"] = xs`); one that only reads the dict is not. What works: the hint
  `dict[str, Any]` in the function, with `xs = x["a"]` and `if isinstance(xs, list): xs.append(9)`.

  Two forms are left in which the change is lost without an error, to be mended in 0.5.1: a dict that an object of typed code keeps and changes in a later call, on the VM
  (`h = Holds(d)`, then a method's `self.d["a"].append(9)`); and a list in a tuple in the dict (`x["a"][0].append(9)` of a `dict[str, tuple[list[int], int]]`), on the VM and compiled.
- **A list of python mode that threads share loses changes, without an error, where one of them gives it to a function of snakehead mode that changes it** (`xs: list[int]`, with
  `xs.append(7)` in it), to be mended in 0.5.1. The function has a copy, which is put back into the list when it returns: an `append()` of another thread's just before the copy is marked
  as lent, or just before it is put back, is gone. One in the middle of the call is a `TypeError` ("typed code changes a copy of this list"), and giving the list may raise an
  `IndexError` ("list index out of range"). CPython loses nothing. Hold one `threading.Lock` for the call and for each change of the list:

  ```python
  with lock:
      add(xs)        # snakehead mode
  ...
  with lock:         # in each other thread
      xs.append(1)
  ```

  or give the function a copy, `add(list(xs))`, where the list need not have what the function changes.
- A method that an object was given itself (`a.get = f`) is called by `a.get(x)` where the class of `a` is not known (an `Any`).
  A call whose object's class is known, `self.get(x)` in a method of the class among them, calls the class's method (a
  subclass's method, but no function that an object or a subclass's `__init__` put there): give the function a name of its own.
- A dict of dynamic code that typed code takes as a `dict[str, Any]` (an argument, a field, `isinstance(x, dict)`) is one
  dict for both, and takes no key but a str from then on: `d[1] = x` in dynamic code is a `TypeError`, at that store,
  that names the hint; give typed code `dict(d)` where the dict has other keys later. Where the typed code only reads its
  argument, the dict stays as it was. One with a key that is no str is a `TypeError` where
  it is given.
- `xs.sort()` whose elements' `__lt__` raises leaves the list as it was; CPython leaves it partly sorted.
- `set(d)` of a dict calls each key's `__hash__` again; CPython takes the hashes that the dict keeps.
- A loop over a dict that the loop's body changes: where CPython rebuilds or sizes the dict's table otherwise, it may
  end or raise `RuntimeError` ("dictionary keys changed during iteration") where Snakehead does the other. A dict of
  str keys that is given a key of another type in the loop is rebuilt in CPython and the loop ends; here it raises. A
  display with many repeated keys has a larger table in CPython than in compiled C++, which ends a loop where CPython
  raises (the register VM raises).
- In dynamic code the `keys()`, `values()` and `items()` of an `OrderedDict` are a dict's views: they print as
  `dict_keys(...)`, where CPython's print as `odict_keys(...)`.
- `a, b, *c = it` of an object whose `__next__` is its own calls its `__iter__` once; CPython calls it again for the rest.
- `__radd__ = __add__` in a class body: a traceback names the method `__radd__` where CPython's says
  `__add__`, the function's own name.
- `a += b` whose class's `__add__` returns NotImplemented (it has no `__iadd__`) raises the TypeError of
  `a + b`, "unsupported operand type(s) for +: ...", where CPython's names `+=`.
- The TypeError of an unhashable object as a dict's key or a set's element says `unhashable type: 'E'`, as PyPy's; CPython 3.14
  puts `cannot use 'E' as a dict key` before it.
- A function under `functools.cache` or `lru_cache`: an argument's own
  `__hash__` may run twice for one call. Its calls are checked against the function's parameters,
  which mypy does not do.

- In dynamic code `print()` takes the text of every argument before it writes any; CPython writes each one before
  it takes the next one's. The output differs only where a `__str__` or `__repr__` itself prints.
- `print(*xs)` of typed code makes the texts of all its values before it writes them, at once: where a later value's `__str__` raises, CPython has
  written the values before it, and a `file=` of the program's gets one `write()`. Dynamic code's `print(*xs)` writes piece by piece, as CPython does.
- In dynamic code the keywords of a class statement, `class A(Plugin, name=f())`, are evaluated after the class's body, where `__init_subclass__` is
  called. A class defined in a function is one class for all calls of the function: the hook gets the same class each time, and one that stores an attribute on
  it is an error where the hook does so itself, but not where a function it calls does.
- In dynamic code a call of an abstract class raises its TypeError without evaluating the call's arguments, and a dataclass's default factories run
  before the TypeError of an argument left out.
- In dynamic code `d[1:2]` of a dict is a TypeError; CPython 3.14, whose slices are hashable, raises a KeyError.
- In dynamic code `f.__wrapped__(x)`, the function under `functools.wraps` called through the attribute, is an AttributeError; in compiled C++
  `functools.update_wrapper(a, b)` as a call leaves `a.__name__` as it was.
- In dynamic code `d == vars(x)` of a dict `d` asks the values' `__eq__` in the order of `x`'s attributes, CPython in `d`'s. Where the order in which `x` got its
  attributes is not known when compiling, `vars(x)` and `x.__dict__` raise a TypeError wherever that order could show, also as the right operand of an `==`
  that another class answers.
- Dynamic code may put a value over a method (`o.run = f`, `setattr(o, name, f)`). Typed code calls that value; where it reads the method
  without calling it, takes the object as a Protocol, or calls it with arguments or for a result that it cannot pass through the look-up,
  a compile-time error says so.
- An object of a dynamic class below a typed exception class, or of a dynamic `@dataclass(slots=True)` below a typed dataclass, takes no attribute
  that its classes do not set: `o.run = f` raises AttributeError.
- `is` of two ints, two floats or two complex numbers of dynamic code compares their values, as PyPy's does: `x + 1 is y + 1` is True
  where the sums are equal, and CPython's answer depends on what it keeps (small ints, a constant used twice).
- **A `sqlite3` cursor dropped in the middle of its rows** (`con.execute("select v from t").fetchone()`) holds its
  lock on the database until a collection finds it, where CPython's count of references ends it at once. A call in this
  program that such a lock stops (`drop table`, `vacuum`, a write or a commit of another connection) makes a collection
  and is tried again, so it goes through; another *process* waits until this one collects or closes the
  connection. `Cursor.close()`, or reading the rows to the end, lets it go at once. On the register VM and in a build with
  `gc = "mini"`, whose collector scans the stack in some collections
  ([design/microcontroller.md](design/microcontroller.md)), a leftover word there may keep one for longer.

- **A function that `sqlite3` calls** (`create_function()`, `create_aggregate()`) may use its connection, but not close it: `close()` in it is a
  `ProgrammingError`, where CPython ends the statement that runs. A cursor used again in a function that its own statement calls is
  CPython's `ProgrammingError`, and the statement goes on; CPython's cursor loses its rows then, and may crash.
- `decimal`'s exceptions have one base each (multiple inheritance is not supported):
  `DivisionByZero` is a `ZeroDivisionError` and no `DecimalException`, `Overflow` an `Inexact` and
  no `Rounded`, `Underflow` an `Inexact` and neither `Rounded` nor `Subnormal`, `FloatOperation`
  no `TypeError`. An `except` of a base left out does not catch them, and the exception goes on.
- `decimal` in dynamic code: a context's `traps` and `flags` cannot be set one by one (`c.traps[Inexact] = True` is an error); its other
  attributes can.
- `pickle.dumps()` writes values nested to any depth, where CPython raises `RecursionError` at some thousands. A stream that uses a tuple nested
  very deep as a key is a `RecursionError` in `loads()`, where CPython 3.14 ends with a segmentation fault.
- `pickle.dumps()` gives CPython's bytes, but where one object is written once and referred to afterwards, and only CPython has it as one object:
  a str or bytes that it computes when compiling (`"ab" + "c"`, `"x" * 9` twice in a program); a tuple and, compiled, a frozenset of typed code, and a frozen dataclass of
  numbers, which are values here (no `is` of a program told two of them apart before either); a word of the program that is an attribute's name too; and a str that the program
  writes in two places, where the C++ compiler or the linker keeps two (in two modules, or MSVC without optimisation). What is read back is equal.
- `pickle.loads()` gives an object all its attributes or raises: one that the stream lacks and that has no default, one that the class has not, and a value that its hint
  does not take are an `UnpicklingError` or a `TypeError` at once, which names the class and the attribute; CPython loads the object, and may fail when it is used. An object used as a key,
  or reached by one, before its attributes have come is an `UnpicklingError` too, and so is a list that the stream has in two places, one of them typed (`list[int]`) and one not
  a field of that type (another list's or a dict's item among them, `list[list[int]]`): CPython has one list in both. Also refused: an object whose own attribute hides a method, a property or a class of its class,
  by `dumps()` too; on the VM, an object with a `dict[str, int]`.
- `xml.etree.ElementTree` scans the document itself, and not with Expat. The trees, the errors, their codes and their places are the same, but in a malformed `<!DOCTYPE ...>`, where the code
  or the place may be another, and a declaration that Expat refuses may pass (a content model, a name that ends in a colon). Names of other characters than ASCII follow the fifth edition of XML 1.0, not the fourth. A
  target of one's own gets the text between two tags in one `data()` call for what was fed, and a tree is written with one `write()`. A path that ends within a `[` is a `SyntaxError`, where CPython raises a `TypeError`.
- `pickle.loads()` imports no module: a stream that names one that the program does not hold is a `ModuleNotFoundError`, and one that names a
  function of `builtins` (`eval`, `getattr`) an `UnpicklingError`. A stream calls the types with what a pickle gives them alone: `bytes` of a number or `list` of a
  `range` is a `TypeError`, as a few bytes could ask for all memory so.

### The REPL

`snakehead repl` compiles each chunk before it runs, so some of what CPython finds when a line runs
is an error when it is typed, and nothing of that chunk runs:

- `class` inside an `if` or another block is not supported.
- An error of the checker (`error: ...`) has no counterpart in CPython: the construct is outside the
  language, or what dynamic code can hold (a typed module's Flag in an untyped name, "Not yet" below).
- `import threading` is refused, and a module that imports it: the prompt has no threads yet.
- With `--mode=snakehead` a function that uses a name not bound yet is refused: define that first.
- A hint that is typed there says nothing, as in CPython; a module in snakehead mode goes by its own (`mod.f("a")` of its `def f(x: int)` is a
  `TypeError`, and an int given for a `float` becomes one). `%mode mod` says which mode a module is in.

`dir()` and `vars()` without an argument give the session's names, without CPython's `__builtins__` and
the like, and `vars()` no modules, which are no values here; `vars(x)` is a copy. `help(x)` shows the
signatures and docstrings of the session's definitions and of modules written in Python; for a
built-in it names CPython's documentation.

`%reload mod` (or `importlib.reload(mod)`) also loads again the program's modules that import `mod`,
and gives the names imported from it their new values, which CPython leaves; a class derived from one
of the module's, or a variable of its type, is not defined any more after it.
After `snakehead repl FILE` of a program with hints, a name bound again at the prompt is not what the
program's own functions see: they are a module of their own.

A name nothing binds raises `NameError` when it is read, as in CPython, so a function may be typed
before the ones it calls. The compiler's warnings are not shown at the prompt.

A name bound again (`def f` typed a second time, `f = 5`, an import) means the new thing in the
functions, methods, lambdas and nested functions typed before, whose code is compiled again. Where
one of them does not fit any more (`f` takes another argument now), calling it raises a `TypeError`
with the compiler's message; CPython would run it up to the call. Two things keep the earlier
definition:

- a generator that has started;
- a class named by an annotation: `def g(p: P)` typed before the second `class P` takes objects of
  the first, where CPython checks no annotation. (A base class stays the earlier one too, as in
  CPython.)

## Warnings

**CPython's SyntaxWarnings are errors** (SPEC.md 7.1), always, with CPython 3.14's message and " (a SyntaxWarning in CPython)" after it. The
lexer (`compiler/ocaml/src/syntax/lexer.ml`) rejects an invalid escape sequence in a str, bytes or f-string
literal (`"\d"`, `b"\u0041"`, `f"\{n}"`; a backslash before a character that is not ASCII is kept, as in CPython, which does not warn), an octal escape above `\377`, and a number followed
at once by a letter, a digit or `_` (`1if x else 2`, `0x1for x in xs`: "invalid decimal
literal", hexadecimal, octal, binary or imaginary; CPython warns before a keyword and rejects
the rest). `compiler/ocaml/src/syntax/cpython_warnings.ml`, run on each module's tree as it is loaded
(`Front`), before the checker, rejects what CPython's code generator warns of: `is` / `is not`
with a constant other than None, True, False and `...`, or a tuple of constants; an assert of a
non-empty tuple; a call of a literal; a literal subscripted that cannot be (None, `...`, a
number, a set, a generator expression, a lambda); a str, bytes, tuple or list literal indexed by
a literal that is not an int or a slice; and `return`, `break` and `continue` leaving a `finally`
(PEP 765). So they are errors in a function that nothing calls too. A `return` in a loop inside a `finally`,
of which CPython does not warn, is the checker's error. `tests/rejects/syntaxwarning_*.py` and the
finally rejects carry a line `# cpython: SyntaxWarning`, and `tests/rejects_test.py` checks, under
CPython 3.14 or later, that CPython warns of each.

Where the compiler compiles code whose behaviour differs from CPython (SPEC.md 8.1), it says so
when the program is checked or built, on stderr (`Syntax.Diag.warn`), after the last run of
the checker (inference runs it several times; each run starts the list again):

```
prog.py:4:16: warning: differs from CPython: an int where a float is expected is converted to a float, which prints as one (2.0 where CPython keeps the int and prints 2) [cpython-diff]
  hint: write 2.0 (a float literal)
```

- The tags (`Diag.kinds`; each prints as `WHERE: warning: HEADING: WHAT [TAG]`):

  | tag | heading | default | with `--pedantic` |
  |---|---|---|---|
  | `cpython-diff` | differs from CPython | warn | warn |
  | `cpython-may-diff` | may differ from CPython | warn | warn |
  | `always-raises` | always raises | warn | error |
  | `unused-ignore` | unused ignore | off | error |
  | `untyped` | no type found | off | error |
  | `unchecked-any` | unchecked Any | off | error |
  | `never-called` | never called | warn | warn |

- `cpython-diff` is where the behaviour certainly differs, and `cpython-may-diff`
  ("may differ from CPython"), where it depends on the run; and `always-raises` ("always
  raises"), for code that raises whenever it runs, as it does in CPython:
  a read the order of initialisation of an import cycle shows always fails (D1,
  modules.md).
- `# snakehead: ignore[cpython-diff]` (or another tag, or several separated by commas) on
  the line silences the warnings of those tags there. A tag that there is not is an error in a module of the
  program's own. The comments are the lexer's (`compiler/ocaml/src/syntax/ignores.ml`), so a str that holds
  such a text is none; nor is a comment that only speaks of one: it counts at the comment's start, or after another tool's
  (`# type: ignore[x]  # snakehead: ignore[TAG]`, `# noqa`). One that names no tag, or is written otherwise
  (`# snakehead:ignore[TAG]`), does nothing, and a plain warning says so.
- `unused-ignore`: a tag of such a comment that silences nothing, at the tag's place (`Diag.unused_ignores`).
  Not judged are an ignore of a tag that is off, one in a function that nothing reaches (its body is not checked:
  `Front.judged_ignores`), and those of `stdlib/` and of installed packages. Where a warning is given for one
  target or one size of `int` alone, `ignore[cpython-diff, unused-ignore]` says so.
- `untyped` (`compiler/ocaml/src/semantic/untyped.ml`): in dynamic code, a parameter, result, local, field or module
  variable without a hint that is an `Any`, or holds items that are. One warning for a cause, at the first of its names,
  with the number of the others. A cause is the error that the checker had for the names' types; what an
  operation gives (`json.loads(s)`), or the items of a display; a call that the compiler does not see; a name that may be
  unbound; an attribute whose name is computed. A name whose value is another's has that one's cause. Not reported: what
  follows from an `Any` that the program wrote, so that `x: Any` settles `x` and all that comes of it; the result of a
  lambda, which has no name; `stdlib/` and installed packages. A function without hints that nothing calls has one report,
  at its `def`, as its types would be anyone's guess.
- `unchecked-any` (`compiler/ocaml/src/semantic/unchecked.ml`): typed code's rule for an `Any` (types.md, "Any") in dynamic code. An
  attribute, a call, an index, an operator, a comparison, a loop, a condition, printing, and a place where another type is
  expected are reported where the value is an `Any`; so is what looks at the items of a container of them (`sorted(xs)`,
  `print(xs)`). Binding it, passing it on as an `Any`, putting it in a list or a dict, `is None`, `isinstance()`, a class pattern
  and `snakehead.types.narrow(T, x)` are not. The checker makes each operation on an `Any` a node of its own, so the
  program that was checked says where they are, and nothing is checked twice. A name that `isinstance()`, a function of a `TypeIs[T]` or a pattern tested on
  every way to a place counts as tested there (`tested.ml`); the items of a tested dict or list are `Any`s again. Of `x.a.b` the first
  operation is reported. One on a name that `untyped` reports is not, unless that tag is off. Limits: `narrow()` takes a class
  by its name (`narrow(list, x)`, not `narrow(list[int], x)`); what a `defaultdict` or a `Counter` gives is an `Any`
  whatever hint it has.
- `never-called`: a function or method without hints that nothing in the program calls, so that it is not compiled (types.md,
  "Inference"), at the `def` of each. Where the program has an error, it is given
  before that, as it may explain it. Dynamic code gives none.
- `--no-TAG-warnings` / `--TAG-warnings=off|warn|error` for `check`, `cpp`, `build` and `run`;
  `error` prints them as errors and stops. In `[lints]` of `snakehead.toml`, `cpython-diff = "off"`; for some modules, `lints` in `[[overrides]]`; and for one module in the comment at its top,
  `# snakehead: pedantic, cpython-diff-warnings=off` (usage.md). The option wins over the comment, and that over the project file.
- **`--pedantic`**, or `pedantic = true` in `[lints]` of `snakehead.toml`: code that is likely broken is an error
  ([design/pedantic.md](design/pedantic.md)): the tags with "error" in the table's last column. `--pedantic=off`
  undoes the project file's. A tag's own mode, by its option or in `[lints]`, wins over `--pedantic`
  wherever either is given; an option wins over the project file's word on the same thing. What is said is all
  that these options change: neither the types found nor the generated C++ depends on them. They raise a tag in the
  program's own modules only: in `stdlib/` and in installed packages (`site-packages`, `dist-packages`) a tag keeps its default,
  or is off where an option turns it off.
- A cause that does not depend on the site (`warn ~once`) is printed once per build, at its first
  site, with "(and N more sites)"; the others once per site.
- A probe whose code is not compiled gives none (`Diag.quietly`).
- `cpython-diff` (certain): an int converted where a float is expected (the argument,
  variable, field, return value, element of a list, dict or tuple literal, or a `float | ...`
  union), by the checker (`Types.int_as_float`); a constant int expression whose wrapped value
  is not CPython's, at its outermost operation (`Types.warn_wrapped`, from `Builtins.int_binop`
  and unary minus: SPEC.md 8.1 item 20).
- `cpython-may-diff`, by the checker: an `errors` of a codec given when the program runs
  (`Bytes_check.codec_choice`; the handlers "strict", "ignore", "replace",
  "backslashreplace" and "surrogatepass" are applied); a `while` with `collect_for()` in its condition (False each time
  under a host). By `Passes.cpython_diffs`
  after the analyses: a function or method on a
  cycle of script-to-script calls (`Effects.is_script_recursive_*`: the call graph's cycles
  without those through a host function that re-enters script code, which the depth counting
  of `Effects.is_recursive_*` does count: a cycle through the host is a real cycle left
  unreported, an accepted false negative); a generator that yields inside
  `try`/`finally` or `with`. A method warns once, as `Class.method`: a generator method's
  function (`Class_method`) and an Enum method's take the method's name, and a function at the
  place of one already warned is not warned again. The modules of `stdlib/` are not checked
  (SPEC.md 4.3 lists their differences). Then `hash()` of a str and a set of strs printed (each once per build); `math.sin`/`math.cos` (once
  per module); `float ** float` whose base may be negative and exponent fractional; `hash()` of
  a float that is not a constant; `==`, ordering and `in` on lists and tuples of floats.
  SPEC.md 8.1 says, item by item, what is warned about and what is not visible.
- `tests/warnings_test.py` checks what `tests/warnings/*.py` print (`*.expected`) and the
  options; `tests/pedantic_test.py` what `tests/pedantic/*.py` give without an option, with `--pedantic` and with
  options of single tags, and that the C++ is the same.

## Not yet

- **An object's own field by the name of a method** (`self.run = self.quick` in a class with a `def run`), ordinary in Python, where
  the field hides the method for that object. So are a class's value and a method of one name (CPython keeps the later),
  a method by the name of a base class's field, and in typed code a field by the name of a base class's method. Each is an
  error with both lines; give one of the two another name. That holds of a dataclass's field with a default over a base's
  read-only property too, where CPython has the field. A private member that only Snakehead's own standard library has is no such name ([classes.md](classes.md)).

- An `Enum`, `IntEnum`, `StrEnum`, `Flag` or `IntFlag` of dynamic code is a class of its own there (`stdlib/_enum.py`,
  `stdlib/_flags.py`), whose members are objects: they are held, compared, iterated, looked up (`C["RED"]`, `C(1)`), combined and matched
  as in CPython, and so are those of an Enum of a typed module that dynamic code imports. `__new__`, `__init__`, `_missing_`,
  `_generate_next_value_`, `_ignore_`, `nonmember()`, `boundary=`, `@unique` and `@verify` are CPython's too. Not yet, each a clear error: a member
  called `name` or `value`; a method as a member (`@member`); `_numeric_repr_`; `__init_subclass__`; a member of an `IntEnum` or a `StrEnum` whose
  `__new__` gives it a `_value_` that is not the int or the str it is; another built-in type beside `Enum` (`class F(float, Enum)`) and a dataclass there; a base `Enum`
  of another module; an Enum made by a call but for `E = Enum("E", names)` at a module's top, the names and the values written there
  as literals; `@global_enum`; a typed module's `Flag`, and the Enums of a standard module or of one in an import cycle with the dynamic one, whose
  members dynamic code does not hold in an untyped name. `C.__members__` is a dict, not a read-only view, and typed code
  that imports such an Enum of a dynamic module reads a member's `value` as an `Any`. A `StrEnum`'s member is
  taken where a str is by a str's methods, `ord()`, a str parameter and `%`, not by every built-in
  (`print(sep=)`). An Enum in a function whose body asks nothing of the call is made when the module starts, and so is an error that its members raise.
- What those have not: a `Field` of `fields()` has `name`, `init`, `repr`, `compare` and `kw_only`, not `type`, `default`,
  `default_factory`, `hash` or `metadata`; a `Template` has no `delimiter`, `idpattern` or `braceidpattern`, and no class derives
  from it. A method of a standard class called by its name for an operand it does not take, `d.__sub__(5)`, is a TypeError, where
  CPython's gives NotImplemented (`d - 5` is CPython's TypeError). `"%d" % x` of a Decimal or a Fraction is a TypeError.
- `Fraction(x)` of an `x` whose type is known only as the program runs takes an int, a float, a str or a Fraction; of another
  object with `as_integer_ratio()`, a Decimal, it is a TypeError.
- In dynamic code a class below `dict` or `list` holds one (`stdlib/_dyn_bases.py`): typed code, which takes a `list[int]`, takes
  no object of it (a TypeError; give it `list(x)`), and a slice of one, `copy.copy()` of one and an `__iter__` of its own are errors.
  A mapping pattern asks `k in x` before `x.get(k)`, where CPython asks `get()` alone. In typed code such a class is an error.
- Dynamic code gives a class an attribute as it runs, `C.n = v`, `cls.n = v` and `type(self).n = v`. Of a special name
  (`C.__eq__ = f`), of a name in `__slots__`, the class's or a base's, and over a `cached_property` of a base, it is a TypeError.
- A `Protocol` in dynamic code is an ordinary class, and a hint that names one says nothing, as in CPython
  (`Syntax.Dyn_protocols`). `isinstance(x, P)` of a `@runtime_checkable` one, by its name or as a value (`for p in [P, Q]`), reads the
  members of `x`, a property's getter included, where CPython looks them up without running it. `issubclass(C, P)` is an error, and so is `P()`
  written out, which is CPython's TypeError.
- A coroutine that dynamic code drives with `send()` gives no `RuntimeWarning` where it is never awaited, the `RuntimeError` of a `StopIteration` that
  leaves it, or of a `GeneratorExit` that it ignores, says `generator` where CPython's says `coroutine`, its class is `_dyn_coroutines.coroutine`, not a built-in one, and
  it has no `cr_await`, `cr_code`, `cr_frame` and `cr_running` ([concurrency.md](concurrency.md)).
- `m.f = v` in dynamic code gives a function or a variable of another module of the program another value, for all that read it, and so it does for the functions of `re`
  (`compiler/ocaml/src/syntax/module_stores.ml`), by the module that imports `m` first. The other modules of the standard library that use `re` (`argparse`, `string`) go on
  with its own functions, where CPython's call the new ones. `from m import f` of such a name is an error at compile time.
- `memoryview()` in dynamic code compiles, and is a TypeError where it runs.
- The attributes that dynamic code gives a function (`fn.tag = x`, `w.calls += 1`) are the function's, whatever holds it; `vars(f)` and `f.__dict__` have them.
  An assignment to `__defaults__`, `__code__`, `__kwdefaults__` or `__annotations__` of a function is an error, and so are their reads. A function with attributes is never freed.
- `C.__mro__`, `C.mro()`, `C.__bases__`, `C.__base__`, `C.__subclasses__()`, a class's `__dict__` (`vars(C)`) and `dir(x)` of dynamic code answer from what the class
  statements say (`syntax/class_facts.ml`, `stdlib/_dyn_classes.py`). A base that is no value here (`ABC`, `Generic`, `Protocol`, `NamedTuple`, `IntEnum`), a class of typed code or of the
  standard library is an error that says so, but for exceptions, `Enum` and `Flag`. A class's `__dict__` has a `staticmethod`'s, a `classmethod`'s and a
  `property`'s entry as an object of its own kind, which `isinstance()` does not take for one; a value that dataclass() put there (`__dataclass_fields__`) is an error to read, and a name given
  with `setattr(type(self), ...)` is not in it. `__subclasses__()` of a built-in type is an error. `dir(m)` of a module
  that `importlib` gives has its functions, classes and variables, and of what it imports the names that `m.name` can be read by (`Any` and some standard
  modules are not among them, as `hasattr(m, "math")` says too). `dir()` of a module that the program itself imports is a TypeError, and `dir()` without an
  argument is not supported.
- `globals()` in dynamic code is read by one name at a time (`globals()[n]`, `.get(n)`, `n in globals()`) and set by a name written out (`globals()["x"] = v`): a module, `__name__` and the like are a
- A static or a class method as a value of dynamic code is one of the object or the class it was read from: `P(1).named == P.named` is False,
  `repr(P(1).named)` names the object, and `Q.each == P.each` of a method that `Q` inherits is False, where CPython's are True and name the class.
- `Q._asdict`, `Q._replace` and `Q._make` read off a NamedTuple's class that a name holds (`c = Q; c._asdict(c(3))`) are an AttributeError in dynamic
  code; `Q._make(...)` by the class's own name, and all of them of an object, are not.
  TypeError there.
- Dynamic code has `deque`, `defaultdict`, `Counter`, `OrderedDict`, `ChainMap`, `heapq`, `bisect`, `operator`,
  `cache`, `lru_cache`, `partial`, `reduce`, `cmp_to_key`, `wraps`, `singledispatchmethod`, `partialmethod`, `ExitStack`, `string.Formatter`, `accumulate`, `chain`, `groupby`, `starmap`,
  `zip_longest`, `re`, `math.prod`, `csv.writer`, `csv.DictReader`, `csv.DictWriter`, `contextmanager`, `cached_property`,
  `string.Template`, `asdict`, `astuple`, `fields`, `replace`, `is_dataclass`, `random.choice`, `choices` and `sample`,
  and `statistics`' averages and spread
  for values of any types (`stdlib/_dyn_*.py`); a `NamedTuple`, or what `namedtuple()`
  makes, is an object there that behaves as a tuple (`isinstance(p, tuple)`, unpacking, `==`, slices).
  `x.__dict__` and `vars(x)` are an object there that reads and sets x's attributes (`stdlib/_dyn_vars.py`): those `__init__` sets come
  first in it, whatever their order, and what it gives to iterate over is a copy; it removes none, and has none of a class.
  `__slots__` is obeyed there: another name set is the AttributeError as it runs, or an error at compile time where a method of
  the class sets it on `self`; its names are written out in the class.
  Not yet there: a class derived from `dict`, `list`, `int` or `str`, and `namedtuple()` with names that
  are not written in the call, or assigned to another name than its own.
- `del x` of a function's local unbinds it in dynamic code, as in CPython. Of a module's variable, of a name with a hint, of a
  `nonlocal` one and in other code it is refused.
- In dynamic code a parameter's default is made when the `def` runs, as in CPython (`def f(x=[])`), but
  for a `def` in a loop, a lambda, a parameter with a hint of a `def` within a function, and a default
  that reads a name of the method's own class, other than one of its number, str, bool or None constants: there it must be a constant, or the call that leaves the
  argument out raises a `TypeError`. A method may take other parameters than the one it
  overrides, but not a special method, nor one of another module's class (at the REPL's prompt it may).
- In dynamic code and at the REPL's prompt these are refused as well: `...` as a
  value, a lambda with `*args`, `super().m` of a method without a call of it. A call of a known function
  with an argument missing is an error of the checker, not a `TypeError`.
- In dynamic code (`# snakehead: mode=python`), a `with` on an object of unknown type, or on a class whose
  `__exit__` takes `*args`, gives `__exit__` None for the traceback. There the VM raises
  TypeError where the `__exit__` hints its first parameter as a class (`type[BaseException] | None`).
- In dynamic code, `iter(f)` of an open file is an iterator over it, not the file itself: `iter(f) is f` is False. The two
  read the same lines, one after the other's.
- `repr()` of an exception class made by `@dataclass` is refused; where only the object tells the
  class (`except Exception as e: print(repr(e))`) it is shown as `Ex(1)`, where CPython shows
  `Ex(code=1)`. One with a `__repr__` of its own is shown by it.
- An exception class's own `__format__`, and a generic exception class's own `__str__` or
  `__repr__`, are refused.
- `pow` as a value outside dynamic code (`f = pow`, `map(pow, a, b)`) is an error, "unknown name pow": write a lambda.
- Standard modules beyond the supported part, each with what it waits on: the table of
  [stdlib.md](stdlib.md#what-names-and-where-it-stands). Beside what it lists, in typed
  code: `accumulate()` with a function of two types. A traceback through an order that `total_ordering` makes has the
  decorator's line, not functools.py's. An error in a standard module is reported at its own line, not
  the caller's as CPython's C modules are. An iterator the modules make holds a generator it was given
  open where CPython closes it when dropped.
- Generators beyond the supported part: a suspension evaluated only sometimes (in a later
  operand of `and`, `or` or a comparison chain, a branch of a conditional expression, an
  assert's message), in an assignment target or a format spec, or in the condition of a while
  with an else clause;
  `yield from` a generator whose send type has None in one sent another type (what a `next()`
  of the outer one sends the inner one would be the outer type's nothing, not the None
  CPython sends); a generator nested in a generic function, one nested anywhere
  with default values, `/`, `*`, `*args` or `**kwargs`, or sharing a variable assigned again or `nonlocal`.
- In dynamic code, a generator expression that reads a variable of the comprehension around it, unless
  it is used up at once (`[(x + i for x in xs) for i in r]`; `[tuple(x + i for x in xs) for i in r]`
  is supported), and one in a generator that reads a parameter the generator changes.
- Assignment expressions (`x := e`) in a class body, a default value, a decorator or a class's
  bases, and in a form the checker decides when compiling.
- Coroutines of typed code beyond the supported part (each waits on a decision; dynamic code that drives its coroutines itself has the first three): async generators and `async
  for`, `async with`, script classes with `__await__` (only host awaitables and coroutines are
  awaited), and awaitables other than host classes deriving from `snakehead::Awaitable` (a
  host's generic `Future[T]` is SPEC.md 9.5 S2).
- dict and set beyond the supported part: dict views' `isdisjoint()` and `.mapping`, and the
  `typing` names of the views (`KeysView`, `ValuesView`, `ItemsView`) as hints, set iteration other than `sorted(s)`,
  printing a set of Enum members or objects (its order needs their CPython hashes),
  dataclasses hashed by their fields with float or fixed-width fields, or with subclasses, as
  keys.
- str: `str.format()` and `%` of a template that is not a literal.
- Generator expressions other than as the one argument of `sum`, `min`, `max`, `any`, `all`,
  `sorted`, `list`, `set` or `str.join`, or as the first one of `next` (for example `for x in (... for ...)` or one assigned to a
  variable), and `min`/`max` of a generator expression with `key=`: these are nested generators
  (with "generators nested in functions" under Generators).
- Modules beyond the supported part:
  - Not supported yet:
    - `from m import *` of a cycle's member while it is still initialising: rejected when compiling (`Build.check_cycle_reads`); other reads of a partly initialised module are checked at run time, cycles compile as one C++ unit, and `snakehead check` accepts them;
    - assigning or deleting another module's name (`m.X = v`, `m.X += 1`, `del m.X`): rejected when compiling, the error naming the form (`Front.no_module_store`); a store into what it holds (`m.X.f = v`, `m.X[i] = v`) is supported;
    - a module variable read in a field's default, where the `class` statement runs: rejected when compiling (CPython reads it then), another module's only where that module sets it again; a `Final` constant works;
    - `from m import x` inside a function, of a variable a function of `m` rebinds: it reads `m`'s variable, not a copy taken at the import;
  - Rejected:
    - a module as a value (only `m.name`) in typed code. In dynamic code it is an object that gives the module's public names, those that the program
      writes somewhere, as `m.name` or in a text (`getattr(m, "name")`): another is a `TypeError`, and so are `vars(m)` and a private name or a submodule of it.
      `m.name = v` on it is an `AttributeError`, and `print(m)` shows no file;
    - another module's private names;
    - an import inside a compound statement or a class body, but `try: import m` with an
      `except ImportError` at a module's top: whether m is there is decided when compiling
      (`Front.decided_imports`), and m's own ImportError while it runs is not caught. One
      that is not there takes the except clause, with a warning (CPython may have it installed);
      a module CPython has and Snakehead does not is an error there too, not a missing one;
    - a module that some systems do not have yet: `subprocess`, on Windows and WebAssembly. A program that imports it
      is checked and built on every system; there the import raises `ImportError` ("subprocess is not supported on
      Windows yet") when it runs, at the module's top or in a function, as CPython's does for a module its platform
      is without. `try: import subprocess` with an `except ImportError` takes the other way at run time, in a function too;
      an import that no such clause is around is warned of when the program is built for such a system
      (`Implicit_import.on_some_systems`, `tests/cases/some_systems.py`, `tests/warnings/some_systems.py`);
    - `from m import *` inside a function (Python rejects it too).
  - Checking only the modules an edit
  concerns: the C++ build is incremental, but the front end checks the whole program on any
  change (reachability and the effects over overrides are whole-program; it takes a fraction
  of a second against seconds per C++ module).
- Enums beyond the supported part: dunder methods other than `__str__` and `__repr__`, an
  IntFlag's negative values, and an IntEnum, StrEnum or IntFlag member passed to builtins other
  than those listed under Enums.
- Proofs about indexes beyond linear inequalities (docs/design/relations.md): products of two
  values (`y * w + x` in a flat grid), what holds of every element (the rows of a grid all of one
  length), what a function gives back; no hoisting of loop-invariant conversions.
- Classes beyond the supported part: printing a `@dataclass(repr=False)` object (CPython shows its
  address, as Snakehead does for a class that is no dataclass; so is `repr()` of a declared type whose class has only
  `__str__`, even where a subclass adds `__repr__`), a format spec on an object whose class has
  no `__format__` of its own or inherited (even where a subclass has one), a union or a
  `T | None` printed alone whose `__str__` may raise or formatted where its class has a
  `__format__`, `__post_init__` in a frozen
  dataclass. Static and class methods and properties: `cls(*args)`, `cls(...)` in a
  generic class, a static or class method called on a class deriving from a host class, one
  overriding another kind of method or in a Protocol, `C.m(obj)` of an object's method, a
  property's deleter, a property under the name of a base's field, a setter of another type than the getter's, a property's setter in a Protocol, and
  `setattr()` with a computed name of a property with a setter. A class's
  attributes are assigned only through the class that binds them (`C.count += 1`; not `B.count = v`
  below it or `cls.count = v`), or on an object (`self.count = v`, a value of its own), not both ways, and are not bound
  twice in one body, annotated without a value, a bare `x = None`, or a method in a base or
  a subclass; one holding a function is not read through an object (CPython binds it), and a test
  of one that a subclass gives another value (`if self.limit is not None`) does not narrow it. `typing.Self` inside another type (`list[Self]`, `Box[Self]`) or as a field's type is read on
  objects of the class that names it only, not of a subclass; it is not supported in a Protocol, an
  Enum or a parameter of an overridden method.
- Dataclasses beyond the supported part: `@dataclass(init=False)` without an `__init__` of the
  class's own, an Enum member or a value struct in `field(metadata=...)`, a
  default factory outside `__init__` other than a literal, an InitVar with a factory or in a
  frozen dataclass, `asdict()` of fields of several types (a dict of mixed values) or of
  fields it would copy deeply, `astuple()` of lists, dicts and other objects, `astuple()` and
  `asdict()` of an expression other than a variable, those and `replace()` of a class with
  subclasses, frozen dataclass inheritance (value structs), a dataclass deriving from a class
  with an `__init__` or from a host class, order comparisons of a class with subclasses or of
  a generic dataclass, a generic dataclass or one with subclasses as a dict key, `Final`
  without `ClassVar` (dataclasses takes it as a field), `__eq__` written in a class below a dataclass compared
  through the dataclass's type, and a generated `__repr__` or `__eq__` replacing one written
  in a base class.
- Generics beyond the supported part: type parameter defaults (PEP 696), operators other than
  `+ - * / // %`, unary `-`, comparisons, and `& | ^` of `int` and `bool`, on constrained type
  parameters, a generic function as
  a value where the type expected has type parameters of the callee open once the call's
  other arguments are checked,
  a generic function that calls itself with a type made from its own type parameter,
  a dataclass deriving from a generic dataclass, a type parameter named as a generic base's that
  stands for another type, `isinstance()` of a `Box[T]` with a class deriving from `Box[int]`, and
  `vars()` or `getattr()` with a computed name of the fields such a class inherits.
- Closures beyond the supported part: `nonlocal` of a variable assigned only after the nested
  function; a closure in a generator sharing a parameter the generator changes (its cell, made
  when a function starts, is not one of the generator's fields yet); generic methods and host
  classes' methods as values.
- Decorators beyond the supported part (types.md, "Decorators"): on a method, one
  that does more than set variables and wrap, and on static and class methods and `__init__`; a `ParamSpec`
  decorator that does more than that, or of another module; a class decorator that may give another class.
- match statements beyond the supported part: `__match_args__` written in a class, but in dynamic code in the module of the class (only
  dataclasses and NamedTuples have one), value patterns of an `Any`, mapping patterns of
  anything but a dict, and sequence patterns of anything but a list or a tuple, held as an `object`
  or not (as CPython never matches a str).
- Unions beyond the supported part: `isinstance` of an int, a str or another
  built-in value with a type it is not, operators other than `==` and `!=` on a union before narrowing
  (CPython raises TypeError for most of
  them across members), `!=` on a union with a member whose class has an `__ne__` of its own, narrowing an
  expression other than a local or a field of a local or self (`m.name` of an Enum member),
  fixed-width members.
- `Any` beyond the supported part: narrowing by `isinstance` with a tuple of types, by
  `type(x) is T` or by a `match` value pattern; storing a list, dict or set of another element
  type, an Enum member (typed code's), a function or an instance of a generic class as `Any`; `is`
  between two `Any` values; printing or comparing a container of `Any` values; an augmented
  assignment to a narrowed field.
- Host APIs beyond the supported part: a `frozenset` across the boundary; a host method that
  re-enters script code or a static one; a virtual host method's
  allocations checked at run time (SPEC.md 5.2 B18); `@borrows` (B1); a `snakehead::fn` or a list as a traced host field (keep them in
  a Handle or a root tracer); traced fields of classes of another API; no pyproject for the
  support package (tests put `cpython-compat/` on the path).
