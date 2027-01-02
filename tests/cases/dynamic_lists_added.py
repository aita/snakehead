# snakehead: mode=python
# The sum of lists that an expression makes, where a hint says what the list holds and its items are Anys.
from collections.abc import Callable
from typing import Any


def itself(k: int) -> int:
    if k > 100:
        def go(n: int) -> int:
            return 0 if n == 0 else 1 + go(n - 1)
    else:
        def go(n: int) -> int:
            return 0 if n == 0 else 2 + go(n - 1)
    return go(3)


def two(a: Any) -> list[int]:
    v = a
    return [v] + [v + 1]


def three(a: Any) -> list[int]:
    fs: list[Callable[[], int]] = [lambda: a, lambda: a * 2]
    out: list[int] = [f() for f in fs] + [a] + [x for x in range(a)]
    out += [a] + []
    return out


def texts(a) -> list[str]:
    return [str(a)] + (["x"] if a else ["y"])


def mixed(a, b):
    return [a] + [b, 1.5]


def shared(xs, a) -> list[int]:
    ys = xs + [a]
    ys.append(9)
    return ys


kept = [1, 2]
print(itself(1), two(3), three(4), texts(1), texts(0), mixed(1, "s"), shared(kept, 5), kept)
