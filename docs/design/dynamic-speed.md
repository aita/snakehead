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
`snakehead emit hir` of each such program gives the same document in both, so that both back ends are covered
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
program with a host, `modules` in `[exports]`, or modules that it loads.

**A record met again in the same run** (an empty list, dict or set, or a `None`, that a later statement fills). Since a run of
dynamic code goes on past what it records, it may come to a second use of the same place with another class:
`items.append(Special(1))` after `items.append(Item(1))`. The record is then what both are, their nearest common base class
(`T | None` with None), as where values join elsewhere, and not the last one's type, which the first statement would fail
against in the next run and make the list and what is read of it `Any`s. Types with nothing in common leave the last one's, and the
error that follows adds the `Any`s. An ordinary module is as before: its first use settles the type (mypy's rule), another class is the error.

While the set grows (`Anys.trial`) a load takes what the inference of the one before settled, the parsed files, and which
names are reached, and runs only the analyses that can add to the set. The load whose result counts starts from nothing, so the result
depends on the set alone. `SNAKEHEAD_DYNAMIC_WHY=1` prints each error with the names it added.

**What an `Any` elsewhere does not change** (`Check.typed_first`). One name without a type makes every module with the marker
dynamic code's, whose way with a loop over an object, `zip()`, a lambda or an open file gives `Any`s, also of values whose types are
known. So an expression in which nothing is an `Any` is checked by the rules of an ordinary module first, and so are an assignment,
what a `for` goes over and what a `with` holds. Nothing in it may become an `Any` but a number, a str or an object that an exception is given.
Where that does not pass, dynamic code's way is taken. What only runs as dynamic code is not tried: an attribute by a name that is a value, a name that is
stored over a method, `NotImplemented` but as a statement's `return`, an object of dynamic code's own `Counter` and the like.

- An error that comes later and is about such an expression (its value would be copied into an `Any`, or a later pass refuses it) makes the
  expression dynamic code's from the next load on, before any name becomes an `Any` for it.
- A lambda has types where a name or a parameter of the program's holds it. Elsewhere it is an object of dynamic code from the start.
- `heapq`, `bisect`, `random`, `itertools`, `statistics`, `operator`, `math.prod` and `functools.reduce` have a form of their own for dynamic code
  (`Syntax.Twins`). A call that is given types is the typed module's function; the first such call asks for a load that has it.

The programs of the tests without their hints, with the marker and one unrelated `Any` (2026-12-30): of the 11,202 names of the 561 that are
ordinary programs without that `Any`, 1,102 are `Any`s, 1,539 before; 672 of the 1,102 are in two programs that store fields by names
computed as they run.
`SNAKEHEAD_DYNAMIC_WHY=2` says why an expression was not taken so.

**A type error adds to the set.** Where the checker knows the name a value goes to (a parameter, a field) it is that one.
Else the first of these that adds any (`Anys.widen`):

1. the names the statement gives a value; before them, where the error is deeper in the statement, what the expression at its place reads;
2. what the statement reads;
3. the results of the functions it names; then the displays in it, each made as dynamic code's object (a tuple whose
   identity shows is one object from the display on); then those inside others and the calls of `set()`, `dict()` and
   `frozenset()`, for an error about an expression with no name in it (`{"a": 1}[s]`, `set() == set()`); then the
   parameters of those functions;
4. every name without a hint in the function;
5. in the functions around it: those it names, that name it or are of its class, then those around them;
6. in the program.

**The standard modules with a form of dynamic code's** (`stdlib/_dyn_re.py` and the like: `Syntax.Twins`). With every name an
`Any`, a module has that form of all of them. In a module with exceptions a call of a function (`heapq.heappush`) is typed
code's where the types of all it is given are known (`Check.with_typed_functions`). `collections` and `re` have objects that go
from place to place, so theirs is one choice for the program: typed code's, as in an ordinary module, until something wants the other:

- an error of a statement that names a function or class of the module, or whose text names such a class (`Anys.std_error`);
- a statement that passes and gives one of them an `Any`, which typed code would convert, or makes an `Any` of its object or of
  a list that it gives (`Std_uses`, over the checked program).

The names that such a load made `Any`s are forgotten, as they may be for want of the other form, and the next load has it: one
load more for a program that needs it. A log read by `re` into a `Counter`, in a program with one function that gives an int
or a str: 23 ms before, 14 ms now, where `collections` is dynamic code's and `re` typed code's.

A typed tuple made into an Any is a new object each time, which only `x is y` of two values that may be tuples or `id(x)` can
tell. A program that asks neither (`Types.note_identity`) lets a tuple of plain values go into one; where the first
such question is met after that, the program is loaded again with every tuple held as one object.

The last step is the old mode, so whatever compiled still does, and the runs end: each adds at least one of
finitely many names. Of 444 programs of the tests without hints, it is reached by 14 (`tests/types_lost.py`). A name that only a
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

**Types through a call** (`Type_copies`). Where inference ends with a parameter of several types (`int | str`, `int | float`;
not `T | None`), or an `Any` that the body tests by `isinstance()` and for which the solver has several, each call whose argument the solver's sets ([flow-types.md](flow-types.md)) give one built-in type (int, float,
bool, str, bytes, list, dict, tuple) calls a copy of the function for that type. In the copy `isinstance()` of the parameter is known,
and a branch that it rules out is left out. A call that may pass several types, None or an object of a class calls the function as it is written.
At most four copies of a function, 64 of a program with those for constants.

- The program is then loaded from the start with the copies, so the solver sees them: what a copy passes on has the types of its own
  parameters, and its locals and result have theirs. The loads go on from what the program without the copies came to (`Front.settled`): its
  `Any`s, the names without the solver's hint and the declared attributes are the same again, as long as the solver has the same hint for the name, so only
  what the copies change is looked for. (Found again from nothing, they took as many loads as the first time: duum 61 in all, now 33.) That is for a program
  that took 16 loads and more, with the solver first: looked for anew, a few names more may lose their `Any` with the copies, so another takes about twice the loads, and one without such a function and such a call no more than before. One that does not
  pass with the copies, or where a name outside them is an `Any` that was none, is loaded once more without them (one that went on is first looked at anew). What is warned of is of the program as it is written.
- Which functions: one of a module's top, called by its name, and a method whose name one class alone defines. Not one that is
  used as a value (a str that is its name counts where the program looks something up by name or lists names: `getattr`, `vars()`, ...), bound twice, decorated (but `staticmethod` and `classmethod`), async or a generator; nor one with a def, a class, a lambda, an import,
  `global` or `nonlocal` in it, or that has a default that is neither a literal nor a name.
- A parameter that the function assigns has in the copy the types that the solver finds from that call on; `isinstance()` of it is asked
  when the copy runs.
- A name that only a left out branch binds would be the module's in the copy: no copy is made where the rest still reads it.
- Not a program that passes as an ordinary one: that is the same with the marker as without (SPEC.md 3.2, `tests/marker_test.py`).
- `SNAKEHEAD_TYPE_COPIES=off` leaves them out. `snakehead annotate` writes no hint from one.

Measured (2026-12-30, release, clang, 300,000 calls of ten rounds each): `poly(x, n)` of an `int | float`, 32 ms to 10.7 for its int calls, its
float calls the same; `size(x, k)` with an `isinstance()` in the loop, 3.5 ms to 1.9 for the int, the same for the str; `scaled(x, k)` of three
types that `isinstance()` tells apart, 3,000,000 calls of each, 14 ms to 2.8 for the int, 14 to 6 for the str, the float the same. Of 30 golden programs that have copies the C++ is 13% longer. The programs of
are-we-fast-yet and four of pyperformance are the same, instruction for instruction, with and without: no call of theirs has a copy.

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
| `setattr(o, name, v)`, name not a constant | write any field of `o` | every field of the classes that `o` may be of is an `Any` (section 4, "Names that are computed") |
| `getattr(o, name)`, name not a constant | give any method of `o`, then called with anything | every parameter of the methods of those classes is an `Any` |
| a function or a bound method as a value | called with anything | its parameters are `Any` (section 5 gives the typed body back) |
| another module of the program | nothing unseen | none: the whole program is inferred at once |
| a function a host may call, a REPL chunk | called with anything | as a function used as a value |
| a class attribute set from outside | visible as an assignment | joins |

A list of typed items cannot become an `Any` without a copy, nor an iterator that gives such lists, and a tuple with a type
becomes a new object each time (`is` tells), so a name that would is an `Any` too, and so is a function's
parameters where an operator may call it (`__add__` with anything). A name an except clause unbinds, or a closure may read
before it is assigned, is an `Any` from the start: only an `Any` can be held unbound.

### Attributes that no `__init__` sets

`self.color = c` in another method, `square.used = False` in a function: the class says nothing of them, so an object keeps them in a
dictionary of its own, and every name that meets one is an `Any`. Where all the values that a run of the search stores into such an
attribute have one type, the next load declares it a field of the class (`semantic/late_fields.ml`), as `color: int` in the class's body
does: one that may be read before it is set, which is CPython's `AttributeError`. What is put into an empty list, set or dict in it
says what its items are. What that run had made an `Any` for want of the field is a name with a type again.

It is a guess that the next load judges: a statement that speaks of the attribute and fails takes the declaration away before anything
else is made an `Any` for it. Left alone are a name that a class above or below sets in its `__init__` or has in its body, an attribute with values of several types, one that a computed `setattr()` may store
into, one with the name of a method, and every attribute of a program that asks for all of an object's (`vars(o)`, `o.__dict__`), whose order only
the dictionary has. `SNAKEHEAD_LATE_FIELDS=0` leaves it out, for a comparison.

go of pyperformance: 158 of 161 names were `Any`s, 9 of 154 are; 324 ms -> 59 (CPython 384). The engine of section 9: 830 `Any`s -> 737, 3% fewer
instructions, 2.5 s more of the checker's time.

### Functions kept in one place

`self.fn = f`, a parameter or a list that is given several functions without hints: they are a group (`Implicit.grouped`), of one type.

- A call of the value may be of any of them, so each function of the group gets the types of the arguments, as if it were called
  by its name, and the call gives the join of their results.
- The groups are found in the inference runs and kept from one to the next. A function that comes to its group after a call of it is
  checked with that call's types once every module has been.
- Functions that have no one type (another number of parameters, results that do not join) end as before: the checker finds the
  error, and its names are Anys.

### An attribute that one class has

`o.pending` of an Any `o` gives an Any, which spreads to all that it is stored in. Where the whole program shows what the name can be, it has a type:

- **Whose name it is** (`Whose`, `Check.whose`): every class that defines it, in its body or by `self.pending = v`, has one type for it, one that an Any
  holds as it is (a number, a str, an object, or None beside one). Not a name that an object of a built-in type answers to (`Whose.built_in`), nor
  any name where `o` may be an object that a computed name is stored to (`setattr`, `vars()`, `__dict__`), or that is typed at the prompt.
- **Of an object of a class that lacks it** (`d.count` of a `d` that is any of four data classes below `Record`): so too, asked of the classes below that
  one alone. A built-in type's names count for nothing there.
- **A read** is the same look-up as it runs, so an object without the name says AttributeError. Its value is checked to be of the type. The C++
  asks for the few classes first (`Known_classes.read_as`), reads the field itself, and else goes by `attr_as` or `object_attr`.
- **What a read proves** (`Check.prove`): once `d.control` has been read of a local `d` of a class above, `d` is an object of the class that defines
  the name, for the rest of the function or until it is bound again, as after `isinstance`. Only where no store of the program may give the
  name to an object of another class (`Whose.given`, asked when the whole program has been checked: a proof that is none is taken back and the program
  loaded again), and only of a read that is done whatever the values are.
- **A store** (`o.pending = v`) settles the field's type as one to an object of the class does. An object of another class may be given
  the name too: `v` is of the type, or the fields of the name are Anys (`Anys.Set`), and then the reads are.
- **A call** (`o.step(p)`) where one method, with those that override it, has the name: its parameters take what the call gives, and
  the call gives its result.

`tests/whose_random_test.py` compares random classes, holders and functions with CPython, and `tests/class_proof_random_test.py` programs that
give a name to an object of another class wherever a proof may be thought of it.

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
   operation calls is at another, where the list is any other's (it may keep it), and a raise forgets them. So for what is put into a dict that typed
   code has too (`d[k] = [i]`, `d.setdefault(k, []).append(i)`), in typed modules and in modules that a program loads too, where nothing else is marked so. Only for an operation that may
   reach typed code taking a list (an attribute, a method, a parameter of such a type, a typed list of lists). In instructions:
   `h.xs = [i, 1]` 1073 to 903 in C++ (no marks) and 3770 to 3943 in the VM; an `append([i, 1])` to a list of dynamic code 885 to 909 and 1371 to 1578.
5. **A dict of dynamic code given where a hint says `dict[str, Any]`** becomes that dict: its values are `Any`s on both sides, and
   dynamic code works on a `dict[str, Any]` as on its own. The C++ path has another table for each: the entries move into a
   new one, each at its place (an iterator may be under way), and the old object names it as its successor (`take_strs`,
   `successor_of`), by which the `Any`s that name the old object find it. It is done under the dict's lock; an operation of another
   thread that came upon the old one, empty, is done again. In the VM typed code works on the object as it is (`with_strs`), whose
   header type then says that it takes strs only. Typed code that only reads the dict (`LRead`) takes a copy, or the object in
   the VM, and nothing changes.
6. Typed dicts and sets go both ways as one object ([typed-tables.md](typed-tables.md)).

A `list[Any]` in a name of that type is still fast to index: the list and the index are known, the element is not.

### `for` over a value of unknown type

`for x in v` is a `snakehead::dyn::Loop` in the function's frame, and `loop.next(x)` each step. A list, a tuple, a set and
a range are read by place, as they are at that step (a list that grows is walked to its new end, a set whose size changed
is CPython's RuntimeError); anything else by the iterator that `iter(v)` gives. A generator with a `yield` in the loop's
body keeps an iterator object in its own.

### Sets

A slot of a set's table is 24 bytes, so that a new set's 8 slots are an object of the collector's small sizes. Where the
elements that share a hash are small ints or the same str, a search, `<=`, `-` and `&` ask none of the program's code. The
order of the elements is CPython's.

### `list(range(...))`, `[None for _ in range(n)]`

One call, `snakehead::range_list`, or `snakehead::dyn::range_list`, which raises first what CPython raises for more than a list
can hold. The analyses, and the VM, have it as the loop it is.

So is a constant, `[None for _ in range(n)]`: `list<T>::same(n, x)`, one allocation, in code with type hints and without. It raises nothing, as the loop does.
are-we-fast-yet's Storage with type hints, which makes its lists so, took 62.0 ms and takes 38.0; PyPy 7.3.23 54.4 (2026-12-30).
Tests: `tests/cases/dynamic_same_items.py`.

### A test of the class where the compiler knows the few

`lower/known_classes.ml`, on the C++ path. At `x.step(k)`, `x.link` or `x.link = v` of an `Any`, the classes of the program that are the first of their
line to have the name are known. Where they are three at most (four, of those that an object of a known class may be of), the place asks for each and does the thing
itself; any other value takes the way by name:

```c++
Any r = py::dyn::is_exactly_plainly<Ball>(ball) ? py::box(py::dyn::as_a<Ball>(ball)->step()) : py::dyn::callmethod(site_step_1, ball, {});
Any n = py::dyn::is_a<Task>(t) ? py::dyn::as_a<Task>(t)->link : py::dyn::getattr(site_link_1, t);
```

- **Against a constant**: C++ then sees which method is called and puts it in place, and folds a second test. The record of a place
  (section 3) holds its class in memory, which hides both.
- **A family, not a class**: `is_a` is asked of a class with others below it, which share the field, or whose methods are one virtual function. A class
  below that has the name for another thing (a class attribute, a property, a field) takes the family out.
- **What the runtime would find** (`make_answer`), and nothing else: a method without decorators (or with `@abstractmethod` alone, which changes nothing of the call: a class below has the one that runs; DeltaBlue 1,103M instructions a round to 1,020M) whose parameters are all `Any`s, called with as many arguments by position; no
  special name; `plainly`: the object has no attribute of its own set later, which would hide the method. A field is there from the start (not
  one that may be unset) and of any type; a store is into one that is an `Any`, of a class that is not frozen.
- **Not** in a program with threads, whose reads of fields are atomic, nor of a class that the module does not import. The VM has no such test.

Measured (instructions, time): a method called on 100 objects of a `[None] * 100`: 242M to 162M, 16.4 to 10.9 ms; pyperformance's richards 1196M to 827M,
76 to 54 ms; the engine of section 9 57.8M to 57.3M a frame. Machine code: 0.3% more for the engine, 1.5% for richards.

### `for x in range(...)`

A loop over `range(a, b)` counts ints whatever the types of the bounds: each bound is held as it is evaluated, then asked for its int in turn, as
CPython's `range()` does (`Check.check_for_known`), so that no range object and no iterator is made. A step that is no constant still makes them.

### Methods whose name the program stores

`self.run()` of an object whose class is known calls the class's method, and so does the test above. In CPython the call finds first a property of
the class, then the object's own attribute, then what the class or its nearest base has, a method or not. The two agree unless the program gives
the name another value, so the names it stores are collected before anything is checked (`Dynamic.note_stores`): `o.run = f` of any `o`,
`run = f`, `run: T` or `class run` in a class body, `setattr(o, "run", f)`. Each module of dynamic code counts.

- **A method of such a name** is called and read by the whole look-up, whatever is known of the object (`Check.stored_over`). Any other method is
  called directly: one name costs, the rest of the program nothing. So is one of a class that the stores do not reach (`Dynamic.given`): `self.run = f`
  and `run = f` are of their class and of those above and below it, `o.run = f` of every class whose objects take attributes: dynamic code's,
  and typed code's where dynamic code derives from it.
- **Typed code** calls such a method by the look-up too, with the arguments as they are written, and takes the result for the method's type. Where
  that is not possible yet it is an error: arguments or a result that no `Any` holds, the method read as a value, an object given as a
  Protocol that has the method. For a name that only a computed `setattr` may be, the method itself is taken there (docs/differences.md).
- **`setattr` with a computed name** may store any name, of the objects that it is used on alone: the next section. `setattr` as a value, which anything
  may call, stores to any object: then every method is looked up. argparse's own such stores count only where the program gives `parse_args` an object of
  its own. The prompt, which has not seen what comes, looks every method up.
- **Before the arguments**: `o.step(f(o))` reads `o.step` and then runs `f`, for such a name. Where the arguments run nothing it is one call by name.
  Where they do, the C++ holds the object itself in place of the method, if the method is its class's, and calls it as any other
  (`Lexpr.kept_method`, `dyn::method_kept`): no method object is made.
- **A function as a class attribute** (`take = other`, `take = lambda self, q: q`) is a method of the class's objects; a built-in or a class is not. The
  runtimes bind it where it is read (`of_class`), and a call passes the object without making the method object.
- **A special method as a class attribute** (`__eq__ = same`): the class gets a def of the name that calls the value (`Dynamic.special_def`), so
  that operators find it as any other. `__init__`, `__new__`, `__getattr__` and the like given so are errors.
- **A field with the name of a method** of its own class (`self.run = f` beside `def run`) is no field of the C++ class: the object keeps it with the
  attributes set later (`Dynamic.fields`). Where the field is a base's, a read asks as it runs which of the two the object has.
- **Errors, not guesses**: `super().run()` where a class between has `run` as a class attribute; `cls.make()` where a class below has one;
  a name that a class body binds to a value after its `def`; such a field of an exception's class.
- **A method that the object lacks**: `o.nothing(f())` of any name raises the AttributeError before `f` runs. Where the arguments do something, the
  receiver goes through `method_there(o)`, which gives it back; its place keeps the type that it found to have the method.

`tests/stored_methods_random_test.py` compares random classes with CPython.

### Names that are computed

`setattr(o, name, v)`, `getattr(o, name)`, `hasattr(o, name)`, `vars(o)` and `o.__dict__` may be of any attribute, but only of `o`. One of them
used to take from the whole program what it knew: every method was looked up, every field was an `Any`, and the flow of types was not
solved. Now the flow of types says which classes `o` may be of ([flow-types.md](flow-types.md), `Flow.of_any_name`), and the checker
takes for unknown what is of those classes and of the ones above them (`Dynamic.know_names`):

- **A store**, `vars(o)`, `o.__dict__`: their fields without a hint are `Any`s; a field with one tests what it is given, as ever.
- **`setattr`** besides: their methods are looked up. The call asks whether the object has attributes of its own and calls the method directly if not.
- **`getattr`**: the parameters of their methods are `Any`s, and their fields that an `Any` would hold as a copy.
- **An `o` that may be anything**: every class of which an object has gone where the flow does not follow it. A parameter's hint that is a class
  (`def flags(node: Node, names)`), a method's `self` and a local made by a call of a class (`p = Point(1, 2)`) say more.
- **An `o` that may be a class** (`setattr(C, name, v)`), a program with a host, one that loads modules: nothing is known, as before.

A field's name stands for the fields of that name in every class (`Anys.Field`), so `Options.name` made an `Any` makes `Node.name` one, if that has no hint.

In ms, a program of 330 lines in mypy's style (types, visitors, `expand_type`, `is_subtype`), the best of 5 processes, before and after:

| The program has once | with hints | | without | |
|---|---:|---:|---:|---:|
| no computed name | 0.12 | 0.12 | 0.20 | 0.20 |
| `setattr(options, key, value)` | 1.29 | 0.12 | 1.18 | 0.20 |
| the same in a method of `Options`, of `self` | 0.73 | 0.12 | | |
| the same in a program with a dataclass | 1.28 | 0.12 | | |
| `getattr(options, key)` | 0.38 | 0.12 | 0.46 | 0.20 |
| `hasattr(options, key)`, `vars(options)` | 0.12 | 0.12 | 0.42 | 0.20 |
| `options.__dict__[key] = v` | 0.49 | 0.30 | 0.48 | 0.20 |
| `setattr(x, key, value)`, `x` anything | 1.31 | 0.56 | | |
| `setattr(node, key, True)` of the types themselves | 1.30 | 0.57 | | |

(0.30: the fields named `items` are `Any`s, as the dict that `__dict__` gives has a method of the name.) `tests/computed_names_random_test.py` compares
random programs with CPython.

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

### Loops written twice

`semantic/typed_loops.ml`, called by the rewrite of a dynamic module, writes an innermost loop twice: with typed locals, taken where the values
that come into the loop have those types, and as it is.

```python
if type(i) is int and type(n) is int and type(data) in (bytes, bytearray):   # (in the tree, not in the source)
    i2: int = i
    while i2 < n2: ...
    i = i2
else:
    while i < n: ...
```

The copy is ordinary typed code on the syntax tree, so the checker, every later pass and both back ends take it as it is. There is one test, at the
loop's head and not at the function's entry: a function whose loop comes after a local of its own needs that, and the general loop behind
it is the same code either way.

- **The kinds** are int, float, bool, bytes or bytearray that is only read, and bytearray that is stored into. They are guessed from what the
  loop does, the surest evidence first: what is shifted, masked, an index of bytes or a `range()`'s stop is an int; then what meets a float
  is one; then what meets an int. A name whose every assignment in the loop does not give its kind has none, and stays the `Any` it was in the copy too. A
  wrong guess costs the copy, never a result: a bool, an Enum's member, an object, an int where a float was guessed all take the
  general loop. The test for an int is `type(x) is int` (`Hir.AnyIs` of a Literal of int without a value), as a member would leave the loop as a plain int.
- **The names** come back at each way out. One that the loop reads before it sets it is tested, held in the typed local, and given its value
  after the loop (the end, `break`, `else`); a `return` or an exception leaves the function, so nothing reads it. One that the loop is the first
  to bind is given its value at each assignment, so that after no round it is unbound as before; only names read outside the loop need any of this.
- **Not written twice**: a loop in a `try` or a `with`, whose way out may be an exception that the function goes on after; one with a nested
  function, a comprehension, a `yield` or a `:=` in it; a loop of fewer than 6 operations on typed names, or of more than 600 nodes. A name that
  a nested function or class speaks of, at any depth, keeps its `Any`; a built-in's name that the module binds anywhere is not taken for the built-in.
- **An error of the checker** in a copy takes that copy away: the loop itself is checked in its place, and the program is loaded once more
  without all such copies (`SNAKEHEAD_DYNAMIC_WHY=1` prints them).
- **The compiler's time**: the copies of a module may have a sixth of its nodes, or 600 of a small one's, a third of that for loops in another loop. The
  relation prover (relations.md) leaves the copies out: it took more time there than everything else, for a test of an instruction or two. A file of
  160 functions of one loop each compiles in 1.1 to 1.2 times the time without copies, for the VM in up to 1.5 times; the worst seen, small files of
  loops in one another where no copy is dropped, in 1.2 to 1.5 times (`cpp`, up to 0.45 s more) and 1.4 to 2.4 times (the VM, up to 0.5 s more).
- **A bytearray's length** is asked at each access, as the loop may call what changes it.
- **What is told of the program** is told once: the copy's places are the loop's (`Ast.loop_copies`), its names are hidden ones, a warning in it is
  not printed, and `check` and `annotate` make no copies (but `check -X certificates`, whose proofs are those of what is built).
- `SNAKEHEAD_TYPED_LOOPS=0` makes no copy, `=all` one of every loop that can have one, for a test.

**Measured** on the engine: 99.2 million instructions a frame become 59.1, near the 57 of the hints by hand; five loops are written twice, 0.8% more
machine code, 0.9% more of the VM's image, 6% more time of the compiler before C++. Of the 326 dynamic programs of the tests two change.
`tests/typed_loops_random_test.py` compares random loops with CPython.

**For ints within a bound**: the copy's ints are machine integers where the range pass can prove them, by a second test at its head
([hir-opt.md](hir-opt.md), "bounds").

**What it does not reach**: a loop whose values come out of lists, attributes or calls (`fannkuch`, `nbody`, `chaos` of pyperformance): nothing that comes
in at the head says what those are, so they stay `Any`s. That needs a test where the value is read.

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
- a `range()` loop with a body that is not small is written once;
- `a is b` and `a is not b` are `dyn::is_same(a, b)` and `dyn::is_not_same(a, b)`: an object of a class is itself alone, so two of
  them are compared by their addresses at the place; a function, a list read from a typed field, a dict of strs, a number and the empty
  tuple go one call deep (`is_same_other`). It was the general operation by its number, with a boxed bool for its result: a fifth of
  DeltaBlue's instructions, whose containers ask `it is obj` of each item (one iteration 1,423M to 1,079M; Havlak 6,729M to 6,436M;
  Storage, which has none, 3,445M to 3,432M);
- an item of a list of `Any`s is given any value at the place, by the list's own store of an element (`list<Any>::store_element`), which
  tells the collector and takes the lock of a list that another thread reaches. Only an int or a float was stored at the place before, and an
  object went three calls deep: Storage, which builds a tree of lists, 3,432M to 3,047M a round, Havlak 6,436M to 6,085M with the next
  point; DeltaBlue the same to 2% either way, by the build. Not a list that typed code has lent, nor an index outside the list, which go
  the way they went;
- `len()` of a list of `Any`s or of a tuple is read at the place;
- `a == b` and `a != b` of two objects whose classes have no `__eq__` are `is`, with no look for the method. The class's descriptor says so
  (`DescFlags::identity_eq`): neither the class nor one above it has an `__eq__` or an `__ne__`, written or made by `@dataclass`. None
  comes later: a store into a class (`C.__eq__ = f`, a `setattr` of a class) does not run in the compiled program, and the day it does it
  must take the mark off the class and those below it. The mark is read from the classes alone, so the HIR read back gives the same. Both operands must have
  the mark: an object of a class with an `__eq__` is asked, from either side. Havlak 6,036M instructions a round to 5,633M. In the C++ the
  usual class's `SNK_CLASS_TABLES` has the mark, a class below another shows it in its descriptor, and one with an `__eq__` is written out.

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

**How many names are `Any`** (`snakehead check --report=types` prints it). A game engine of 3,400 lines without hints, which draws walls and floors into a list of ints:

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

Checking the engine takes 3.1 s (open: at most three times a check with every name an `Any`, which took 0.4 s). Most of it is loading the
program again: each round of the search for its `Any`s (section 2) checks every module from its tree, 22 times for a 10,000-line game,
at 0.45 s each. A round that checks only the functions that a new `Any` can reach is left to do.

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

## 11. Descriptors

`x = Typed(int)` in a class's body, `Typed` a class with a `__get__` (`compiler/ocaml/src/syntax/descriptors.ml`), makes `x` a property. Its
functions asked the descriptor, each time they ran, which methods it has, and made the name that the object's own value is kept under as a str.
Three things are decided when the program is compiled now:

1. **Which class the descriptor is of.** The name that the class's body calls is followed through the module's own classes and its imports
   (`Descriptors.exact`). It is sure where the name is one class's, which has no decorator, no metaclass and no `__new__`, nor have those above it,
   and nothing else binds the name. Then the property's functions call `__get__` or `__set__` and ask nothing. Any other descriptor is asked when the
   program runs, as before (`stdlib/_dyn_descriptors.py`). Neither `C.x = v` nor `Typed.__get__ = f` can make that wrong: both are errors, when
   compiled or when they run.
2. **A variable with the descriptor's type.** The descriptor is in a module variable of
   that type too (`Descriptors.holders`). The call is then one of typed code, which both back ends take in place.
3. **Where an object's own value is.** One without `__set__` and `__delete__` gives way to what the object has by the name. That is a field (`_snk_cached_x`, which
   may not be set yet), but where the program asks for the order of an object's attributes (`vars(o)`, a loop over `o.__dict__`, `dir()`) or
   deletes one of the name: then it is among the attributes that are set after `__init__`, as it always was.
   `o.__dict__["x"]`, `"x" in o.__dict__` and `o.__dict__.get("x")` ask for no order.

At the prompt all three are left out: a class may be typed again there, and the statements before are compiled again with it.
`tests/descriptors_random_test.py` compares random programs with CPython.

The property's functions are in no traceback, as CPython has no such frame.

What a place finds is kept too, for every class of dynamic code: a property's getter and setter, and where an attribute set after `__init__` is among the
others (`dyn_attr_fast` in `runtime/vm/dynamic.inc`; `setattr_of`, `hasattr_of` in `runtime/src/dynamic.cpp`). `getattr(o, n)`, `setattr(o, n, v)` and
`hasattr(o, n)` no longer go through the names of all built-ins in the VM.

`bench/descriptors/measure.py`, the ns of one turn of a loop, the loop's own included (the best of five runs; x86-64, clang 18, CPython 3.14.6, PyPy 7.3.23):

| | CPython | VM before | VM | C++ before | C++ | PyPy |
|---|---:|---:|---:|---:|---:|---:|
| empty loop | 14.3 | 2.0 | 2.0 | 0.9 | 1.0 | 0.5 |
| read plain | 15.3 | 2.4 | 2.4 | 1.3 | 1.3 | 0.5 |
| read property | 23.4 | 42.4 | 28.5 | 4.6 | 5.2 | 0.5 |
| read data | 43.0 | 296.7 | 48.9 | 24.9 | 7.4 | 0.5 |
| read data, named | 61.1 | 496.6 | 81.4 | 94.6 | 32.6 | 0.5 |
| read non-data | 42.2 | 808.1 | 50.1 | 139.9 | 6.2 | 0.6 |
| read non-data, value stored by `__get__` | 22.6 | 653.9 | 32.8 | 176.3 | 6.3 | 0.6 |
| read non-data, value stored by `obj.x = v` | 22.7 | 674.9 | 33.1 | 164.2 | 5.6 | 0.5 |
| write plain | 9.6 | 2.2 | 2.2 | 0.9 | 0.9 | 0.5 |
| write property | 34.1 | 56.4 | 30.5 | 30.2 | 4.0 | 0.5 |
| write data | 37.0 | 143.3 | 35.2 | 45.8 | 5.0 | 0.5 |
| write data, named | 66.3 | 291.6 | 68.8 | 110.3 | 49.4 | 0.5 |
| write non-data | 17.1 | 555.1 | 31.1 | 123.1 | 4.5 | 0.5 |

Still to gain: `self.name` and `getattr(obj, self.name)` of a descriptor that is told its name by `__set_name__`, which is the same for each use
of the descriptor and so could be a field that is known when compiled; and the flow of types ([flow-types.md](flow-types.md)), which follows no class with a descriptor's
methods, so that what goes through one is an `Any`.

**Where the work stopped** (2027-01-01, on `claude/06-descriptors`, for 0.6). Typed code has descriptors too
([classes.md](../classes.md), `compiler/ocaml/src/syntax/typed_descriptors.ml`). What is left:

- **Descriptors that the text does not show.** In dynamic code `x = make(4)`, `E = D; x = E(4)`, `a = b = D(1)`, one made in an `if`, `setattr(C, "x", D(6))`,
  `cls.x = f()`, what a standard module's function gives and what comes from a module that does not see the class are plain values here, where CPython
  calls `__get__`; `vars(C)["x"]` is what `__get__` gives, not the object. `claude/05-pypy-differs` (08032a6ce) does some of these for 0.5, in the same
  file, and is to be merged first; its way to tell which class a name is and `Descriptors.exact` are then to be made one. For the others: ask, when the
  class's value is read, whether its type has a `__get__`, and keep the answer for the type.
- **Typed code:** a value whose hint is a base class without `__get__`, of an object whose class has one, is that object (docs/differences.md). Errors so far: a
  descriptor in a dataclass, in a generic class or in a class inside a function; a store into one without `__set__`; a `__set__` that takes other types than
  `__get__` gives; several overloads for objects.
- **Speed:** the VM's JIT runs a getter by a call of the interpreter, and MIR's JIT leaves its code for it.
- **Tests:** the whole corpus (clang, dev), the VM's, golden and the others passed at 585e8e396 but for two programs new there, mended in 7f5e24054. Of that commit
  only those two programs and the marker's test of `descriptors.py` were run. No release build, GCC, Windows or macOS has run.
