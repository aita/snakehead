# error: 3:35: a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs
# (of a parameter whose type names a type parameter)
def f[T](x: list[T], y: list[T] = []) -> int:
    y.extend(x)
    return len(y)


print(f([1]), f(["a"]))
