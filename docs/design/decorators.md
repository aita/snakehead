# User-defined decorators

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). What is not built, for 0.4, is listed in section 6. What is supported is in
[types.md](../types.md), "Decorators".

Goal: `@d` on a function (and on a class whose type it keeps), with `d` written in the program,
behaving as CPython 3.14 and typed as mypy `--strict` types it, on the C++ path and in the VM.

## 1. What CPython settles

```python
@a(1)
@b
def f(x: int) -> int: ...
```

is `f = a(1)(b(<the function>))`, run where the `def` is: `a(1)` and `b` are evaluated from the top
down, then the function is made, then they are applied from the bottom up. So:

- the decorator's body runs once, at the module's initialisation, and what it keeps (a cache, a
  counter) lives as long as the program;
- the name `f` holds what the decorators gave: a call in `f`'s own body (recursion) goes through them;
- a use of `f` before its `def` has run is a `NameError`, as for any name;
- a traceback shows the wrapper's frame under the wrapper's own name and lines (`functools.wraps`
  copies `__name__`, not the code's name), then the function's.

mypy types `f` as the decorator's result: a `Callable[[int], int]` takes its arguments by position
only. A `ParamSpec` decorator (`def log[**P, R](f: Callable[P, R]) -> Callable[P, R]`) keeps the
function's own signature, names and defaults.

## 2. As values: the form every decorator has

`Syntax.Decorate` rewrites the module right after it is parsed (as `Syntax.Ctxmgr` does for
`@contextmanager`):

```python
def _decorated_f(x: int) -> int: ...
f = a(1)(b(_decorated_f))
```

`f` is a module variable holding a function value, which the subset has already: its type is the
checker's for the call (so mypy's), the module's initialisation runs it where the `def` was, the
init-order check answers an early use, and closures keep the decorator's state. In a function's
body `f` is a local in the same way. `@functools.wraps(f)` on a nested function is dropped: what
it copies (`__name__`, `__doc__`, `__wrapped__`) cannot be read from a function value.

This needs nothing from either back end, so the C++ path and the VM agree by construction. Its
price is a call through a function value at each call of `f`, and one more in the wrapper.

## 3. Expanded: the form most decorators can have

A decorator that only wraps has nothing to run at the module's initialisation. It is
**transparent** when it is a function of the same module whose body is a nested `def` and the
`return` of it (after a docstring), and the nested function

- assigns no name of the decorator's (`nonlocal`) and does not name itself;
- has the parameters and the result the decorator's own annotation gives
  (`Callable[[A, B], R]`), without defaults;
- binds the decorated function's name and the decorator's arguments nowhere, nor does code nested
  in it (a `def`'s or a lambda's parameter, a comprehension's target, `except ... as`).

A decorator with arguments is transparent when its body is such a decorator and its `return`, and
the arguments are constants. Then `f` is the nested function itself, with the decorated function
written in, and each argument a module variable of the parameter's declared type (written in as a
constant, `if pre is not None` or `if n == 0` would be decided, and warned of, when compiling):

```python
def _decorated_f(x: int) -> int: ...
def f(x: int, /) -> int:          # the wrapper's body, its lines and its name in a traceback
    return _decorated_f(_decorated_f(x))
```

Two direct calls of plain functions, which the C++ compiler inlines; no function value, and
nothing at the initialisation but the arguments' variables. What a program can see is the same: the
decorator would have run nothing visible, and the parameters are positional-only, as the
`Callable`'s are. The application `d(_decorated_f)` is still type-checked. A stack of decorators is
expanded when each of them is transparent, and is values otherwise.

**`ParamSpec`** has no function value here (a `Callable[P, R]` has no C++ type before `P` is known),
but the expansion needs none: the wrapper's `*args: P.args, **kwargs: P.kwargs` become the decorated
function's own parameters, names, kinds and defaults, and `f(*args, **kwargs)` passes them on. `R` is
the function's result. So a `ParamSpec` decorator must be transparent, use `args` and `kwargs` only
together in calls of `f`, and is compiled once for each function it decorates, as a C++ template is.
`f.__name__` is the function's name (what CPython prints there), a constant.

Not chosen: running decorators at compile time in the VM and keeping what they give. A closure
over state would have to be written back as C++ initialisers; the value form does that work at the
program's start for a few instructions.

**Methods** have the expanded form only. The def becomes a method of its own beside the wrapper, under
a name that holds the class's and the file's, and the wrapper, whose first parameter is `self`,
calls it on that object:

```python
class C:
    def _decorated_app_C_m(self, x: int) -> int: ...
    def m(self, x: int) -> int:       # a ParamSpec wrapper; positional-only for a Callable
        return self._decorated_app_C_m(x)
```

No other class has a method of that name, so the call reaches this class's def whatever the object's
class is, and `m` alone is overridden: an override family shares `m`'s signature as before, decorated
or not. `@property` and `@abstractmethod` stand above the decorators, as in CPython, and go to the
wrapper. As a value, a decorator's result would be a class attribute that holds a function and
binds; calling it through a method that forwards would show a frame CPython does not have. So a
decorator that does more than section 6's state is an error on a method.

## 4. Classes

`@d` on a class is `C = d(C)`. mypy ignores the result: `C` stays the class. So `d` must give back
the class it was given, which holds for the registering decorators people write, and its code must
show it: every `return` of it is its parameter. One that may give another class is rejected when
compiling (CPython would bind `C` to what mypy does not see). The rewrite keeps the `class`
statement and calls `d(C)` after it. It takes `type[Base]`, and `type[T]` of a type parameter for
`def register[T](cls: type[T]) -> type[T]`.

## 5. The VM as the fallback

Both forms are the same tree for both back ends. What neither takes is dynamic: a module marked
`# snakehead: dynamic` decorates with functions of any type, as values.

## 6. Built, and left

Built: sections 2 to 5 and 7, methods included, in `compiler/ocaml/src/syntax/decorate.ml` (types.md, "Decorators", says what is
supported). Measured, a decorator with one comparison around a function of one line, 10^8 calls in
the release profile: expanded 0.70 s, the two functions written as one by hand 0.70 s, as values
0.73 s (clang 18; the function's modulo is most of it).

**State** (built): a `ParamSpec` decorator, or any on a method, may set variables and call something before it
defines its wrapper. Each application's statements are written after the function, at the module's top, with a
module variable for each of the decorator's; the wrapper's `nonlocal` is a `global` of it. Elsewhere a
decorator with state is a value, whose closure holds it.

Left, for 0.4:

1. **`ParamSpec` decorators of another module.** The wrapper's names are that module's, and so are its
   lines: written into the function's module, a traceback, a debugger and the source map would give the wrong file,
   as each generated file has one Python file. It needs a file for each function in the map, and names
   written as `module.name`, which the rule on another module's private names forbids today.
2. **A cache keyed by the arguments** (`cache[args]`). What `args` and `kwargs` hold depends on how the call is
   written (section 7), so it needs a lookup as `functools.cache`'s, which programs can use.
3. **`@staticmethod` and `@classmethod`** above a decorator, and loops and branches before the wrapper.

## 7. `functools.cache` and `lru_cache` (built)

What CPython 3.14 does, measured:

- **The key is how the call is written.** `f(1)`, `f(x=1)` and, with a default, `f()` for `f(x=1)`
  are three entries, and `f(x=1, y=2)` and `f(y=2, x=1)` two. `1`, `True` and `1.0` are one key, but for
  the only argument of a call: an exact int or str there is a key of its own kind, so `f(1)` and
  `f(True)` are two entries.
- An exception is counted as a miss and not kept. `maxsize=0` keeps nothing; `@lru_cache` alone is
  `maxsize=128`, and the entry used longest ago goes first.
- The wrapper is C: no frame in a traceback, no level of the recursion limit.
- mypy takes any hashable arguments, any number of them, and rejects a list.

**As built** (`Syntax.Memo`). For a cached `f` the module gets the def under a name of its own, a dict
and two counters, and functions whose names start with `$`: those the compiler makes have no frame
and count no depth. `$cached_f($how, x, y)` looks up and calls the def; `$value_f(x, y)` is `f` as a
function value; `f` itself keeps the signature that calls are checked by. The checker makes a call of
`f` one of `$cached_f`, whose first argument is a constant that says how the call gives the others: how
many by position, and which keywords in which order. It is a part of the key.

The key is a tuple of that constant and the arguments, so each parameter's type must be one a
dict's key can have; a list is a compile-time error, as it is mypy's. The calls are checked against
the def's parameters, which mypy does not do.

| | |
|---|---|
| `@cache`, `@lru_cache(maxsize=None)` | a dict |
| `@lru_cache`, `@lru_cache(maxsize=n)`, `n` a constant | a dict in the order of use: a hit moves its entry to the end, a store past `n` drops the first |
| `f.cache_clear()`, `f.cache_info()` | supported: the names are read where `f` is a cached function of the program |
| `typed=True`, `f.__wrapped__`, `f.cache_parameters()` | rejected by name |
| a method | the same after the class, `self` the first parameter and a part of the key: it needs a hash, and the dict keeps it alive |

An int given for the only parameter, a float, is a key apart from the floats, as in CPython (`f(1)` and
`f(1.0)` are two entries); a bool is not taken where an int is declared. The VM's recursion limit
leaves out the frames of the lookup (`Func::uncounted`).

A cached method is one for its class: an override of it, or of a method by it, is an error, since a
call would have to find the object's own method before it looks in a cache. The method itself stays
beside the lookup for a bound method as a value and for a call through a Protocol.
