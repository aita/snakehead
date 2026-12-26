# error: 18:7: f with an Any for its T is not supported: its body compares values of T, and an Any must be narrowed before it is compared (give it values of one type)
# There is no == of two Anys in typed code: through another generic too, at the call that names the Any
from typing import Any


def has[T](xs: list[T], x: T) -> bool:
    return x in xs


def f[T](xs: list[T], x: T) -> bool:
    return len(xs) > 0 and has(xs, x)


xs: list[Any] = [1, "a"]
ys = [1, 2]
print(f(ys, 1), len(xs))
# of an Any
print(f(xs, xs[0]))
