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

A line `# snakehead: dynamic` among the first lines of a module, before its first statement, lets its
names hold values of any type, as in CPython:

<!-- from: examples/dynamic.py -->
```python
# snakehead: dynamic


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

To do the same without editing the file, give `--dynamic` to `check`, `build` or `run`. It applies to
every module of your program. `--dynamic=NAME,...` takes the named modules only.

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


### Hints that say nothing

CPython reads no hint as a program runs, so one that Snakehead cannot make a type of does no harm there. In dynamic code such a
hint counts as none: of `n: range`, or `xs: Iterable[str]` of a field, the whole hint of that name is dropped, and its type is looked
for, as that of a name without a hint. So it is where a name with a hint is given an `Any` that cannot be read as its type
(`words: list[list[bytes]]`, given a list whose items' type only the run knows). One that the program contradicts (`-> int` of a function that can end without a value, `n: int = "a"`) is an error.

In a program that loads modules while it runs, so does a hint of its dynamic code that says the items of a list (`rows: list[list[int]]`, `by: dict[str, list[int]]`) where such a module may get at that list: a `list[int]` would
be a copy of the list that the module has. Inside a `Callable[[list[int]], int]` that list alone becomes an `Any`. The hint of a list that no loaded module can get at binds as in any program, and one that went still says what to
expect: a list made there is stored by what its items are until another value goes in, and loops over it are as fast. Hints that name a type parameter (`list[T]`) stay, as does that of a name whose list a typed module is given and
keeps; and all of them do where the program compiles with them alone.

Any other hint keeps its meaning: `x: float` converts an int, and a value of another type that only the run shows is a
TypeError. A module that compiles as an ordinary one drops none, and in one without the marker each of these is an error.

Some programs run although a type checker refuses their hints. Dynamic code takes them where the value decides:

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
   # snakehead: dynamic, untyped-warnings=warn
   import json

   setting = json.loads("80")
   print(f"{setting}")
   ```

   <!-- from: examples/dynamic_warned.warn -->
   ```
   dynamic_warned.py:4:1: warning: no type found: setting is an Any: on line 4, what `json.loads("80")` gives has no type known when compiling [untyped]
     hint: write its type, `setting: T`, or Any for T where any value is meant
   ```

3. **Write a hint where it helps most**, on a parameter above all: what is computed from it often gets its
   type back. A hint is kept: a value that cannot fit it is an error when you compile (`expected int, got str`), one
   that may not is a `TypeError` when it runs. Where a value of any type is meant, write `Any`.
4. **Build with `--release`** before you time anything. The default `dev` build is not optimised.

`--pedantic` turns the `untyped` warning into an error, and also reports an `Any` that is used before its
type is tested ([Options](options.md#warnings)).
