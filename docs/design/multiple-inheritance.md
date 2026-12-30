# Several base classes

**Status: a proposal** (2026-12-30), for 0.5. Nothing of it is built or tried. SPEC.md 3.4 has multiple inheritance as out of scope until that is
decided otherwise. The part on exception classes is section 4 of [typing-steps.md](typing-steps.md); this page has the rest.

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

- **The order** of the classes (`__mro__`) is CPython's C3, computed by the compiler; bases that have no such order are refused with CPython's text.
- **The layout** is a chain, as today: the first base is the C++ base, and the VM's. The fields of the other bases are fields of the class itself.
- **Methods.** What the order finds in a class outside the chain is compiled again, as a method of the derived class. So a class below two
  others has code of its own for the second one's methods, and calls stay direct.
- **`super()`** goes to the next class in the order of the object's class, not to the base of the class it is written in. In
  `class D(B, C)`, with B and C below A, B's `super().f()` is C's `f`. So a method of the chain that uses `super()` is compiled again too, where the next
  class differs.
- **`isinstance`, `issubclass`, `except`**: the ancestors' display is asked first. A class with more bases has a flag and a list of the others, read
  only where the display says no and the flag is set.
- **A value typed as the second base** is the open point: an object of D is no `C*` in C++. Dynamic code holds an `Any`, and has no such pointer
  unless a hint asks for one. Typed code could pass it as a Protocol's value is passed; that has to be tried.

## Steps

| Step | What | Size |
|---|---|---|
| 1 | Dynamic code; the other bases have methods and class attributes, no fields and no `__init__` | medium |
| 2 | Dynamic code; fields and `__init__` in the other bases, diamonds, `super()` through the order | medium to large |
| 3 | Exception classes (typing-steps.md, section 4) | medium to large |
| 4 | Typed code, with a value typed as any of the bases | large |

A step refuses what a later one brings, with a message that names it. Each has cases against CPython on the VM and in C++, and leaves the golden files of
programs without the feature as they are.

## To be tried first

1. Whether the copies can be made on the syntax tree, in a pass of its own, so that the checker and both generators see one base each.
2. What `type(x).__mro__`, `__bases__` and a traceback's method names say of a method compiled again.
3. How much code the copies add to a program with a wide mixin.
