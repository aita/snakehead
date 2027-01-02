# Programs of several modules

How a program of several files is put together. In short: give the compiler the first module, and it finds
what that imports beside it, as CPython does ([tutorial](tutorial.md#2-several-files)). Packages, relative
imports and `from m import *` work. A module elsewhere is found through `paths` in `[build]` or
`SNAKEHEADPATH`. The rest of this page is the rules in detail.

A program is its first module, the file given (or a package directory's `__main__.py`, which
CPython runs as `python -m package`: the package's `__init__.py` runs first, as that command
imports the package before it runs `__main__.py`, without binding a name), and the modules it imports from beside it, found as
CPython finds them with the first module's directory first on `sys.path` (a package's
`__init__.py` before a module of the same name; a directory without one is a namespace
package). `import m`, `import pkg.m`, `import pkg.m as m`, `from m import x`, `from pkg import
m` (a submodule) and relative imports inside a package (`from .board import Board`, `from .
import SIZE`) work; a name may be re-exported (`from geometry.vec import Vec` in
`geometry/__init__.py`). The host APIs of snakehead.toml and the modules CPython has built in
(`sys`, `math`, `time`, `itertools`, `abc`, `gc`) come first, the other standard modules last ("Shadowing", below).
Through them a program uses another module's functions, classes (and subclasses them),
constants, Enums, exceptions, generators and generic functions, as in one module.

- **The search path**: the program's directory first, then the directories `paths` in `[build]`
  in snakehead.toml names (relative to it), then those of `SNAKEHEADPATH` (separated as PYTHONPATH's
  are), the first that has the module winning. A module from another directory is named in
  tracebacks and the source map by its path from the program's directory (`../shared/m.py`);
  `tests/modules/shelf` finds `tests/modules/shared/measures.py` so, and CPython on PYTHONPATH.
- **`import typing as t`**, and `dataclasses`, `enum`, `types` and `collections.abc` (`from collections import abc` too), at
  a module's top (`tests/cases/module_forms.py`): their names stand for something when compiling, and these modules are
  no values. `Syntax.Module_forms` imports what the module reads of one (`t.Optional`) by its own name, before the
  passes that look for the names. So a module that has another `Optional` where `t.Optional` is read is rejected
  ("give the other one another name"), and so is a read of the module itself (`print(t)`). In dynamic code these modules
  are values.
- **`from m import *`** binds what m's `__all__` lists, or else every name of m that does not
  start with `_`: its definitions and what its own imports bind (also `from typing import
  Final` there, repeated in the importing module). A name the star import binds that the module
  also defines is rejected ("rename one"), since which wins would depend on the order. Only at a
  module's top, as Python.
- **Imports inside a function** bind their names in that function only, from the import on: a
  use before it is rejected (CPython's UnboundLocalError), and so is the import inside an `if`,
  loop, `try` or `with` (whether it ran would decide what the name is) or in a class body. The
  module is loaded and compiled as any other (it has no import-time effects to delay), the
  standard modules (math, time, ...) too. An import of sys, the checker's own module, inside a
  function becomes one at the module's top under a name of the function's own.
- **`if TYPE_CHECKING:`** (`from typing import TYPE_CHECKING`): CPython does not run the
  block (`TYPE_CHECKING` is `False` at run time, which the checker writes as the literal where
  it is read), so the program does not emit it. Its imports bind their names for the checker —
  a class another module defines may be named in annotations there while the import would make
  a run-time cycle — and an import of one of the program's modules there is not a run-time
  import: it leaves no marker and no read check in the module's initialisation, and the cycle
  machinery (`Front.load`) does not take it for one. The block may hold imports only yet (other
  statements are rejected). `tests/modules/typechecking` covers a type-only import in a cycle.
  A name only such a block imports (nothing else at the module's level binds it,
  `W.type_only_names`) is never bound when CPython runs the module, so a read of it that runs
  is CPython's `NameError`. Snakehead warns of each such read (`always-raises`) and makes it
  raise that `NameError`, with CPython's text, where it runs (
  SPEC.md 8.1 item 25; it was a compile error). `W.runtime_reads` finds them in `Front.load`:
  every load of the name in an expression (a call, `isinstance`, a base class, a decorator, a
  default value, an old-style alias's value), but not an annotation of any kind (3.14
  evaluates annotations lazily; a string annotation is a constant), a type parameter's bound,
  nor where a function, lambda, comprehension or class body binds the name itself (its
  parameters, assignments, `:=` targets, imports, classes; an `except ... as` name inside its
  clause, as the clause's end deletes it). After the checker's last run,
  `Front_cycles.type_only_guards` gives the warnings and finds each read's HIR expression by its place
  (the innermost there, so `math.sqrt` is one read): `Guards.guard_block` takes it into a
  temporary after an unconditional raise (`Guards.Never`), so what runs before it in the
  statement still runs. A read with no expression of its own (folded away, or a class's base,
  a decorator, a default or an alias's value, which the def or class statement evaluates)
  raises before the innermost statement holding its line, or, at the module's level, before
  the first statement after it. `tests/cases/type_checking_annotations.py` covers the allowed
  uses, `tests/cases/type_checking_reads.py` and `tests/warnings/type_checking_reads.py` the
  reads, `tests/expect/raise/type_checking_{base,alias,default}.py` the module-level ones.
- **Shadowing** (SPEC.md 3.4). The search path is the program's
  directory, the user's paths (`paths` in `[build]`, `SNAKEHEADPATH`), then `stdlib/` (`Front.search_dirs`).
  A module beside the program shadows the standard module of the same name, as CPython's
  `sys.path[0]` does: `random.py` next to the entry is the program's `random`, and `typing.py`
  shadows the typing names, each with a `cpython-may-diff` warning that carries CPython 3.13's
  "consider renaming" hint (`Front.shadow_warnings`; `tests/warnings/shadow_std`). The standard
  modules CPython has built in or frozen and Snakehead provides (`sys`, `math`, `time`,
  `itertools`, `abc`, `gc`: `Front_find.unshadowable`) are not shadowed: its import machinery finds them
  before `sys.path`, so a `math.py` or `sys.py` beside the program never stands for `import math`
  or `import sys`, from the program or from a standard module, and is ignored without an error
  (`tests/modules/shadow_math`, `tests/modules/shadow`). The other modules CPython has built in or frozen
  (`Front_find.cpythons_own`) are refused where the program has a file of that name, since CPython would
  import its own (`tests/rejects/modules/builtin_shadowed.py`): those that Snakehead does not
  provide (`marshal`, `codecs`...), and `io`, `os`, `errno`, `stat`, `posixpath` and `ntpath`, which it does. The imports of a standard module are
  resolved among the standard modules only (`Front_find.std_importer`, set by `load` for each unit),
  so a `typing.py` beside the program does not break `string`'s `from typing import Final`.
  `snakehead` stays the runtime's: it is the support package a program takes its decorators and
  types from.
- **`hasattr(m, "name")`** of a module `m` with a constant name is a bool constant. Of a standard module it says
  what CPython 3.14's has (`semantic/module_names.ml`, and for Windows `module_names_windows.ml`, written by `tools/module_names.py`), also where Snakehead does not
  have the name yet. Of the program's own it is True where the module's top always binds the name. A test made of these
  (with `not`, `and`, `or`) leaves out the branch that never runs, so that one may use names that are not there:
  `if hasattr(time, "ticks_ms"): t = time.ticks_ms()`. It is a compile error where the answer is not known when
  compiling: a name bound in only some branch or deleted, a module of an import cycle still being imported, a name of
  Windows alone (`os.startfile`), and, compiling on another system than Linux and Windows, the names of `os`, `sys`, `errno`, `mmap`,
  `subprocess`, `time` and `stat`.
- In a module's top-level `try: import m ... except ImportError: ...`, such a test may follow the import:
  `if not hasattr(m, "x"): raise ImportError(...)`. Which way it goes is decided when compiling, and the except clause then
  stands for the `try`; `m` has run all the same, as in CPython (`tests/modules/importraise`).
- **Dynamic code** (`# snakehead: mode=python`) that reads a name which its module does not have, in CPython either, gets
  CPython's AttributeError where that runs (`module 'pkg.m' has no attribute 'x'`), with a warning when compiling; a
  name that Snakehead lacks, `from m import x` of a missing `x`, and typed code stay errors. What a dynamic module
  imports, others may take from it (`from .host import board`), without `as` or `__all__`.
- **`__name__`** is a str constant of each module: `"__main__"` in the first module (a
  package's `__main__.py` too, as `python -m package` runs it), the dotted name in the others
  (`"geometry.vec"`). `m.__name__` of an imported module (`import pkg.m as m`, `from . import
  m`) is that module's. The loader writes both as the literal; the main guard keeps its
  `__name__` as written. Compile-time differences: assigning `__name__` at a module's top
  (`__name__ = "x"`, `__name__: str = "x"`, also as a `for` or `with` target) is rejected,
  in the run module too, since the constant would no longer be the module's; `from m import
  __name__` is rejected (module m has no name `__name__`; write `m.__name__`), and so is a
  built-in module's (`math.__name__`). A package's `__init__.py` may import its own
  submodules (`from . import board`): the package naming itself is no cycle. Another module
  importing itself is a cycle of one (below). The program's first module imported by its
  name (`import prog` in prog.py, or in a module prog.py imports) is rejected: CPython would
  run it a second time, as the module `prog` besides `__main__` (D7 of the plan,
  provisional). A submodule may
  import a sibling while its package's `__init__.py` is still loading it (`from . import
  b` or `import pkg.b` in pkg/a.py, which pkg/__init__.py imports), as CPython does: the
  loader loads pkg.b and needs nothing else of the package; reaching the package's own
  names from there is still a cycle. `import pkg.a` from elsewhere runs pkg/__init__.py
  first, as CPython does, so the same holds there. Binding `__name__` by an import (`import
  h as __name__`, `from h import f as __name__`), a `def` or a `class` is rejected the same
  way as assigning it.
- **Scopes as Python's.** A parameter, local, comprehension or lambda variable named like an
  imported module hides the module in its scope (`def f(tools: list[int])` after `import
  tools`): the loader follows Python's rule that a name assigned anywhere in a function is its
  local. A module itself as a value (`print(m)`, `x = m`, `f(m)`) is rejected in typed code
  (dynamic code has an object for it: [differences.md](differences.md)): its type,
  `types.ModuleType`, says nothing of its names, so the subset cannot type it; use `m.name` or
  `import pkg.m as m`.

- **One C++ module per Python module** (SPEC.md 7.3): `geometry/vec.py` becomes
  `geometry.vec.cppm`, `export module geometry.vec;` with its names in `export namespace
  snk::geometry::vec` (under the program's root namespace `snk`, since a namespace at global
  scope would meet the C library's names), and its implementation unit
  `geometry.vec.impl.cpp` (`module geometry.vec;`), which holds the bodies ("The build cache"). A
  module imports the C++ modules of the Python modules it imports and of any
  other module whose names its C++ writes, and names them fully qualified
  (`::snk::geometry::vec::Vec`), since a local or a namespace may share the name. Parts are made
  identifiers without C++'s reserved double underscores: a package's `__main__` is `snk_u_main`.
  `snakehead build` compiles each module's interface after the ones it imports, its
  implementation unit after its own interface, then `<program>_main.cpp`, and
  links them; `snakehead emit cpp` writes them all and one source map with a `file` section each. The
  executable is named after the first module, or after the package.
- **No reserved identifiers.** The generated C++ uses no identifier
  C++ reserves ([lex.name]: one holding `__` anywhere, one beginning with `_` and a capital, and
  at global scope one beginning with `_`; the compilers' own macros it tests, `__GNUC__`,
  `__clang__`, are not its identifiers). Nor do the runtime's headers. The corpus test builds
  every clang program with `-Wreserved-identifier -Werror=reserved-identifier`
  (`tests/corpus_test.py`, `RESERVED_FLAGS`), and the golden test fails on such an identifier in
  a golden file (`tests/golden_test.py`, `reserved_identifiers`). The scheme, all in
  `Semantic.Names`: the C++ names that begin with `snk_` are the compiler's (`snk_h_`, its own
  names; `snk_u_`, escaped Python names) and the runtime's (`snk_ret_`, `snk_fn_`, `snk_named_` of
  `snakehead/check.hpp`'s frame macros), and every Python name beginning with `snk_` is escaped,
  so none of them meets a program's name. `Names.spell` writes a name without `__` and without a
  leading underscore, one to one: an underscore after a letter or digit stays, any other is `Zu`,
  and a `Z` is `ZZ` (`__init__` -> `ZuZuinit_Zu`).
- **Names the compiler makes.** The locals the checker makes itself (`Context.Hidden`: a
  comprehension's list, a match statement's subject, the arguments of `"...".format(...)`, ...)
  are named with a leading `$`, which no Python name holds, so its scopes never mix them with a
  program's; in C++ they are `snk_h_` and the rest spelled by `Names.spell` (`snk_h_comp_12_8`),
  which no Python name becomes (one beginning with `snk_` is escaped). A comprehension's own
  variable `j` is `snk_h_v_j_12_8` in C++, its `_` `snk_h_v_ZuZu12_8`. So a program may name its
  variables anything, `_comp_12_8`, `snk_h_comp_12_8` and `__snk_comp_12_8` too
  (tests/cases/hidden_names.py). A fresh local the lowering numbers (`Lctx.fresh`: `x_seq_1`,
  `value_1`) is made from a stem without a run of underscores, a trailing one or a leading one
  before a capital (`Lctx.fresh_stem`), numbered against every name of the function.
- **Program names in C++.** Each Python name has its own C++ name (`Names.cpp`). Most
  keep their spelling, `_x` and `x_` too; a keyword takes a trailing underscore (`type` ->
  `type_`); a name with one leading underscore and a capital moves it to the end (`_OFFSET` ->
  `OFFSET_`). A name those forms could meet, and a name C++ reserves, is escaped to `snk_u_` and
  the name spelled by `Names.spell` (`Names.escape`): one with two or more leading underscores
  (`__x` -> `snk_u_ZuZux`, `__init__`), with `__` inside (`a__b` -> `snk_u_a_Zub`) or at the end
  (`x__`, `_x__`); two or more underscores alone (`__`; `_` stays); one ending in one underscore
  whose stem is a keyword a Python name can spell or begins with a capital (`type_`, `OFFSET_`);
  one with a leading underscore and a capital that ends in an underscore or whose stem is a
  keyword (`_X_`, `_NULL`); one spelled as a member a class struct gets for a dunder method or a
  generated one (`repr_`, `init_`, `eq_`, `Names.member_stems`); and one beginning with
  `snk_`. The members every class struct has (`gc_type`, `trace_fields`, `descriptor`) are
  treated as keywords (tests/cases/name_spellings.py). What a program sees keeps the Python
  names: repr, tracebacks, error messages, `.snki`, the source map's Python side; the source
  map's C++ side has the C++ names. A name the compiler composes from C++ names and words (a
  generator method's struct from its class and its name, an Enum's descriptor `Color_type_`, a
  class's `Shape_hooks_` and tables, a protocol's `P_area_`) is joined by `Names.join`: an
  underscore between them, and a run of underscores where they meet keeps its first and spells
  the others `Zu` (`Account_Zucontextmanager_transaction` for `Account._contextmanager_transaction`,
  `Shape_Zuhooks_` for a class `_Shape`, whose C++ name is `Shape_`), so it holds no `__` either.
  A name the compiler composes from a class's name (an Enum's `Suit_str_`) is composed from
  its C++ name, so it is not escaped again. Code names a module function fully qualified, in
  its own module too (`::snk::pk::m2::name(r)`, `Cnames.func_cpp`): unqualified, a call also looks
  in the namespaces of its arguments' classes, where another module's function of the same
  name could match as well. Declarations and definitions stay unqualified.
- **Module variables** (SPEC.md 3.4):
  - **What a module can hold.** Any name its top assigns that is not a constant (a constant is `NAME: Final = ...` of literals and constants) is a module variable, of any type: tables (`NAMES: list[str] = [...]`, `LOOKUP = {...}`), objects (`HERO = Player("hero")`), the results of calls.
    - A `Final` whose value names a module variable is a variable too (`Y: Final = X + 1` with `X: int = 3`; `Ast_walk.module_var_names`), and so is one naming another module's variable (`from m import X`, `m.X`: the loader's `unit_.foreign`, the checker's from its bindings).
    - A variable holding a function (`F: Callable[[], int] = lambda: 1`) is called as `F()`.
    - An annotation types it. Without one, its first assignment does, and a body checked before the initialisation would need the annotation.
    - `X: Final = v` is X inferred from v, and `X: Final[T] = v` is `X: T = v`.
    - Its contents can change (`REGISTRY.append(p)`), and so can its binding: at the top, and in a function that declares it `global`.
    - A bare `x: int` is the type of a variable that a later statement of the top assigns (`tests/cases/module_var_declared.py`). Where none does it is rejected: it binds nothing.
  - **Who reads it.** Functions and methods of the module, and other modules through `m.x` and `from m import x`.
  - **The initialisation.** Each module with variables, or importing a module that has an initialisation, gets one: the function `$init` (C++ `snk_h_init`), checked as the body of a function whose locals are the module variables (`Check.module_init`).
    - It runs the module's top once, under a static flag: its imports of the program's modules (the loader leaves a marker, `$import("m")`, where each was), its assignments and its other statements, in source order.
    - A top that raised runs again at the next import, as in CPython, which does not keep a module whose top raised: the flag is cleared when it raises.
    - Importing `a.b.c` runs the `__init__.py` of `a`, then of `a.b`, before `a.b.c` (`Front_scopes.parent_packages`), as CPython does; a package whose `__init__.py` is still running (it imports its own submodule) is not run again.
    - So the order is CPython's: an imported module's top runs before the next statement of the module importing it, and a diamond of imports runs one top once.
    - An import inside a function runs the module's initialisation where it is, at the first call that reaches it. The generated main runs `snk_h_start`: the first module's initialisation, then the main guard's function.
    - When statements of the initialisation follow the main guard, the guard's call runs where the guard is, inside the initialisation, as in CPython: the statements after it run after the call.
    - A module without variables gets nothing, and its C++ does not change.
  - **Its C++.** The variables are `inline T name{};` at namespace scope (also in the header form's header), private ones in the module's exported part too (MSVC does not define an inline variable of a module interface that is not exported; no other module may name it, `Restrictions`): after the classes, whose types they may hold, before the out-of-line methods, the generators and the functions.
    - A list, dict, set or frozenset (alone or in a tuple) starts null (`snakehead::list<T>::of_object(nullptr)`) and is allocated by its assignment in the initialisation: nothing is allocated during static initialisation, where it would be on the heap unrooted until the initialisation registers the tracer. A union holding None (`list[int] | None`) starts as None, another union as its first member's value (`Decls.var_decl`).
    - Every read and assignment names a variable fully qualified (`::snk::m::name`), in its own module too: in a method, a member of the class with the same name (a field, a method) would hide the unqualified name.
    - The top is the function `snk_h_top`. `snk_h_init` checks the flag, registers the tracer once, calls it, and clears the flag if it raised.
    - A method that reads one is defined out of line (`Module_order`).
    - Those holding references are roots of the collector: the module's `snk_h_trace`, which its initialisation registers (`snakehead::add_root_tracer`). An assignment shades the value (the write barrier), and a value stored into one escapes (`Escape`).
  - **Read before it is defined.** Where CPython's top would raise NameError, compiling rejects the program (`Check.check_init_order`). The statements checked are the initialisation's, then the main guard's call where it runs after them (what `main()` calls runs before the definitions after the guard). The code each statement runs is followed, and the reader is named:
    - the calls, a method's overrides in the subclasses, a constructor's `__init__` and a dataclass's `__post_init__` (its own or a base's);
    - the dunder methods an operation calls implicitly, only those it calls: `__hash__` and `__eq__` of a dict's or a set's keys (a literal's keys, `d[k]`, `d[k] = v`, `del d[k]`, `in`, `hash()`, `frozenset()`), `__eq__` and `__ne__` for `==` and `in` of a list, the order methods for `<` and the others and for `sorted()`, `min()` and `max()` (of the key's results when there is a key), the text methods for `str()`, `repr()`, `print()`, f-strings and `format()`, `__len__` and `__bool__` for `len()` and truth; all of them for the runtime's other operations on containers of objects. A value put in a dict or a list calls nothing;
    - a function value where it is called, not where it is made: at each call of a value (a call, or `map()`, `filter()`, a key function, a host function given it), every function whose value the top has made so far (a lambda, a nested def, a module function named as a value) whose type matches the call's. So a table of functions may read variables assigned after the table, as long as it is called after them.
  - These are rejected:
    - a read of a variable of the module that the top assigns only later (a read in the initialisation itself is rejected as a local's is);
    - a use of a name the top binds by a `def`, a `class`, a constant (`X: Final = ...`) or an import, of the program's modules or of the standard library's, before the statement that binds it: a call, a class in `isinstance()`, an Enum's member, `m.x`, `from m import x`, `math.sqrt`, a decorator. The loader records each use with its scope (`Ast_walk.top_uses`: it knows which names a local hides; a function's own import binds a local). Annotations are not uses: CPython evaluates them lazily, and a local variable's never. This follows CPython 3.14 (PEP 649); CPython 3.12 evaluates a top-level def's or class's annotations where the statement runs, so an unquoted forward reference there raises NameError under 3.12 but is accepted;
    - such a use in what a definition runs where it is, not when it is called (`Check.check_def_time`): a def's decorators and defaults (a top-level def's are a scope of their own, `Ast_walk.def_time`), a class's bases, decorators and body (its fields' defaults, its methods' defaults; the class's own name is not bound there yet), a constant's value;
    - a read of another module's variable before the import that runs that module's top: at the top, an import above (or one a module imported above runs); inside a function, also the function's own import.
    - a name the top both imports and assigns (`from lib import X`, then `X = 2`): "imported and assigned at the module's top", as in a function. The two modules' variables would be one.
  - Rejected conservatively, though CPython runs them: a call of a generator function at the top whose body reads a later variable (making a generator runs none of its body; the check follows the body where the generator is made, not where it is iterated).
  - **Statements at the top.** Besides assignments to names, the top may hold expression statements (`print(...)`, calls), `if`, `for`, `while`, `try`, `with`, `match`, `assert`, `raise`, and assignments to other targets (`a, b = ...`, `x += 1`, `t[i] = v`).
    - The names they bind are module variables, readable from other modules too: a `for` loop's target, a `with`'s `as`, a tuple or chained assignment's names (`A = B = []`, both bound to one list; `Front_load.statement_defs`). A name an `except ... as e` binds stays the initialisation's own: CPython deletes it after the handler.
    - The first module's main guard: one that only calls a function (`if __name__ == "__main__": main()`) is the start's call, as before, unless statements of the initialisation follow it: then the call runs where the guard is. One with any other body runs where it is, inside the initialisation (`Ast_walk.main_block`). Another module's main guard does not run.
    - A `with` whose target is a module variable stores the guard's parameter into it first, so the variable keeps the value after the block, as in CPython.
    - What stays rejected at the top: `del` of a name (of an item or a slice it is accepted) and `global` ("this statement at module level is not supported"), a bare `x: int` ("module variable x has no value: give it one"), and an import inside an `if`, loop, `with` or a `try` without an `except ImportError` (with one it is decided when compiling: `Front_load.decided_imports`).
    - **A variable the top assigns only on some paths** (in one branch of an `if`, in a loop's body or as its target, in a `try`), then read by a function: a run-time difference resolved as CPython's. Where the top may leave it unassigned when a function reads it (a call at the top after the statement, the main guard's call, or any later call where the top's end does not assign it on every path: `Check.check_init_order`, following Defassign's paths), the variable has a flag, a bool module variable the top sets where it assigns it, and each read from a function tests it (`snakehead::module_var`): not set, CPython's `NameError: name 'S' is not defined` as a fault at the read, or `AttributeError: module 'm' has no attribute 'S'` for another module's (CPython raises ImportError at `from m import S` instead; here the fault is at the read). A variable every path assigns before any call can read it has no flag and costs nothing. The optimiser keeps the assignment of a flagged variable in code that never runs (`x: int`, then `if False: x = 3`), whose statement declares the C++ variable and its flag (`Simplify.keeps_variables`). A read in the top itself is still checked when compiling ("S may be used before it is assigned"; a compile-time difference: CPython raises NameError there only on the path that runs).
  - **`global`** (SPEC.md 3.4). `global x` in a function, a method, a generator or a nested function makes `x` the module's variable there: read and assigned where it is (`Check_bodies.make_scope`).
    - `x` must be a variable of the function's own module, given a value at the module's top, which types it. A name the top does not assign, a `Final` constant, and a function, class or import are rejected when compiling (`tests/rejects/global_*.py`); CPython would create the global, but it would have no declared type.
    - A call may now rebind a module variable, so a read of one that some function rebinds is not stable against a call: the lowering evaluates it into a temporary where a later call could change it (`Hir.rebound_vars`, `Cpp_shape.stable`), keeping Python's order.
    - **`from m import x` copies.** When some function of `m` rebinds `x`, `from m import x` at the top makes `x` a variable of the importing module, assigned `m.x` where the import is (`Front_load.rebound`): later rebindings in `m` are not seen, as in CPython. Otherwise the import names `m`'s variable itself, which is the same while nothing rebinds it after `m`'s initialisation. Inside a function, `from m import x` of such a variable is rejected (a compile-time difference: CPython copies the value it has when the import runs; read `m.x`, or import it at the top; `tests/rejects/modules/import_rebound_in_function.py`).
    - CPython's compile-time SyntaxErrors are compile-time errors here too, with its text: a use or an assignment of `x` written before `global x` in the same function ("name 'x' is used prior to global declaration", "name 'x' is assigned to before global declaration", `tests/rejects/global_after_use.py`, `global_after_assign.py`), and a parameter declared global ("name 'x' is parameter and global").
    - The order check counts what the functions a statement of the top calls assign through `global`: a variable such a call assigns is assigned from that statement on, on some paths, so a later read from a function is checked at run time (its flag, which the function sets too; `tests/cases/global_set_by_call.py`). A read in the top itself before the top's own assignment is rejected, saying that such a call is not followed (`tests/rejects/global_set_early.py`; CPython reads the function's value there).
    - A method that reads or assigns a module variable is defined out of line (`Module_order`).
  - `tests/modules/tables` covers these: a diamond, reads during another module's initialisation, a module imported only inside a function, a value class, `Final` tables, a private variable. `tests/modules/initorder` covers a class whose members have the variables' names, a top that raised imported again, a `Final` of a variable and of another module's, a variable holding a function, tables of functions called after the variables they read, keys and a sort whose `__eq__` reads a later variable, a union starting as None, a frozenset, a local annotation naming a later class, and statements after the main guard. `tests/modules/toplevel` covers the statements: loops, tuple and augmented assignments, `if`, `try`/`finally`, `with` and `except` in another module, a main guard with more than a call, and a package's `__init__.py` run before its submodule. `tests/rejects/module_var_*.py`, `module_def_later.py`, `module_class_later.py`, `module_class_isinstance.py`, `module_enum_later.py`, `module_guard_def_later.py`, `module_statement.py`, `module_default_later_const.py`, `module_default_enum_later.py`, `module_decorator_later.py`, `module_class_own_default.py`, `module_stdlib_later.py` and `tests/rejects/modules/var_before_import.py`, `default_before_import.py`, `field_before_import.py`, `final_before_import.py`, `import_assign_top.py`, `import_assign_top_later.py`, `use_before_import.py`, `use_through_import.py`, `assign_other_module.py`, `aug_other_module.py` and `del_other_module.py` cover the rejects.
- **Import cycles** (they are accepted in CPython's order, SPEC.md 3.4). The loader accepts an import of a
  module still being loaded (CPython finds it partly initialised in `sys.modules`). A name
  of such a module that does not resolve yet (a re-export its top binds after the import that
  closed the cycle) is left out (`Front_find.Defer`), and every module so left is loaded again once
  the first module is, until nothing is left (`Front_load.settle`); a pass that resolves nothing
  more is the last, where such a name is an error ("cannot import name x from m" when the
  cycle's modules import it from each other). The cycles are the strongly connected
  components of the imports, at the top and inside functions (`Front_cycles.cycles`). A module alone
  is checked as before; a cycle's modules are checked together once its last module is loaded,
  phase by phase (`Check.check_cycle`, `Check.module_phases`): Enums and class names, then
  bases, aliases and constants, then members, then the class checks, then the module
  variables, then signatures, then every member's initialisation, then every member's fields
  (from the `__init__`s), then the bodies, then the per-module checks.
  Each member's checker state is saved between its phases. Before each phase a member sees
  the names the others have declared since; one used before its member declares it (an
  unannotated variable typed by a member checked later, in the order of initialisation) asks
  for an annotation (`Context.cycle_not_ready`, D9 of the plan). A
  member's variables are declared before the members' signatures (a phase of their own,
  `p3c`), so that a parameter's or a method's default may read another member's annotated
  variable: the read is guarded where the def runs, as any read while that member is
  initialising (4c below, `tests/cycles/paramdefault`). A default reading its *own* module's
  variable is still rejected (`Decl.in_def_time`, as in a module alone). Every member of
  a cycle gets an initialisation function, even an empty one, which the others' imports run.
  Another member's initialisation may need a class's fields before that class's own module
  reaches its fields phase: `Check_classes.ensure_fields` checks the `__init__` in the class's own
  module and file, and its method closures are appended by that module's own bodies
  phase (`Context.foreign_method_closures`). `snakehead check` accepts cycles.
  - **One C++ unit per cycle** (4b, `Cycle_unit`, `Build.generate`). A cycle's members share
    one interface unit, `<first member>.cycle_` (`.cppm`, or `.hpp` in the header form; D4 of
    the plan, decided; a module of that name is rejected as a collision). Each member keeps
    its own implementation unit (`module <first>.cycle_;`, or its `.cpp` including the merged
    header), and gets a forwarding module (`export module m; export import <first>.cycle_;`)
    or header, so importers still write `import m;`. The merged interface interleaves the
    members' declarations atom by atom (a class, a function, a constant...): every class is
    declared first, then an atom comes after the atoms of the cycle's other namespaces its
    text names (a pointer to a class needs only the declaration). When no order exists (two
    values that need each other's full type), the cycle is rejected, suggesting to move one
    into a module outside it (`Cycle_unit.Order`). The unit stands in the program's order at
    its last member, so modules imported by any member come first.
  - **Reads of a partly initialised module are checked at run time** (PR 4c,
    `Front_cycles.cycle_guards`, `Guards`). The analysis follows the tops in CPython's order (a
    module started by an import runs until its own import of a running module), and finds
    each read of a member's name the reader cannot know is bound: in the top, at a
    `from m import x`, through a function the top calls (followed through calls, methods of
    the cycle's classes, constructors, callbacks whose type may match), at a `def`/`class`
    statement (defaults, decorators, bases), and through a function-level import. The code
    a statement runs is followed into every module, also those outside the cycle, by a
    breadth-first walk over what runs what, so each node is visited once and the phase stays
    linear (`tests/cycles/*`, `Syntax.Timing` phase "cycle guards"). Each such read gets a
    guard before it:
    - Each member whose names are read so gets a progress mark (D5, provisional): a module
      variable that its top sets to the line of each top-level statement before it runs, and
      to `INT_MAX` when the top finishes; a raise keeps the value. A name bound by the top
      statement at line L is bound when the mark is past L. A name bound only inside a compound
      statement uses its flag (`Check.set_flags ~want`) instead, and so does one some
      function assigns through `global x`: its flag is set at every store, at the top and in
      the module's functions (`tests/cycles/globalset`).
    - A guard raises CPython 3.14's error, catchable (D2 (b), decided): `NameError` for a
      bare name of the running module, `AttributeError` for `m.x`, `ImportError` for
      `from m import x`. The texts are CPython's two forms: the shadowing hint ("consider
      renaming '<path>' if it has the same name as a library you intended to import") for an
      undotted module in the program's first directory, and "partially initialized module ...
      (most likely due to a circular import)" otherwise. The path is the one tracebacks give,
      relative to the project (D3). A read the order shows always fails
      still raises at run time, and is also warned of (D1, below).
    - **D1's warning** (`always-raises`, "Warnings" in differences.md), where the read is certain to fail on
      the path the tops take, never on a maybe. `cycle_guards` notes it while it follows the
      tops from the first module (not a cycle entered from a function, nor a dynamic cycle),
      and only while every top-level statement run so far, in any module, is inert: no call
      but the built-in `print`, no compound statement, decorators only `dataclass`,
      `staticmethod` and the like (so the import statements at the tops are all that decides
      the order, and no object of the program's classes exists for an operator to run code
      of). The read is a statement's own at its module's top: `from m import x` as the
      statement itself, or `m.x` evaluated before anything in the statement may call or branch
      (not in a conditional expression's branches, after `and`/`or`, in a comprehension past
      its first iterable). `m` is running at a statement, and `x` is bound at its top only
      later (`bound_line`), by no statement up to the running one (in their blocks either),
      by no function (`global x`), and is no submodule; and `m` has no `__getattr__` of its own
      (PEP 562: a module-level `__getattr__` or `__dir__` is rejected, `tests/rejects/module_getattr.py`).
      The first such read ends what is sure:
      the top stops there. The text names the module, the name and the line binding it
      (`tests/warnings/init_import`, `init_attr`; `init_maybe` gives none).
    - A read whose type can be copied is evaluated into a temporary after its guards
      (`Comp`); otherwise, and for a call or a value struct, the guards stand before the
      statement holding the read (an approximation of the order of evaluation within that
      statement). A function-level `from m import x` is guarded after the import's marker
      (or before the statement when the marker is elided, as for a module already imported).
    - A cycle where code that runs during initialisation holds a function-level import that
      may start a member (one some statement running code has seen not started) is dynamic:
      the order is not known when compiling, so every read of a member's name from that code
      is guarded (`tests/cycles/dynamic`). An import of a member already started everywhere
      changes nothing.
    - While only one member is still initialising, a read of its variable from another
      module's code (`m.x`, CPython's AttributeError) is guarded too
      (`tests/cycles/solo`); `Check.check_init_order` leaves it to the guard in a cycle, and
      keeps rejecting the module's own functions' reads (CPython's NameError) as without a
      cycle. Whether the reader's own name for the module (`import m`, `from m import x` at
      its top) is bound yet is not checked: a read before that import statement finishes is
      CPython's NameError, here the read module's check (SPEC.md 3.4, "Modules").
      Which records a read, by the states of the other members where a statement runs code
      (running, finished, not started), is tabled at `check_stmt`.
    - Still rejected when compiling (`Build.check_cycle_reads`): `from m import *` of a member
      that is still initialising (`tests/cycles/star`).
  - **`from m import x` inside a cycle copies** a module variable (D6):
    when `m` is still loading where the import is, the importer gets its own variable,
    assigned `m.x` at the import (`Front_load.cycle_variable`, copy path); a later
    rebinding in `m` is not seen, as in CPython (`tests/cycles/copied`). A def, class or
    constant stays an alias. Inside a function, the import copies too, into a local assigned
    after the import's marker (`Front_units.fn_copies`, `tests/cycles/fncopy`).
  - Initialisation follows CPython: each member's `snk_h_init` sets its flag and then runs
    its top, and an import inside it runs the imported member's, as between modules outside
    a cycle.

  `tests/cycles` (cycles_test.py: check, cpp or the expected rejection, CPython's output),
  the cycle programs of corpus_test (two and three modules, a package and its `__init__.py`,
  classes, a function-level import, re-exports, a self-import, inference, run-time error
  locations in both members), goldens for `plain` and `cyclepkg` (both forms for `plain`),
  cache_test's cycle steps and `tests/rejects/modules/reexport_loop.py`, `cycle_var_type.py`,
  `cycle_a.py` and `self_import.py` cover them. A package whose `__init__.py` defines a name that is also one
  of its submodules is rejected (one C++ namespace would hold both).
- **What is compiled.** The loader rewrites `m.x` into a name the checker sees bound to `x` of
  module `m`, then follows the names the roots use across modules: only what the program
  reaches is checked and compiled, as for one module. Another module's main guard does not run.
  The modules are checked with the imported ones first, so a module sees the signatures of the
  ones it imports.
- **Effects over the whole program.** The raises, faults, allocation and escape summaries are
  computed for all modules at once (`Passes.analyse`, in its stated order), since a subclass in
  an importing module can override a method of the imported one (the method becomes virtual
  in its own module, and a call of it may raise or fault as the override does). `snakehead check
  --report=effects` and `--report=escapes` print each
  module's lines under its file.
- **Private names stay private.** Names starting with `_` (or not in `__all__`) are not exported
  from their C++ module, so another module that uses one is rejected: `from m import _x` where
  it is used, or a module whose C++ would name another's private definition
  (`Restrictions.private_names`): a value of another module's private class (a public function
  returning one: any expression, local, parameter or field of that type), a call of its
  private function, its private constant (a default argument filled in), a private Enum's
  member.
- **Errors and tracebacks** name the module's file. An uncaught exception of a class from
  another module prints as CPython prints it, `inventory.StockError`.
- `tests/modules/`: `zoo` (a first module beside a package and a module), `arcade` (a whole
  package with relative imports), `shelf` (star imports, imports inside functions, names
  hiding modules, a module on snakehead.toml's paths) and `names` (`__name__` and
  `m.__name__`, a submodule of `names.kin` importing its sibling while the package loads); `tests/hosts/counter/report.py` is two
  modules against one host API, whose stub they share; `tests/rejects/modules/` the rejects
  (`self_import.py` and `assign_name_imported.py` among them, with
  `tests/rejects/module_assign_name.py`).
