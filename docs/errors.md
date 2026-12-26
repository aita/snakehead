# Common errors

Snakehead refuses what it cannot compile before the program runs. `snakehead check FILE` shows the errors
without building. Each is at a file, line and column.

## A variable changes type

<!-- from: examples/err_change.err -->
```
err_change.py:2:1: error: expected int, got str
```

```python
value = 1
value = "one"
```

Use two names, write the union (`value: int | str = 1`), or make the module
[dynamic](no-hints.md#dynamic-code). `expected X, got Y` also means an argument or a result of the wrong type.

## A value may be None

<!-- from: examples/err_none.py -->
```python
def find(name: str) -> int | None:
    return 1 if name == "a" else None


print(find("a") + 1)
```

<!-- from: examples/err_none.err -->
```
err_none.py:5:7: error: unsupported operand types int | None and int
```

Test it first: `found = find("a")`, then `if found is not None:`.

## A function can end without returning

<!-- from: examples/err_return.err -->
```
err_return.py:1:1: error: sign can reach its end without returning a int
```

Every path needs a `return` or a `raise`, or the result is `int | None`.

## A function is never called

<!-- from: examples/err_never.err -->
```
err_never.py:1:1: error: on_click is never called in the program, which a host or another program may call: its callers are not here, so it needs written hints
```

Without a call there is nothing to find the types from. Write the hints, or call it. In a program that runs
`main()` under `if __name__ == "__main__":` this is only a warning, and the function is left out.

## An empty list or dict

<!-- from: examples/err_empty.err -->
```
err_empty.py:2:13: error: an empty list needs a type: annotate the variable (xs: list[int] = [])
```

Write `names: list[str] = []`. A later `append` may also settle it; where nothing does, annotate it.

## An Any used without a test

<!-- from: examples/err_any.err -->
```
err_any.py:5:12: error: an Any value must be narrowed before arithmetic: test isinstance(x, T) first, as for object (Snakehead is stricter than mypy here)
```

In typed code, test it (`if isinstance(x, int):`) or use a type instead of `Any`.

## Printing an object

<!-- from: examples/err_object.err -->
```
err_object.py:6:7: error: printing a Point is not supported yet
```

CPython would show its address. Give the class `__repr__` or `__str__`, or make it a `@dataclass`.

## Iterating a set

<!-- from: examples/err_set.err -->
```
err_set.py:1:13: error: a set is iterated through sorted(s): its own order is CPython's hash order
```

Write `for name in sorted(names):`, or use a list or a dict where the order of insertion matters.

## sum() of floats

<!-- from: examples/refused.err -->
```
refused.py:2:12: error: sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)
```

## A generator expression in another place

<!-- from: examples/err_gen.err -->
```
err_gen.py:1:9: error: a generator expression is supported only as the argument of sum, min, max, any, all, sorted, list, set or str.join yet
```

Write a list comprehension, or a generator function with `yield`.

## A __del__ method

<!-- from: examples/err_del.err -->
```
err_del.py:2:5: error: __del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)
```

## eval, exec, globals

<!-- from: examples/err_eval.err -->
```
err_eval.py:1:7: error: eval() is not supported yet
```

A compiled program has no compiler in it. To run code that arrives later, see
[modules loaded while a program runs](usage.md#modules-loaded-while-a-program-runs).

## An import

<!-- from: examples/err_import.err -->
```
err_import.py:1:8: error: import numpy: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.build), nor one of the program's own (no numpy.py beside it)
```

<!-- from: examples/err_module.err -->
```
err_module.py:1:8: error: import of socket: Snakehead does not support the module socket (the network comes from a host API, a stub named in snakehead.build)
```

See [Is my library supported?](libraries.md)

## Anything else

A message that says `is not supported yet` names something Snakehead may get later.
[Differences from CPython](differences.md#not-yet) lists what is missing. If an error makes no sense, or a
program that passes `check` then fails to build with a C++ error, that is a bug in Snakehead: please
report it with the smallest program that shows it.
