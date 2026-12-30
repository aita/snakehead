# pickle

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided** (2026-12-26); steps 1 and a part of 2 of the order below are built. For 0.4 (SPEC.md section 10). What is measured below is measured on
this repository's compiler and on CPython 3.14.6.

`stdlib/pickle.py` is CPython's `Lib/pickle.py` as dynamic code, as `copy` and `argparse` are, over a few functions of the runtime's.
It writes and reads CPython's format, protocols 0 to 5, 5 by default.

## Typed and dynamic

- `dumps(obj: Any, protocol: int | None = None, *, fix_imports: bool = True) -> bytes` and `loads(data: bytes) -> Any`.
- **Typed code takes the result with `narrow(Config, pickle.loads(data))`** or `isinstance()`, as any `Any`. That gives a class, an
  `int`, a `str`, a `list[Any]`, a `dict[str, Any]`. A `dict[int, str]` or a `set[int]` at the root has no such form: it goes into a field
  of a class. (Later, perhaps: `narrow(dict[int, str], x)`.)
- **Inside an object everything is typed.** The field's hint says what a value becomes, whatever the container: `dict[str, int]`,
  `list[list[int]]`, `set[Color]`, `tuple[int, D] | None`. A value of another type is a `TypeError` while loading.
- **What is missing for that.** Today an `Any` cannot hold a `dict[str, int]`, a set or a dict with other keys: reading such a field from
  dynamic code is a `TypeError` in both engines. In a program that imports `pickle` each class's table therefore gets two more functions a field:
  one gives the field's container *open*, one level at a time, with the identity of the container it is of; one converts back. Only the pickler
  sees an open container; a program's `persistent_id()` or `reducer_override()` is given a copy. The argument of `dumps()` is opened in the same way.
- **Sharing and cycles through typed containers.** The unpickler makes a `list[Any]`, and a field needs a `list[Node]`, often before
  the list is full. So a load keeps a table from (container read, type wanted) to the typed container made of it: two fields that held one
  list hold one again, and what was added since is added at the end of the load.

## Finding a class

- **By module and name** (`__main__` for the main file, `Outer.Inner` for a class in a class) in a table that only a program that
  imports `pickle` holds. A class in a function is refused by `dumps()`, as in CPython. An alias (`Alias = D`) is not found: an error, where
  CPython finds it.
- **Dead code.** CPython finds every class of a module it can import, used or not. So a program that can load (`load`, `loads`,
  `Unpickler`) compiles every definition of its modules, as one that calls `reflect.find_type` does. One that only dumps does not.
- A module that the program does not contain is a `ModuleNotFoundError` that says so, where CPython would import it. A name that
  the module lacks is CPython's `AttributeError`.
- **Known besides the program's own**: a fixed list. `builtins`' types and exceptions, `copyreg`'s reconstructors, `_codecs.encode` (bytes in protocols 0
  to 2), `getattr` of a class (nested classes before protocol 4), and later the standard modules' classes that an `Any` can hold (`datetime`,
  `Decimal`, `Fraction`). `eval`, `exec` and `open` are not in it.

## Classes held by value

- Importing `pickle` brings in dynamic code, so no *ordinary* class is held by value (value-classes.md): nothing to do.
- **A frozen dataclass or a NamedTuple of numbers stays a value** and is made whole: it is pickled from a box and read into one.
  It has no identity, so one that two places hold is written twice where CPython writes a reference: other bytes, an equal result.

## None and unset fields

- The state is what `vars()` gives: the fields that are set, in the order they were first set. An unset one is left out. `None` is written as such.
- **The unpickler makes an object without `__init__`**, so between NEWOBJ and BUILD its fields are not there. Compiled code that reads
  one would read a null pointer; CPython raises `AttributeError`. The rules:
  1. BUILD must leave every field set that the compiler takes for always set. One that is missing takes the class's
     default if it has one (CPython reads that too); else `UnpicklingError`, where CPython fails at the first read. An attribute that
     the class does not have is an error as well; a class of dynamic code takes it.
  2. An object never finished is an `UnpicklingError` at the end.
  3. A class with a `__setstate__` of its own has a "set" bit for each field, which the compiler has already for fields that `__init__` may leave out: a read there is
     CPython's `AttributeError`.
  4. Before code of the program runs in the middle of a load (`__setstate__`, `__hash__`, `__eq__`, a function a `__reduce__` named), its arguments are
     walked for an unfinished object of a class without those bits. Only where one is within reach, it is an `UnpicklingError` that names it. CPython runs the
     code. A key is asked again later, when another is compared with it: so all that a key reaches is remembered, and what the stream puts into one of these afterwards is walked too (all keys of a SETITEMS before its
     first value is stored: a key may reach the dict that they go into). Each
     object is walked once.
  5. **A `__setstate__` that only stores what it is given runs all the same**: the usual tree, whose nodes refer to their parent. The compiler sees
     that the method (and what it calls of its own class) takes values out of the state, tests their types and puts them into fields of `self`, and does
     nothing else: it reads no other object's field, compares, hashes and shows nothing, and calls nothing of the program. No one can then see that
     the parent is unfinished. To run such calls later, after the parent's own BUILD, would not do: the parent's state may read the child.

## One object in two places

Typed code holds a `list[int]` in a form of its own, so `loads()` copies a list of the stream into it, where CPython puts the list itself. A dict and a set are
taken themselves, but the lists in a `dict[str, list[int]]` are copied. A list that the stream has in one place is no different for it. One in two must
not become two in silence:

- The compiler says of each field whether typed code holds it so, and what is in it (`Dyn_tables.held_text`; on the VM the image's types say it). A field of type
  `Any` takes what it is given, and nothing in it is looked at: a registry that thousands of objects share costs nothing, and it may be deep or refer to itself.
- What goes to such a place is walked before it is taken, as deep as the hint is and no deeper (`_Reader.plan`), as a dict's items change with it. Afterwards what
  is another object than it was is noted (`note`). A typed dict or list that the stream adds to later is treated the same.
- The opcodes that refer to the memo count each reference to a list, dict, set or tuple. After it was copied, a reference gives the attribute's; a second attribute of the
  same type is given the first one's list; at the end of the stream, one that was copied and has a reference that no such place accounts for is an `UnpicklingError`.
- `tests/pickle_test.py --graphs` compares random graphs with CPython, and says which of them must be read.

## The bytes

**The aim is the C pickler's bytes.** `pickle.py` gives the same ones but for the batches: the two part where a container has a multiple of 1000
entries, or one more. The port follows the C code there. The rest is `pickle.py`'s: frames of 64 KiB, large bytes outside them, the short forms, a
memo by identity. Identity is CPython's already for objects, lists, literals, strs of one character and the names of fields, in both engines. Other bytes, for an equal result:

- a value without identity: a tuple in typed code, a frozen dataclass of numbers;
- a set in another order than CPython's; a str that CPython folds at compile time (`"ab" + "c"`);
- the state of an object whose fields were set in an order the compiler does not record.

## Damaged and hostile data

Data from a stranger must not be loaded, as with CPython: it can call any function of the program. But `loads()` never crashes nor breaks a type:

- every read is checked against what is left, before anything is allocated for it; a wrong opcode, an empty stack, a missing memo entry or a
  length beyond the end is `UnpicklingError` (or what CPython's C raises there: `EOFError`, `ValueError`, `IndexError`);
- all that enters a field, a typed container or a call is converted by its type; BUILD takes only an object that this load made;
- a type is called through the unpickler's own small constructors, so `bytes(10**12)` is no way to exhaust memory;
- a tuple nested a million deep and used as a key ends CPython 3.14 with a segmentation fault. Here it is `RecursionError`: the runtime's walks test the stack.

## Depth and speed

- **`dumps()` keeps its own stack.** CPython's C pickler writes lists nested 11,575 deep, `pickle.py` 330. A linked list of a
  few hundred nodes must not fail here, so the port replaces the recursion of `save()` by a list of what is still to do. It then has no limit:
  a difference where CPython raises `RecursionError`.
- **Linear**: a memo by `id()`, output joined once, the typed containers completed once. 100,000 dataclasses of two ints take CPython 0.064 s to write in C and
  0.86 s in Python, 0.051 s and 0.40 s to read. A loop of the pickler's shape over 100,000 objects takes 0.37 s on the VM and 0.36 s compiled, 0.16 s under
  CPython. The goal is to be no slower than `pickle.py`; a test holds the ratio of n to 4n objects.

## Both engines, and copy

- The Python part is one. The runtime's part (open a container, find a class, make an empty object, set a field, the walk) is
  written for the class tables in C++ and for the VM's images, in files of their own that are linked only for a program that imports `pickle`: another program is not a byte larger.
- `object.__reduce_ex__` is one function (state, `__getstate__`, `__getnewargs__`, `copyreg`), in a module that `pickle` and then
  `copy.copy()` and `copy.deepcopy()` use, which refuse such classes today.

## Order

1. Built-in types, `dumps()` and `loads()` (built).
2. Classes, dataclasses, named tuples, typed containers, cycles, and `datetime.date`, which pyperformance's benchmark has (built, for classes that define nothing of
   the protocol; what is left is refused by name). Typed dicts and sets are held by reference since ([typed-tables.md](typed-tables.md)), so that no table opens them. A typed list
   is a copy of the stream's: two fields of one type share one again, any other sharing is refused ("One object in two places"). Rules 1, 2 and 4 are built; 3 and 5 come with `__setstate__`. Not built: enums.
3. `__reduce__`, `__reduce_ex__`, `__getstate__`, `__setstate__`, `__getnewargs__`, `__getnewargs_ex__`, `copyreg`; exceptions; then `copy`.
4. `dump()` and `Pickler` (built, without the hooks), `load()`, `Unpickler` and classes derived from them: `persistent_id`, `persistent_load`, `find_class`, `reducer_override`, `dispatch_table`.

Not planned: `PickleBuffer` and out-of-band buffers (`buffer_callback=`, `buffers=`), which are refused.

**Tests**: `tests/cases` for each step, on both engines; streams written here and read by CPython and the reverse, in each protocol, equal
bytes where this page says so; CPython's own `test_pickle`; damaged streams (bytes changed, cut, opcodes at random) under the address sanitizer, in both engines.

## Decided

1. Frozen dataclasses of numbers stay values, at the price of bytes that differ where one is shared. As objects they would slow the whole program and
   break `@noalloc` claims in modules that know nothing of `pickle`. No program could tell two of them apart by `is` before either.
2. The refusal of rule 4, with rule 5 beside it. The alternative, "set" bits for every class of a program that loads, tests one at each read of a field and
   breaks `@noraise` claims.
3. A missing or an unknown attribute is an error at once, which names the class and the attribute, where CPython loads the object. A field that was added
   to the class later and has a default takes it, as CPython reads the class attribute.
