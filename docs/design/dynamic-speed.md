# Dynamic code: types where the program gives them

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not built: the test for None of section 2, tested entries (section 5) and
the smaller tables of section 10.

Section 9 has the measurements.

`# snakehead: dynamic` made every name without a hint an `Any`
([microcontroller.md](microcontroller.md), 9.8). That was slow, and it was also wrong: the marker
alone changed what a program does. It is a permission now: types are inferred as in an
ordinary module, and a name is an `Any` only where the program gives it no one type.

## 1. What the marker did, and what it means

The programs of `tests/corpus`, `tests/cases` and `tests/infer` that compile without the marker, with
it added, when it made every name an `Any`:

| | programs |
|---|---:|
| compile without the marker | 586 |
| ... refused with it | 278 |
| ... of 306 run on the VM: another output, or a TypeError CPython does not raise | 38 |

And the other way round: of the 115 programs of the tests written with the marker, 11 compile
without it. The first errors of the other 104 have about 65 different texts, so the fallback below
cannot be a list of cases.

**The new meaning.** In a module with the marker

1. a written hint means what it means in an ordinary module;
2. a name without one (a local, a parameter, a result, a field, a module variable, the elements of
   a container) gets the type inference finds;
3. where an ordinary module would stop with an error about a type, the module goes on: the name
   concerned is an `Any`, or the one operation concerned runs on boxed operands and does what
   CPython does, its TypeError included;
4. an error that is not about types (a statement not built yet) stays an error.

So a program whose names all have hints compiles to the same code with the marker and without. Test:
`snakehead hir` of each such program gives the same document in both, so that both back ends are covered
(`tests/marker_test.py`; all but 7 of 692: three convert an int to an inferred float, the next table, and four have a `2 ** k` or a
`SystemExit.code` whose type is known only when it runs).

**Where the marker keeps to CPython and an ordinary module does not.** Inference in an ordinary
module lets an int into a float's place and converts it. Without hints, that is not CPython's result:

| program without hints | CPython, and dynamic code | ordinary module |
|---|---|---|
| `x = 1.5; x = 1; print(x)` | `1` | `1.0` |
| `p = P(1.5); p.x = 1; print(p.x)` | `1` | `1.0` |
| `[1, 2.5]` | `[1, 2.5]` | `[1.0, 2.5]` |
| `xs = [1.5]; xs.append(2)` | `[1.5, 2]` | `[1.5, 2.0]` |
| `x = 1 if a else 2.5` | `1` | `1.0` |

"The same result with the marker as without" and "CPython's result" cannot both hold for these.
Decided: with the marker, an int that reaches a float whose type was *inferred* is a conflict, and the name
is an `Any` (rule 3); a *written* `float` converts, as everywhere. The marker's test above
therefore takes programs with hints; hint-free ones are compared with CPython.

**Other differences the marker makes, and what becomes of them.**

| with every name an `Any` | now |
|---|---|
| a list crossing between typed and dynamic code is copied: a change is lost, silently (`range_proofs`: `[1, 2, 3]` for `[2, 6, 4]`) or a TypeError ("append() here would change a copy") | gone between names without hints; a list whose element type is written goes by reference (section 4), and storing a value of another type in it is a TypeError |
| a type `Any` cannot hold (a set, a bytes, an Enum, a value class, a generic class) is refused | gone where the name has that type |
| `for`, `range()` past 64 bits, `to_bytes(length=...)`, a generator's `close()`: not in dynamic code | gone where the operand's type is known |
| a bool that reaches an int, an int that reaches a float | a conflict, so an `Any`: CPython's value |
| an override with other parameters; `X, Y = 0, 1` in a class body; a module variable as a default | not the marker's: ordinary modules refuse them too. Features of their own |

**The REPL** keeps its variables `Any`, since a later chunk may bind another type. A function's locals get
types from what is in the function; its parameters are `Any`, or tested at the entry (section 5).

**Is the marker needed at all?** Not for speed any more. It still says that the program wants
CPython's TypeError when it runs where an ordinary module reports an error when it compiles.
Decided: it stays for now.

## 2. How a type is found: the same inference, and a set of exceptions

`Infer` and `Implicit` stay as they are: the checker is the engine, an unannotated function is checked once for
each tuple of argument types, and what a run cannot settle it records, and starts over.

New is one more record, the **exceptions**, a set that only grows:

- a *name* that is an `Any`: a local, a parameter, a result, a field, a module variable, an element type;
- a *place*, one expression, whose operands are boxed and whose operation is dynamic (`Hir.Dyn`).

`Dynamic.module_` declares the exceptions `Any`, and those alone, so the old behaviour, every unhinted name one, is the
largest set, and every step towards it
is a mode that exists already.

**How it runs** (`Front.load_program`, `Anys`). The modules are first checked as ordinary ones. If one does not pass,
the program is loaded again with all the marked modules as dynamic ones whose exceptions are none, and then with more of
them until it passes. In such a module an error does not end the run. The names it adds (below) become `Any`s where the
run stands, and the statement is checked again (`Anys.in_run`, `Check.take_any`), so what follows from them is found in the
same run; a statement that still fails is left out, and one that reads what it would have set is left out too and blames
nothing. A function that no call reaches is checked as one that anything calls (`Implicit.run_unseen`), one after the
other, since each may call others with types. The next load writes the set into the trees.

**What nothing can call says nothing.** Such a function has `Any`s for parameters, and what it stores would decide the
types of fields. In a program that is seen whole, one whose name nothing that runs mentions is left out of the tree
before types are looked for, as an ordinary module leaves out a function without hints that is never called
(`Unreached`). A name is mentioned as a name, an attribute, an import, in a class pattern, or by a str that is it
(`getattr(o, "x")`); what a function mentions counts once the function itself is mentioned; a special method is its
class's. Every function is kept where a name may be computed (`getattr(o, n)`, `vars()`, `dir()`, `__dict__`), and in a
program with a host, `register=`, or modules that it loads.

While the set grows (`Anys.trial`) a load takes what the inference of the one before settled, the parsed files, and which
names are reached, and runs only the analyses that can add to the set. The load whose result counts starts from nothing, so the result
depends on the set alone. `SNAKEHEAD_DYNAMIC_WHY=1` prints each error with the names it added.

**A type error adds to the set.** Where the checker knows the name a value goes to (a parameter, a field) it is that one.
Else the first of these that adds any (`Anys.widen`):

1. the names the statement gives a value; before them, where the error is deeper in the statement, what the expression at its place reads;
2. what the statement reads;
3. the results of the functions it names; then the displays in it, each made as dynamic code's object (a tuple whose
   identity shows is one object from the display on); then the parameters of those functions;
4. every name without a hint in the function;
5. in the functions around it: those it names, that name it or are of its class, then those around them;
6. in the program.

A typed tuple made into an Any is a new object each time, which only `x is y` of two values that may be tuples or `id(x)` can
tell. A program that asks neither (`Types.note_identity`) lets a tuple of plain values go into one; where the first
such question is met after that, the program is loaded again with every tuple held as one object.

The last step is the old mode, so whatever compiled still does, and the runs end: each adds at least one of
finitely many names. Of 428 programs of the tests that compile with their hints taken out, it is reached by 4. A name that only a
def, a class or an import binds, a comprehension's variable and an attribute that no code assigns are never added.

A function that is called with several types has its hints in several forms (`Infer.forms_of`: a type parameter, then one with
constraints); where its body does not check in one, the next is taken before any name is added.

There are places too where only the operation is dynamic, or converts its operand, and the types stay:

- a method the object's class lacks, a comparison of types that have none, a display or a list comprehension whose items have
  no one type (a `list[Any]`), the None of a call;
- an `Any` as an index or a slice's bound of a typed list, tuple, str, bytes or bytearray, or as a byte stored: the int it is,
  what its `__index__` gives, or CPython's TypeError;
- a built-in of typed values (`min(a, b)` of two ints, `sorted(xs)`, `sum(xs)`, `round(x, 2)`) is typed code's, its result
  typed; where typed code refuses them (`min(1, 2.5)`, which gives back the object itself) it runs on boxed ones;
- a loop over a typed tuple, and `*t` in a call or a display, read its items: the tuple is no object for it.

A default that is no constant is the value of a variable set where the def runs (`Def_defaults`), and a parameter without a hint
has that variable's type.

**A type the module cannot name.** `def move(s): s.x += 1` in a module that does not import the class of `s`: the type is
found, and the module gets the import a hint would need, for the types alone (`if TYPE_CHECKING: from shapes import Ship`,
`Anys.type_imports`), in the next load. `snakehead annotate` writes it. A class of the program's first module, or one
made in a function, cannot be imported: such a name is an `Any`.

**An `Any` that reaches an inferred type.** It must not be converted: the conversion's TypeError would come at the
call or the assignment, where CPython raises none. So `Any` joined with `T` is `Any`, and rule 1 applies. (A written hint is
converted and checked, as today: that is the hint's meaning, docs/differences.md.) It follows that code with inferred types
contains no check that could fail in the wrong place.

**A None where an object is used.** `self.target = None` in `__init__`, an object later: the type is
`Ship | None`, and `self.target.x` without a test is an error in an ordinary module. The
place should test for None and raise CPython's `'NoneType' object has no attribute 'x'`, and the type
stay. This is the commonest shape in programs that keep objects in fields. Not built: such a name is an `Any`.

**Several types.** A function called with an int here and a float there has one version for each, as inference
already makes them (a type parameter with constraints), where its body allows it; else the parameter is an `Any`.

**Constants through a call** (`Const_params`). What `struct.unpack()` gives has a type where the format is known when
compiling: `struct.unpack_from("<hh", d, i)` is a `tuple[int, int]`, read in place where `d` is a bytes, a bytearray, a
view or an array, and by the module's own function where that is not known. Where only counts are computed (`"<%dH" % n`,
`f"<{n}H"`), it is a `tuple[int, ...]`. A format is known too where it is a local that one statement binds, one of
two (`"<hhi" if big else "<hhI"`, where both give one type), or an f-string of constants; and a field's `struct.Struct` where one
statement of the whole program stores an attribute of that name and none is stored by a computed name. A function without hints that gives a parameter to `struct` as the format, or to
`getattr(o, name)` as the name, has a copy for each constant that a call passes there: `rows(data, "<hh", 4)` calls one
whose result is a `list[tuple[int, int]]`, and `field(p, "x")` one that reads `p.x`. A call that passes what is computed
calls the function as it is written, and so does a call past the eighth copy of a function, or the 64th of the
program. It is one call deep: a function that passes its parameter on as part of another format has no copies of its own.
A method has copies where one class alone defines its name; one called on an `Any` keeps its written form for all calls.
The copies are made before the types are looked for, so the program is loaded again once they are known, which costs a program
without such a function nothing. Of the hints written into a source (`snakehead annotate`) none come from copies.

**What may be None** (`Types.may_be_none`). A field that starts as None and gets an object later is a `T | None`. In a
dynamic module an attribute, a method call, an index, a call or an operator on one is that operation of T behind one test of
None (`Hir.NotNone`), which raises CPython's error where CPython does: once the index, the arguments of a function
or the other operand are evaluated. So no name becomes an `Any` for it; typed code keeps asking for the test. An operator
whose operand is of a class stays as it was where the class's own method would be given the None, and a value of more
types than `T | None` is not one of these. So is an item of `[None] * n`, `[None, None]` or `[None for _ in range(n)]`:
the first store of another value says T. A field that is None first and `[]`, `{}` or one of these in another method is that
list or dict, or None.

**What says nothing of a result** (`Check.given_by_family`). A method whose body only raises, and an abstract one without a
body that no subclass asks `super()` for, gives what the first method below it gives, or else the one above. No object of a
class that leaves the abstract one so can be made, which the checker says already.

## 3. What the program does not show

Inference is sound for the values that reach a name through code the compiler sees. The rest:

| use | what it can do | rule |
|---|---|---|
| `o.m(x)`, `o.f = v` with `o` an `Any` | reach any class with that name | the name is constant: `x` and `v` join the parameter, or the field, of every class that has it |
| `setattr(o, name, v)`, name not a constant | write any field | every field of the classes of marked modules is an `Any` |
| `getattr(o, name)`, name not a constant | give any method, then called with anything | every parameter of those methods is an `Any` |
| a function or a bound method as a value | called with anything | its parameters are `Any` (section 5 gives the typed body back) |
| another module of the program | nothing unseen | none: the whole program is inferred at once |
| a function a host may call, a REPL chunk | called with anything | as a function used as a value |
| a class attribute set from outside | visible as an assignment | joins |

A list of typed items cannot become an `Any` without a copy, nor an iterator that gives such lists, and a tuple with a type
becomes a new object each time (`is` tells), so a name that would is an `Any` too, and so is a function's
parameters where an operator may call it (`__add__` with anything). A name an except clause unbinds, or a closure may read
before it is assigned, is an `Any` from the start: only an `Any` can be held unbound.

## 4. Containers

A `list[int]` and a `list[Any]` have different layouts, on both back ends, and one becomes the other
by copying. A copy that anything else can see is a wrong program. So:

1. **Between inferred names there is no copy.** Lists are invariant: a `list[int]` that reaches an `Any`, or
   a name that is a `list[Any]`, is a conflict of its element type, which becomes `Any`. The
   checker's own errors carry that back, name by name, to the display that made the list.
2. **A fresh list** (`s.split()`, a display, a slice) that nothing else holds is still converted when it is made.
3. **A list whose element type is written** cannot change. It is boxed by reference: the `Any` holds
   the list and how to read and write its items (`snakehead::FieldList`), and the runtime reads an item by boxing it
   and writes one by converting it.
   A value of another type is a TypeError that says so (CPython has none: a documented difference, and a loud one).
   A slice, an insertion or a removal touches its own items only. `buf = self.buf`, the only thing `buf` is, counts as
   written too.
   About 70 places of `dynamic.cpp`, and those of the VM, take a list's items; they go through one accessor.
4. **A list of dynamic code given where a hint says `list[int]`** is converted to a new one. What typed code does with that one
   is known before (`Semantic.Given`, over the calls: a parameter is read, changed or kept, and whether dynamic code may run
   meanwhile), and says what becomes of the old one (`Hir.lent`, written into each conversion by `Opt.Lend`): nothing; no
   change by dynamic code from then on; its items put back when the call ends (a `try` around the call, whose `finally` is
   `give_back`); or a TypeError at once. What the analysis does not understand counts as kept and changed.
   A list that takes no change has a header type of its own, which each change compares (`list<T>::changing`), and
   no read does. On the C++ path that is 1% of the instructions of the engine of section 9, none of section 9's programs,
   4% of a loop of nothing but `append` and `pop`, and 12% of one of nothing but `xs[i] = k`. The VM tests the type there anyway.
   The new list has a header type of its own as well (`CopyType`; no list has a word more), and dynamic code asks for it before it
   changes a typed list: the runtime where the list is in an `Any`, else a call that `Opt.Lend` writes before the change
   (`own_list`). Not for a list that the function made, nor for a field or a module variable that only such lists are stored in, and once
   for a local that is not assigned again, before a loop that changes it at every turn. Typed modules have nothing new. Measured: no
   more instructions in typed code, on both back ends; in a loop of nothing but `if c: xs[i] = k` on a parameter, 2.5 (28%) in C++ and 37 (23%) in the VM.
   A list written in the operation that gives it (`h.xs = [i, 1]`, `rows.append([i])`, `f([i])` of a value `f`) has no other holder,
   so neither list is marked: `Opt.Lend` (`handing`) puts `dyn::hand` around the argument, with the levels of lists that are written there,
   and `dyn::handed_over` around the operation. The conversion finds the list among those handed at its own level of calls; the code that the
   operation calls is at another, where the list is any other's (it may keep it), and a raise forgets them. Only for an operation that may
   reach typed code taking a list (an attribute, a method, a parameter of such a type, a typed list of lists). In instructions:
   `h.xs = [i, 1]` 1073 to 903 in C++ (no marks) and 3770 to 3943 in the VM; an `append([i, 1])` to a list of dynamic code 885 to 909 and 1371 to 1578.
5. **A dict of dynamic code given where a hint says `dict[str, Any]`** becomes that dict: its values are `Any`s on both sides, and
   dynamic code works on a `dict[str, Any]` as on its own. The C++ path has another table for each: the entries move into a
   new one, each at its place (an iterator may be under way), and the old object names it as its successor (`take_strs`,
   `successor_of`), by which the `Any`s that name the old object find it. It is done under the dict's lock; an operation of another
   thread that came upon the old one, empty, is done again. In the VM typed code works on the object as it is (`with_strs`), whose
   header type then says that it takes strs only. Typed code that only reads the dict (`LRead`) takes a copy, or the object in
   the VM, and nothing changes.
6. Sets are not converted: typed code takes no set of dynamic code.

A `list[Any]` in a name of that type is still fast to index: the list and the index are known, the element is not.

## 5. Tested entries

After section 2 the slow parts are functions reached by an `Any` argument (one list of mixed objects, one function
used as a value). For those the function has two bodies: the typed one, and today's. The entry tests each argument's tag,
two instructions each, and takes the typed body when all fit; the general body is behind it, so nothing is assumed. The
same at a loop's head for names the loop does not assign, or assigns only from operations that keep the type.

**Measured by hand, before building it**, on the engine of section 9: `wall_col`, `mask_col` and `flat_col` tested `type(x) is int`
for each parameter that is always an int, and called a copy of themselves with those hints. The frame rate did not change (64 a
second with and without, on a busy machine, before the later parts of section 8). The three take a fifth of the time, and in them it goes to the items of lists of `Any`s, which
the ints beside them do not make faster. What did help was in the runtime: a slice replaced where it is, and the trace of a long list
of numbers, 77 to 105 frames/s.

**With the lists' element types too**, by hand again: the pixels, the textures and the palette `list[int]`, and hints on every
parameter of the six functions that draw. The three inner loops then take 15% of the time where they took 27%, and the whole gains
5%: what is left is the collector (a quarter), clearing and copying buffers, and the checksum of the test. So testing element types at
an entry is not built either; a program that wants it writes the hint on the list.

A second body is made only where the typed one has a loop or an operation the types make faster, and while the
function is under a size limit, since code size is itself a cost here.

**Over bytes** the answer is another one, as an item of a bytes is an int. With hints on every parameter and local of the three
functions (nothing else changed), the engine with bytes takes 57 million instructions a frame for 99, of which the three functions
are 24 million for 58. In `flat_col` without hints 38% of the instructions are the tests of the operations and their
results' two words, 18% the arithmetic, 12% values put into their roots, 7% the test for an exception after each operation.

**The plan** (not built): a pass over the HIR of a function, after the inference. A loop's *kinds* are found by going round it: a name is
of a kind (int, float, bool, bytes, bytearray, str) where each of its assignments in the loop gives that kind, if the names it reads are of theirs; the operations say what
they give (int and int an int, `/` a float, an item of a bytes an int, `int()` an int, a comparison a bool). The names that come from outside are
tested once at the loop's head, and the loop is written twice: with typed locals, which is ordinary HIR, so that both back ends and
every later pass take it as it is, and as today behind it. An innermost loop only, of at least some eight such operations, under a size limit; what the loop calls
or an item of a list gives stays an `Any` in the typed copy. The errors are the typed operations', whose texts must be compared with the dynamic
ones' first.

Without the second loop, knowledge inside one body is a smaller step: a name tested stays known until it is assigned, a result that is an
int or a float needs no root and no test for an exception. It cannot take the tests of the names that go round the loop.

## 6. The VM

It compiles the same HIR, so inferred types give typed opcodes without a change to it. What is left dynamic uses its caches and quickening.
A place that reads a class attribute keeps where it is, and `min`, `max` and unpacking have short paths. A list display (944
instructions), dict access (626, 171 since) and writing an attribute (254) were the slowest left; displays and attributes
have been made shorter since. No change of the image or of the HIR's JSON is needed for sections 2 to 4.

## 7. Order of work, tests, and what is to be decided

1. The exceptions, for locals and results; `marker_test.py`; then parameters, fields, module variables: built.
2. The None test, and places.
3. Element types, with lists by reference: built.
4. Tested entries.
5. The VM's slowest operations.

The count in section 9 said that 4 comes before the rest of 2 and 3 for a program whose data are read when it runs; the
measurement in section 5 says that it does not alone.

Each with golden, rejects, `vm --corpus`, hir_json, selfhost, dynamic_tables, the fuzzers, the clang corpus and its stress run. A generator of programs that
mix types on purpose (int, float, bool, None, two classes; lists shared by two names) compares both back ends with CPython
(`tests/dynamic_random_test.py`).

Decided:

- an int that reaches an inferred float makes the name an `Any`, so the value is CPython's `1`; a written `float` converts;
- a value of another type stored through an `Any` into a list whose hint says `list[int]` is a TypeError;
- the marker stays.

Open: whether ordinary modules without hints should also stop widening ints (outside this work).


## 8. Operations on values of no known type (the C++ path)

What stays an `Any` runs these. Each common operation is a function of its own (`snakehead/dynamic.hpp`, "the operations as compiled code calls
them"), its operands and result in registers:

- ints of the small range are added, subtracted and compared inline, and floats; the bit operations and mixed numbers first thing in the call;
- the commonest operands are asked for first: an item of a list by an int in its range is read and written at the place, one of a
  bytes or a bytearray one call deep, in a function that saves no register (written at the place too, the engine of section 9 took 3%
  fewer instructions, no less time, and 45 KB more); a class's method, an Enum's value and an error come after
  all of the runtime's own types; `[a, b] * n` and `list(xs)` copy blocks;
- a place that names an attribute (`Site`) keeps how the class it saw last answers: a field's offset, a method, a class attribute. The answers
  (`Answer`) are made once for a class and a name, never changed, and read without a lock: one word, so that a thread never pairs one class
  with another's offset. A place is 24 bytes, an answer 104, one for each class and name that meet;
- a field (of a frozen class too) is read, one of an ordinary class written, and a method called, by one comparison at the place, where the object's
  class says it all; an object that may have attributes of its own is asked for them in the call;
- an operator, `len()`, an item, a comparison, a call of an object and the like (`dunder`) find the method of the program's class by the same answers,
  one place for each name in the runtime. Nothing is cached under conditions of its own: an answer is made by the lookup that would be done each time;
- a method, a function or a class called with every argument by position binds nothing;
- a dict is read and written by a str or a small int in one lookup that runs no code of the program (`place_of`);
- a method or a function value called by position with every argument given gets them as they are, with nothing bound or copied;
- a collection may run below a call made by compiled code. It could not before, so a program whose main loop ran in a method called on an `Any` freed nothing;
- the safe point is inside these functions, not after each call of them;
- a `range()` loop with a body that is not small is written once.

The size of the objects had another cause than the code: a shadow frame kept its slots in a `std::tuple`, each of whose
bases names the rest of the list, and debug information spells those names out (for a program of 3,400 lines, 120 MB of
its 178 MB). The frame's slots are now bases of its own, each named by its number and its type (`shadow::FrameOf`).

## 9. Measurements

`python bench/dynamic/measure.py`: five programs without hints, each on every engine, the fastest of the runs; instructions by
valgrind, for one step of the loop. A shared machine with 4 processors, clang 18, CPython 3.14.6, Cython 3.3.0. In 0.2.5 every
name was an `Any`; its rows are of another run, in which CPython took 0.0125 to 0.0147, 0.0687 to 0.0715, 0.0175 to 0.0225,
0.0730 to 0.0901 and 0.0534 to 0.0601.

| seconds | fib | loop | lists | floats | attrs |
|---|---:|---:|---:|---:|---:|
| CPython | 0.0129 | 0.0596 | 0.0170 | 0.0711 | 0.0522 |
| Cython | 0.0087 | 0.0775 | 0.0134 | 0.0995 | 0.0887 |
| VM, 0.2.5 | 0.0168 | 0.0483 | 0.0207 | 0.0617 | 0.0568 |
| VM | 0.0101 | 0.0171 | 0.0060 | 0.0240 | 0.0213 |
| C++, 0.2.5 | 0.0202 | 0.0735 | 0.0318 | 0.0966 | 0.1001 |
| C++ | 0.0017 | 0.0092 | 0.0008 | 0.0033 | 0.0010 |

The VM is 1.3 to 3.5 times as fast as CPython, C++ 6.5 to 52 times. No name of the five is an `Any`: their code is that of
their twins with hints (`typed/`), and so are their times.

One operation on values of no known type, an empty loop's instructions taken off (`measure.py --ops`). The loop itself is the first
row, so the whole of a step is the sum of two:

| | CPython | VM, 0.2.5 | VM | C++, 0.2.5 | C++ |
|---|---:|---:|---:|---:|---:|
| the empty loop | 184 | 144 | 66 | 14 | 0 |
| int + 1 | 72 | 92 | 49 | 166 | 8 |
| int % 5 | 160 | 110 | 127 | 179 | 8 |
| int < 3 | 75 | 97 | 60 | 165 | 0 |
| float * 1.5 | 116 | 111 | 119 | 149 | 8 |
| truth of a value | 63 | 108 | 99 | 130 | 16 |
| read an attribute | 37 | 307 | 41 | 368 | 14 |
| write an attribute | 14 | 193 | 73 | 376 | 22 |
| read a class attribute | 33 | 1874 | 46 | 599 | 25 |
| call a method | 259 | 224 | 230 | 943 | 62 |
| call a method with arguments | 341 | 248 | 288 | 1160 | 91 |
| call a function value | 221 | 306 | 306 | 407 | 64 |
| make an object | 1046 | 490 | 547 | 92 | 76 |
| `a[1]` of a list | 57 | 105 | 136 | 261 | 15 |
| `a[1] = i` | 32 | 116 | 138 | 185 | 24 |
| `a.append(i)` | 201 | 405 | 44 | 321 | 27 |
| make a list | 302 | 830 | 759 | 253 | 258 |
| `d["b"]` | 120 | 615 | 186 | 755 | 86 |
| `d["b"] = i` | 158 | 496 | 186 | 774 | 102 |
| `x, y = t` | 82 | 448 | 258 | 323 | 50 |
| str == str | 127 | 368 | 195 | 266 | 108 |
| str + str | 400 | 727 | 773 | 383 | 262 |
| `len(a)` | 110 | 339 | 174 | 81 | 11 |
| `min(a, i)` | 394 | 1993 | 213 | 1125 | 23 |

C++ takes fewer than CPython in every row but one, an attribute that is written. In about half of the rows the VM's own instructions
are more than CPython's; with the loop's they are for three: a new list, `x, y = t` and `str + str`.

The same of objects of the program's own class and of a frozen one, in C++, before their places and special methods had answers (section 8) and after:

| | CPython | before | C++ |
|---|---:|---:|---:|
| read a field of a frozen class | 37 | 83 | 14 |
| `o + i` | 567 | 949 | 153 |
| `o += i`, by `__add__` | 591 | 1596 | 157 |
| `o == i` | 592 | 1247 | 460 |
| `o < o` | 538 | 1575 | 387 |
| `o[1]` | 235 | 902 | 134 |
| `o[1] = i` | 552 | 884 | 206 |
| `len(o)` | 559 | 810 | 238 |
| truth of `o`, by `__bool__` | 524 | 873 | 271 |
| `i in o` | 509 | 1046 | 376 |
| `o(i)` | 739 | 839 | 62 |
| `c(i, i)`, c a class held as a value | 1016 | 1756 | 431 |

What comes before the commonest case, the same way (before: as above, with the order of tests that `eval()` has):

| | CPython | before | C++ |
|---|---:|---:|---:|
| `b[1]` of a bytes | 144 | 413 | 13 |
| ... of a bytearray | 164 | 407 | 19 |
| `b[1] = 65` | 156 | 504 | 10 |
| `s[1]` | 72 | 432 | 116 |
| int * 3 | 71 | 8 | 9 |
| int + 0.5 | 197 | 63 | 12 |
| int < 0.5 | 293 | 58 | 11 |
| `min(x, 1.5)` | 407 | 1339 | 8 |
| `len(s)` | 110 | 157 | 14 |
| truth of a str | 60 | 115 | 25 |
| truth of a float | 102 | 102 | 18 |
| `2 in xs`, the second of three | 265 | 434 | 266 |
| `"b" in d` | 171 | 249 | 153 |
| `for x in xs`, of one item | 299 | 468 | 383 |
| `for j in range(a, b)`, of one step | 895 | 1355 | 625 |

`tests/corpus/aobench.py` with every value written `Any`, at `128 2`: 2.40 s before, 0.97 s after (CPython 11.3 s). Two thirds of the
instructions left are the program's own code (its frames, its arithmetic), and no part of the runtime that a cache could shorten is 3%.

A str that is all ASCII keeps its hash, as CPython's do (in the word of its length, which is its size). A str or a small int is looked up in a dict of dynamic code by its hash and its bits alone, in the call or the VM's loop; every other key by `__hash__` and `__eq__`.

**How many names are `Any`** (`snakehead check --show-inferred` prints it). A game engine of 3,400 lines without hints, which draws walls and floors into a list of ints:

| | names | `Any` |
|---|---:|---:|
| parameters | 314 | 268 |
| results | 136 | 38 |
| locals | 814 | 667 |
| fields | 44 | 32 |
| module variables | 55 | 18 |

Three quarters are `Any`, and the types of the rest made it no faster. What did is section 8 and the runtime: 0.2.5 ran it at 14 frames/s.
The same engine with its pixels, textures and palette in bytes and bytearrays, as its author wrote it: 153 to 157 frames/s and 99 million instructions a
frame, where it was 40 to 46 and 339 million while a byte was read through `eval()` (CPython: 23; a typed engine of the same algorithm: 674). The reasons for the `Any`s are not errors of the inference:

- its numbers are read from a file: `unpack()` gives ints or strs, as a format says that is only known when it runs, and what is
  computed from an `Any` is one;
- its canvas comes through a method called on an object of a type that is not known, so each parameter of the 25 methods that
  draw is an `Any`, and they hold two thirds of the time.

At the entry of `flat_col(x, y0, count, ...)` the arguments are ints and floats every time; section 5 says what testing them gives.

The tests' programs with every hint taken out (428 compile in dynamic mode): of 9,966 names without hints 2,242 are `Any`s,
and 2,614 were before a name's blame stopped at its operation (0.4). A canvas that draws columns, boxes and blends into a
bytearray (`tests/cases/dynamic_canvas.py`): 1 of 55, and 42 of 60 before.

Checking the engine takes 3.1 s (open: at most three times a check with every name an `Any`, which took 0.4 s).

## 10. What the classes' tables hold in the program (open)

A program with a dynamic module has a table for each class of **every** module it imports, typed ones too
(`Dyn_tables.reached`): an `Any` may hold an object of any of them, and is asked for a method by name. The tables
are filed by a static initialiser, so the linker keeps each, and with it every method, property, operator and
constructor, called or not. A program without a dynamic module has no tables.

`tests/cases/std_calendar.py` shows it: calendar is dynamic and takes `datetime.date` alone from datetime, whose seven classes
are typed. Clang 18, x86-64, `--release --no-debug`; the tables were cut from the generated C++ by hand, and the output
stayed the same:

| datetime's tables | the program |
|---|---|
| all, as today | 1,457 KB |
| all, without the methods that have no double underscores | 1,376 KB |
| of `date`, `timedelta` and `IsoCalendarDate` alone: `date`, and what its methods give | 1,321 KB |
| both | 1,298 KB |
| none (not possible: calendar has dates in `Any`s) | 1,220 KB |

With all of them datetime has 225 KB of code in the program, without any 39 KB. Two rules would take most of it away:

1. **Which classes**: a table only for a class whose objects can come into an `Any`: those of a type that is converted to one,
   their subclasses, and the types of what a class with a table gives (fields, properties, results). 9% here.
2. **Which methods**: of a typed module's class, an entry's function only where the program names the method on an `Any`,
   and all of them where a name is computed (`getattr(o, name)`), or a host or the runtime may ask. 6% here, 2% after the first.

Neither is a small change, as an entry that is missing by mistake is an AttributeError at run time, which no compiler
reports. The first needs every place where an object becomes an `Any`: a conversion, an element of a list that does, an
exception that is caught, a class used as a value, an argument a host gives. It should be tried with a check that ends the
program when an object of a class without a table comes into an `Any`, run over the corpus and CPython's own tests.
