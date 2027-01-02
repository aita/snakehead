# Programs without type hints

You can give Snakehead a script with no hints at all. It looks for the types and compiles the program as
if you had written them.

## When a type is found

<!-- from: examples/no_hints.py -->
```python
def total(prices):
    result = 0
    for price in prices:
        result += price
    return result


def label(value):
    if value > 100:
        return "large"
    return "small"


amount = total([30, 50, 40])
print(amount, label(amount))
```

<!-- from: examples/no_hints.out -->
```
120 large
```

`snakehead check --report=types no_hints.py` shows what was found:

<!-- from: examples/no_hints.inferred.txt -->
```
no_hints.py:1: def total(prices: list[int]) -> int
no_hints.py:8: def label(value: int) -> str
no_hints.py: ok
```

`snakehead annotate` writes the hints into the source (`--diff` shows the change and makes none,
`--check` lists the files that lack hints):

<!-- from: examples/no_hints.annotate.txt -->
```
--- no_hints.py
+++ no_hints.py
@@ -1,11 +1,11 @@
-def total(prices):
+def total(prices: list[int]) -> int:
     result = 0
     for price in prices:
         result += price
     return result
 
 
-def label(value):
+def label(value: int) -> str:
     if value > 100:
         return "large"
     return "small"
```

`annotate` also writes `snakehead.hints`, beside `snakehead.toml` or else beside the program. It records
the hints that `annotate` wrote, so that a later run may find them again where the calls changed. A hint you
edit is yours and stays. **Commit the file with the source**; it is also one of a build's inputs.

Types come from the calls, so:

- A function without hints that nothing calls is not compiled. Where the module's
  `if __name__ == "__main__":` block calls a function, as `main()`, that is a warning. Without such a call it
  is an error, also with a block that only runs other statements.
- A function called with two types may become generic or take a union; where neither fits, it is an
  error at the call.

## When no one type fits

A variable that holds an `int` and later a `str` has no one type:

<!-- from: examples/changing.py -->
```python
def describe(value):
    return f"{type(value).__name__}: {value}"


setting = 80
print(describe(setting))
setting = "eighty"
print(describe(setting))
```

<!-- from: examples/changing.err -->
```
changing.py:7:1: error: expected int, got str
```

Give the values different names, write the union (`setting: int | str = 80`), or compile the module as
**dynamic code**.

## Dynamic code

A line `# snakehead: mode=python` among the first lines of a module, before its first statement, lets its
names hold values of any type, as in CPython:

<!-- from: examples/dynamic.py -->
```python
# snakehead: mode=python


def describe(value):
    return f"{type(value).__name__}: {value}"


setting = 80
print(describe(setting))
setting = "eighty"
print(describe(setting))
```

<!-- from: examples/dynamic.out -->
```
int: 80
str: eighty
```

To do the same without editing the file, give `--mode=python` to `check`, `build` or `run`. It applies to
every module of your program that does not say its [mode](options.md#the-language-mode) itself.

A name that has one type keeps it, and compiles as before. One that holds a few types, as `setting` does, is a union
of them. Only a name for which no type is found becomes an `Any`, whose type is looked at while the program runs. `check --report=types` counts them:

<!-- from: examples/dynamic.inferred.txt -->
```
dynamic.py:4: def describe(value: int) -> str
dynamic.py:4: def describe(value: str) -> str
dynamic.py:8: setting: int | str
dynamic.py: 1 names without hints: 0 are Any (module variables 0 of 1), 0 hold Any items
dynamic.py: ok
```

Dynamic code is not all of Python either: `eval()` and `exec()` take a text that is written in the program (`eval("a + b")`) and are refused for any other, and some forms that
typed code has are not there yet ([Differences](differences.md#not-yet)).


### Hints in dynamic code

CPython reads no hint as a program runs, and neither does dynamic code: `def f(x: float)` given an int keeps the int, `n: int = None` is fine, and
a value of any type goes where a hint says another. The types are found as those of a program without hints, so a hint makes a program neither
faster nor slower. What `if TYPE_CHECKING:` holds is left out, and so are type arguments (`Box[int]` is `Box`).

Two things read hints as the program runs, here as in CPython: `functools.singledispatch` (`@f.register` on a def whose first parameter has one), and
a class that is made of its fields, a dataclass, a `NamedTuple` or a `TypedDict`. The hint of such a field is taken as a guess at its type, which makes it
fast, and dropped where the program gives the field a value that is not shown to be of that type: the field then holds any value.
`snakehead check --report=types` names each one that was dropped.

Where a Protocol of a typed module is asked for (the `write(self, s: str) -> int` of what `snakehead.log` writes to), the methods of the class given
keep their hints, as it is by them that the class fits; not one with a `float` in them.

`Final` and `@final` hold no one to anything either; a frozen dataclass is frozen. A fixed width (`x: i32`) is the one hint that would change what is
computed, so it is an error here.

**Typed code goes by the hints of a dynamic module that it uses.** In the module they are comments; what typed code gets of a function, a method, an
attribute or a variable there has the type that the hint says, and is tested as it comes:

```python
# lib.py
# snakehead: mode=python
def parse(text: str) -> int:
    return int(text) if text.isdigit() else text
```

```python
# app.py
import lib

print(lib.parse("3") + 1)      # 4
print(lib.parse("three") + 1)  # TypeError: expected int, got str
```

Without a hint it is an `Any`, which typed code narrows first, even where the compiler found its type: that depends on the rest of the program. (A function, an
iterator or an object of a generic class is in no `Any`: it keeps its type.)

What typed code gives such a function goes there as it is: `lib.area(2)` of a `def area(r: float)` has the int, as in CPython. What the hint refuses
(`lib.area("a")`) is a compile error, as in mypy. Through a name of a `Callable[[float], float]` the int is a float, as that type says.

The other way, a value that dynamic code gives to a hint of typed code is tested there. Where it is known before the run that it does not fit
(`lib.typed("a")` of a `def typed(n: int)`), that is the warning `always-raises`, and a `TypeError` when it runs.

**Hints of dynamic code still bind, for now**, where typed code needs them to know what something is: a generic class or function of the dynamic module
(`Box[int]`), a method that a typed class overrides, a decorator or a class attribute that typed code uses. If the program does not compile without
them, the hints of the names that typed code uses bind, and every other stays a comment, in the same module too. These bind then:

- a class that typed code names (`lib.Box`, `from lib import Box`): its type parameters, bases, fields and methods;
- a function that it names and that has type parameters, a decorator, or `Callable`, `TypeIs`, `TypeGuard` or `Self` in its hints;
- what the hints, bases and decorators of those name in turn, also where it is from another module in python mode;
- if that is not enough, every other function and variable that typed code names.

They all bind in a program that a host calls, whose C++ has their types. A hint that Snakehead
cannot make a type of (`n: range`) counts as none there, and so does that of a name given an `Any` that cannot be read as its type
(`words: list[list[bytes]]`, given a list whose items' type only the run knows). Any other keeps its meaning: `x: float` converts an int, one that the
program contradicts (`n: int = "a"`) is an error, and a value of another type that only the run shows is a TypeError.

In a program that loads modules while it runs, a hint that binds and says the items of a list (`rows: list[list[int]]`, `by: dict[str, list[int]]`) counts as none
too where such a module may get at that list: a `list[int]` would be a copy of the list that the module has. Inside a `Callable[[list[int]], int]` that list alone becomes an `Any`.
One that went still says what to expect: a list made there is stored by what its items are until another value goes in, and loops over it are as fast. Hints that name a type
parameter (`list[T]`) stay, as does that of a name whose list a typed module is given and keeps; and all of them do where the program compiles with them alone.

Some programs run although a type checker refuses their hints. Where hints bind, dynamic code takes these, and the value decides:

- a `T | None` given where a hint says `T`: the hint is read as `T | None`, also the `T` of a `Callable[[T], None]`, a `list[T]` or a `tuple[T, int]`. A None passes, and what is done with it raises
  what CPython raises (`'NoneType' object has no attribute 'n'`), or nothing. So it is where a value comes of which nothing is known (`json.loads()`). So is a `None` that is written there: `def f(p: P = None)`, `self.p: P = None`, `f(None)`, `return None`;
- an object of a class where a hint says a class below it: tested as the program runs, a `TypeError` where it does not fit;
- a local without a hint that is a `T` first and a `T | None` later is a `T | None` from the start;
- a function that returns something, given for a `Callable[[T], None]`: what it returns is dropped;
- functions whose hints name different classes, held in one field or list: one type, of what those classes derive from, each function with a test of its own class;
- an attribute or a method of a value of a type parameter without a bound (`self.key.compare_to(key)` of a `class Node[K, V]`), and `==` of two such values: looked up by what the parameter stands for;
- `class Nodes(Set)` of a `class Set[T]` of the program: the same type parameter, found for each object.

`snakehead check --report=types` names every hint that was dropped, and why.

## Making them fast

An `Any` costs time: each operation on it looks at the value's type first, and numbers in it are not held
as plain machine values. A name with a type costs nothing extra. Where many names are `Any`s, `check --report=types` begins with the line of the
program that most of them come from (`most types are lost here, 25 of the 62 Anys: game.py:35: ...`): start there. So:

1. **Keep dynamic code to the modules that need it.** Do not mark a whole program dynamic for one module.
2. **Ask which names have no type.** `untyped = "warn"` in `[lints]` (or the word `untyped-warnings=warn` in the
   comment) names the first of them for each cause:

   <!-- from: examples/dynamic_warned.py -->
   ```python
   # snakehead: mode=python, untyped-warnings=warn
   import json

   setting = json.loads("80")
   print(f"{setting}")
   ```

   <!-- from: examples/dynamic_warned.warn -->
   ```
   dynamic_warned.py:4:1: warning: no type found: setting is an Any: on line 4, what `json.loads("80")` gives has no type known when compiling [untyped]
     hint: write its type, `setting: T`, or Any for T where any value is meant
   ```

3. **Write the hints, and take the marker out, where speed matters**: in typed code a hint binds, and everything it says is fast. In dynamic code a
   hint says nothing, but one on a dataclass's field helps.
4. **Build with `--release`** before you time anything. The default `dev` build is not optimised.

`--pedantic` turns the `untyped` warning into an error, and also reports an `Any` that is used before its
type is tested ([Options](options.md#warnings)).
