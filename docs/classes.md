# The language: classes

The reference for classes: what is supported, and the rules. It also says how it is built in C++; you can
pass over those parts.

## In short

| Supported | Not supported |
|---|---|
| classes with one base, `super()`, abstract classes; several bases in dynamic code ([what is left](design/multiple-inheritance.md)) | several bases in typed code, metaclasses |
| `@dataclass`, `@property`, `@classmethod`, `@staticmethod`, class attributes, `__slots__` | a property's deleter |
| `__str__`, `__repr__`, `__eq__`, comparisons, arithmetic, `__len__`, `__getitem__`, `__call__`, `with` | `__del__`; `__setattr__`, `__getattr__` and `__init_subclass__` but in dynamic code |
| exceptions of your own | printing an object that has no `__repr__` or `__str__` |

<!-- from: examples/classes_tour.py -->
```python
from abc import ABC, abstractmethod
from dataclasses import dataclass


class Account(ABC):
    def __init__(self, owner: str) -> None:
        self.owner = owner
        self.cents = 0

    @abstractmethod
    def fee(self) -> int: ...

    def pay(self, cents: int) -> None:
        self.cents += cents - self.fee()

    @property
    def balance(self) -> float:
        return self.cents / 100

    def __str__(self) -> str:
        return f"{self.owner}: {self.balance:.2f}"


class Basic(Account):
    def fee(self) -> int:
        return 5


@dataclass(order=True)
class Version:
    major: int
    minor: int

    @classmethod
    def parse(cls, text: str) -> "Version":
        major, minor = text.split(".")
        return cls(int(major), int(minor))


def main() -> None:
    account = Basic("Ada")
    account.pay(1005)
    print(account)
    print(max(Version.parse("1.9"), Version.parse("1.10")))


if __name__ == "__main__":
    main()
```

<!-- from: examples/classes_tour.out -->
```
Ada: 10.00
Version(major=1, minor=10)
```

What follows is the full rules.

## Classes

- A name that is both a method (a property) and a value or a field of one class (`x = 1` or `self.x = 1` beside `def x`), or a method
  by the name of a base class's field, is not supported yet: a compile error with both lines (`Class_consts.one_meaning`, `Check.one_name`): CPython keeps
  the later one, and an object's field hides a method.
- A method defined twice in one class body (two `def m` with no `@overload`) is a compile
  error at the second, which names the first's line (`Decl`, as the class is declared): CPython
  keeps the later def, mypy --strict rejects it (`no-redef`), and C++ cannot declare the member
  twice (before this check the generated C++ failed to compile). An Enum's methods had the
  check already. A module's function defined twice at its top level is rejected the same way
  (`Decl.module_shape`), where in CPython the later def wins: mypy --strict rejects
  it, and the compiler rejects what mypy --strict rejects (SPEC.md 3.1). In dynamic code the later definition wins in both, as
  in CPython, for classes too (`Syntax.Redefined`, `tests/vm/cases/dynamic_redefined.py`).
- `a is b` and `a is not b` of two objects (of script or host classes, either maybe None) test
  that they are the same object (`snakehead::same_object`, the pointers compared; `__eq__` is
  not called), as CPython does. Between classes neither of which derives from the other it is
  rejected (always False; mypy --strict rejects it too); on a frozen dataclass of values (a
  value struct, which has no identity of its own) too. Of two lists, dicts, sets or bytearrays of
  one type it is the same (`tests/cases/identity_containers.py`); of a list, dict or set that may be
  None, a TypedDict or a Protocol value it is not supported yet.
- Two-phase construction (SPEC.md 4.2): every class with an `__init__`, its own or the one
  a dataclass generates (`__post_init__` included), is allocated whole and its `__init__` then
  runs as the member `init_` on the finished object (`snakehead::init(snakehead::make<Grid>(), w, h)`;
  `snakehead::init(grid_obj.make(), w, h)` for one in its function's frame). There is no C++
  constructor and no member or base initialiser: the fields are assigned in `init_`, in the
  order `__init__` assigns them. The caller checks `init_` as any call that can raise; the
  object a raising `__init__` leaves is garbage. A class without an `__init__` of its own
  inherits its base's `init_`; one with none anywhere is `snakehead::make<T>()` alone.
  - The object has its own class's C++ dynamic type (and its type, SPEC.md 5.2 A1) before any
    `__init__` runs, so a method a subclass overrides, called while a base's `__init__` runs,
    runs the override as CPython runs it: on `self`, through a function `self` is passed to, a
    closure capturing `self`, an implicit dunder call (`str(self)`) or `__post_init__`
    (`tests/cases/init_dispatch.py`). In a C++ constructor the object would have the base's
    dynamic type and every virtual call the base's version.
  - The rule has no exception and no trigger analysis: a class whose `__init__` only sets
    fields is made the same way (one more inlined call per object).
  - Every path through `__init__` must assign every new field: at its top level, or in both branches of
    an `if`, in a `try` and in its handlers, in every case of a `match` that covers its subject, in a
    `with` (`Defassign.check_meth`; `tests/cases/init_fields_in_branches.py`). A path that raises
    makes no object, and one that returns may leave fields unset (below). In a program that reads
    `vars()`, a class whose paths assign fields in different orders records the order on each object.
  - Until every new field is assigned, `__init__` uses `self` only for the fields it has assigned
    already, and to give a field the object itself (`self.next = self`, a ring of one).
  - A field may then be read before it is set: one a subclass's `__init__` assigns after
    `super().__init__()`, where the base's construction lets `self` be seen (a method called on
    it, `self` passed on or stored, a dataclass's `__post_init__`), can be read by an override
    the base's `__init__` calls, or, when the base's `__init__` raised after storing `self`, by
    the code that caught the exception; one assigned after a `return` may never be set. Within
    one class the checker rules it out (`Decl.init_shape`). Such a field is in its class's
    `maybe_unset` (`Unset.classes`, `compiler/ocaml/src/semantic/unset.ml`) and has a bit in the class's
    `fields_set_`: a write sets it (`snakehead::set_field(this, &Child::late, &Child::fields_set_,
    0) = 1`, and a reflective `setattr` too), a read checks it (`snakehead::get_field(o,
    &Child::late, &Child::fields_set_, 0, "late")`: CPython's AttributeError, `'Child' object
    has no attribute 'late'`, as a fault at the read), and the effects count that read as a
    possible fault (`tests/cases/init_late_fields.py`, `tests/expect/init/`). Every other field
    is read and written directly. Past 64 such fields in one class, `fields_set_` is an array
    of 64-bit words, `std::uint64_t fields_set_[W]`, bit i being word i / 64's bit i % 64
    (`Hir.set_words`, `tests/cases/super_init_skipped_wide.py` with 130
    and 70 of them): the runtime's `get_field`, `field_is_set` and `set_field` are generic over
    the member's type, so the call sites are the same, and `<f>_set_bit_()` and the reflection
    tables name the word that holds the bit. A class with 64 or fewer has one `std::uint64_t`.
  - Two such reads in one expression are evaluated in Python's order, left to right
    (`tests/expect/init/checked_order.py`, `checked_order_args.py`): an
    operand that reads through a bit, with a later operand that does too, becomes a temporary
    (`Lexpr.seq_k`, `Cpp_shape.seq_needs_pre`, `Effects.has_checked_read`), and so does a
    method's receiver before such arguments and an augmented assignment's target before such a
    value. So the AttributeError names the field CPython names. This is for checked reads only:
    other faults keep the general rule (an operand that can fault is ordered against operands
    with effects, not against other faults), so of two other faults in one expression either
    may be the one reported.
  - A frozen dataclass or a NamedTuple of values with an `__eq__` of its own is a value struct only where that `__eq__` is sure of an
    object and itself: `isinstance()` of the class and `==` of fields that are no floats (`compiler/ocaml/src/semantic/own_eq.ml`). With
    another it is an object of the heap, as CPython's containers take one object for the same without asking `==`
    (`tests/cases/value_dataclass_own_eq.py`).
  - Value structs (frozen dataclasses of value fields, value NamedTuples; a dynamic module's
    are heap objects; a typed module's goes into an `Any` of a program with dynamic code in an object of its
    own, `snakehead::ValueBox`, and is copied out of it) are aggregates built
    with braces: no class derives from one, it has no virtual methods, and `__post_init__` in a
    frozen dataclass is not supported yet (it would run as an `init_` of its own then). Host
    code making an object of a script class makes it in two phases too
    (`tests/hosts/reentry/reentry_run.cpp`): `snakehead::make<T>()` of a class with an `init_` gives a
    `snakehead::unbuilt<T>`, which converts to nothing and which only `snakehead::init` takes, so host
    code cannot skip the `__init__` (`T* x = snakehead::make<T>();` does not compile). A script
    class deriving from a host class is allocated with the host class's default constructor
    (its `super().__init__()` takes no arguments) and runs its own `__init__` as `init_`.
  - An ordinary class is held by value too where nothing in the program can tell its objects from copies of them
    (docs/design/value-classes.md): its `__init__` only copies its parameters into fields of their names, all of them
    values; it has no base, subclass or decorator; no field is assigned later; nothing compares its objects by identity or
    looks for one in a container, shows their default text or takes one as an `Any`, an `object` or a dict's key. It may have
    32 bytes, or 64 where only locals and parameters hold its objects. `snakehead check --report=values` lists each class with what became
    of it and why, and so does `snakehead build --explain`. Only the speed differs: a store added anywhere makes such a class an
    object again. One that must stay a value is written `@dataclass(frozen=True)`, for which the store is an error. Not in a program with a
    host, dynamic code or threads, nor in `stdlib/`, nor on the VM.
  - A value struct goes to a function by reference (`const V&`) and its method runs on the place the object is in, while Python
    gives both the object itself. So where the callee may store (`Levels`), an argument read from a module variable, an object's
    field, an optional or a closure's shared variable is copied for the call (`f(V(g))`, `Lexpr.own_value`), and a method that may store,
    or in which a collection may run while its object has ints, begins with a copy of its own (`const V self = *this;`,
    `Decls.owns_self`). `tests/modules/valueplaces`.
- An override may have another signature than its base's, where mypy takes it: a result of a
  subclass or of one member of the base's union (`-> "B"` under `-> "A"`), or any where the base gives an `object`;
  parameters of wider types, `object` too; and more parameters, with defaults or as a `*args`. Not an `int` where the
  base gives a `float`: CPython keeps the int. C++ needs one signature for a virtual function, so such an
  override is two methods (`Decl.make_bridge`, `Hir.bridges`): a bridge of the base's name and
  signature, which a call through the base's type reaches and no traceback shows, and the method
  itself under a hidden name, which the bridge calls and every other call names
  (`Hir.find_method`). An override that takes the same parameters in another order is an error, as in mypy, and so is a call through the base
  that gives one by its name where a class below names it otherwise (`Decl.check_protocol_calls`; CPython reads the names of the object's
  class). A class below overrides the latter, with a bridge of its own where its
  defaults differ. Not yet: static and class methods, generic classes, signatures that name Self, and
  an override of an overloaded method. Tests: `tests/cases/override_wider.py`,
  `override_more_forms.py`.
  A method of dynamic code (`# snakehead: dynamic`), whose parameters and result have no hints,
  overrides a typed one the same way: the bridge boxes the arguments and reads the result as the
  typed method's (a value of another type is a TypeError there); dynamic code's own calls, found by
  name, reach the method behind it (`tests/modules/dynoverride`).
  A method of dynamic code that gives None alone is a C++ `void` function, unless a class of the program,
  in whatever module, overrides it with one that gives a value: what calls it may then get the other's, so
  the result of each method of the family is an Any (`Decl.gives_more`; the program is loaded once more
  with it). So it is in one module for methods whose results differ otherwise and whose parameters do
  not; where the parameters differ too, a call, typed code's as well, finds the method by name and none of them is
  virtual.
  A typed module's `-> None` stays as its hint says, and dynamic code looks a call of such a method up by
  name. At the REPL's prompt, where a later chunk may override any, the properties, static and class methods
  that give None alone give an Any. Tests: `tests/modules/dynnone`.
- In dynamic code an `__init__` may use `self` (call a method, pass it on) before it has assigned every field. Such a
  class is `init_skipped` (`Decl.init_shape`; below): each of its fields has a bit, and a read of one that is not there
  yet is CPython's AttributeError: a test of the bit at every read of a field of that class, and a store of it at every
  write. A class whose `__init__` assigns its fields first pays nothing, and in typed code
  the use of `self` stays an error (`tests/cases/dyn_init_calls_method.py`).
- `super().m(args)` in a method (a generator method too) calls the method `m` the base classes
  give (the nearest above the class), on `self`, as itself: the C++ call names the class that
  defines it (`Entity::update(dt)`, the callee `Hir.Super`), so no override is called, as
  CPython's `super()` looks past the class; the analyses take that one method, not its
  overrides. A dunder method of the base's own works too (`super().__str__()`). Rejected:
  `super()` in a nested function or a lambda (CPython raises `RuntimeError`), a method no base
  defines (CPython's `AttributeError`), and, not yet, a host class's method or property, a
  generic method, and a method without hints.
- `super().__init__(args)` calls the base class's `__init__`: the base's `init_` on `self`,
  where the call is (`Grid::init_(side, side)`), so statements and fields may come before it
  and its arguments may use `self`. Called once at the top level of a subclass's `__init__`, it
  gives every object the base's fields; twice at the top level is rejected.
  - Under an `if`, a loop, a `with`, a `try` or a `match`, after a `return` that may run
    first, or not at all (`tests/cases/super_init_skipped.py`,
    `super_init_branches.py`, `super_init_skipped_reads.py`, `tests/expect/init/`), the base's
    `__init__` may not run: the base and the classes above it are `init_skipped`
    (`Decl.base_init_shape`). Every field of such a class may be read before it is set, so all
    of them are in its `maybe_unset` and go through the same bits as a late field (above):
    default-initialised (zero, as the cell is), set by a write
    (`snakehead::set_field(this, &Base::n, &Base::fields_set_, 0) = n`), checked by a read
    (`'Never' object has no attribute 'n'`). The bits are each object's own, so an object whose
    `__init__` ran reads as any other:
    - `hasattr(x, "n")` is the bit (`HasField`, `snakehead::field_is_set`), and `getattr(x, "n", d)`
      the default where it is not set. Where the field is always set, those tests are left out
      of the C++;
    - a class pattern on the field (`case Base(n=0)`, `case Base(n=m)`) tests the bit before the
      sub-pattern and does not match where it is not set, so matching goes on with the next case,
      as CPython's missing attribute (`tests/cases/super_init_skipped_pattern.py`).
      The narrowing stays sound: such a pattern covers no member of the subject's type, so the
      cases after it do not take its class test as failed (`case Say(n=m)` then `case int()` on a
      `Say | int`: a Say without n is still a Say there), and it is never the last case that
      becomes the match's `else`. The checker decides where it checks the match
      (`Check.pattern_field_may_be_unset`: the class that declares the field is `init_skipped`,
      or the field is a late one, from the `__init__`s of its chain); a subclass in a module
      checked after it that makes the field possibly unset after all is rejected
      (`Unset.pattern_reads`);
    - reflection answers from the bit too: `hasattr` False, `getattr` CPython's AttributeError
      (or the default), `setattr` sets it. `vars()` of an object of a class that is not
      `complete` (`DescFlags::complete` clear) lists the fields set on that object,
      from their bits (`tests/cases/super_init_skipped_vars.py`), in the order
      they were first set on that object (Reflection, the `vars()` order). So does a class with
      a late field (`tests/cases/reflect_late_field_vars.py`);
    - bound to a Protocol (stored as one, `P_of[T]`, or passed to a function's Protocol
      parameter, a template of the class), as CPython allows
      (`tests/cases/super_init_skipped_protocol.py`, `tests/expect/init/protocol_unset_*.py`):
      the Protocol's attribute that names such a field is read through the bit. Which
      attributes are is `Unset.protocol_bindings` (`Hir.proto_checked`): a binding of a class
      whose field may not be set, or of a Protocol value whose attribute is checked, to a fixed
      point. Only those Protocols pay. For each such attribute the Protocol's C++ has a function
      `P_n_(o)`, a template over the conforming type, that gives the field with its
      `snakehead::SetBit` (the word, the bit, the object): a class gives its own (`n_set_bit_()`, a
      member only of the class that declares a field a Protocol reads, `Hir.bits_exposed`), an
      erased value the one it holds, any other type none (a null word, so the test folds away).
      The erased Protocol struct holds that `SetBit` beside the attribute's reference, filled in
      by `P_of<T>`'s constructor. A read is `snakehead::proto_get(P_n_(o), "n")` (CPython's
      AttributeError, `'Lazy' object has no attribute 'n'`, at the read), a write
      `snakehead::proto_set(P_n_(o)) = v` (sets the bit). An ordinary Protocol, and an attribute no
      such class is bound to, is read as before (the reference, or the plain member in the
      template). A late field seen through a Protocol is read the same way.
    - a dataclass above such a subclass
      (`tests/cases/super_init_skipped_dataclass.py`, `super_init_skipped_class_default.py`,
      `tests/expect/init/dataclass_*_unset.py`): its fields have bits, which its generated
      `__init__` sets (`snakehead::set_field`), and its generated `__repr__` and `__eq__` test them
      first (`snakehead::require_set`) in CPython's order of reads: `__repr__` its fields in order,
      `__eq__` field by field on both objects after `self is other`, as CPython 3.14 (the
      reference: the decision) compares. (3.12 built both tuples
      first, with no identity test: it named another field where both objects lack fields, and
      raised for `x == x` with a field not set, which is True on 3.14 and here.) A field an
      object has not set reads as the class attribute CPython 3.14 finds on the object's own
      class and then its bases, whatever the static type (`tests/cases/super_init_skipped_class_default_mro.py`
      probes each shape): a dataclass that declares the field in its own body with a constant
      default (`init=False` with `default=` too) gives that default; a slots=True dataclass that
      lists the field gives none (its slot descriptor takes the name, inherited fields included);
      a redeclaration without a default or with a `default_factory`, an inherited field and a
      plain class give nothing of their own, so the class above decides (`Hir.default_decision`,
      `Hir.class_default_of`); a `ClassVar` of a field's name is rejected. A field some class of
      the program gives a default (`Hir.defaultable`) has, beside its set bit, a default bit in
      the same array (`fields_set_`, its words after the set words, `Hir.default_words`). The
      C++ constructor of each class whose answer differs from its base's stores its default in
      the member and sets the bit, or clears it (a slots class), and runs after its bases', so
      an object holds its own class's answer from allocation: the object's class decides, at no
      cost on the read of a set field (the set bit is tested first; the default word is read only
      where it is clear) (`snakehead::get_field_d`,
      `field_is_readable`, `touch_field` for `+=`, `require_readable` in the generated methods,
      a Protocol's `SetBit::defaults`, reflection's `Member::default_words`). `hasattr` is the
      two bits, a class pattern tests them, and `vars()` reads only the set bit. A class with no
      such field, and a field no class gives a default, are as before. A field outside
      `__init__` with a constant default (`field(init=False, default=...)`) is not assigned by
      CPython's generated `__init__`, so neither does the compiled one where it has a bit
      (`Unset.class_attribute_only`): it is in `vars()` once `__post_init__` or a later write sets
      it. Such fields get bits in every dataclass of a chain that keeps an order record (Reflection,
      the `vars()` order); a dataclass in a chain without set bits still lists them from the
      start, as before.
      A `default_factory` field has no class attribute and is tested as any other.
      The exception of such a test has the traceback entries of the program's functions alone, as
      CPython's ends there, a generated method having no line of the program. Ordering and hashing of a dataclass with subclasses are
      not supported, so they need no check.
- `__post_init__` of a dataclass runs after the fields are set, as the generated `__init__`
  calls it.
- `==` and `!=` between instances of one dataclass compare their fields, as the generated
  `__eq__` does (the same object first, so a nan field equals itself): numbers, bools, strs,
  Enums, other dataclasses, lists, dicts and tuples element by element, sets by
  their elements, `T | None`, unions
  (the member held; a union whose members' values can equal across members, such as
  `int | float`, is rejected), and other objects by identity (their default `__eq__`), through
  the runtime's `snakehead::py_eq`. The C++ is an `eq_` member. `in`, `index()`, `count()` and
  `remove()` on a list of dataclasses compare the same way (`snakehead::py_contains` and the like).
- Dataclasses (`tests/cases/dataclass_fields.py`, `dataclass_inheritance.py`,
  `dataclass_compare.py`, `dataclass_phases.py`):
  - `dataclasses.field()` with `default=`, `default_factory=`, `init=`, `repr=`, `compare=`,
    `hash=` and `kw_only=`. A factory is `list`, `dict`, `set`, a class, a function or a
    lambda without parameters; it makes a new value for each object. For a field in
    `__init__`, the value is made where a call leaves the argument out, after the arguments
    given (`snakehead::make<Inventory>(snakehead::list<Item*>(), ...)`), as CPython's
    `__init__` calls it after taking them; a field outside `__init__` (`init=False`) is set by
    the constructor, from its default or from a factory that builds a literal only (an empty
    `list`, `dict` or `set`, a lambda giving a literal). The effects and escape analyses see
    the factory's value where it is made: a factory allocates. A mutable default
    (`xs: list[int] = []`) is CPython's ValueError, rejected; so is `default=` with
    `default_factory=`. `metadata=` is a dict literal of constants (Reflection).
  - A field with `init=False` and neither (`slug: str = field(init=False)`) is assigned by `__post_init__`
    itself, on every path, else it is an error at the field (`Defassign.check_meth`); one of a method that
    `__post_init__` calls does not count, as for `__init__`. A subclass's `__post_init__` calls
    `super().__post_init__()` or assigns the fields itself. Where `self` may be seen before the field is
    there (`self.key = self.make_key()`), a read raises CPython's `AttributeError` until then
    (`Unset.post_late`). `tests/cases/dataclass_post_init_fields.py`.
  - `@dataclass(eq=, order=, frozen=, unsafe_hash=, repr=, kw_only=)`. `slots=True` and
    `match_args=` are accepted: `__slots__` only stops attributes outside the fields from being
    added, which the subset never does (`vars()` of such an object is an error). A class pattern's
    positional sub-patterns are the fields that `__init__` takes by position; with `match_args=False`
    those of the dataclass above, or none.
    `init=False` generates no `__init__`; the class writes its own, which the checker and the
    lowering handle as any class's (`cls.dnoinit`; no `dinit`), and the generated `repr`/`eq`/
    ordering and `fields()` still see the fields. Without its own `__init__` it is rejected
    (CPython would give object's constructor, which leaves every field unset).
    `order=True` gives `< <= > >=` (members `lt_`, `le_`, `gt_`,
    `ge_`), the fields compared as a tuple: the first that differs by `==` decides, all equal
    gives `<=` and `>=`; fields of ints, floats, bools, strs, fixed-width numbers, IntEnums and
    other ordered dataclasses. `eq=False` keeps object identity for `==`.
  - Keyword-only fields (`kw_only=True` on the class or the field, or after `_: KW_ONLY`)
    come last in `__init__` and take no positional argument; CPython's rule that a field
    without a default may not follow one with a default holds for the others, inherited
    fields included.
  - `InitVar[T]` fields are parameters of `__init__` passed to
    `__post_init__(self, x: T) -> None` in order, and are not stored; `ClassVar[T] = v` is a
    constant of the class ("Constants of a class" below), read as `C.X`, `self.X` or `obj.X`,
    never assigned.
  - Inheritance: a dataclass deriving from a dataclass has its base's fields first; a field
    redefined (of the same type) keeps its place with its new default and options. Between
    them, or above them, may be ordinary classes without an `__init__` (the generated
    `__init__` would not call one: rejected). An ordinary class deriving from a dataclass
    inherits its `__init__` (its `init_`), or calls it with `super().__init__(...)` from its
    own. A dataclass's `init_` sets every field, its bases' too, and then calls
    `__post_init__`, so `__post_init__` runs once, the object's own class's.
    `repr_` and `eq_` are virtual there and go by the object's class: the name printed is the
    object's own class's (`type->name`), and `==` holds only between objects of one class, as
    CPython compares classes first. A frozen dataclass (a value struct) neither derives nor is
    derived from yet.
  - Hashing: a dataclass with `eq` and `frozen` (or `unsafe_hash=True`) and no `__hash__` of
    its own hashes the fields `__eq__` compares (or those with `hash=True`) as CPython's tuple
    of them would agree: it is a dict key and set element (`hash_key` beside the class calls
    `snakehead::hash_fields`), and `in` on such a set or dict works. Its fields must be ints, floats, strs,
    bools, Enums, objects hashable themselves, or unions and tuples of those. An explicit `__hash__` with `unsafe_hash=True` is
    CPython's TypeError.
  - `replace(obj, **changes)` checks the keywords against the fields in `__init__` (a field
    with `init=False` is CPython's ValueError, as is a missing InitVar without a default) and
    makes a new object of the static type, of a class without subclasses; an object that is no
    variable (`replace(a.b, x=1)`, `replace(f(), x=1)`) is evaluated first, into a hidden local.
    `astuple(obj)` gives a typed tuple of the fields (a nested dataclass a nested
    tuple); fields that `astuple` would copy deeply (lists, dicts, other objects) are
    rejected yet. `asdict(obj)` is supported only where every field has one type (int, float,
    bool, str, an Enum): its result is a `dict[str, T]`; a dataclass of fields of several
    types would need a dict of mixed values, which the subset has no type for, and is
    rejected with that reason. `fields()` reads the class's member table (Reflection).
- `__eq__` and `__hash__` of one's own: `def __eq__(self, other: object) -> bool` (mypy wants
  `object`; `==` only compares the class with itself, so `other` is of the class there,
  `isinstance(other, C)` is true there; an override takes what its base's does, and where it returns
  `NotImplemented` for another of the family the other operand's method is asked, then identity, as in
  CPython: `Dunders.eq_may_decline`, `snakehead::asked`, `tests/cases/eq_declined.py`. An override
  that returns `super().__eq__(other)` returns its `NotImplemented` too; any other use of an answer that may be one
  is a compile-time error, as is `return NotImplemented` inside a `with` (`Hold.declining`,
  `tests/cases/eq_declined_dropped.py`, `tests/cases/eq_declined_finally.py`,
  `tests/rejects/eq_declined_*.py`)) and
  `def __hash__(self) -> int`. Without either in a class, its bases and its
  subclasses, its objects are dict keys and set elements by their identity, as in CPython
  (`Types.identity_root`; where only a subclass has one it is an error for now:
  `tests/cases/identity_keys.py`). With `__hash__` objects are dict keys and set elements
  (`hash_key` and `key_equal` beside the class). What they raise goes on from the operation that
  called them, as from `__repr__` and `__lt__` (`tests/cases/runtime_called_raises.py`).
- **The special methods operations call** (`semantic/dunders.ml`; `Check.dunder` and the functions
  after it): where the class (or one above it, generic or not) defines the method, the operation
  is a call of it, so its effects, its overrides below and its errors are any call's.
  - `o[k]`, `o[k] = v`, `del o[k]`: `__getitem__`, `__setitem__`, `__delitem__`. `o[k] op= v`
    evaluates `o` and `k` once and before `v` (held in locals, but for constants and locals only
    this function assigns), gets the item into a local, changes that (a list's `+=` in place)
    and stores it, as CPython does; so does `o.f op= v` or `xs[i] op= v` of an item whose class
    has the operator's method (`Check.aug_by_item`). `v` runs before `o` and `k` in `o[k] = v`, and `x` before `o`
    in `x in o`: a call whose receiver is not evaluated first (`Cpp_shape.receiver_late`).
  - `len(o)`: `__len__` (below 0, CPython's ValueError). `x in o`: `__contains__`.
  - A condition, `not o` and `bool(o)`: `__bool__`, else `len(o) != 0`; a `T | None` is tested for
    None first; one that no test narrows (a global a function assigns, a property, a call) is
    read once into a local. A class with neither is still no condition.
  - `for x in o`, a comprehension, `iter(o)`, `list(o)`, `sorted(o)`, `sum(o)`, `map()`, `zip()`...:
    `__iter__`, annotated `-> Iterator[T]` (a generator method, or one returning an iterator);
    `reversed(o)`: `__reversed__`.
  - `o < p` and the other orders: `__lt__`, `__le__`, `__gt__`, `__ge__`, the left operand's, or the
    right one's mirrored method where its class derives from the left's, as CPython asks them
    (`Check.object_order_of`, `snakehead::reflected_first`: one compare of the classes, and none for a
    class nothing derives from). A compile-time error where a method that may be asked first declines
    and another would answer (`Dunders.check_order`). Tests: `tests/cases/order_reflected.py`.
  - The binary operators: `__add__`, `__sub__`, `__mul__`, `__truediv__`, `__floordiv__`,
    `__mod__`, `__pow__`, `__matmul__`, `__and__`, `__or__`, `__xor__`, `__lshift__`,
    `__rshift__`, the left operand's; `x op= v` calls the in-place form (`__iadd__`...) where the
    class has it and is `x = x op v` otherwise; where only a class below has it, a compile-time error, as is the
    truth of an object that only a class below decides (its `__bool__`), in whichever module that
    class is (below). `-o`, `+o`, `~o`: `__neg__`, `__pos__`, `__invert__`.
  - `abs(o)`, `round(o)`, `round(o, n)`, `int(o)`, `float(o)`, `divmod(o, p)`: `__abs__`, `__round__`,
    `__int__` (else `__index__`), `__float__` (else `__index__`), `__divmod__`, or p's `__rdivmod__`
    (`Check.special_result`; `tests/cases/number_methods.py`, `divmod_reflected.py`). Not yet: `math.floor()`,
    `ceil()` and `trunc()` of objects, `hex()` and the like through `__index__`.
  - `o == v` of a `v` of a type no object of o's class has (an int, a str, an object of an unrelated
    class): False, and `o != v` True, both evaluated, where each side's `__eq__` begins by answering
    NotImplemented or False for another type (`Dunders.eq_other_type` reads its isinstance() tests);
    another `__eq__` there is a compile-time error (`tests/cases/eq_other_types.py`).
    So is `a == b` of `T | None`s: the objects' `==` where neither is None, else whether both are
    (`Check.compare_optional`, `tests/cases/eq_optional.py`).
  - `sorted()`, `list.sort()`, `min()` and `max()` of objects (a list of them, or the arguments of
    `min(a, b)`) without `key=`: `<` (`>` in `max()`) of two of them, `__lt__` or the order of
    `@dataclass(order=True)`, made as `lambda a, b: a < b` where the call is (`Check.order_fn`) and
    called by the runtime's own sort (`snakehead::list::sort_less`, `list_first`; the VM's
    `sort_less`), in CPython's order. `heapq`'s min-heap and `bisect` have functions of their own for
    objects, which take that lambda (`Check.objects_function`). A class with `__gt__` alone is
    ordered through it: `a < b` is `b.__gt__(a)` (`Dunders.mirrored`). Not yet: a set of objects,
    `heapq.nsmallest`, `nlargest`, `merge` and the max-heap. Tests: `tests/cases/sorting_objects.py`,
    `std_heapq_objects.py`.
  - The reflected ones (`__radd__`...): `a op b` calls a's `__op__` where its class has one that takes
    b, else b's `__rop__` of a, as mypy chooses; a is evaluated first in both, and two objects of one
    class have `__op__` alone (`Check.reflected_binop`, `Dunders.reflected`). `return NotImplemented` in
    such a method, or in `__lt__` and the other orders, raises CPython's TypeError, which names the
    operands' classes (`Check.operator_declined`). Compile-time errors where the objects or their
    values would decide the method: a class below a's with another `__rop__`, which CPython calls first;
    an `__op__` that may decline where b's `__rop__` takes a; an `__op__` that does not take b and never
    declines, which CPython calls first; `super().__lt__(other)`, or another order's, that may decline
    (`Dunders.order_declines`). The message differs from CPython's in two cases: `a >= b` answered by b's
    `__le__`, which declines, names `<=` (the others alike), and a str or another sequence on the left of a
    `__radd__` or `__rmul__` whose parameter is a union gets the general one. Tests: `tests/cases/operators_reflected.py`,
    `tests/rejects/operator_*.py`, `order_declined_super.py`. Which operands a method declines is read from its isinstance()
    tests (`Dunders.declines`, `declines_type`). `x op= b` where b's class alone has the method is
    `x = x op b`, a list's too (`tests/cases/aug_reflected.py`). `__radd__ = __add__` in a class body is a def of the
    second name with the first's body (`Syntax.Overloads.aliases`; `tests/cases/operators_dates.py`).
  - What an operation does with an object may depend on the classes below its static class, some
    declared in modules checked later (those that import this one). Every such check, of these
    methods and of what `@dataclass` generates (printing, `==`, order, `astuple()`), runs where
    the use is and again once every module is checked (`semantic/closed_world.ml`), with the
    error at the use, naming the class below (`tests/modules/subclassed`,
    `tests/rejects/modules/below_*.py`). `str(e)` and `repr(e)` of an exception
    ask the object's class where one below the static one has a `__str__` or `__repr__` of its own
    (`snakehead::exception_own_str`, `Effects.exception_texts`; `tests/modules/excshown`).
  - **Iterator classes**: a class with a `__next__` is iterated by loops, comprehensions, `list()`,
    `sum()` and the like, and where an `Iterator[T]` is expected (`return self` in an
    `__iter__(self) -> Iterator[T]`); its `__iter__` may be annotated with the class itself.
    `next(o)` calls `__next__`, and `next(o, default)` catches its StopIteration. Compiled code walks
    a generator, so the class gets one more method, which calls `__next__` until it raises
    StopIteration (`Syntax.Iterclass`); a traceback does not show it. One difference: `iter(o) is o`
    is False where `iter(o)` is that generator. Not in dynamic code, which calls `__next__` itself.
    Tests: `tests/cases/iterator_classes.py`, `tests/rejects/special_iterator_class.py`.
  - **Reflected operators**: `__radd__`, `__rtruediv__` and their like where the left operand is an
    int, a float, a bool or a str, which knows nothing of the class (`tests/cases/reflected_operators.py`).
  - **Slices**: `o[a:b:c]`, `o[a:b] = v` and `del o[a:b]` give the method a `slice` where its parameter takes one
    (`slice`, `int | slice`, an overload). `slice` is a class of `stdlib/snakehead_slice.py`, which a module that
    names it imports (`Syntax.Implicit_import`): its bounds are ints or None, with `start`, `stop`, `step`,
    `indices()`, `repr` and `==`. `xs[k]`, `xs[k] = ys` and `del xs[k]` of one, `xs` a list, a str, a `tuple[T, ...]`,
    a bytes or a bytearray (`Check.sliced_by`; `tests/cases/slice_objects.py`).
  - Not yet: `in` through `__iter__` or `__getitem__`, an in-place
    operator returning NotImplemented, `__missing__`, and calling one by name (`o.__len__()`).
  - **`__call__`**: `o(...)` is a call of the method, with its defaults and keywords, and so is
    `o.__call__(...)`. Where a `Callable` is wanted (a parameter, an annotated name, `key=`, `map()`) the
    object is its bound `__call__`, or the lambda calling it where the method takes more parameters than
    the `Callable` (`Check.callable_wanted`; `tests/cases/callable_objects.py`).
  - Tests: `tests/cases/special_methods.py`, `special_methods_generic.py`,
    `special_methods_truth.py`, `special_methods_aug.py`, `init_dispatch_special.py`, `tests/rejects/special_*.py`.
- A frozen dataclass without a `__hash__` of its own is a dict key and a set element by its
  fields, as the `__hash__` `@dataclass(frozen=True)` makes: `hash_key`, `key_equal` (its
  `eq_`) beside the class, written for
  the classes some key or element type reaches (`cls.hashed`).
- `__str__`, `__repr__` and `__format__` of one's own (`def __str__(self) -> str`,
  `def __format__(self, spec: str) -> str`), in frozen value dataclasses too: `print`, `str()`
  and `%s` call `__str__`, f-string `{x}` and `format(x)` call `__format__` (with the spec,
  `""` for none), `repr()`, `!r` and containers `__repr__`.
- **A field declared in the class body**, `x: T` with no value (`tests/cases/class_declared_fields.py`), in an ordinary
  or an exception class: the field's type, whichever code gives it its value. `__init__` may then assign it without an
  annotation. A field that `__init__` does not assign, or of a class that has none (a base that only says what its
  subclasses have, dataclasses too), may be read before it is set: such a read is CPython's `AttributeError`
  (`Unset.late_fields`). A subclass that declares it again, in the same type, has the one field; in another type, an error.
  With its value after it in the same body (`x: int`, then `x = 3`) it is a constant with a hint. Otherwise a name is not
  both: a field declared here that this class or one above it has as a constant, a method or a property, and a constant,
  method or property of a class below the one that declares it, are errors (`tests/rejects/class_declared_*.py`), since a
  read of the field does not look in the classes (`Decl.no_declared_twice`). Give it a value where it is declared, `n: int = 0`, for
  subclasses to set `n = 5`.
- **Constants of a class** (`tests/cases/class_constants.py`, `class_constants_values.py`, `tests/modules/classconsts`): a
  name bound in the class body (`NAMES = ["a", "b"]`, `sides = 3`, `limit: int | None = None`),
  a class-level `Final` and a `ClassVar` of any type, in ordinary classes, exception classes, generic
  classes and dataclasses (where an annotated name without `ClassVar` is a field).
  - A number or a bool written as one is a `static constexpr` member (`Shape::sides`), as a
    `ClassVar` of an int, float, bool, Enum or fixed-width constant is, where C++ has the value as a
    constant expression (not `1 / 3`, a float's `//` and `%`, or `True + 1`). Its C++ name is a hidden
    one where a base's objects have a field of the name (`Cnames.const_member`): `B.x` is the constant, `b.x` the
    field. Any other value is a
    variable of the module under a hidden name (`$class_Shape_names`, or a module constant where it
    folds), assigned by a statement after the class (`Class_consts`): evaluated once, where CPython
    evaluates it, and one object that every reader shares. A function such a value calls may not name the
    class anywhere in its body, a branch not taken included: its name is bound once the body ends. A name the class body bound before is
    read there through the class; a comprehension's body does not see it, as in CPython.
  - `C.X` reads the value of the nearest class that binds X. Read through an object, `cls` or
    `type(x)`, it is the value of the object's class: where some class of the program gives the name
    another value below a class (`Class_consts.maybe_overridden`, known once every module is
    parsed), the read is a call of a hidden class method that each such class overrides
    (`Check.const_getter`), so a base class reads what a subclass of another module binds. A `Final`,
    and a name bound by one class, is read directly.
  - A subclass's value has the type of the base's, or part of it (mypy's rule); a `Final` is not
    given another.
  - `C.X = v` and `C.X += v` (`tests/cases/class_attributes.py`, `tests/modules/classattrs`) assign an
    attribute C's own body binds, from any module: it is a variable of C's module then, a number too
    (no `static constexpr` member, so the module's interface says it), and a module variable to the
    analyses. The program is loaded again once such an assignment is found
    (`Class_consts.found_assigned`). Subclasses and objects read it as above.
  - `self.x = v` and `o.x = v` over a class body's `x = 0` (`tests/cases/class_attribute_defaults.py`,
    `class_attribute_narrowed.py`) give
    the object one of its own: x is a field too, of the topmost class of the chain that binds it
    (`Hir.instance_attributes`), with a set bit. A read tests the bit and reads the field, or
    else the class's as above (`Check.instance_attribute`), so a subclass's value is the default of
    its objects; it narrows as a field does. The program is loaded again when the checker finds such an
    assignment (`Class_consts.Load_again`), so another module may be the one that assigns. The attribute
    is annotated in the class unless its value is a number, a bool, a str or a bytes. Not for a
    `ClassVar` or a `Final` (mypy's errors), nor yet in a dataclass, for a name assigned on the class
    too (`C.x = v`), in a class pattern, through a Protocol, with a computed name or `vars()`, and
    `self.xs += v` of a list, dict or set.
  - Not yet, and rejected: `B.X = v` where only a base of B binds X (CPython gives B its own), `cls.X = v`
    and `type(self).X = v`. Nor are a name bound twice in one body, an annotation without a
    value, `x = None` without a type (write `x: T | None = None`), and one that is a method in the
    base or the subclass.
  - One that holds a function is read and called on the class (`C.key(3)`, `cls.key`); reading it
    through an object is rejected, where CPython binds it to the object as a method (mypy's types do
    not say so). `if self.limit is not None` narrows a constant that no subclass gives another
    value; of another, read it into a local.
  - Dynamic code reads them by the same hidden methods, which every class has in a program with a
    dynamic module (in the VM; in C++ such a read stops as not run yet).
  - `cls.x = v` in a class method assigns the class's own constant where no class of the program derives from it
    (`Check.only_class`; `tests/cases/class_method_attributes.py`); of a class with one below it, and `D.x = v` of a constant that a base of `D` binds, an
    error: CPython would give the class an attribute of its own.
  - A descriptor, `width = Bounded(0)` with a `__get__` in `Bounded`, is a property whose functions call the descriptor's methods
    (`syntax/typed_descriptors.ml`; dynamic code has its own way, `syntax/descriptors.ml`). `__get__` may have one overload for None and one for
    an object, the class may be generic (`count = Field[int](3)`, or `Field(3)` where an argument says the type), and `@cached def name(self) -> str`
    makes one of a method. Reading the class's (`Box.width`) works where `__get__` takes None; `__set_name__` is called. Errors:
    - one that the text does not show to be a descriptor: it is made by a call of its class, or of a function whose result has that class as its hint;
    - one in a dataclass, in a generic class, or in a class inside a function or a class; `C.x = v`, as of every attribute of a class;
    - a store into one without a `__set__`, which CPython keeps in the object; a `__set__` that takes other types than `__get__` gives; `__delete__`'s `del`;
    - one of dynamic code in a class of typed code. The other way round works.
  - Reflection lists them as ClassVars; `getattr` with a computed name reads the numbers, and is
    the `TypeError` of row 18 for another value.
- **`__slots__`** in a class body (`tests/cases/class_slots.py`): a tuple or a list of names written out, or one
  name. It changes no layout: what CPython refuses is refused when compiling (`Decl.declare_slots`,
  `check_slots`): a name that is no identifier or that the body binds too, an attribute that no class of a
  chain without a `__dict__` names, `vars()`. `__dict__` and `__weakref__` among them are refused; the `__slots__` of
  dynamic code's classes is a class attribute like others there, not checked yet.
- **Static and class methods, properties** (`tests/cases/class_level_methods.py`,
  `class_level_final.py`, `property_setters.py`, `fault_class_method.py`, `tests/modules/classlevel`):
  - A `@staticmethod` or `@classmethod` is a method as any other (`Hir.is_class_level`), so
    overriding, defaults, generators, generic methods, effects and the VM's calls are the
    methods' own: `obj.m()` is a virtual call where a subclass overrides it. Called on the class
    (`C.m()`, `Box[int].m()`, and `Box.of(1)` where the arguments give every type parameter), it
    runs on the class's *class object* (`Hir.ClassObject`, `snakehead::class_object<C>()`): one
    object of static storage with C's type that no `__init__` ran on, which the method reads for
    its type alone; a value struct's is `C{}`, and the VM makes one for the call. A static method
    outside any family of overrides is a C++ static member (`C::m(x)`).
  - `cls` in a class method is the class of the object it runs on (`type(this)`): `cls.m()` and
    `cls.X` go through that object, `cls.__name__` and `cls` as a value are its type's, and
    `super().m()` calls the base's. `type(x).m()` runs on `x`.
  - `cls(a, k=b)` makes the class the method was called on, a subclass's too. For each shape of
    such a call (how many positional arguments, which keywords) the class gets a *maker*
    (`Decl.add_makers`): a hidden class method `$new_...` that returns `C(...)`, its parameters
    of the types C's own `__init__` takes, which every subclass overrides with a call of itself (in its
    own module: the class above need not know it). So a subclass's own `__init__` and defaults
    apply, and one that does not take the arguments raises CPython's TypeError. Where a
    parameter has another type than the argument, the maker passes a value the parameter takes (a member
    of a union, a subclass's object: tested) and raises TypeError for any other before the object is made
    ("B.__init__() argument 1 must be str, not int"), where CPython runs the `__init__` (SPEC.md 8.1
    item 31; `tests/cases/class_make_types.py`, `tests/expect/classes`). `B.make()`, whose every call of
    `cls(...)` would raise so, is a compile error. A value struct and a `@final` class have none of
    their own (a `@final` one overrides its bases'): there `cls(...)` is `C(...)`. No traceback shows a maker, as none shows a trampoline.
  - `@x.setter` declares the setter under a hidden name (`Hir.property_setter`): `o.x = v` is a
    call of it, the value evaluated before the object as CPython does, `o.x op= v` reads the property, then
    evaluates `v`, then writes (an int, a float, a bool, a str or a fixed-width number). In
    `__init__`, `self.x = v` runs a method on `self`, so every field is assigned before it. The setter takes
    the type the getter gives; a subclass overriding the property gives a setter too.
  - Not yet: `cls(*args)`, `cls(...)` in a generic class, a call on a class deriving from a host
    class (on an object of it works), a static or class method overriding another kind, either in
    a Protocol, a deleter, and an object's method called on its class
    (`C.m(obj)`).
- **A name that is private to our own standard library** (built, 2026-12-26, for 0.4; `tests/corpus/own_private_names.py`, `own_private_places.py`, their
  dynamic copies, `own_private_names_threads.py`, `tests/modules/ownnames`). `random.Random` here has an `_index` that CPython's has not, so in a class below it
  `self._index = 3` must be a member of its own. `semantic/private_names.ml` lists those names by class (`tools/private_names.py`
  writes it). Where a class of the program gives itself one of them (`Decl.private_clashes`), the name is noted, the rest of the
  program is checked to meet the others, and the program is loaded again: `syntax/own_member.ml` then spells the name with a mark
  in the program's own modules, right after `Mangle`, and never in `stdlib/`. So all that follows sees two names. A person sees the
  one that was written: in messages, tracebacks, reprs, `fields()`, `vars()`, `__match_args__`, a dataclass's keyword
  arguments; and it is the text by which `getattr()` and a format field (`"{0._index}"`) find the member. In a class's body a name read is the
  member once a statement before has bound it, and the module's until then. A module's name, a TypedDict's key and a class defined in
  another keep the name as written. In the C++ it is `_index_`. Every class of such a program has the marked name;
  a class whose member of that name comes from a class above it where the name is CPython's too, or a host's, finds that one (`Hir.member_of`).
  Our private members are not there for a program: `random.Random()._index` is "has no attribute" in typed code and an `AttributeError`
  in dynamic code, `hasattr()` and `getattr()` with a constant name and a format field see none, and `vars()` leaves them out.
  The standard library's own code always reaches them: a program that stores a name made as it runs (`setattr(x, name, v)`) may store any name,
  but never one of these, since what it stores by such a name is a member of its own (`Types.own_value_over`, `tests/corpus/stored_names_std.py`).
  One is still seen: of a `GzipFile` in dynamic code, compiled to C++, `hasattr(f, "_fp")` is True, since our `LZMAFile` and `BZ2File`, which
  have a `_fp` in CPython too, keep it in the same base class. But eight that the compiler writes into a program's own code can still be read in typed code, by a program that
  names them: `_as_dict`, `_shown`, `_whole`, `_several`, `_findall_texts`, `_findall_groups`, `_split_texts` and `_taken`.
  A program without such a pair is loaded once, as ever. A module loaded at run time makes no pair (its classes derive only from its
  own); it finds the program's members by the names as written (`tests/loading/own_names_app.py`).
- **`typing.Self`** (`tests/cases/typing_self.py`, `typing_self_more.py`): in the annotations of a
  class's methods and fields, the class of the object. It is a type of its own to the checker
  (`Types.self_class`: an instance of the class, below it), so a Self is a `Shape` and a `Shape` is no
  Self, as mypy has it; `self`, `cls(...)` and `type(self)` are of that type in a method whose
  signature names Self. In C++ and in the VM it is the class.
  - A call on an object of static type `Circle` gives a `Circle` (`Types.member_ty`). Where the method is a
    base's, the C++ method gives a `Shape*`, which the call reads as a `Circle` with a check
    (`snakehead::narrow_object`): it is one, unless an object was passed or stored through the
    base's type (`shape.parent = Shape()` where `shape` is a `Circle`, then `circle.up()`), which mypy does
    not see either; there it is a TypeError where CPython goes on. An override gives its own class
    (a covariant return).
  - Not yet: a Self inside another type (`list[Self]`, `Iterator[Self]`, `Box[Self]`) of a base's method or
    parameter used on a subclass's object, a field of type Self read on one, an override of a method with a Self
    parameter, a method naming Self as a value of a subclass's object, and Self in a Protocol or an Enum.
- **One virtual family** (option (a)): as in CPython, where `object.__str__`
  calls `__repr__` and `object.__format__` is `str(self)` for an empty spec, the three are
  virtual methods of the class that first defines one of them, whatever the declared type.
  `Decl.text_defaults` gives a class two defaults, kept as method records in no method list
  (`Hir.cls.dstr`, `dfmt`, like a dataclass's `dinit`): the default `__str__` on the class
  that first defines `__repr__` (or generates one) with no `__str__` above, and the default
  `__format__` on the topmost class that defines any of the three without `__format__`. A
  subclass's `__str__` or `__format__` overrides them (`Decl.overrides` makes them virtual),
  and `Hir.str_method` / `format_method` give what a call reaches: the class's own or
  inherited method, else the default. `print(x)`, `str(x)`, f-strings and `format()` call
  them (`Builtins.via_str`, `via_format`); their C++ (`str_() { return repr_(); }`,
  `format_(snakehead::str) { return str_(); }`) is written once something calls them
  (`dstr_used`, `dfmt_used`; a dataclass's `repr_` is then generated too). A default
  `__str__` counts as `repr()` for the evaluation order, a default `__format__` as its
  `__str__`; a virtual call as any override. A class deriving from a built-in (an exception,
  whose `__str__` is `BaseException`'s) or a host class, a frozen dataclass (a value struct,
  with no virtual methods), a NamedTuple and a TypedDict get no defaults; an Enum with
  members has no subclasses, so its own `__str__` and `__repr__` are all there is.
- A `T | None` of an object type prints as `None` or as the object's `__str__`, alone (`print`,
  `str()`, f-strings), and as its repr as a dataclass's field
  (`@dataclass class T: parent: "T | None" = None` shows `T(v=2, parent=T(v=1, parent=None))`)
  and in containers. A union holding objects prints them by `__str__` too. The runtime
  makes that text (`snakehead::str_text`, which `print`, `snakehead::format` and the generated
  `union_text_` call: the object's `str_()` where its class has one, else its repr), so no
  check for a user exception follows it: an `__str__` that may raise there (one of a subclass
  too) is rejected, and so is formatting such a value whose class (or a subclass) has a
  `__format__` of its own, which the runtime does not call (`Effects.runtime_text`, checked
  over the whole program).
- Tuples print as CPython prints them (`(1, 'a')`, `(7,)`), and so do frozen value dataclasses.

## Classes below a built-in type

In dynamic code a class may derive from `dict`, `list`, `set`, `frozenset`, `int`, `float`, `str`, `bytes` or `tuple`
(`Dynamic.builtin_bases`, `Syntax.New_method`; `tests/vm/cases/dynamic_below_*.py`):

```python
class Metres(int):
    def __new__(cls, value, note=""):
        self = super().__new__(cls, value)
        self.note = note
        return self
```

- Such a class derives from one of the library's that holds the value: `stdlib/_dyn_bases.py` has those of the containers,
  `stdlib/_dyn_values.py` those of the values that never change. What the built-in type does is done with the value held, and gives a
  plain one, as CPython's own methods do: `Metres(3) + 1` is an `int` unless the class has an `__add__`.
- The runtimes know one by these bases (`snakehead::dyn::built_in_above`): `isinstance(x, int)` is True of it, and where typed code or
  a built-in function takes an `int`, a `float`, a `str` or a `bytes`, it gets the value held.
- The object is made as CPython makes it: `int.__new__` takes the class's arguments, whatever its `__init__` does, and a `__new__` of the
  class's own passes on what it wants. An `__init__` that takes more than the value needs a `__new__` beside it, as in CPython.
- Not yet: a built-in type that is not the last of several bases (`class C(int, Mixin)`; `class C(Mixin, int)` is supported),
  `bytearray` and `bool`'s kin, `copy.copy()` and `pickle` of such an object, an `__iter__` of the class's own below a container, a
  `__new__` below `dict`, `list` or `set`; in typed code none of them.

## Classes defined inside classes

`class A: class B: ...` (`compiler/ocaml/src/syntax/nested.ml`; `tests/cases/nested_classes.py`,
`tests/modules/innerclasses`, `tests/vm/cases/dynamic_nested_classes.py`): the inner class is a plain class, a
dataclass, an exception, an Enum or a Flag, a Protocol, a TypedDict or a generic class, to any depth. It is no closure, as in CPython.

- **How.** The inner class becomes a class of the module, right before the outer one, by its qualified name `A.B`, which no
  name of a program can be. `__name__` is `B` and `__qualname__` is `A.B`; each text has the one CPython puts in it.
- **Its names.** `A.B` anywhere, in hints, bases, `isinstance`, patterns and `except` too; `m.A.B` of a module;
  `D.B` where `D` derives from `A` (`Front.inner_class`); the bare `B` in the body of `A` itself, its methods' hints,
  decorators and defaults included, and not inside a method, where CPython does not find it either.
- **`self.B` and `cls.B`** in a method of `A` or of a class deriving from it are the class the text names. In CPython the object's class
  decides, so where a subclass has a `B` of its own they are a compile error in typed code (`Front.inner_overridden`). In dynamic
  code `B` is a class attribute as well (`Dynamic.class_attrs`): `self.B`, `k.B` of any `k`, `getattr` and
  `hasattr` read it from the object, a subclass's own included. A typed module's inner class is not read this way
  from dynamic code: `k.B` is an AttributeError there and `hasattr(k, "B")` False.
- **What the bodies compute** runs in CPython's order in dynamic code, where the inner body and the outer one both do: what the inner one computes is
  given where its statement was (`Syntax.Class_scopes.in_order`). In typed code two such bodies are an error.
- **Not supported**, each an error: a class in the body of an Enum, a NamedTuple, a TypedDict or a Protocol, or of a generic
  class whose type parameter it reads; an inner class with a private name (`__B`); `A.B = x`; `a.B` of an object that is not
  the method's own; one name for the class and something else in the body.

## Classes defined inside functions

`def f(): class C: ...` (`compiler/ocaml/src/syntax/local_classes.ml`; `tests/cases/local_classes.py`, `dynamic_local_classes.py`), in
functions, methods and functions of functions, in typed and in dynamic code. The class becomes one of the module, right before what holds
the function, by the name CPython calls it: `__qualname__` is `f.<locals>.C`.

CPython makes a new class each time the statement runs; here it is one for all the calls, so `is` and `isinstance` take the classes of two
calls for the same ([differences.md](differences.md)).

**In dynamic code** a class may depend on the call: its methods read (or by `nonlocal` set) the function's variables, its body computes values
(`xs = []`, a loop, a dataclass's default value), something stores its attributes, a function decorates it, or its statement is in an `if`,
a loop, a `with` or a `try`. `compiler/ocaml/src/syntax/class_scopes.ml` leaves in the class of the module what is the same in each call, and puts
the rest where the statement was. A variable that changes once the class has it is in a cell that both have (`syntax/cells.ml`). Such a class is one of two:

- **It is only made and asked for in the function** (`C(...)`, `isinstance(x, C)`, `type(x) is C`, `C.f`, a base of another such class), and what it has of the call
  is variables alone. Each object then has the variables of the call it was made in, a hidden first argument of `__init__`; the function may run any number of times, and
  an object of one call is no instance of another call's class, as in CPython. So a decorator that gives `Wrap(f)` works.
- **Any other**: the class itself is a value (`return C`), has a computed body, a decorator, `__new__`, `__slots__`, a static or class method that
  reads the variables, or a base such as an exception. What it reads is in variables of the module. A second run of its statement would make another class with
  other values, so it is a `TypeError` that says so ("... is made a second time, with other values"), unless what the class reads is the same as before.

A class that does not depend on the call has neither, and may be made any number of times. Of an object of the first kind, `type(x)(...)` outside the class's methods is a
`TypeError`, and the count in the error of a wrong number of arguments is one higher. A dataclass's computed default value of a class without a hash is
CPython's `ValueError`; to know it, the class statement calls the value's `__hash__`, which CPython does not. Cases: `tests/vm/cases/dynamic_function_class*.py`,
`tests/expect/dynamic/function_class_twice.py`.

Errors at compile time in dynamic code: a base that is a variable of the function; a body that computes `__slots__` or another special name,
or has a `del`, a method given another name (`g = f`) (but a special one, `__radd__ = __add__`) or a name that it may leave without a value; `x = x`, where CPython reads
the module's `x`; an Enum or a NamedTuple with a computed value.

**In typed code** a class of which more than `is` could be seen is an error at compile time: one that reads a
variable of the function, whose body computes a value (`xs = []`, a call; a dataclass's `field()` may), or whose own attributes the
function stores (`C.n += 1`). So are: a class in an `if`, a loop, a `with` or a `try` of the function; an Enum, a NamedTuple, a TypedDict or a Protocol; type parameters; a
class inside the class; and the class's name used for anything else in the function.

In both, so is a base that the module defines after the function.

## Runtime type information

C++ RTTI is off (`-fno-rtti`, `/GR-`; SPEC.md 6). Snakehead's runtime type information is the
`snakehead::Descriptor` of an object's type (`runtime/include/snakehead/core.hpp`), behind the extension
pointer of the `snakehead::gc::Type` every heap object's header points to.

**Which types script code sees**:
a type is visible to
script code exactly when its `snakehead::gc::Type`'s extension pointer is set, to its descriptor. The
compiler sets it for every generated heap class, the runtime for its own types, and a host class
through `snakehead::heap_type<T>()`. A host type keeps a plain `snakehead::gc::Type` with a null extension
until a binding exposes it, by filling the pointer in with the descriptor it makes for
it; the collector never reads the pointer. Debug builds check "extension pointer not null" in
`snakehead::descriptor_of`, which every RTTI read of an object goes through (`isinstance`, `type(x)`,
boxing into `Any`, a fault's message). The member table hangs off the descriptor.

**The descriptor.** An aggregate of `name` and `base`, then:

| field | what |
|---|---|
| `type` | its collector type (`&C::gc_type`); null for a type no heap object has (`int`, a value struct) |
| `module` | `__module__`: `"__main__"` for the program's first module, the module's Python name otherwise, `"builtins"` for the runtime's types, the stub's module for a host class |
| `id` | the type id: FNV-1a (64 bits) of `module.name`, `snakehead::type_id("shapes", "Circle")` (a `constexpr` function, so the descriptor stays a constant) |
| `kind` | a `snakehead::Kind`: `Class` for a heap class, `Value` for a value struct, `Enum` for an Enum (printed `<enum 'Color'>`), `Int`, `Str`, `List`... for the runtime's types; what `isinstance(x, list)` of an `Any` reads |
| `flags` | `snakehead::DescFlags`: `host` for a host class and one deriving from one; `closed` and `complete`, which reflection computes once the program reflects (Reflection; unset, the answer that is never wrong, otherwise) |
| `object_offset` | where the `snakehead::Object` part sits in the C++ object, `snakehead::object_offset_of<C>`: after the vtable pointer in a class with virtual functions, 0 otherwise |
| `depth` | the number of ancestors (0 for a root) |
| `display` | the ancestors, root first: `display[i]` is the one of depth `i`; `snakehead::ancestors<Shape, Square>` |
| `members` | reflection's member table once the program reflects (Reflection); null otherwise |

`name` stays what an uncaught exception prints (`inventory.StockError`; the first module's
classes unqualified, as CPython prints them); `__name__` is its part after the last dot. A
generated class's collector type and descriptor are written by the compiler, each pointing at the
other:

    const snakehead::GcType Cube::gc_type{sizeof(Cube), &snakehead::trace_object<Cube>, Square::gc_type.finalize,
        false, 0, &Cube::descriptor};
    const snakehead::Descriptor Cube::descriptor{"Cube", &Square::descriptor, &Cube::gc_type, "__main__",
        snakehead::type_id("__main__", "Cube"), snakehead::Kind::Class, 0, snakehead::object_offset_of<Cube>, 2,
        snakehead::ancestors<Shape, Square>};

A host class's by `snakehead::heap_type<T>()` (`snakehead::heap_type<T, &T::finalize>()` with a finalizer)
and `snakehead::describe<T, Ancestors...>("Name", "module")`: the ancestors given as
C++ types (a `static_assert` checks that `T` derives from each) give its base, depth and display
at compile time, so a host descriptor needs no initialisation order between translation units.
A descriptor written as an aggregate without them is a root (debug builds stop the program if it
names a base without a display).

**The subtype test.** `snakehead::is_subtype(d, c)` is `d == c || (c->depth < d->depth &&
d->display[c->depth] == c)`: two comparisons and a load, whatever the depth, across modules and
for host classes (which the base walk it replaces was not: it was linear in the depth). On a
chain of eight classes (`tools/rtti_bench.cpp`, clang 18 -O2, Windows), per test:

| | random pairs of depth 0-7 | one pair, depth 7 against depth 1 |
|---|---|---|
| the loop alone | 1.6 ns | 1.6 ns |
| the base walk | 12.0 ns | 2.9 ns |
| the display | 6.5 ns | 2.2 ns |

(A fixed pair lets the branch predictor learn the walk's loop; random pairs are its worst case.)

**Narrowing to a subclass.** `isinstance(x, C)` on a value of class type `B` (or `B | None`), `C`
a subclass of `B`, is `snakehead::is<C>(x)` (not None, and the descriptor test); `isinstance(x,
(C, D))` tests each; `type(x) is C` (`==`, `is not`, `!=`) compares descriptors,
`snakehead::type_of(x) == &C::descriptor`. They narrow `x` as mypy does (in an `if` and its `else`,
after `and`, `or` and `not`, after a body that leaves): a local reads as `static_cast<C*>(x)`, a
field is read again through `snakehead::narrowed_as<C, B>(x, where)`, which checks it once more (a
call since the test may have stored another object: a TypeError, `field 'item' of 'Holder':
expected Circle, got Shape`, as `snakehead::narrowed_member` for unions; a field that is None
by then and has an attribute read or stored is CPython's AttributeError, the attribute's name
passed as a third argument). A local a nested function assigns (`nonlocal`, a cell) is read the
same way as a field: `narrowed_as`, `not_none`, `narrowed_member` and `union_cast` with their
checks, since any call may have stored another value in it. `isinstance(x, (C, D))` narrows to the nearest class both derive from when that is
below `B`. This covers host classes and script subclasses of host classes (the host's class is a
`B` like any other). `isinstance(x, B)` of a `B` is true (of a `B | None`, `x is not None`);
`isinstance(x, D)` of an unrelated class is false (single inheritance), rejected when `x` is not
a plain read. No `dynamic_cast` anywhere.

**type(x).** `type(x)` is a type object, `type[B]` in the checker (`TType`), a `const
snakehead::Descriptor*` in C++: an object's descriptor (`snakehead::type_of`, `&snakehead::none_type` for
None); for another value one known when compiling (`&snakehead::int_type`, `&snakehead::list_type`,
`&snakehead::StrObject::descriptor`...), so the argument must then be a plain read (a name, a field,
a literal); `type(x).__name__` of a union asks which member it holds (`Check.union_type_name`,
`tests/cases/type_name_union.py`). It has `__name__`, `__qualname__` (`A.B` of a class defined inside another) and `__module__`
(`snakehead::type_attr_name`, `snakehead::type_attr_module`), prints as CPython prints it (`<class
'int'>`, `<class '__main__.Shape'>`, `<enum 'Color'>`: `snakehead::type_repr`) in `print`, `str()`,
`repr()` and f-strings, may be held in a local, and compares with `is`, `==` (the same: no
metaclasses) with a class, a built-in type name or another type object. `C.__name__`,
`C.__qualname__` and `C.__module__` of a class are constants.

**Value structs and Enums.** Their values carry no descriptor (decided here): they are never
behind a base-class type, so `isinstance` on them is answered by their static type, and adding a
header to every value would change their layout and cost. Their types have one (N10), a
constant the compiler generates, with a null `type`: a value struct's static member
(`const snakehead::Descriptor Point::descriptor{"Point", nullptr, nullptr, "__main__",
snakehead::type_id("__main__", "Point"), snakehead::Kind::Value};`, beside the struct), an Enum's a
constant next to it (`inline constexpr snakehead::Descriptor Color_type_{..., snakehead::Kind::Enum};`).
`type()` of one is its address (`&Point::descriptor`, `&Color_type_`), for its names, identity and
text.

**hasattr, getattr, setattr** with a constant name (a computed one is reflection's: SPEC.md 3.6,
Reflection).
Where the declared class has the attribute (a field or a method, its own or inherited) the call
is answered when compiling: `hasattr` is true (of a `B | None`, `x is not None`), `getattr(x,
"a")` is `x.a`, `setattr(x, "a", v)` (a statement) is `x.a = v`. Where only subclasses have it,
the compiler finds them among every class of the program (closed world: the program's modules
and its host stubs; a subclass deriving from another that has it is covered by that one):
`hasattr` is `isinstance(x, (S1, S2...))`, which narrows `x` as above; `getattr` (one such
subclass) reads `snakehead::attr_as<S, B>(x, "a")->a`, CPython's AttributeError (`'Shape' object has
no attribute 'r'`) as a fault when `x` is not one; `getattr(x, "a", default)` tests first;
`setattr` stores through it. The modules are checked one at a time, in import order, so the
subclasses are found among those checked so far and checked again once all are
(`Check.recheck_attributes`): a subclass with the attribute in a later module (one importing
this one) is an error that says to test `isinstance` instead. `x` and a default must be plain
reads. A ClassVar counts as an attribute.

**Structural types and dataclasses** ("Structural types", "Dataclasses"). A NamedTuple and a
dataclass are classes like any other: a heap one has its descriptor and narrows, a value one is
a value struct. A dataclass hierarchy's generated `__eq__` compares the two objects' descriptor
pointers first (CPython compares classes), and its `__repr__` names the object's own class by
`snakehead::type_short_name` (its `__qualname__`, without the module an imported class's descriptor
name carries). A TypedDict is a dict at run time: `type()` of one is `&snakehead::dict_type`;
`isinstance` of one or with one, and `hasattr`/`getattr`/`setattr` of one (its keys are no
attributes), are errors. A Protocol value is stored behind its erased wrapper (`P_of<T>`),
whose descriptor is the wrapper's, not the object's: `isinstance(x, C)` of a Protocol value asks the object it holds
(`snakehead::proto_object`), `type()` of one is an error yet, and `hasattr`/`getattr`/
`setattr` answer only the Protocol's own members.

**Type ids.** Stable across builds and processes (they depend only on the name). Once every
module is checked, the compiler hashes the program's classes, host classes and the runtime's
types and rejects two different names with one id (`Check.check_type_ids`). The instances of a
generic class share their generic's id and name (they are one Python class); their descriptors'
addresses tell them apart.

**For the other features** (their sessions call these):

- *`Any`.* A box holding an object can narrow it with the same
  test: `snakehead::is_subtype(snakehead::descriptor_of(o), &C::descriptor)` or `snakehead::is<C>(o)`, then `static_cast`; a
  box tag for a value of another type can be the runtime descriptor of its type (`&snakehead::int_type`,
  `&snakehead::float_type`, `&P::descriptor`...), so one comparison of descriptor pointers
  (or of `id`s, where a stable number is wanted, as in a serialised box) answers `isinstance` for
  every type. The checker side: `InstanceOf (x, c)` is the HIR test, `Narrow.narrowings` its
  narrowing.
- *`match`.* A class pattern `case C(...)` on a class-typed
  subject is `InstanceOf (subject, C)` and binds the narrowed subject as above.
- *Runtime-checkable Protocols* (not built: `isinstance()` with a Protocol is an error). The
  compiler sees every class (and host class), so for each
  `@runtime_checkable` protocol an `isinstance` tests it can compute the conforming types and
  emit their ids, sorted, as a `snakehead::ProtocolTable`; the test is `snakehead::conforms(x, table)`
  (a binary search of `x`'s type id). A table on the protocol's side, rather than a bit on each
  descriptor, because host descriptors are written by the host, not generated. Classes loaded
  later would be in no table.
- *Reflection* (Reflection, SPEC.md 3.6). `members` is where a class's member table attaches
  (names, kinds, fields with types, offsets and tags), one constant table per class, its address in
  the descriptor ("The member tables" under Reflection).

**A generic class** (`isinstance(x, Box)`, `x` of a class Box derives from, a `T | None` or a
union): an object of any instance of it is one. The instances (`Box[int]`, `Box[str]`) are types
of their own with the generic class's type id, which the test looks for in the object's type and
its ancestors (`snakehead::is_of_generic`; on the VM their name and module, `type.generic`). A
union narrows to its members that are instances of it; anything else is not narrowed, since the
test says nothing of the type arguments (mypy reads `Box[Any]`: reading `x.v` is an error here).
`tests/cases/isinstance_generic.py`.

**Not yet:** `isinstance` of an `Any` with a generic class (no instance of one is stored as an
`Any`); `isinstance` of a union with a class derived from several of its
members; `type()` of a union, a function or a generator; `getattr` and
`setattr` of an attribute several unrelated subclasses have; `hasattr` and `getattr` on values
that are not objects.

## Reflection

Decided (revision 2, decisions
N1–N10); the rules, the decisions and the steps are in SPEC.md 3.6, the design. **Steps
1a, 1b, 2, 3 and 4 are built**, 2 and 3 but for what a raw `getattr` does not read (the known gap below): descriptors for every script-visible type, fields, properties and
methods by name, type values, and classes by name (`tests/cases/reflect_*.py`,
`tests/expect/reflect`, `tests/hosts/reflect_gc`). Build options are a later step; constant names are answered
when compiling, as "Runtime type information" describes.

**Where it hangs.** Every heap object's header points to its `snakehead::gc::Type` (the collector's
`gc_type`), whose `extension` pointer points to the type's `snakehead::Descriptor`. The
descriptor is a plain struct reached through that pointer; it does not derive from
`snakehead::gc::Type`, and the collector never reads it. `snakehead::descriptor_of(o)` reads
`o->type->extension`, and debug builds stop the program when it is null (a type script code
cannot see) or names another collector type. Every reflective read of an object goes through it.
Values of the types no heap object has (`int`, a value struct, an Enum) have descriptors with a
null `type`.

**The member tables** (`compiler/ocaml/src/lower/reflect_tables.ml`, `runtime/include/snakehead/reflect.hpp`). Once a
program reflects at all (a computed name, a `snakehead.reflect` call, `dataclasses.fields()` or
`vars()` anywhere: R2 = b), every class that is not generic gets a constant `snakehead::TypeTable`,
emitted after its struct and before its descriptor, whose `members` points to it; a program that
does not reflect is generated as before. A table lists its own class's members in declaration
order (fields, a dataclass's InitVars, ClassVars, methods; dunder names are left out, since
every operation faults on one), with their indexes sorted by name for a binary search; lookup
walks the bases. A field has its type (`snakehead::FieldType`: kind, width, `T | None`, class or
Enum, and whether step 1 reads it), its offset from the object's `snakehead::Object` part
(`offsetof (field) - snakehead::object_offset_of<Owner>`, which holds in every subclass: the
GCC/clang warning on `offsetof` of a non-standard-layout class is silenced around the tables),
its flags (`annotated` for a dataclass field, `init`, `repr`, `compare`, `hash`, `kw_only`,
`frozen`, `maybe_unset`), its tags and its metadata. Names, str tags and metadata keys are offsets
into the module's string pool, `reflect_pool_` (N6); a value struct among the tags is a constant
of its own beside the table. A private `__x` is listed as CPython stores it, `_C__x`. The table
also holds the order of `fields()` (the nearest dataclass's fields) and of `vars()`, as (depth,
index) pairs into the classes of the object's display.

**The flags** (3.4, 4.4):

- `closed`: a generated class or dataclass whose bases are all closed; not an exception class, a
  NamedTuple, a generic class or a script class deriving from a host class (CPython gives those
  attributes no table lists). Only a closed class answers "absent".
- `maybe_unset` and `complete`: the checker already makes `__init__` assign every new field on
  every path before `self` is used (`Decl.init_shape`, `Defassign.check_meth`). So a field may be unset where
  reflection reads it only when it is assigned after `super().__init__()` and the base's
  construction lets `self` be seen (a method called on it, `self` passed on, a dataclass's
  `__post_init__`), or after a `return` in `__init__` (`Unset.classes`; such a field's direct
  reads are checked too, see Classes). Such a field is `maybe_unset`, and its member carries
  its bit in `fields_set_` (`set_offset`, `set_bit`: past 64 fields, the word that holds it),
  which `setattr` sets; a class without one, nor one above it, is `complete`. A dataclass's
  field is unset where a subclass's `__init__` skipped the dataclass's, or
  for a field outside `__init__` with a constant default, which CPython's `__init__` does not
  assign; where some class gives such a field a class default, its member carries
  `default_words` too, and a read finds it where the object's own class gives one (Classes; a
  field with `init=False` and no default is rejected).
- The `vars()` order is the order `__init__` first assigns the fields, a base's at its
  `super().__init__()`, a dataclass's in its fields' order: CPython's `__dict__` order, for an
  object of a `complete` class. An object that is not complete
  lists the fields set on it, from their bits, in the order they were first assigned on that
  object, which it records (`Unset.order_root`, `snakehead::FieldOrder`): in a program that
  reflects, the topmost class of its chain that has set bits (the order root) holds
  `fields_order_`, a counter and a 16-bit stamp for each field of the layout (its size the
  largest layout among the root and the classes below it), and the first write of a field
  stamps it with the next count; a later write leaves the stamp. A field's index there is its
  place in the layout counted from the topmost class (`Unset.layout_index`, the member's
  `order`; the table's `order_offset` says where the record is). The writes that stamp: every
  write of a field with a bit (`snakehead::set_field`, a Protocol's `snakehead::proto_set`, a reflective
  `setattr`); a write of `self`'s field in an `__init__` of a class at or below the root
  (`snakehead::stamp_field`: a subclass may assign a base's field before `super().__init__()`);
  a dataclass's generated `__init__`, in its fields' order (not a field outside `__init__` with
  a constant default, which it does not assign: Classes); and the fields of the classes above
  the root, at once in their construction's order (`Unset.above_root_order`), where the root's
  `__init__` calls `super().__init__()`: those classes have no bits, so all their fields are
  assigned before anything can see the object. `vars()` lists the set fields by their stamps,
  then any set field without one in the order above; it allocates nothing. The record's stamps are 16-bit, so a layout has at most 65534 fields (a
  larger one is rejected; no class table could list it anyway). Classes without bits and
  programs that do not reflect keep no record. A class whose construction may skip a base's
  `__init__` counts its `super().__init__()` and its writes of a base's fields
  under an `if`, a loop and the like in the order above, where they first come, and a field no
  path sets comes last; the record overrides that order for its objects.

**What a computed name gives** (`getattr(o, name)`, `getattr(o, name, default)`, `hasattr`,
`setattr`): `o` must be an object of a class (not None, not a value struct, not a str or a number,
not an `Any` that is not narrowed: rejected), looked up through its dynamic descriptor. The
answers are SPEC.md 4.3's table, rows 14 to 23 (V2): a set field gives its value boxed as
`Any`; a ClassVar its value; an InitVar its class default where that is a literal int, float,
bool or str, or None (the table's member points to it as a `Tag`; `MemberFlags::has_default`
says there is one at all), else CPython's AttributeError (row 19); a method `True` for
`hasattr`; an absent name of a closed class `False`, the default, or CPython's AttributeError
(`'P' object has no attribute 'z'`). Every other answer the table cannot prove raises an
ordinary, catchable exception. `hasattr` and a three-argument `getattr` never raise
`AttributeError`, and a two-argument `getattr` raises it only where CPython does:
for a name a class that is not closed may have (row 14) and for a dunder name (row 15), where
CPython would answer, they raise `TypeError: cannot answer for 'n': 'C' is not a closed class
(SPEC.md 4.3)` (or `... a dunder name is not looked up by name ...`); `__dict__` of a closed
class is answered from its table (absent for a `slots=True` dataclass). `setattr` of such a
name is CPython's `AttributeError` text. What is not built yet (a known gap, for 0.3.x) is a
`TypeError` that says so (rows 17 and 18): a raw `getattr` of a method (the bound method, step 3), a property by
name whose type reflection does not box, and a field kind reflection does not read or write
(a typed container, a union, a value
struct, an Enum in an `Any`, an InitVar whose default is not a literal). A `maybe_unset` field
answers from the object's own bit in `fields_set_`: not set, `hasattr` is False
and `getattr` CPython's AttributeError (or the default). `setattr` is a strict store (R4)
through the field's own store (the write barrier); every class is answered as CPython answers
for a `slots=True` dataclass (row 20): a name that is no field is `AttributeError: 'C' object
has no attribute 'n' and no __dict__ for setting new attributes`, a ClassVar, a method or an
InitVar with a class default `AttributeError: 'C' object attribute 'n' is read-only`. A frozen
dataclass (the object's own class: `TypeTable::frozen`) refuses every name, and a field of one
above it is refused, with CPython's `dataclasses.FrozenInstanceError: cannot assign to field
'n'` (an AttributeError; `from dataclasses import FrozenInstanceError` names it), before the
value is looked at. A value of another type than the field's is `TypeError: field 'n' of 'C'
takes T, not U` (a bool is not an int, an int not a float), a float an `f32` field would round
`TypeError: field 'n' of 'C' takes f32, not float: storing would round it`, and a finite float
beyond float32's range `OverflowError: 1e+300 does not fit in f32` (row 21).

**`snakehead.reflect`** (`cpython-compat/snakehead/reflect.py` under CPython, `Reflect_types` and the runtime
compiled): `fields(x)` of a class or an object lists `reflect.FieldInfo`s (`name`, `kind`, a
`reflect.Kind`, `optional`, `metadata`, and `cls`: the field's class or Enum as a type value,
or None for a field of another type, as CPython's side gives it); `get(o, name, T)`,
`get_optional(o, name, T)` read an annotated field as `T` (int, float, bool, str, a class, an
Enum, a fixed-width type: a `type[T]` form; an int field read as a float converts); `set(o,
name, v)` converts (an int into a float field, a float into `f32` by rounding, a range check
for fixed-width ints); `tag(f, T)` and `tags(f, T)` give the field's
`Annotated[...]` extras of type `T` exactly; `get_list(o, name, T)` and `get_dict(o, name, K, V)`
(step 2) read a field declared `list[T]` or `dict[K, V]`, or that `| None`, with exactly those
types (`T` and `V` a `type[T]` form or `Any`), as the object's own list or dict, not a copy, so
that what the program adds to it is in the object, as under CPython: another declared type is
`TypeError: field 'n' of 'C' is not a list[T]`, a field holding None `TypeError: field 'n' of 'C'
is None, not a list[T]` (the C++ path compares the container's descriptor, which the field's
`FieldType::cls` holds; the VM the declared type's text, which the class's record carries
since image version 19). Under CPython each checks what compiled code checks
and raises the exception compiled code raises (P3), with the same text for row 21 (`takes T, not
U`) and for a frozen dataclass: `tests/expect` files marked `# expect-cpython:` check that CPython
stops with it at the same line, and `tests/cases/reflect_errors.py` catches them on both sides.
Where compiled code stops with the fatal error for a raw `getattr` (a field kind not read by
name yet), `reflect.get` and `reflect.set` raise TypeError, as they do under CPython.

**Type values** (step 2): `type[X]` of a class (not generic, not a Protocol), an Enum, `int`,
`float`, `bool`, `str` or `Any` is a type object: a `const snakehead::Descriptor*` on the C++ path,
the descriptor's address in a VM register (`T_TYPE`); in an `Any`, `Any::of_type` (tag
`type_type`, `Kind::Type`, not traced) and in the VM a small heap "typebox" holding the address. A
class's name is a value of `type[C]` (`TypeRef`); a `type[C]` takes a subclass's (`assignable`),
and `type[C] | None` is an optional reference. Calling a `type[C]` value constructs (closed world,
`Check.type_call`): the value is compared with C and each subclass the program declares, and that
class's constructor runs with the arguments, held in hidden locals so each is evaluated once; a
class the call does not know is a TypeError. Type objects compare by descriptor (`is`, `==`),
print as `<class 'mod.C'>` (in containers too), and give `__name__`, `__qualname__` and
`__module__`. In dynamic code a class is an `Any` holding its type object: an attribute of it is
the class's (from the class table), calling it constructs through the table's `make` (C++) or the
class's `__init__` (VM), and it hashes by its descriptor (a dict key).
`typing.get_type_hints(C)` of a class of the program walks C's bases from the root down, as
CPython's update of a dict does (a redeclared name keeps its first place), reading each class
statement's annotations in its own module: a class, an Enum, `int`, `float`, `bool`, `str` or None
is that type object; any other annotation a form (`snakehead::type_form`, interned by its text,
`DescFlags::type_form`) whose repr is CPython 3.14's: `list[int]`, `int | None` (Optional and
Union too), `typing.Literal['a']`, `typing.ClassVar[int]`, `dataclasses.InitVar[int]`,
`typing.Any`, `<class 'snakehead.types.i32'>`; `Annotated[X, ...]` is X. The result is a
`dict[str, type[Any]]`. Callable and other annotations are rejected for now.

**Methods by name** (step 3, N1): `reflect.method(o, name, R, A1, ..., An)` (0 to 4 parameter
types; `None` for a return of None) is o's bound method `name` where its signature is exactly
`(A1, ..., An) -> R` (`equal_ty`: an int parameter is not a float one, no `*args` or keyword-only
parameters), as a `reflect.MethodN[R, A1, ..., An]`, which the checker types as the function
type `Callable[[A1, ..., An], R]` (Types.ann_ty), so it is called, stored and passed as any
function value. `Check.reflect_method` compares the name, held in a hidden local as the object
is, with each non-dunder member name of o's class and its bases, then with each of its
subclasses' own (closed world): a method of the signature is `BoundMethod` of the object
(narrowed to the subclass by `InstanceOf`/`NarrowedAs` for a subclass's own), another signature
`TypeError: method 'n' of 'C' is not a (A1, ...) -> R`, a field or a property `TypeError: 'n' of 'C'
is not a method`, any other name, a dunder included, CPython's `AttributeError: 'C' object has no
attribute 'n'` (C being `type(o).__name__`). `reflect.as_method(getattr(o, name), R, ...)` is
the same read (its non-method message `reflect.as_method() takes a bound method`, what CPython's
side can say of the value getattr gave); of a method value it checks the signature when
compiling. The block's value is declared before its statement (`Cpp_shape.vars_in_expr`,
`Hidden.is_reflect_value`), as it is set in one branch of the chain. Under CPython
`snakehead.reflect` checks `inspect.getattr_static` and `typing.get_type_hints` of the function
and raises the same exceptions.

**Classes by name** (step 4): `reflect.find_type(name, C)` reads "module.Name" ("Name" alone:
`__main__`'s) as CPython reads the module's attribute: `Check.reflect_find_type` compares the
name with every global of every module of the program (`pctx.module_globals`, less the built-in
exceptions each table holds), giving the class where it is C or derives from it, `TypeError:
'name' is not a class derived from C` for any other global or a dunder name, and None otherwise
(no such module of the program, or no such name). A program that names `find_type` reaches every
definition of its modules (`Front.reach`), so that every class is compiled and found. The value
is a `type[C] | None`; tested `is not None`, it is called to construct, as any `type[C]` value.
Under CPython the module is looked up in `sys.modules` (the standard library's and snakehead's
are not the program's: None).

**Properties** (step 2): a script class's read-only `@property`, a getter of `self` alone (not a
generator, a coroutine, generic, or in a Protocol; `@x.deleter` is rejected, and
so is a property overriding a method or the reverse, or a field hiding one), is read as
`o.name`, by `super().name`, and by name. With a setter (`@x.setter`, "Static and class methods, properties"
above) `o.name = v` runs it; `setattr` with a computed name is rejected where the object may have
such a property. The reflection tables list it with the kind `Property` and a
`PropertyAccess` (`Cls` + `prop_<name>_`: a `get` that runs the getter and boxes its result, and
whether the result is a type reflection boxes); the VM's member table gives it the kind 5 and
runs the method found by name. Computed `getattr` and `hasattr` and dynamic code's `o.name` run
the getter, as CPython does: an `AttributeError` it raises is `hasattr`'s `False` and the default
of `getattr(o, n, d)`, any other exception goes on. Setting it, `o.name = v` in dynamic code or
`setattr`, is `AttributeError: property 'n' of 'C' object has no setter`; `reflect.get` and
`reflect.set` of one are `TypeError: 'n' of 'C' is not a field`, under CPython too. A getter whose
result reflection does not box yet (`list[int]`, `u64`, ...) is a `TypeError` by name on the C++
path (row 17); the VM boxes it. Dynamic modules on the C++ path list a property among their
class's attributes (`snakehead::dyn::property_set` marks it), so `o.name` there runs it.

**`dataclasses.fields()`** of a dataclass or an object of one gives a tuple of `Field`s with
`name`, `init`, `repr`, `compare`, `hash` (None unless given), `kw_only` and `metadata`. A class
that is no dataclass, with none above or below it, is CPython's TypeError, rejected.
`field(metadata={...})` takes a dict literal of str keys and literal values (an Enum member or a
value struct would be boxed as `Any`: not supported yet). An `Annotated[T, ...]` field is a `T`; its extras
are constants (N5): literals, Enum members, frozen value dataclasses whose arguments have their
fields' types exactly (CPython keeps `Range(0, 1)`'s ints, compiled code would hold floats).

**`vars(o)`** only as what a `for` loop iterates at once (`for k, v in vars(o).items()`, `.keys()`,
`.values()`, or `vars(o)` itself), whose body changes no field (no field assignment, no write by
name, no call of script code): CPython iterates the live `__dict__`, compiled code a new
`dict[str, Any]` made when the loop starts (R6). Of an object that is not complete (a late
field, or a construction that may skip a base's `__init__`) it lists the fields set, in the
order they were first set (above). For a class that is not closed, or a slots dataclass known
only at run time, it raises CPython's `TypeError: vars() argument must have __dict__ attribute`
(row 22); a field step 1 does not read is a `TypeError` (row 18); `vars()` of a `slots=True`
dataclass is rejected.

**Accessors and errors** (4.6, P6). The runtime's status functions (`runtime/src/reflect.cpp`)
look names up and read and write fields without raising; the force-inlined wrappers
(`snakehead::reflect::getattr` ...) raise on a bad status in the generated function (or stop with
the fatal error), so the report names the Python line of the reflective call (`# expect-line:`
in `tests/expect/reflect`).

**Effects and escape** (4.5). Every reflective call is a `Reflect` builtin: it counts as
allocating, so `@noalloc` code that reaches one fails the build naming it; it may raise
AttributeError and TypeError, and `getattr`, `setattr` and snakehead.reflect's `get` and `set`
OverflowError too; every object it takes escapes, the receiver too (B2: steps 2 and 3 run code on
it), and so does a value `setattr` stores (`tests/escapes/reflect.py`, run under
AddressSanitizer). A reflective write ends the narrowing of fields as a call does: a narrowed
field is read again where it is used (`tests/expect/reflect/narrowing_ended.py`), and a
`range()` loop whose body writes by name keeps its index checks.

**Kinds.** A field's kind is its type's (`Kind.INT`, `Kind.CLASS` ...); a Literal's is its
values' type's; `T | None` is `T`'s with `optional`; a union of several types is `Kind.ANY`.
The support package
classifies annotations the same way.

**What each step adds** (SPEC.md 3.6):

- **1a (done).** To the descriptor: `kind` (a `snakehead::Kind`: `None`, `Bool`, `Int`, `Float`, `Str`,
  `Fixed`, `Enum`, `Class`, `Value`, `List`, `Dict`, `Set`, `Tuple`, `Type`, `Function`, `Any`),
  `flags` (`closed`, `host`, `complete`) and `object_offset`, where the `snakehead::Object` part sits
  in the C++ object. A constant descriptor per value struct and Enum replaces
  `snakehead::value_type<P>`. A box's tag is the boxed value's own descriptor, so `isinstance(v, list)`
  on an `Any` reads `kind`. `snakehead stubgen` writes host classes' descriptors (`descriptors=True`,
  "The host API and the project file"). Debug builds stop where script code reads the type of an
  object whose collector type has no extension pointer (`tests/expect/unseen`).
- **1b (done).** The member tables, `closed`, `complete` and `maybe_unset`, computed names on
  fields, `snakehead.reflect`, `dataclasses.fields()`, `Annotated` constants and `vars()`, as above.
  Not yet: an Enum's table (its members' names and values), value
  structs read by name.
- **2 (done).** `get_list` and `get_dict`; read-only properties of script classes by name;
  type values, `FieldInfo.cls` and `typing.get_type_hints` (above); `id()` (SPEC.md N9).
- **3 (done).** Methods by name, `reflect.method` and `reflect.as_method` (above).
- **4 (done).** `reflect.find_type` (above); construction is a call of a `type[C]` value.
- **1c and later.** The CPython side for host classes, `setattr` by a computed name of a property
  with a setter, and build options, in SPEC.md 3.6's order. Registration output for hosts (step 6)
  is built.
