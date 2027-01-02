# The flow of types over the whole program

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2027-01-01). Built: the solver, with the tests of locals (section 5) and the
objects of container classes kept apart by the place that makes them (section 7); its types are the hints of a
program's first load (section 9), an `Any` whose type it has proved is read as that type (section 10), and what stays an `Any`
is tried once more (section 4). Not built: the types of section 7 carried to the checker,
special methods and library functions that call back followed rather than left open, closed sets of classes in
the checker and in the C++ (section 8).

The types of a program without hints are found today by the checker's errors, in the order of the program
([dynamic-speed.md](dynamic-speed.md), section 2). What that loses is told there in section 9. This pass finds
them from the program's flows instead, before the checker runs, and without regard to the order of its definitions.

**The default since 0.4**: sections 9 and 10, both. `SNAKEHEAD_FLOW_FIRST=0` and `SNAKEHEAD_FLOW_CONVERT=0` turn them off, each by
itself; then the order is that of section 4. `SNAKEHEAD_FLOW=off` is without the solver altogether.

## 1. What is solved

For every **place** of the program the set of what it can hold while the program runs:

| place | its key |
|---|---|
| a parameter, a local | the function, the name |
| a result | the function |
| a field | the object's **own** class (not the one that declares it), the name |
| a class attribute, a module variable | the class or the module, the name |
| the items of a list, set or dict, a dict's keys, each position of a tuple | the place in the source that makes the container |

A member of a set is a value of a built-in type (`int`, `float`, `bool`, `str`, `bytes`, `None`, a `range`), an
object of one class, a class, a function, a method bound to an object's class, a container by the place that makes
it. A set is one of these members, several, or **anything**. A set of more than 16 members is anything.

The sets are the least ones that the program's statements allow (`semantic/flow.ml`): each function that a call
reaches is looked at, each statement of it adds to the places it gives a value, and a function is looked at again
when a place that it read has grown, until nothing grows. Nothing is taken from a set, so the result does not
depend on the order of the functions, the classes or the modules. A function that nothing reaches is not looked
at and gets no types, as today (`Unreached`).

A set is an **upper bound**: a value that a place holds in some run and that is not in its set would be a wrong
program, and nothing later would see it. So the rule of the whole pass: **every way a value can come to a place is
followed, or the place holds anything.** A construct that is not modelled gives anything, and what goes into it has
*left* (section 3).

## 2. The order of lookup

`o.name`, for each class C that `o` can be an object of, as CPython finds it:

1. a property of the classes of C's order (its `__mro__`, C3): its getter is called;
2. what the objects of C have had stored under the name (the field), and what was stored under it into an object
   that may be any;
3. a method of the first class of the order whose body has the name: bound to C;
4. the class attributes of the classes of the order down to that one. A function among them is a method of the
   object.

2, 3 and 4 are joined, since an object may be read before a store and after it. So a name that only stores give is
a field, `self.fn(x)` calls what the field holds, and a field beside a method of the same name is both. A store
`o.name = v` calls a setter of C's order, else adds to the field of C. `None` has no attributes: `x.name` of an `x`
that may be None gives what the other members give.

A name in a function is a comprehension's variable, a local of the function or of one around it, a variable of
the module (through its imports, of the module that defines it), a built-in. A module's name that is also a
built-in's is the built-in until the module has surely bound it.

## 3. What is open

Where the solver stops following, it must take everything as possible:

| what | then |
|---|---|
| a value that goes into a place that holds anything, into a call that is not followed, or out of a function that is called so | it has **left** |
| a function that has left | any call may reach it: its parameters hold anything, its result leaves |
| a class that has left, or an object of it and the program calls what may be anything | its `__init__` may be called with anything |
| a container that has left | its items hold anything, and what it holds, now or later, has left with it. One that is only in a place that holds anything, among the program's own code: its items hold anything |
| `x.name`, `x.name(...)`, `x.name = v` of an `x` that may be anything | every field and class attribute of that name leaves, every method of that name may be called with anything, `v` is in every field of the name |
| the methods that the runtime calls of itself (`__eq__`, `__contains__`, `write` ...) once an object of the class exists | their parameters hold anything, their results leave (`run`, `keys`, `close` and the like are called without arguments) |
| an operator's own method (`__add__`, `__radd__`, `__iadd__` ...) | it gets what the operand is, at each operator that meets an object of its class. Where an operand may be anything, every method of the operator's name may be called with anything; so may those of an object that has left |
| an order's method (`__lt__`, `__le__`, `__gt__`, `__ge__`) | the same: it gets what a comparison, `sorted()`, `sort()`, `min()` or `max()` compares its object with |
| `Counter`, `defaultdict`, `OrderedDict` and `deque` of `collections` | followed as a dict or a list of the place that makes them, a `defaultdict`'s values with what its factory gives. No hint says such a type: the object stays dynamic code's, and what is read from it has a type |
| `__iter__` and `__next__` | they run; what they give goes to what iterates the object, and leaves where the object has left or anything is iterated |
| an object that is in a place that holds anything, and goes no further than the program's own code | what that code does by a name is done to it (the row on `x.name`). It has left once anything but numbers, strs and the like, or a container that holds only those, is given to code that is not followed: an iterator, a function's result, an object's attribute may lead to it (`Flow.goes`) |
| an object that has left, in a program with standard modules | those modules may call the methods and read the attributes that their code names (not of `self`, of a module, or of a parameter whose hint is a built-in type or a class of theirs), and store what they store into such a parameter |
| a special method given as a value in a class body (`__eq__ = same`) | the value leaves |
| a class with a decorator (but `final`), a metaclass, a base that is no class of the program (but `object`, the built-in exceptions and `Enum`), `__new__`, `__getattr__`, a descriptor's methods | **not followed**: making an object gives anything, every method of it and of the classes above it may be called with anything |
| a standard module | not followed: its classes are such classes, its functions give what their hints say where that is a built-in type, else anything, and what they are given leaves |
| a coroutine | its result is anything, what it returns leaves |
| a generator | what `yield` gives inside it (what `send` was given) is anything, what it returns leaves. An iterator that has left gives its items away; nothing can be put into it |
| a function with a decorator the compiler does not know | called with anything, its name holds anything |
| a written hint | `Any`, `object`, a class of the program, such a class or `None` (`C \| None`, `Optional[C]`), `Callable`: the place holds what comes. In quotes it says what it says without them. A built-in type: that too, beside what comes (an int given where `float` is written is a float in the compiled program). `list[T]`, `set[T]`, `dict[K, V]`, `tuple[A, B]`, `Iterator[T]`: a container of its own with such items, in the program's code only where T is a built-in type. Any other: anything |
| `getattr(o, n)`, `hasattr(o, n)`, `setattr(o, n, v)` of a name that is computed | followed: the attributes of the classes that `o` may be of (section 22) |
| `vars(o)`, `o.__dict__` | the fields of those classes hold anything, and leave |
| the program lists names in another way (`vars()` of nothing, `locals()` outside a function), takes one by `attrgetter`, uses `delattr` as a value or `snakehead.reflect`, has a host, `modules` in `[exports]`, or loads modules | **nothing is solved** (the conditions of `Unreached`); `check --report=types` says which, and where |
| a standard module computes a name | that of an object that the program gives it (section 22). What `argparse` stores into an object that the program gives `parse_args()`, and what an action of the program's own does, is followed (section 22) |

An Enum's members are objects of its class. Their `name` is a str, and their `value` has a type where the class's body writes each as a constant of
one type; anything else that `Enum` itself gives them is anything. An
operation on None that CPython refuses (`None.x`, `None[i]`, `None + 1`) gives nothing: the other members of the set
decide.

Not followed yet, so open by these rules: the arguments of a comparison's method (its result is followed), `with`, `match`, a call with `*` of a
list or of what may be anything, a `**` of what is not the function's own `**kwargs`, a method of a built-in type taken as a value. Section 8 has the order in which they get rules of
their own.

## 4. How it meets the inference

**The tries below without any round** (`SNAKEHEAD_FLOW_ROUNDS=-1`; by default there is one after the first): the solver's types are
hints from the second load on (section 9), and what is an `Any` when those loads end stays one. The tries are a load for each round and
the loads before them again. Without them, of 645 programs with every module dynamic (the tests' dynamic code, `tests/flow`, four of pyperformance):
4,886 loads to 4,338 and 7,569 checks to 6,484; `check` of pyperformance's pyflate 4.1 s to 2.4 s, of its raytrace 3.3 s to
1.6 s. 1% more names are `Any`s. That was the default on the branch it was measured on (2026-12-30), and is not since the types of a function called by name out of a table
came (`tests/table_calls_test.py`: scimark's loops lose their quick copies without the tries), and as two random programs then gave typed code a None.

**When.** The sets are of the program as it is written, whatever the compiler then makes of a name, so they are
found once: in the first load (`Front.load_program_once`), where the modules with the marker are still taken as
ordinary ones, after the unreached functions are left out and before the inference runs. Only for a program with
dynamic code that is seen whole.

**A load for the solver alone** (`Flow.own_load`). The first load may end before the solver has its turn, for an error that only an ordinary
module has: `collections.namedtuple`, `functools.partial`, a decorator without hints, a module as a value. The next load is then the solver's: the
modules are dynamic code's, so those names are there, but their trees are as the program is written. What makes dynamic code's own forms of them for the
checker is left out (`Dynamic.module_`; class attributes as module variables, `vars()`, `del`, `__new__`, descriptors), since the solver
knows the forms of Python and not those; `Dynamic.for_solver` is what stays, a namedtuple as a class, a cached property and a decorated method as the calls that they are.
That load ends when the solver is done, and no tree of it is checked. If it ends before, the program is loaded as ever, without the solver.
`SNAKEHEAD_FLOW_LATE=1` has such a load for every program with the marker: `tests/flow_test.py` and the random tests run with it too, so that what
the solver says of these trees is held against CPython. Of the 954 programs of `tests/types_lost.py` 88 ended before the solver; it says nothing of
11 now, which `tests/checks/types_lost.txt` lists with what is in its way. (Of the 2,957 names without hints in those 88, 2,202 were `Any`s, 2,048 now, 2027-01-01.)

**With `SNAKEHEAD_FLOW_FIRST=0` the inference runs as it did** ([dynamic-speed.md](dynamic-speed.md), section 2), to its end. Then the
names that it left `Any` and for which the solver has one type are **tried**: the program is loaded once more with
those names out of the set of `Any`s and the solver's type as their hint (`Front.load_program`, `typed_more`).
`Infer` writes the hints with its own writer before its runs, marked as inferred: they are in `--report=types`, in
`snakehead annotate`'s output and in the record of hints like the others.

| set | hint |
|---|---|
| one built-in type, one class | that |
| that and None | `T \| None` |
| several classes with a base in the program | the base |
| functions and bound methods of one shape | `Callable[[P...], R]`: the functions that meet in one place get the same parameters, each the join of what all their callers give |
| lists, sets, dicts, tuples whose items have one such hint | `list[T]` ... |
| `int` and `float`, `bool` and `int`, classes without a common base, anything, nothing | none: the name stays an `Any` |

**Which names.** A parameter; a local or a module variable, at its first plain assignment; a result; a field, at its
first assignment in `__init__`, as the join over the class and those below it. A function that is used as a value
gets the parameters and the result of all the functions it meets in one place, from all their callers. With them the
parameters of the classes' `__init__` that have no hint, which are no `Any`s: the checker knows a class's fields
only after a call that makes an object, and a name that is typed now may use one before ("the type of C.x is not
known yet here"). Not a field that `getattr`, `setattr`, `hasattr` or `del` names: the runtime finds that one.

**Who judges.** The checker, as before: a hint is an ordinary hint to it, and no code is generated from a set that
it did not accept. A try is taken when its load has no error and no name would be new among the `Any`s.

**How it falls back.**

- An error in a try is laid on the names tried that it is about (`Anys.involved`), the nearest first: what the
  expression at its place reads, what its statement gives a value and reads, what the calls in it take and give;
  with each, the names whose value goes to it as it is. They are `Any`s again, and the rest is tried once more.
- An error that is about none of them takes one kind back at a time: the functions used as values first, then
  the fields, the results, the rest.
- A try that passes is looked at once more (`Flow.only_boxed`): a parameter, local, field or result that is
  typed now and whose every use in the checked program makes an `Any` of it would be boxed at each of them. It is an
  `Any` again, and the rest is tried once more.
- When none is left the program is loaded as it was before the tries. So a program is never refused for the pass,
  and has no `Any` that it had not without it.
- In a try a name is not made an `Any` because no call of its function is seen, or because a dynamic operation may
  reach its method by name, where its type is a built-in type, a class or None: the solver saw those calls, and
  such a call converts its arguments to exactly those. Any other type there (a list, a `Callable`) stays an `Any`,
  and so does a list or tuple that an `Any` would have to copy. (A function that is itself a value in an `Any` keeps its types: what calls it
  there is among the calls that the solver saw, or its parameters would hold anything.)

**The cost** is one load more where every name tried is taken, some more where names go back, and the load before
the tries again where none is taken. The solver itself takes 1 to 10 ms on the programs below.
Measured on the join with the inference's line (2026-12-26), user seconds of `check` and of `cpp`, without the pass
and with it: the 14 programs of are-we-fast-yet 4.10 to 5.99 and 4.16 to 5.78 (DeltaBlue alone 1.24 to 2.33: six
loads more, for 15 names; CD six for 2); the 145 `tests/cases/dynamic_*.py` 12.49 to 13.80 and 9.70 to 11.03. A load
is about a seventh of what the inference takes on such a program without the pass, so each round costs that much.

`SNAKEHEAD_FLOW=off` runs without the pass. After one round more than the first the names still tried are given up, and the program is as without the pass (`SNAKEHEAD_FLOW_ROUNDS=N` for another limit; with 8, DeltaBlue had 15 names typed in six loads and CD 2, and neither ran an instruction fewer). `SNAKEHEAD_FLOW_STATS=1` tells what was tried and taken, and the loads.
`SNAKEHEAD_FLOW_SHOW=1` prints the sets and ends (section 6). `SNAKEHEAD_FLOW_WHY=1` tells each place that comes to
hold anything, and where.

**Measured** (2026-12-26), on the rules of [dynamic-speed.md](dynamic-speed.md) that type an attribute by the one
class that has it and call stored methods by name: are-we-fast-yet with the marker, the names without a hint that
are `Any` (`snakehead check --report=types`) and the seconds of `check`.

| | names | `Any` without the pass | with it | s without | s with |
|---|---:|---:|---:|---:|---:|
| DeltaBlue | 389 | 147 | 129 | 1.37 | 1.60 |
| Havlak | 346 | 138 | 135 | 0.72 | 1.08 |
| Json | 164 | 21 | 16 | 0.63 | 0.75 |
| CD | 309 | 170 | 169 | 1.10 | 1.29 |
| Storage | 50 | 2 | 2 | 0.10 | 0.10 |
| Mandelbrot, NBody | 162 | 4 | 4 | 0.11 to 0.12 | 0.09 to 0.13 |
| Richards, Bounce, List, Permute, Queens, Sieve, Towers | 516 | 0 | 0 | | |

Those rules leave little for this pass on these programs. What stays `Any` in DeltaBlue and Havlak is almost
all names for which the sets give **no one type**: a container class of the program's own (`Vector`,
`Dictionary`) is used with several types of items, and without contexts its items are the join of all (section
7). Storage's two are a list of lists of lists, which no hint says.

Before those rules (0.4 as it was on 2026-12-25) the pass took NBody from 36 `Any`s to 12 and its instructions to
0.145 of what they were, Permute to 0.880, Queens to 0.911, Towers to 0.961; Richards and DeltaBlue stayed within
1%.

The programs of `tests/cases` with their hints taken out and the marker added (1,175): none is refused that was
not, none has more `Any`s, 209 change, and those have 4,815 `Any`s where they had 5,301. Of the 148 that have
names typed, built to C++ and run, 143 print what CPython prints, 4 differ from it with the pass and without it
alike, and one prints the count of a race, another at each run.

Where the solver has a type and the name stays an `Any`, the checker refuses it: it has no type for "one of these
classes" (section 8), and it refuses `x.f` of an `x` that may be None without a test.

## 5. The flows modelled

Assignments to names, attributes, items and slices, with unpacking; augmented assignments; calls of functions,
methods, classes (`__init__`), bound methods and class methods, with arguments by place and by name and with
defaults; `return`, and the None of a body that may come to its end; `super().name(...)`; properties and setters;
static and class methods; class attributes read through objects and classes; closures and `nonlocal`; lambdas;
conditional expressions, `and`/`or`; arithmetic of built-in types; list, set, dict and tuple displays;
comprehensions; indexing and slicing; `for` over lists, sets, dicts, tuples, strs and ranges; the methods of lists,
dicts, sets and strs; `len`, `min`, `max`, `sum`, `sorted`, `list`, `set`, `enumerate`, `zip`, `map`, `filter`,
`iter`, `next`, `reversed`, `type`, generators with `yield` and `yield from`, iteration by `__iter__` and `__next__` or by `__getitem__`;
`__getitem__` and `__setitem__` of a class where an index is, with what the index and the value hold there; with ints where something goes through
an object without an `__iter__` (a loop, `in`, `any`, `str.join` ...); with anything once an object of the class has left, or is in a place that
holds anything while such a place is indexed or gone through; with anything too where a text asks for a key (`"%(key)s" % o`), and for every
class of the program where a text that is not known, or says `[`, is formatted (`"{0.x[key]}".format(o)`);
`array.array`, whose typecode says for good whether its items are ints or floats, so that nothing put into one has to be followed;
operators and comparisons of objects by their methods, where `NotImplemented` hands on to the other operand's; the methods of
`bytes` and `bytearray`; `copy.copy` and `copy.deepcopy`, which give what they are given where no class of the program says how it is copied;
the object that an `except` clause names (one of the program's classes below the ones it lists, and `!E` for a built-in
exception E, which stands for those below it); `getattr` and `setattr` of a constant name, and those built-ins whose result is
one type; `del` of an attribute.

**Calls out of a table** (`Flow.call`, `Flow.call_fn`). `TABLE = {"lu": (bench_lu, 100), "sor": (bench_sor, 10, Grid)}`, then `args = TABLE[name]`
and `run(name, *args)`: the table's items are in the sets as any container's, so one that is stored into holds what is stored, and
one that goes where it is not followed holds anything. While it is known what it holds:

- A call `f(*t)` is looked at once for each tuple that `t` may be. One that gives a function more arguments than it takes, or not all it
  needs, is a TypeError and runs nothing, so it adds nothing.
- `*args` of a function is a tuple of its own for each place that calls it (and each tuple spread there). What the other parameters
  get in those calls is kept beside that tuple (`Paired`). `func(loops, *args)` in the function, or in one inside it, takes both from
  the same call: `bench_lu` is never given `Grid`. Only while nothing binds the names again.
- The table need not be one display. What counts is all that is ever put into it, wherever that is written: another name for it,
  `Final` or not, `TABLE[k] = ...`, `update`, a function that registers entries, a loop, a comprehension, `dict(...)`, `{**a, ...}`, `a | b`.
  It is not asked when an entry is put in: one that is stored after the calls counts for them too. `Final` and `__all__` tell nothing
  that the sets do not (`Final` lets the contents change).
- An entry that is a list (`[f, 1, 2]`) has no length of its own in the sets: `*entry` of it is anything, though `entry[1]` is known by its place (section 19).
- More than 64 tuples in one place (those of one long display are one: section 19), or an `*args` with a hint, are anything.
- The functions of a table have no one `Callable` that says them all. Each gets the hints of its own set: it is an `Any` in the table, and
  a call through that converts to its types. Functions that are in no tuple keep the rule of section 4.

**A name used again for something else** (`Flow.lone_values`): `args = parse(); ... args.name ...; args = TABLE[args.name]`. An
assignment whose value only the statements after it in its block read, up to the next assignment there, is not in the name's
set while the program is solved, and those statements read what it gave alone. It is put into the name's set at the end, which
is what a hint is made of. Not in a `try`, nor for a name that a function inside, another module or any other binding shares. For the object of
`x.name` and for `*x` alone, a name of several types is what the last assignment before it in the block gave, without that condition on what follows.

**Tests** (`Flow.cond`). A read of a local under a test holds what the test lets through: `x is None` and
`x is not None`; `x` alone, which is no None where it is true; `isinstance(x, C)` with a class of the program, a
built-in type or a tuple of them, where an object of a class that is not followed may be an instance of anything;
`not`, `and`, `or`; the branches of a conditional expression and the later operands of `and` and `or` (and `a or
b` gives no None of `a`). It holds in the body of the `if` or the `while`, and after an `if` whose body leaves
(`return`, `raise`, `continue`, `break`) under the other side; and after a statement that begins with `x.name`,
`x` is no None. Always only up to the statement that assigns the name: before a statement with bodies that
assigns it anywhere inside (a later round of a loop comes before), after any other. Only of a local of the
function itself that no function inside it binds; not in a generator expression, which runs later. The set of
the name itself stays whole: what is narrower is what is assigned, passed and returned under the test.
`tests/flow/shape_tests.py` says which sets must be narrow.

## 6. The tests

- **Against CPython** (`tests/flow_test.py`). A recorder runs a program under CPython and notes the type of every
  parameter, result, local, field and module variable it sees; `SNAKEHEAD_FLOW_SHOW=1` prints the solver's sets by
  the same names; no recorded type may be outside its set. Over `tests/cases`, `tests/corpus` and the programs of
  are-we-fast-yet. A recorded run sees fewer types than the solver allows, so the test finds a flow that is
  missing and never a set that is too wide.
- **Random programs** (`tests/flow_tables_random_test.py`): tables called through `*args`, stored into or not, and names used again in
  random loops, branches and `try`, on the VM against CPython.
- **Order**: the definitions of a program shuffled give the same sets.
- **No program slower or refused**: the tests of dynamic code and of inference as they are; the count of names
  that are `Any` (`check --report=types`) with the pass and without it.

## 7. Objects kept apart by the place that makes them

A class of the program used as a container (`Vector`, `Dictionary`, a set over a vector) holds, in one solving,
the join of everything any of its objects is given, and so does every name that takes an item out. So the solver
runs twice. The first run is as above. From it are chosen (`Flow.choose`): the classes a field of which holds
values of several types, itself or in the list, dict, set or tuple it holds; the classes whose methods make
objects of those; and the functions outside a class that make such an object and give it back (`vector_with`).
In the second run an object of a chosen class has a **context**: the place of the call that made it, and the
place that made the object whose method the call is in (two levels, as measured: a third gave the same sets).

- A **method** is looked at once for each context of its object (`Flow.inst`), a chosen function once for each
  place that calls it; the lists, dicts, sets and tuples that such a copy makes are the copy's own, so
  `self._storage = [None] * n` is one list for each vector.
- **Context 0** of a class, and the place itself of a copy's list, stand for whichever of them: what is read there
  is what any of them holds, and what is stored there any of them may hold. The methods that the runtime calls
  of itself, an object that came back from where it was not followed, and whatever is over the caps (1,024
  contexts, 48 of one class; 16 members of a set, which are then taken as whichever) are of context 0.
  What whichever holds as anything, each holds as anything, and the other way.
- The sets are then **merged by the names of the program** (`Flow.project`): a function's over its copies, a field's
  over the contexts of its class. A field of the container itself stays wide, as it is; the names around it are
  not.
- A second run that takes more than twelve times the first is given up, and the first run's sets stand.
  `SNAKEHEAD_FLOW_CONTEXTS=off` makes one run.

Measured, the sets of every name (one type / one type or None / several / anything), one run and two:

| | one run | two runs | classes kept apart, copies of functions | seconds, both runs |
|---|---|---|---|---:|
| Havlak | 284 / 4 / 3 / 206 | 375 / 66 / 12 / 11 | 15, 143 | 0.012 |
| CD | 284 / 31 / 1 / 154 | 360 / 50 / 37 / 21 | 13, 151 | 0.018 |
| DeltaBlue | 360 / 48 / 82 / 19 | 368 / 77 / 57 / 7 | 13, 262 | 0.016 |
| Json | 231 / 3 / 14 / 20 | 242 / 3 / 14 / 7 | 5, 39 | 0.005 |
| Richards | 219 / 53 / 17 / 7 | 226 / 53 / 10 / 7 | 3, 35 | 0.005 |

And what the object of an attribute or of a method call can be, which is what a test of the class where it is
used needs (`Flow.receiver`, by the module and the object's place; one type / one or None / two to four / more /
anything):

| | one run | two runs |
|---|---|---|
| Havlak | 200 / 0 / 0 / 0 / 149 | 299 / 35 / 8 / 0 / 4 |
| CD | 197 / 101 / 0 / 0 / 116 | 269 / 109 / 33 / 0 / 3 |
| DeltaBlue | 257 / 46 / 77 / 22 / 8 | 260 / 65 / 82 / 0 / 3 |
| Json | 236 / 0 / 0 / 7 / 10 | 241 / 0 / 0 / 7 / 3 |
| Richards | 116 / 19 / 21 / 0 / 3 | 122 / 19 / 15 / 0 / 3 |

The largest programs of the tests (1,300 to 1,600 lines) take 0.001 to 0.009 s for both runs. The test against
CPython holds with two runs (section 6), and `tests/flow/shape_apart.py` says which sets must be narrow. (The
figures are with the tests of section 5.)

**The hints are still those of the first run.** The second run's sets were tried as hints, also for a name that is
an `Any` only for what it is given (`n = nodes.at(i)`) and with the hint tested as a written one is: the checker
took few (Havlak 135 `Any`s to 129, Json 16 to 10, DeltaBlue none, and then none of the first run's either), and
Havlak's instructions were the same to 0.1%. Four of its rules stand in the way, each right as it is today: an
`Any` given to a name whose type no hint of the source gives is an error; a function with typed parameters given
to an `Any` (`vector.for_each(each)`) is one; a `list[Any]` is no `list[T]`; and a field of a class is not known
before a call fills its `__init__`'s parameters. That way was taken out again. A name's hint is the wrong carrier
for these programs: the values come out of a container as `Any`s, and what is known is the class **where the value
is used**.

**The test of the class at a use, steered by the sets**, was built and taken out again. The tests of
[dynamic-speed.md](dynamic-speed.md), section 4, ask for the classes that have the name, and for none where more
than three lines of classes have it (`size`, `at`, `next`). With `Flow.receiver_classes` only the lines of the
classes that the object at that place can be of were asked for: the same tests in the same form, fewer of them,
and some where there were none; a value of another class went the general way. Measured, instructions of one
iteration with and without:

| | uses of an `Any` by a name | the object known | fewer classes asked for | instructions |
|---|---:|---:|---:|---:|
| Havlak | 92 | 58 | 13 | 0.997 |
| DeltaBlue | 108 | 66 | 10 | 0.989 |
| CD | 523 | 386 | 69 | 0.977 |
| Json | 14 | 14 | 0 | the same program |
| richards of pyperformance | 5 | 5 | 3 | 0.999 |
| chaos of pyperformance | 28 | 16 | 0 | the same program |

In time nothing beyond the noise. Two per cent of one program does not pay for a second way to choose the tests;
`Flow.receiver` and `Flow.receiver_classes` stay, for what may ask them next.

That is little, and the reason is in where the instructions are. By function (cachegrind, two iterations, built
with symbols), as shares of the whole:

| | Havlak | DeltaBlue | Storage |
|---|---:|---:|---:|
| the collector and allocation | 25.3% | 13.7% | 53.4% |
| `is` and `is not` of two `Any`s, and the other operations by number | 10.3% | 21.8% | 0 |
| a list inside an `Any`: an object stored into an item, `len` | 7.1% | 2.8% | 16.2% |
| arithmetic and comparison of `Any`s | 6.7% | 0 | 0 |
| the look-up by name at a use | 2.7% | 7.8% | 0 |
| functions given as values (`for_each(fn)`) and their boxes | 5.8% | 9.0% | 0 |
| the program's own functions | 34.9% | 44.7% | 29.9% |

- `a is b` of two `Any`s is the general operation: `dyn::run(Op(21), "", {a, b})`, the evaluator's switch, the
  object that `is` compares looked for twice out of line, a boxed bool. `it is obj` and `self.key is key` of the
  container classes are a fifth of DeltaBlue.
- The store of an item into a list in an `Any` is inline for an int or a float alone; an object goes the long way
  (`setitem_other`). That is Storage's 16%.
- The look-up by name is all that a test of the class can take away.

None of these needs the sets: a test of the tag in the runtime's own inline path costs what a test steered by the
solver costs. Giving `Vector._storage` and `Dictionary._buckets` the hint `list[Any]` by hand did not help either
(10% more instructions). So for these programs what a place holds is known, and the cost is in what holds it.

## 8. What comes next

1. The rest of the solver: tests of attributes (`self.x is not None`), which need to know what a call between
   the test and the use may store; `x.name` letting through only the classes that answer the name; lists, dicts,
   sets and tuples that meet in one place as one group; generators; exceptions to the clauses that catch them;
   special methods; the library functions that call back.
2. A function given to a parameter that is an `Any` (`vector.for_each(each)`), for the inference of dynamic code. Each
   call of `for_each` makes the closure and then a box for it (2 to 2.5% of Havlak and of DeltaBlue), and each item
   is called through the box. `Vector.has_some(fn)` beside it is a `fn<Any(Any)>` and has neither: its callers all
   give functions of `Any`s. The rule that would do the same for `for_each`: a parameter that is only ever called,
   with `Any`s, and only ever given functions, is a function of `Any`s; a function with typed parameters given to it
   is wrapped once where it is made, and the wrapper tests and unboxes as the box does today. The call itself is
   no cost worth a mend of its own: its frames are under 0.1% of either program, and what the profile shows under
   the closures' names is their bodies.
3. Closed sets of classes in the checker and in the C++: the base pointer and tests of the class, a
   field that every member has with one type read through the base, at most four versions of what follows a
   test. A set over the cap is an `Any`, as today. Classes used as containers are not split into generic ones:
   measured, that was slower.
4. Fields in a program that imports `argparse`: done, section 21.
5. **For 0.5: a starred target that takes values of many kinds.** `tests/vm/cases/dynamic_star_objects.py` loses every type since `f, *args = t`
   is followed into `f(*args)`: 43 of its 44 names without hints are `Any`s, 27 before, for the error "25:5: an Any value where only int was seen"
   (`Loud.__getitem__`, which overrides `Seq`'s and gives a tuple). Its results are right; it is only slower. The program gives lists, tuples, a str,
   a generator, a dict and objects of its own to the same `a, *b, c = v`. Which part of the change does it is not looked into.

## 9. The solver first

The first load is that of an ordinary program, without hints of the solver's: a program that passes it is the same with
the marker as without, which SPEC.md 3.2 says and `tests/marker_test.py` holds. The solver runs in it too. Where the load does not
pass, nothing of it is kept, and in the next one every name for which the solver has one type gets that hint at once, and the inference finds the rest. The checker judges as ever. A
hinted name that an error or an `Any` reaches loses its hint in the next load (one that is an `Any` at the end is tried
once more, as in section 4). A program that ends with every name of a module an `Any` is loaded again in today's order.
`SNAKEHEAD_FLOW_WAVES=N`: today's order after N loads that took hints away. Where the solver has too few hints for
this order (`Flow.worth`), today's order goes on from the first load, which is the same in both.

**Measured** (2026-12-26) without section 10, same compiler, the order of section 4 ("today's" below) and this one ("turned"),
when the hints were in the first load already. Seconds are `check`'s user time.

| programs | loads | seconds | names left `Any` |
|---|---|---|---|
| are-we-fast-yet, 14 | 115, 178 | 4.9, 6.1 | 454, 424 of 1,933 |
| pyperformance, 5 (its deltablue has a base class `list`, refused in both) | 37, 51 | 2.1, 2.7 | 61, 99 of 395 |
| `tests/cases/dyn*.py`, 207 | 1,412, 1,530 | 56, 54 | 10,028, 10,004 of 11,844 |
| a program that imports `json`; `re`; `argparse` | 1, 1 each | 0.2; 0.5; 2.3, no difference | the same |
| duum | 29, 29 | 9.8, 12.0 | the same: the solver does not run |

- Better: List, Mandelbrot and NBody pass in one load in place of three; CD, Havlak and Json need fewer loads and end
  with fewer `Any`s. Worse: Richards 4 loads to 30, DeltaBlue 36 to 88 (both end in today's order), pyperformance's
  richards 10 `Any`s to 47. A limit on the waves (0, 1, 2, 3, 6) makes neither suite cheaper than today's order.
- Instructions an iteration: CD 92.8M to 89.9M, Json 120.4M to 115.9M, NBody 244.8M to 237.6M, Havlak 5,176M to
  5,151M, Mandelbrot the same.
- No program ran otherwise than under CPython (`corpus_test.py`, the dynamic and flow cases). One that compiles today was
  refused (`numeric_class.py` with the marker). Since then a program that the turned order refuses is loaded in today's.

**Why it did not pay by itself.** The solver mostly has the type, and the checker cannot use it. Of are-we-fast-yet's 3,061
sets 59 are open and 112 hold two to four types, yet 454 names end as `Any`s. One name without a type gives its `Any` to a
hinted one, "an Any value where only T was seen", and the hints go in waves, one load each. Today's order lets the
`Any`s spread first and tries the hints together, which is why it needs fewer loads.

**What keeps today's inference**, in the order of what hangs on it:

1. An `Any` that meets a name with the solver's type. The set is an upper bound, so the value is of that type: the checker
   could convert it there, with the test that such a conversion has, in place of refusing the hint. This is a rule of the
   checker and not of the solver; in both Richards nearly every wave is this error, the other programs were not counted. Its gain is not
   measured.
2. Programs that the solver leaves alone: those that compute a name themselves, 23 of 245 cases. A program that imports
   `argparse`, `copy`, `dataclasses`, `tempfile` or `configparser` was among them, as the module's own code computes names. That code
   was read: `argparse` does it for the namespace, which is its own object unless the program gives it one, `copy` for
   what it copies, `dataclasses` for objects of decorated classes, which are not followed anyway, and the last two only have parameters
   called `dir` and `vars` (`Flow.own_names`). duum's first
   load ends before the solver's turn, as it reads a name that a module has not (`uno.mus_play`, asked for with `hasattr`): section 11.
3. Two to four types in one set (112 names of are-we-fast-yet, 197 of the tests' shapes and pyperformance, 237 of the
   cases): section 8, item 3.
4. What the solver does not follow: a value given to code that is not followed, and what that code may then call (about 1,090 names
   in 124 of 207 cases when it was counted): the library's functions that call back, `with`, decorators, a rule each. Generators and
   `yield` (131 names in 25 programs), written hints of containers (83 in 16), built-in exceptions (about 100), `bytearray` (35 in 11)
   and the methods of operators and comparisons (17 in 9) are followed since: section 11.

**What could go, and when.** Nothing before item 1: `Anys` is what makes a program pass that the checker refuses, and
the turned order used it on every program but the simplest. After items 1 and 2 the tries of section 4 (`typed_more`, the
blame and the second chance) have no work left. `Infer` itself can only go when every program is solved, those with
a host, `modules` in `[exports]` and loaded modules too, for which the solver has no whole program to look at; it also serves
code without the marker. That is not near.

## 10. An `Any` that the solver knows

This is item 1 of section 9. The solver keeps what each expression gives, by its place
in the source. Where the checker would refuse "an Any value where only T was seen" and make the name an `Any`, it now asks
whether the solver has proved that this expression gives a T and nothing else, and then reads the `Any` as a T.

- **Which types**: `int`, `float`, `bool`, `str`, `bytes`, an object of a class of the program, such an object or `None`.
  Not lists, dicts, sets and tuples: reading one as a typed one makes a copy, and a change to it would be lost.
- **The test when it runs** is exact and gives the value itself. An `int` is not taken for a `float` nor a `bool` for an `int`, which the
  conversion for written hints does (`1` becomes `1.0`). If the proof were wrong, the program would end in a TypeError
  ("expected int, got float") where CPython goes on. It would never go on with another value. In a program with Enums the read
  of an int takes an `IntEnum`'s member for its int, and that of a str a `StrEnum`'s, so there the value's type is tested first
  (`builtin:exact`).
- **What the proof rests on** is each rule of the solver for a built-in, a method and an operator. One that forgets a value it
  may give back (the start of `sum`, the default of `next`, what the callable of `iter(f, end)` gives, `round(x, None)`, `True & True`, a
  property that `hasattr` asks) was a hint too narrow before, which the checker refused, and is a TypeError now. So a call
  with a keyword or a number of arguments that the rule does not know is anything. `tests/flow_random_test.py` writes programs of such
  calls and compares them with CPython; `tests/cases/dynamic_flow_proofs.py` has those that were wrong.
- **A name that `:=` binds** anywhere in a function is not narrowed by a test in it: `x is not None and ((x := x.next) is None or f(x))`.

**Measured** (2026-12-26), the order of section 4 and sections 9 and 10 together:

| programs | loads | seconds of `check` | names left `Any` |
|---|---|---|---|
| are-we-fast-yet, 14 | 115, 89 | 4.6, 3.5 | 454, 405 of 1,934 |
| pyperformance, 5 | 37, 34 | 2.1, 1.9 | 61, 51 of 395 |
| `tests/flow`, the shapes without hints, 44 | 299, 313 | 3.8, 3.7 | 950, 926 of 1,466 |
| `tests/cases/dyn*.py`, 219 | 1,460, 1,760 | 47, 49 | 10,629, 10,550 of 12,592 |
| programs that import `json`, `re`, `argparse`; duum | the same | the same | the same: section 9, item 2 |

| instructions | today | both | |
|---|---|---|---|
| CD | 89.9M | 80.4M | -11% |
| Json | 124.4M | 116.1M | -7% |
| NBody | 242.8M | 235.5M | -3% |
| DeltaBlue | 986.8M | 969.7M | -2% |
| Richards | 17.8M | 17.6M | -1% |
| Havlak | 5,187M | 5,146M | -1% |
| pyperformance's richards | 23.6M | 21.6M | -8% |
| its chaos | 89.5M | 88.3M | -1% |
| its nqueens | 516.3M | 518.9M | +1% |
| its fannkuch | 513.9M | 526.4M | +2% |

- **The conversion alone** does little (454 `Any`s to 443, loads 115 to 114): in today's order the `Any`s have spread before
  the solver's types are there. It is what the turned order lacked: its waves are gone. DeltaBlue takes 22 loads where section 9
  had 88, pyperformance's richards 6 where it had 20.
- **`_NO_WORK = None`** cost Richards six times its instructions at first, with four names left `Any`. With every other name hinted, nothing
  tells the inference the type of a variable that is `None` alone, so it was an `Any` in every comparison. It has the hint `None`
  now, and `x == _NO_WORK` is a test of identity where no class has an `__eq__`. So the count of `Any`s does not tell the speed: one name
  in a loop weighs more than fifty beside it.

**What it costs**: nqueens and fannkuch lose a little (fannkuch has two names more as `Any`s), and a small program that is no ordinary one
takes a load more; one that is given up (every name of a module an `Any` at the end) takes its loads twice.
The programs that the solver leaves alone (section 9, item 2) are as before.

## 11. What is followed since

The rules of section 3 for generators, iteration, operators, comparisons, exceptions, `bytearray` and written hints of containers, and
programs that import `argparse` and the like. A function that iterates its own objects or adds its own vectors keeps its types: in
`tests/flow/shape_wider.py` every name has one, where 0.4 before had the generators' items, the operators'
arguments and the fields they reach as `Any`s.

- **A parameter of an operator's method** was an `Any` in every program that is no ordinary one, as a dynamic operator calls the method
  with whatever it meets. It has the solver's type now (`Anys.flow_operand`): the solver saw every operand, and the dynamic call converts to it.
  A loop that adds and scales vectors which a generator gives takes 261M instructions in place of 376M.
- **A base class's method that nothing calls** made its overrides `Any`s in the turned order: with a hint of their own they no
  longer took their types from its body, and an override agrees with what it overrides. It has the types of its
  overrides now, where the program has any `Any` at all (`Flow.overrides`).
- **`type(x).__name__` and `type(x) is C`** only name the class. Any other `type(x)` of what may be anything may be called to make an object.

**duum.** A read of a module's name that is not there ends the load of an ordinary program. In the first load of a program with the marker it
is noted, the tree gets what dynamic code has there (an AttributeError when it runs), the solver has its turn, and the load ends for it
then (`Front.absent_read`). Four rules of the turned order had to change for a program of that size, each for all programs:

- An error about an `Any` and a name with the solver's hint took the hint from the name only if the step had no other name. With an `Any` in it that was one
  already, the error came again in every load until every name was one. The hint goes now when nothing else is left (`Anys.hints_too`).
- After 30 loads an error made every name of its function an `Any`. With the hints that is after 60: more `Any`s made more errors.
- Functions that nothing calls are looked at beside other errors, not in a load of their own; after 30 loads no names are tried again at the end.
- A loop gets its typed copy ([dynamic-speed.md](dynamic-speed.md), 5) also for a name that the solver has no type for. Such a name is an `Any` by what the inference
  finds and not in the set of `Any`s. Without this duum ran at 0.58 of its speed, with 350 `Any`s fewer: the count of `Any`s does not tell the speed.

| duum | 0.4 before | now |
|---|---|---|
| names left `Any` | 969 | 617 |
| loads | 31 | 30 |
| the compiler alone (`cpp`), user seconds, the fastest of twelve | 11.6 | 11.5 |
| frames a second, the fastest of three, in two measurements | 330, 332 | 367, 345 |

The pictures and the state of 1,200 frames and 54 views are CPython's. By stage, before the last of the mends below, medians of three: the inference 0.7 seconds more (54 checks of the program in as many loads, 48 before: more types known make more
rounds), the analyses and the optimiser 0.3 and the solver 0.15; the parsing 0.6 less, as each load no longer parses again what it had parsed (the
marker's comment, build files of cffi, strs that may be hints) and `Early_reads` looks at each method once. A load that ends at one error and has found new attributes to declare
(`Late_fields`) no longer needs a load for these alone, which ended at the same error. To do so after any errors would save two loads and leave 809 names `Any`.

**Measured** (2026-12-27), 0.4 before and after, loads, user seconds of `check` and names left `Any`:

| programs | loads | seconds | names left `Any` |
|---|---|---|---|
| are-we-fast-yet, 14 | 89, 90 | 3.1, 3.2 | 405, 395 of 1,926 |
| pyperformance, 5 | 34, 34 | 1.5, 1.4 | 51, 51 of 395 |
| `tests/flow`, the shapes without hints, 44 | 313, 321 | 3.0, 3.1 | 926, 928 of 1,467 |
| `tests/cases/dyn*.py`, 244 | 1,763, 1,779 | 35, 37 | 10,566, 10,538 of 12,654 |
| programs that import `argparse`; `json` and `re` and `argparse` | the same | the same | the same; solved now |

Instructions an iteration: Json, NBody and Richards the same to a thousandth, DeltaBlue -0.2%, Havlak -0.3 to -1.0%. CD varies between -2% and +3%
from one build to the next, so nothing can be said of it.

**When the turned order is not tried.** Where the solver has a hint for less than 30 of 100 names, or for less than half of them and for fewer
than ten, the turned order ended as the present one in nearly every program, whose loads came on top. The present order is taken at once
then (`Flow.worth`). It costs two names of 9,500 more as `Any`s. `dynamic_paths_files.py`, which is solved
only now, takes 19 loads (29 without this rule, 14 while it was not solved).

The measured suites use few of these constructs, so they gain little. The library's functions that call back and closed sets of two
to four types stay the larger part (section 8).

## 12. Two kinds of one name, apart

An operation that is written once for two kinds of value has one type for both, which is an `Any`. Where the solver sees which
kind each place has, the program is written with two names instead, and loaded again (`Semantic.Apart`; the solver then runs
on the program so written):

- **`__getitem__` and `__setitem__` that ask `isinstance(i, tuple)`** (`m[x, y]` an item, `m[i]` a row): the method is for one of the
  two, the one that the related classes' methods without the test take, and a copy for the other, each without the test. An index whose
  kind is known calls the one for it. `m[i], m[j] = m[j], m[i]` puts its values into names of its own first, then stores in order.
- **A field that a class and one below it fill with values of two types** (an array, a list of arrays), each read and set by
  code whose objects are of one of the two: two fields. Objects of two classes are one type here, as they meet in a class above both.

A set is an upper bound, so this is what every run does. All of a name stays as it is written where one place of it is not sure: an index
or an object of either kind or of any; an object without an `__iter__` that something goes through (by ints, which no place writes),
where the ints' method would be the copy; the method called by its name; `m[i] += x` of the copy's kind; an attribute that the program or a
standard module names in another way (a class pattern's `B(data=x)`, a text such as `"{0.data}"`, a class's hint, `__match_args__`), or that an
object may be without, whose error would say another name. A branch is not taken out of a method where the text of a function says more than what it does:
a name that this branch alone makes the function's own and the rest reads, a `global`, a yield; nor where `tuple` or `isinstance` is not the built-in all
through the module. A place in code that runs for which the solver has no set counts as not sure. The rewriting counts what it changes: with a place that was decided on
and not met again, the program is loaded with nothing apart. Where the inference then has an `Any` for an object that the solver knew
(`Class_consts.Together`), it is loaded from the start with the classes of that place as they are written and the others still apart (at most three times;
`Apart.refused`); where the solver's hints are given up for the program so written, with nothing apart. `SNAKEHEAD_APART=0` is without it, `SNAKEHEAD_DYNAMIC_WHY=1` says
what was put apart. A traceback, an error and `--report=types` have the names as they are written, but for a field's in the last.

**What it gives** (pyperformance's scimark, a Xeon at 2.3 GHz, clang, ms a call; the first column has the shortest ways of dynamic code for them, but none of these types):

| | before | with arrays and what an index calls | with the two apart too |
|---|---:|---:|---:|
| lu | 8.2 | 8.2 | 2.5 |
| sor | 21 | 20 | 3.1 |
| monte_carlo | 14.4 | 4.9 | 4.8 |
| sparse_mat_mult | 0.51 | 0.24 | 0.24 |
| fft | 17.5 | 16.9 | 16.8 |

**What no run comes to is no place** (`Semantic.Unreached`, before the types are looked for; of a program that is seen whole and computes no name):

- **A table that nothing reads** (`BENCHMARKS = {"sor": (bench_sor, 100, Grid)}` at the top of a module whose main calls `bench_sor` itself) is None. What it
  names would be a value that anything may call. Only a display of constants and of functions and classes defined above it, whose name nothing mentions.
- **The methods of a class that is only a base**, each of which every class below has anew, raise. What they do with a field (`self.data[i] = v` of a base over
  an array, `self.data[j][i] = v` of the class below it) would give the field two types. A class whose name is anywhere but among bases, a method that `super()` calls and
  `__init__` stay as they are.

**What no call comes to by the sets** (`Semantic.Apart.idle_defs`, after the first solving). `Unreached` goes by names, and a program may say the name of a method
that it never calls: `lu.copy_data_from(A)` of another class, `if data is not None: self.setup(data)` where no call gives any data. Such a body was checked as one that
anything may call: what it stores was an `Any`, and with it the field or the parameter that it stores to. That alone made every loop of scimark's sor and lu dynamic code's
where the file's benchmarks are called by their names. A function or method of dynamic code that the solver has not reached, in neither of its two states, and that stores into an
attribute or an item raises now, as the methods above do; its docstring and parameters stay. Not a special method, a generator, one with a decorator or a `global`, or one that is a value
somewhere. For the solver a side of `if x is None` or `if x is not None` that none of the values of the local x goes to is not come to (`Flow.settled`).

**`f, *args = TABLE[name]`, then `f(n, *args)`** (`Flow.only_spread`). A starred target takes a list, whose items were anything, and what it was given had left. The list has the items of what it is made of
now. Where nothing sees it but calls that spread it, and one statement binds it, it is followed as the tuple of the items it was made of, each with its own type, and `f`, bound by the
same statement, is the function of the same entry (the rule for `args = TABLE[name]; f(*args)`). No hint and no proof is made of that tuple: the program has a list.

Scimark with pyperformance's arguments, ms a call, the fastest (2026-12-31, clang 18, `--release`; the ways to call: by name, `run(name, *TABLE[key])`, `f, *args = TABLE[key]` in a function, the same at the module's top):

| | by name, before | by name | `*TABLE[key]` | `f, *args` before | `f, *args` | at the top | PyPy 7.3.23 |
|---|---:|---:|---:|---:|---:|---:|---:|
| sor | 5.64 | 0.29 | 0.30 | 17.5 | 0.28 | 0.32 | 0.43 to 0.49 |
| lu | 5.25 | 0.25 | 0.23 | 9.96 | 0.27 | 0.29 | 0.58 to 0.70 |

`tests/table_calls_test.py` looks for the quick copies in the C++ of each way; `tests/cases/dynamic_idle_methods.py`, `dynamic_star_targets.py`, `tests/flow/shape_star_targets.py`.

`tests/index_apart_random_test.py` runs random families of such classes against CPython; `tests/cases/dynamic_unread_table.py`, `dynamic_replaced_methods_of_base.py`.

## 13. A name that holds an int or a float

Where the solver's set is an int and a float and nothing else, the hint is `int | float`, the union of SPEC.md 3.2, in place of
none. In dynamic code a union that a hint writes has the same arithmetic; typed code refuses it as before (SPEC.md 8.1, item 23). `SNAKEHEAD_NUMBERS=0` is without the hints of the solver.

- **An int stays an int.** With a float beside it the result of `+ - * // %` is a float; of two that may be ints it is an
  `int | float`; `/` gives a float; `**` an `int | float` where the exponent is a constant that is not negative, and is dynamic
  code's operation otherwise.
- **In the tree** an operation is dynamic code's on the two boxed, read as the type it is known to have (`Types.known_as`), so the VM
  runs what it ran. The lowering to C++ puts `snakehead::num`'s in its place (`Lexpr.number_operation`, dynamic.hpp): two
  floats first, inline; then a float beside what the compiler knows for an int (`1 - x`); the rest, big ints and errors, out of line.
- **An `Any` read as one** is tested for the two types; another value is a TypeError.

What had to be followed before a set was one of numbers, since one open parameter opens the fields it reaches:

- `__call__` of an object, where the object is called; it was open to anything once an object of the class was made.
- `**kwargs`: one dict for each function, with what each name is given (`kw.get("size", 1)`), and `f(**kwargs)` that passes it on.
- `f(*t)` of a tuple, by its items; `math.pi` and other constants of a standard module.
- A default that no call takes and whose type the parameter has not (`x=0` of a float) is left out of the def; a call that would take it
  is an error where it is checked, and the name an `Any` again.
- What a function that nothing reaches gives is read as the type that is wanted, with the test when it runs.

The same holds of other sets of a few types:

- Objects of up to four classes with no class above them all: their union, `Vector | Point`. A method or a field is the one of the member
  held; a member that has none is dynamic code's call, with CPython's error.
- Tuples of one length: a tuple of what each place holds, so `(0, 0)` and `(0.5, 1.5)` are `tuple[int | float, int | float]`. A tuple of
  floats becomes one as a copy, where the program asks for no tuple's identity.
- An `int | float` that may be None too is a number where it is used as one; None is the TypeError of dynamic code.

And `a op b` of dynamic code is a direct call of the method where that is all it can be (`Check.calls_own_operator`): the classes a and b may
be of are the program's, no method in reach says NotImplemented or gives an Any, and b's classes have no reflected one.

**What the collector sees**: a union's slot is copied whole and traced by the member it holds, as every union's was; a big int in it is
an edge as in an int. An operation of `snakehead::num` that may allocate ends with a safe point of its own, its result in a root, so it
counts as an operation of dynamic code does (`Shadow.is_dyn_operation`), and none is written after it. No check was left out for the unions.

**Measured** (2026-12-28, a Xeon at 2.3 GHz, clang 18, ms a call, before and after in the same turns): pyperformance's chaos 4.7 to 2.5 (the solver's
part alone: 3.4; PyPy 3.11: 6.5), its raytrace 31.8 to 25.3 (PyPy: 11). What is left in raytrace is the objects it makes and the
roots of its functions more than its numbers; the `Point - Point` that is always a Vector was a `Vector | Point` to the solver (section 16).

Tests: `tests/cases/dynamic_int_or_float.py`, `dynamic_int_or_float_more.py`, `dynamic_class_unions.py`, `union_numbers.py`; `tests/flow/shape_keywords.py`.

## 14. `Any` as a hint

In dynamic code a name whose hint is `Any` (a parameter, a result, a local, a field, a module's variable) is one without a hint to the
inference, where the program is seen whole, is no ordinary one, and does not ask for its hints when it runs (`Bare_hints`, as a `list`
with no arguments is). Where no type is found the name is the `Any` that it says. So are `list[Any]`, `set[Any]`,
`tuple[Any, ...]`, `dict[str, Any]` and `dict[Any, Any]`, where the module imports `Any`: a list that is only ever given ints is a `list[int]` under each of its
names, and one that is not stays as it is written. `SNAKEHEAD_ANY_HINTS=0` is without this.

**What compiles does not change**: the program is loaded as it is written first, and its errors and warnings are those; only one that passes is
loaded again without the hints (`Front.load_program`), and as it is written once more should that fail. So `check` of such a program takes
about twice as long (raytrace with every name an `Any`: 1.2 s, 2.2 s). Only a program whose own source has such a hint: the passes write `Any` hints
too (`Network_names`), for which alone nothing is loaded again (`Bare_hints.writes_any`; `std_urllib_request.py` took 15.3 s and 302 MB for the C++
that it has in 9.1 s and 238 MB).

**Measured** (2026-12-28, a Xeon at 2.3 GHz, clang 18, ms a call): with `Any` for every parameter and result, pyperformance's chaos 6.9 to 2.6 and its
raytrace 56.5 to 25.0, the figures of the programs without hints.

(2026-12-30, clang 18, a loop that adds a list's ints, and one that looks them up in a dict, ms:) hinted `list[Any]` 69.7 to 16.2 and `dict[str, Any]` 70.7 to 31.4,
the figures of `list[int]` and `dict[str, int]`.

Tests: `tests/cases/dynamic_any_hints.py`, `dynamic_any_items.py`.

## 15. What comes out of a class below `list`

A class of dynamic code below `list` holds its list in a field (`stdlib/_dyn_bases.py`), a list of Anys whatever is put in. What kept its items'
types from the names around it, and what is done now:

- **The solver takes an object of such a class for a list** (`Flow.below_list`), whose items are one place for each context of the class (section 7), so a
  list of variables and one of constraints are two. A class with a special method or a list's method of its own is not followed, as before.
- **The hints of names use the sets with contexts too**, where those without have no one type (`Flow.apart_hint_of`). This is what section 7 tried and
  took out again; since section 10 the `Any` that comes out of a container is read as the proved type. No union of classes that nothing joins is
  taken this way: to test which member an `Any` is cost CD and Havlak more than the `Any`, 6% and 16%.
- **A name with no assignment of its own to hang a hint on**, a for's variable and a name in a tuple of targets (`prev, first = None, None`), asks the
  solver where it is declared (`Types.target_objects`): the class of all that it ever holds.
- **A local that may be read before it is assigned keeps its type**, with the flag that a local with a written hint has (`Unset_locals`). Only one
  that stays an `Any` needs to be declared as one.
- **`len(xs)`, a loop, `xs[i]` of an int, `append` and `pop`** go to the list that the object holds, with no call between (`Check.held_list`), where no class of
  its line has another method for them, in its body or stored later.
- **A method that the static class has not** (`c.execute()` of a `Constraint` that is one of four below it) asks for up to four classes, those below the static one
  alone (`Known_classes.families`): three was the limit, over the whole program.
- **A number that a class holds** and is read by the class's name (`Direction.FORWARD`) is an int or a float where that is proved.

In C++ the read of an `int | None` and of an int in a program with Enums tests the value's type in place; both went through the evaluator.

**Measured** (2026-12-28, a Xeon at 2.3 GHz, clang 18, ms, before and after in the same turns): pyperformance's deltablue 1.07 to 0.23 (PyPy 3.11: 0.29 to
0.52 from run to run), are-we-fast-yet's CD 66 to 42 (PyPy: 113) and Havlak 404 to 384 (PyPy: 470 to 570); the others of both within 2%.

Tests: `tests/flow/shape_below_list.py`, `tests/cases/dynamic_below_list_direct.py`, `dynamic_target_types.py`, `dynamic_unset_typed.py`.

## 16. An `if` that asks an object what it is

`if other.is_point():`, where each class answers with `return True` or `return False` and no more, is a test of the class. The solver
looks at a side of such an `if` only where some object of `other`'s set gives that answer (`Flow.settled`), and at what follows
`if x.is_point(): return ...` only where one comes past it. So `Point - Point` is a Vector where every `other` is a Point.

- **What counts**: a call without arguments whose name finds in every class of the set a method of one constant, and nothing stored over
  it: a field of the object, an attribute of the class. Another answer in reach, or a set that may hold anything, and both sides are looked at. None has no such
  method, so it comes to neither. The set grows as the program is solved, and a side once looked at stays so.
- **The side that nothing comes to stays in the program.** Its `return Point(...)` where the result is a Vector is read as a Vector with the test
  that dynamic code has (`Types.never_comes`), as in a function that nothing reaches: a fault of the solver would be a TypeError, no wrong value.
- **A number that may be None** (`int | float | None`) and is only used in arithmetic keeps that type: like the `int | float`, it is boxed in the tree
  alone (`Flow.only_boxed`).

**Measured** (2026-12-30, a cloud machine, clang 18, ms a call): pyperformance's raytrace 28.4 to 21.7 (PyPy 3.11: 9 to 11). No name of its
inner functions is an `Any` now but the results of `baseColourAt`. What is left is written for each operation on an `int | float`: its root, and the test for an exception.

Tests: `tests/flow/shape_answers.py`, `tests/cases/dynamic_class_answers.py`.

## 17. A name of a few types

A name of dynamic code that holds an `int` here and a `str` there was an `Any`, and so was whatever was given its value. It is a union now:

- **The hint** of a set of two to four of `int`, `float`, `bool`, `str`, `bytes`, `None` and the program's classes is their union (`Flow.members_text`),
  for a name and for what a container holds: `[1, "a"]` is a `list[int | str]`, `{"a": 1, "b": "x"}` a `dict[str, int | str]`. `bool` and `int` are in no
  union together, as `isinstance(x, int)` could not tell them apart. Where a union with an object in it is
  printed or formatted, its text is made as an `Any`'s: the runtime's text of a union has no place for what a `__str__` raises.
- **An operation that a union has not** (`x + 1` of an `int | str`, `len(x)`, `x.upper()`, a loop) is dynamic code's, with that operand alone made an `Any` there
  (`Check.boxed_unions`): the result, or CPython's error, is as for an `Any`, and the name keeps its type. This is done where the check of an expression
  fails and one of its operands is a union; an error that no operand of it is the cause of is not looked at again by the expressions around it.
- **A list of ints and one of floats** under one name are a `list[int | float]` (`Flow.members_text`), as one list with both in it is.
- **A list beside other values** is a member too, `int | list[int]`, where the solver sees everything that is put into it and all of it is of one
  built-in type or class, or a tuple of numbers, strs and bytes. An `Any` made of the union, or of such a list alone, holds that very list, by reference (`Types.held_as_it_is`): what dynamic
  code puts into it there is among what the solver saw, so it fits (`Flow.proves`). A list that has gone where the solver does not follow stays a list
  of `Any`s, as before. No dict or set is a member of a union yet.

`SNAKEHEAD_UNIONS=0` is without the hints. Tests: `tests/cases/dynamic_few_types.py`, `dynamic_list_unions.py`, `dynamic_union_texts.py`, and
`tests/held_lists_random_test.py` and `tests/held_tables_random_test.py`, random programs that hold lists, dicts and sets under names of other types too, against CPython.

**Which names lose their types for an error.** An error of a load takes the types of the names that it is about. Two kinds of errors named none, and every
name of the module was an `Any` for them: one at a parameter's default is about that parameter now, and one about a container that would be
copied to become an `Any` is about the names that hold that container, as the solver has them (`Flow.holders`).

**A tuple made into an `Any`** is a new object, which only `is` and `id()` tell. The program was asked as a whole: one `is` between two values that
might be tuples, and no tuple with a type became an `Any`, so its names lost their types. Now the solver is asked at each `is` whether a tuple may be on both
sides (`Types.holds_tuple`): `node is self` says nothing of tuples.

**A dict or a set** of a type that the solver proves is held by an `Any` as such a list is, by reference (`Types.held_table`): `MONST.get(k)` of a
`dict[int, tuple[int, int]]` and a `k` that is an `Any` looks up what `k` is, and `MONST` keeps its type. Its keys are of types whose hash and `==` are not
the program's own. In C++ it is a `TypedTable` (typed-tables.md). On the register VM the words of a typed dict have no tags, so there the dicts of a type
that an `Any` is made of are dynamic code's in the whole image (`Vmgen.shared_dicts`). `SNAKEHEAD_HELD_TABLES=0` is without it.

**What an int does not take.** `r.append(t)`, `r[0]`, `r[0] = t` of an `int | list` go to the list alone: the int raises, and `t` goes nowhere. The solver took
`t` for given to code that it does not see. Nor does `xs.sort()` give the parts of plain tuples to anything.

## 18. What the inference fills since

In code without hints, dynamic or not:

- **`*args` and `**kwargs`**: one type for what all the calls give, and its hint, `*args: int`. A list or a tuple spread into `*args` gives its items; one
  that would fill named parameters, and `**kw`, still ask for a hint.
- **A class with a `__next__`** has the generator that a loop walks (`Syntax.Iterclass`) where its `__next__` has no hint too, and in dynamic code whose types are looked for.
- **`with`** asks for the instances of `__enter__` and `__exit__`, whose parameters are `type[BaseException] | None`, `BaseException | None` and `TracebackType | None`.
- **`super().f(...)`** of a method without hints.
- **Generators**: `yield from` of a generator, or of a list, a tuple, a str or a dict, tells what is yielded; one with a `return x` is a `Generator[Y, None, R]`; one that
  calls itself (a walk of a tree) takes the type of its other yields.
- **A container that a call fills**: `h = []` given to a function of a `list[int]`, or to `heapq.heappush(h, x)`, is of the type that the parameter or the
  other argument has.

- **An empty list, set or dict inside another**, `d[k] = []`, `d.setdefault(k, []).append(x)`, `[[] for _ in xs]`, `return []` beside a `return [x]`: each is a
  partial type of its own (`Check.empty_part`), and a record may say "a list" before it says of what (`Check.partial_part`). `a, b = [], 0` is two
  assignments (`Syntax.Split_empties`).
- **Objects of several classes below one**, put into a list or a dict by several statements, as the values of a dict display, or as the two branches of a
  conditional expression: the nearest base class. In a list also `T | None`.
- **`functools.cache`** on a function or a method without hints: the program is loaded without the decorator first, and the types found are the hints of
  the next load (`Syntax.Memo`).

- **An object that begins empty**, `deque()`, `Counter()`, `defaultdict(list)`, `Queue()`, of any generic class whose arguments say nothing of a type parameter: that
  parameter is a partial type (`Check.infer_generic`), of a record as those of an empty list. A later `append(None)` or an object of a sibling class joins.
- **A class's attribute that its body begins empty or None** (`items = []`, `best = None`): a partial type of the module variable that holds it, which the
  attribute that objects have of their own over it shares (`Check.empty_attribute`).
- **An attribute that a method other than `__init__` gives a value first**: the class's body declares it (`Late_attributes`), and the hint is written on the assignment,
  `self.n: int = v`. Read before that it is CPython's AttributeError. Of a class whose bases are all of its module; `self.a, self.b = 1, 2` declares nothing yet. (Ordinary code; dynamic code
  has `Late_fields`.)
- **Methods as values**: `f = o.m`, `run(o.m)`, `key=o.m` are function values as functions without hints are. A list, a dict, a field and a parameter may hold several,
  in ordinary code too, which are one group with one type; a lambda in a display that a name holds is one of them. A record names a function by its key (`"@fn:"`).
- **A parameter whose default is None and that the body fills** (`if seen is None: seen = set()`, `path = path or []`): the partial type of the parameter is that container, or None.
- **`itertools`**: `product()` and `zip_longest()` of iterables of several types, `groupby()` whose key gives another type than the items' (`Check.mixed_variant`). `chain()` of several types is not one of them:
  mypy makes its items `object`.

In dynamic code the solver follows classes below `abc.ABC` as any others, and a method whose overrides, with the same parameters, give several types has the union of them as its
result, and so has each override (`Flow.result_set`).

Not done: a decorator's `def inner(*args)` that wraps functions of
several signatures (no one type but `Any` says it), `functools.partial`, `cmp_to_key`, `operator.itemgetter` and `argparse`'s namespace, whose results depend on the values given.

In dynamic code, a function that gives a value on some paths and reaches its end on another gives None there, as in CPython: its result is a `str | None`.

Tests: `tests/infer/gathered.py`, `generators_from.py`, `heap_lists.py`, `iterator_classes.py`, `empty_holders.py`, `class_attributes.py`, `late_attributes.py`, `method_values.py`,
`lambda_tables.py`, `empty_defaults.py`, `mixed_iterables.py`, `spread_arguments.py`, `tests/cases/dynamic_method_family_results.py`, and the `tests/cases/dynamic_*.py` of the same names.

## 19. Values that were an `Any` though they have one type

`tests/anys_count.py` counts the names that are an `Any` in the programs without hints (the benchmarks, `tests/corpus`, `tests/cases`; `--groups dynamic` for the
rest of the tests' dynamic code), by what the inference says of each and by the first cause in the solver. `--examples N` and `--list` name them, `--json FILE` and
`--compare FILE` hold two compilers against each other. What stands behind it is `SNAKEHEAD_ANYS_SHOW=1` with `check --show-inferred` (`Anys_list`), a line for each
`Any`, and `SNAKEHEAD_FLOW_WHY`, which also says what is "not followed", "called by anything" and "too many there".

What the solver follows since, the most frequent causes first:

- **Records told apart by a constant in them** (`Flow.tagged`, `unpacked_with`). `out.append(("line", x, y, c))` and `out.append(("text", s, at))` go into one list, and
  a function asks `k = op[0]` and then `if k == "line":`. Under that test `op` is the tuples whose place 0 may be that text, so `op[1]` has the type of theirs. Tests by `==`,
  `!=` and `in` count, with constants that are texts or ints, also through the names that a loop or an unpacking binds with it (`for depth, kind, t in vis`).
- **What a loop's names hold in its body** (`loops`, `among`): the items of what it goes through, not all that the name holds in the function.
- **Lists used as records** (`positioned`, `put_at`, `at_place`): the items of `[x, y, name]` are known by their places too, up to the 64th. An `append` and a store by an index that is
  not known go to every place. What moves the items (`insert`, `pop`, `sort`, `del`, a slice stored into) makes every place hold all of them (`moved`).
- **`struct`** (`Flow.unpacked`): `unpack`, `unpack_from`, `iter_unpack` and a `Struct`'s, by the formats that the argument may be. One value of each letter, so a tuple of
  its length. A format that is not known gives anything.
- **Objects of standard modules** (`Std`): what a function or a class of the library gives by its hint is an object of that class, and its methods and fields give what their hints
  say (`std_member`). `open()` is by its mode. A class that the program derives from, `memoryview`, `slice` and those with a `__call__` are not among them.
- **Tuples whose length is not known** (`Tups`): `tuple(xs)`, `t[1:]`, `t * n`, and a sum of two.
- **Methods of built-in containers as values** (`Meth`): `put = out.append`. Two of them that are compared are anything to the list they belong to.
- **Long tables** (`share_sites`): a display of more than 16 rows of one form is one row for the solver, where it was more than a set holds and so anything.
- **An operator between two kinds that have none** (`"a" ^ 1`) gives nothing: it raises.

And the inference: a class whose name starts with `_` is a type for another module of a program with dynamic code (`Types.mixed_mods`); a proved `Any` is also read as a union with bytes, as an optional
number, as a `bytearray` and as a tuple (`Types.read_as_proved`); `x op= v` of a union of plain values, and `xs[i] op= v`, give the union that the operator gives. A field of a tuple
is not read as another tuple in a program that asks which object a value is (`Anys.remade`), since such a read makes a new one.

What is left is mostly not one type: a display of several kinds of values, a function given to code that the compiler does not see, a field that several kinds are stored in.

Tests: `tests/flow/shape_records.py`, whose sets are written in it, and `tests/cases/dynamic_tagged_records.py`.

## 20. A container's class for each kind of contents

The solver keeps the objects of a class apart by the place that makes them (7), but a class has one type for each of its fields. A `Vector` written in Python, which a program fills with
constraints in one place and with variables in another, gave an `Any` for all that came out of it. So such a class has a copy for each kind of contents (`Class_copies`): the places whose objects hold
the same kinds of things are put together, and each group but the first gets the class again under another name (`Vector$901`), with the classes above it and the functions that make its objects or
give them back. The program so written is solved and checked from the start; where it does not pass, the copies are given up.

A copy does what the class does, so a group too large or too small costs speed or code and never a result. What could tell copies apart is the class as a value: a class whose name is used for more than to
call it, to derive from it and to import it has none, and none has one in a program that asks an object for its class (`type`, `__class__`). At most 10 kinds (`Ast.most_class_copies`). Off with
`SNAKEHEAD_CLASS_COPIES=0`; `SNAKEHEAD_DYNAMIC_WHY=1` says what was copied and what was given up.

With it came: `[None] * n` where the place holds `list[T] | None`; `is` between two objects, or an object and an `Any`, which makes no `Any`; a default that is the name of a constant is its value; a lambda or a nested
`def` given to a method that only calls it (`for_each(fn)`), whose parameter has the types of its calls.

Two things that need the whole program are found with it. A class whose objects never get an attribute of their own has no place for one, 16 bytes less an object (`Extras`). In optimised builds a method's parameter that it only
calls is a template's argument, so that the C++ compiler sees the function in the loop that calls it (`Direct_fns`; off with `SNAKEHEAD_DIRECT_FNS=0`).

Tests: `tests/checks/inferred/dynamic_none.txt`, `dynamic_types_kept.txt`, and are-we-fast-yet's DeltaBlue, CD, Havlak and Json.

## 21. A program that runs under `argparse`

pyperformance's programs, run as they are, go through `pyperf`'s `Runner` and `argparse`. They were 2 to 4 times as slow as the same functions called by a loop of
ours (bench/ORIGINALS.md). The call through a value was not it: the solver follows `func(*args)`. Four other things were:

- **A name read through a module that only imports it** (`pyperf.perf_counter`) is an error of an ordinary module, and ended the first load before the
  solver had its turn, so the program had no set at all. It is noted now, as a name that a module has not is (section 11, duum), and the load ends after the solver (`Front.let_through`).
- **Names that are computed.** `setattr(namespace, self.dest, v)` in `argparse` may reach any field, as far as the checker knows, so every parameter of every
  method and every field of the program was an `Any`. The modules that the solver knows for it (`Types.own_names`) do so to objects that they are given: where no object of a class
  has left, and `copy` is given nothing, they reach none of that class. (Since then each module reaches what it is given, and the program's own names what they are asked of: section 22.)
- **`table[key]` of a `dict[str, T]` or `dict[int, T]` and an `Any`** was an error that made the table an `Any`, and what was made of it. It looks up the key's equal now, and has the type `T`
  (`Check.equal_key`): a str goes to the typed dict as it is, anything else is asked of a dict of dynamic code with the same keys, which gives CPython's answer (`1` for `1.0`, a `KeyError`, a `TypeError` of a list).
- **Two fields of one name** (`Apart`): a standard module that names the attribute stands in the way only where an object of one of the classes has left.

Names of the program that are `Any`s, before and after: nbody 39 of 65, 6 of 86; richards 91, 7 of 134; deltablue 75, 24 of 180; chaos 68, 47 of 128.

Three mistakes came to light, all older. A value kept in a hidden local for a moment (`d[k]` of a `d` that may be None) was taken for a list made anew and **copied** where it became an `Any`
(`Types.fresh`). On the VM, a typed list in a dict that dynamic code has took no `r[0] = x`. And `getattr(o, "__dict__")["n"] = "a"` was a `TypeError` where `o.__dict__["n"] = "a"` was none:
the solver did not count the first as a name that is computed.

Tests: `tests/corpus/dynamic_argparse_classes.py`, `tests/cases/dynamic_typed_dict_any_key.py`, `dynamic_held_items.py`, `dynamic_dict_by_name.py`, `tests/modules/dynamic_through_imports`.

## 22. What a computed name reaches

An import that gives a program nothing took types away from it: the code of `argparse` stores attributes by names that it computes, and reads and calls a
hundred more by theirs, and each was taken as done to any object of the program. And one `getattr(self, "visit_" + n)` of the program's own ended the solving. Now both reach the objects that
may come there.

**The program's own `getattr(o, n)` and `setattr(o, n, v)`** (`Flow.read_named`, `store_named`). Of each class that `o` may be of, what its attributes hold, and its
methods; a store puts `v` under each name of that class that it may be (`star`). Of an `o` that may be anything, those of the classes of which an object is in such a place, now or later
(`in_any`). What the names can be is asked of the expression (`names_of`): constants, also through a name that one statement binds or a loop over a display of them binds, are `o.x` itself;
`"visit_" + x`, `f"visit_{x}"` and `"visit_%s" % x` are the names that begin so. Any name may be `__class__` or `__init__` too, so its result is anything.
`vars(o)` and `o.__dict__` (`dict_of`) store and read any field of those classes. Where `o` is anything but surely of a class (a parameter with a class as its hint, `self`, a local made once by a call of a class),
all this is done to that class and those below it (`class_of_object`).

What else may break a type goes the same way:

| | what it reaches |
|---|---|
| `setattr(o, n, v)`, `object.__setattr__(o, n, v)` | the fields that `n` may name, of the classes of `o`. A field keeps its type where all that may come into it is of the type (`holds_only`) |
| `delattr(o, n)` | the names that it may take away show what a class above has |
| `getattr`, `setattr`, `hasattr` as a value (`map(getattr, xs, ns)`) | the classes of which an object is in a place that holds anything |
| `dir(o)` | nothing: it gives names |
| `vars(C)`, `C.__dict__` of a class | what the class holds leaves; nothing can be stored |
| `globals()[n]`, `globals().get(n)` | the variables of that module leave; `globals()["n"] = v` is a store into `n` |
| `eval(t)`, `exec(t)` of a text written in the program | the expression or the statements, in their place (`Syntax.Const_eval`) |
| `setattr(C, n, v)` of a class | the attributes that `n` may name, of that class, of those below it and of their objects (`class_star`) |
| `o.__setattr__(n, v)`, `o.__getattribute__(n)`, `o.__delattr__(n)`, and `object.`'s | what `setattr`, `getattr` and `delattr` do |
| `getattr(*a)` and the like | any name, of the object that the spread tuple begins with, or of what may be anything |
| `locals()` in a function | a dict of what its variables and those of the functions around it hold |
| `delattr` as a value, `attrgetter(n)` computed, `snakehead.reflect` | **nothing is solved** |
| `locals()` beyond what `Syntax.Locals_read` has, `o.__class__ = C`, `type(name, bases, dict)`, another `eval()` or `exec()` | no program: an error when it is compiled |

**What a standard module does** (`Flow.reach_of`). The solver notes what the program gives each of them: the arguments of its functions, of its classes and of the methods of
its objects, what is stored into one of those and into its variables, and what it is a decorator or a base class of. From there it goes through what containers hold, what fields hold and what functions
and methods give back. Modules share what they are given with those that they import, and with one that keeps things in its variables (`uses_of`). Where the program has an object of a module that is not followed,
what it does with anything that is not followed counts as given to that module. So:

- what the module's code names or computes is asked of the classes found so, in the solver (`wake`, `lib_uses`) and where the checker's dynamic operations are closed over
  (`Anys.reached`, which says of whose code each is);
- `type=int`, a default that is a number and a text lead nowhere, so `argparse` used in the usual way reaches nothing;
- `parse_args()` gives a `Namespace`, which only holds what the program gave.

In a program that is not solved the text says it (`may_come`): a module that no module of the program leads to is given nothing, and so is `argparse` where it gets constants and built-ins alone.

**What `parse_args()` gives** (`Flow.parsed`, `adds_argument`). `args.count` is an `int` where `add_argument("--count", type=int, default=3)` says so, and a function that is given it has its types from it.
A name of the result holds what any `add_argument()` of the program may put there: what `type` gives (a function of the program's too), `default` (a text is converted as one of the command line is), `const`, `bool` of a
`store_true`, `int` of a `count`, a subcommand's name, what `set_defaults()` gives and what the program stores there. `None` stays where the option may be left out. Which parser is not asked, so groups and subcommands
need nothing of their own. Only numbers, texts, `bool` and `None` are told: `nargs="*"` and `append` make lists of dynamic code. Nothing is told (`unparsed`), and all is an `Any` as before, where the program

- names an argument, a `dest` or an `action` by what is not written there, spreads `**kw`, or has an action or a parser class of its own;
- gives a parser `argument_default`, `prefix_chars` or another `error`, or puts a function in place of `sys.exit`;
- stores into an action or a parser, also by what may be anything, or takes its private parts;
- stores into `vars(args)` or `setattr(args, n, v)` by a computed name, or gives the result to a standard module that does.

Reading `vars(args)` is no store (`note_only_read`).

**An object of the program's that `parse_args()` fills** (`Flow.fills`): `parse_args(argv, ns)`, `namespace=ns`, by the method as a value, by `getattr(p, "parse_args")`. Each name that an `add_argument()`,
`set_defaults()` or `add_subparsers()` of the program says is stored into the class of `ns` alone, with what argparse puts there: the default as it is written, for a command line that is wrong leaves it so, and what is read.
Where every object of the class surely has the name (`has_surely`: its class body gives it, or its `__init__` stores it before it does anything else with `self`), the default is not stored. `count` adds to what is there, `append`
copies it. The result is that object. Where a name of an argument is not known, any attribute of that class holds anything; where the object may be anything, that is done to the classes of which one is in such a place. The checker
asks the same sets (`Dynamic.stores_so`, `Flow.names_known`).

**An action of the program's own** (`Flow.acts`), `class Up(argparse.Action)`: argparse makes its object with what `add_argument()` is given, and calls it with the parser, what is filled, the value and the option. `self.dest` is the names of the
arguments that have it for an action, as long as `__init__` hands `dest` on and nothing stores another (`keeps_given`). So its parameters and the names that it stores are `Any`s, and no more. What argparse's own code reads
of the object, by the names in it, goes there.

Not followed, and then all that `parse_args()` gives is an `Any` and what it fills has left: a class below `ArgumentParser` or below two classes of which one is `Action`, an action that is registered or that is chosen by what is not seen to be such a class.

**What is left open** (2027-01-01), each with the `Any`s that it gives a program of 35 names, which has 5 without it:

| | `Any`s | why, or what it would take |
|---|---:|---|
| lists that argparse makes (`nargs="*"`, `"+"`, a number, `append`, `extend`) | | each is one of dynamic code's lists, so the name of the result is an `Any`. To do: a list of what `type` gives, whose type the checker takes without a copy of it |
| `attrgetter(n)`, `methodcaller(n)` | 27 of 37 | an error of the first load, "module operator has no name attrgetter", comes before the solver; then `n` as `getattr()`'s |
| an object of the program's given to `pickle` | 33 of 43 | pickle names every method and stores any attribute, and what it stores may be anything |
| `getattr(*a)` | 10 of 36 | taken as any name, though the tuple's items are known |
| a class below `ArgumentParser`; an action that is registered | | its methods may replace argparse's own |
| a class with a `__setattr__`, `__getattribute__` or `__new__` of its own, a metaclass, a decorator that is not known | | not followed (section 3) |
| a host, `importlib`, modules loaded as the program runs | 11 of 36 | the code that calls is not seen |
| `setattr()` by a computed name over an Enum's member | | `tests/cases/dynamic_enum_set_member.py` has 2 `Any`s, and had none when it was not solved |

**Which classes a standard module reaches** is asked for each class (`lib_of`) where `reach_of` knows it; only where anything may come to the module are its names taken as done to every class of which an object has left.

**A class with `@dataclass`** is not followed itself, but what the decorator writes does nothing but with the fields of its objects. So the class is no value that may be anything, and its use opens no other class.

**`copy.deepcopy`** stores lists and dicts that it makes itself into the copy. A typed field made one of dynamic code's list a copy that refused the next `append`, so the fields of lists and dicts of a class that is copied so are
`Any`s (`Front.dynamic_copies`), and those alone.

**Three more ways that an import took types**:

- a function that nothing calls stayed, and its types with it, where a standard module computes a name or says the function's. It goes as without the import (`Unreached.find`); a method that only a library names goes
  when the solver has come to it from nowhere (`never_reached`);
- fields were `Any`s by their names alone: a `default` of the program's for the `default` of `argparse`'s (`Front.dynamic_copies`);
- an attribute of one class told an object's class only where nothing at all computed a name (`Check.whose`). Now it is asked whether such a store may put that name on an object that may be anything.

**Found beside it**:

- `for dir in DIRS` was taken for the built-in `dir`: hexiom was not solved for it. A name that a function, a lambda or a comprehension binds is that (`Unreached.scopes`).
- A class whose `__slots__` are constants is followed. Its class has an object of its own for each, so `C.x` is anything.
- An override that gives an object where the base's gives an object or None made both an `Any` for ever. A bridge makes the one of the other (`Decl.overrides`). And a method that gives None where those below it give an object has
  their result.
- `type(x)(...)` of an `x` that may be anything makes an object with whatever the call gives; the parameters of its `__init__` kept types from the other calls, and the call was a `TypeError`. An older mistake,
  hidden where an import made every parameter an `Any`.

`check --report=types` ends with a line for each computed name, `m.py:13: getattr() computes a name: it reaches the attributes that begin with visit_ of Visitor`, or says why the program is not followed:
`the types are not followed from place to place: m.py:4: vars, which names what an object or a module has`. `SNAKEHEAD_FLOW_WHY=1` also tells what comes to which module, and by what.

Names of the program that are `Any`s, before and after:

| | names | before | after |
|---|---:|---:|---:|
| hexiom | 233 | 147 | 16 |
| float | 24 | 16 | 0 |
| raytrace | 179 | 122 | 8 |
| chaos | 127 | 47 | 5 |
| go | 163 | 30 | 15 |
| deltablue | 177 | 24 | 8 |
| richards | 134 | 7 | 2 |
| the 41 programs of pyperformance of one file that compile | 2,812 | 930 | 512 |

Tests: `tests/import_types_test.py` checks that programs have the types with an import of `argparse`, `copy`, `functools` and others that they have without; `tests/computed_reach_random_test.py` and `computed_names_random_test.py` write programs that read and store by computed names
and compare them with CPython; `tests/cases/dynamic_computed_reach.py`, `dynamic_slots_followed.py`, `dynamic_narrower_override.py`, `dynamic_class_of_any.py`, `dynamic_deepcopy_lists.py`, `tests/corpus/dynamic_argparse_given.py`, `dynamic_argparse_types.py`, `dynamic_argparse_changed.py`,
`tests/vm/cases/dynamic_argparse_action.py`, and `tests/argparse_types_random_test.py`, which writes random parsers and compares them with CPython. `tests/argparse_fills_random_test.py` does so for objects
that `parse_args()` fills and for actions, `tests/open_forms_random_test.py` for the other forms of the table and for objects that go through a library. Two cases keep the types: `tests/flow/shape_fills.py`.

## 23. The fields of a namedtuple

`P = namedtuple("P", "x y")` is a class whose fields are written `Any` (`Dynamic.named_tuples`), so what is read of a `P` was an `Any`, though the solver
or the inference knew where a `P` is. The solver takes a `NamedTuple` whose fields have no other hint as a tuple with a place for each field of the class (`tuple_of`):

| what the program does | the fields |
|---|---|
| `P(a, b)`, `P(a, y=b)`, `P(*t)` of a known tuple, `map(P, xs, ys)` | get the arguments, or the defaults that none is given for |
| `p._replace(y=b)`, `P._make(it)` | get those values; of a `_make()` of no known tuple, each all the items |
| `p.x`, `p[0]`, `p[0:1]`, `a, b = p`, `for a, b in ps`, `f(*p)`, `p == q`, `p + q`, `sorted(ps)` | read, by their places |
| `P` goes to code that is not followed; `_replace` or `_make` of what may be anything, as a value, or by a name that is computed | hold anything |

An object that leaves takes what its fields hold with it; nothing can be put into it. A class below `P`, or a body with methods, is followed where no method has a
special name (but `__repr__` and the like), a field's, or one of the tuple's own; else the class is not followed.

The types are written into the class statement in the loads that try hints (`Dynamic.field_type`), under the key of a field by its name, so one that the checker does
not take is an `Any` again as any field is. An int and a float in one field stay what they are: `int | float`, or `Any`.
`tests/namedtuples_random_test.py` holds it against CPython. Measured (2027-01-01) on a program of 12 such names: 6 `Any`s before, none now; the tests' own programs with namedtuples
mix types on purpose and have 15 fewer among the 2,048 of section 4.

## 24. What functools makes of a function

`partial(f, x)` and `wraps(f)(g)` are a standard module's, so `f` was called by anything and what they gave was anything. In the solver's own load (section 4) they are
written as what they do (`Dynamic.function_makers`): `partial(f, x)` is a function that calls `f(x, ...)`, `wraps(f)(g)` is `g`. So
`inc = partial(add, 1)`, `twice(inc, 5)` has types throughout. Where anything in the program may look into such an object (`.func`, `.args`, `.keywords`, `__wrapped__`, `vars()`,
a name that is computed, `inspect`), all of them are what they were (`looked_into`). An object of `partial` is no `Callable` to the checker, so no hint says that it is one. Not
so: a call with `*` or `**` in the `partial()`, and a decorator used for several functions, whose inner function calls any of them with what all of them are given.
`tests/function_makers_random_test.py` holds it against CPython.
