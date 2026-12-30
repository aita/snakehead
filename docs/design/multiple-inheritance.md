# Several base classes

**Status: decided for 0.5** (2026-12-30); steps 1 and 2 are built in the main, as a trial. The part on exception classes is section 4 of
[typing-steps.md](typing-steps.md); this page has the rest.

## What programs do

Classes with two or more bases in CPython 3.14's own library (`Lib`, without tests and idlelib), by what stands after the first base:

| After the first base | Classes |
|---|---:|
| a class of the same file without `__init__` or `super()` | 27 |
| ... with an `__init__` | 9 |
| ... that uses `super()` | 2 |
| exception classes | 5 |
| a class of another file | 2 |

46 programs of the language's tests stop at it ([language-gaps.md](language-gaps.md)).

## The design

A pass on the syntax tree (`syntax/several_bases.ml`) makes a chain of classes with one base each, so the checker and both generators see nothing new.

- **The order** of a class's ancestors is CPython's C3, computed by the compiler. Bases that have no such order are an error.
- **The chain.** The longest end of the order that is the whole order of one of the ancestors is a chain that there is already: that class is the
  base. What stands before it is copied, each copy below the next. With `D(B, C)`, B and C below A, the order is D, B, C, A: C and A
  stay, and D is below a copy of B whose base is C.
- **So `super()`**, the fields and `__init__` go by the order of the object's class, diamonds included, and calls stay direct. A program without
  several bases is not changed.
- **Whether an object is a B**: a D is a copy of B and no B, so `isinstance`, `issubclass`, `except` and a `match` on a class ask for the copies too, in
  other modules as well (the program is loaded again when a module has such a class). `B.f(self)` in D calls the copy's `f`.
- **A mixin alone** may call a `super().f()` that only a class below it has: CPython's AttributeError when it runs.
- **A class attribute** made when the class is (a list, a call) is one object for the class and its copies.

## What is refused

An error that names the class, never another result:

- the copied class as a value (`kinds = [B]`, B the first base), but for `B(...)`, `B.x` and `type(x) is B`; an attribute set on it (`B.n = 3`);
- a class of another module, or a built-in one, that is not the last of the order: `class T(TestCase, Mixin)`; two exception classes;
- a base with type arguments beside another; a decorator on a copied class, but for `@dataclass`, `@final` and `@total_ordering`; `__init_subclass__` in one;
- `import *` of a module with a copied class.

A hint that names a copied class is left out.

## Steps

| Step | What | Size |
|---|---|---|
| 1, 2 | (built in the main) Dynamic code: methods, class attributes, fields, `__init__`, diamonds, other modules | |
| 2b | What is refused above, `B` as a value first | medium |
| 3 | Exception classes (typing-steps.md, section 4) | medium to large |
| 4 | Typed code, with a value typed as any of the bases: an object of D is no `C*` in C++ | large |

To be measured: how much code the copies add to a program with a wide mixin.
