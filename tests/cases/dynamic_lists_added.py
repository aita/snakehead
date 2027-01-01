# snakehead: dynamic
# The sum of lists that an expression makes, where a hint says what the list holds and every name is an Any.
from collections.abc import Callable


def itself(k: int) -> int:
    if k > 100:
        def go(n: int) -> int:
            return 0 if n == 0 else 1 + go(n - 1)
    else:
        def go(n: int) -> int:
            return 0 if n == 0 else 2 + go(n - 1)
    return go(3)


def two(a) -> list[int]:
    v = a
    return [v] + [v + 1]


def three(a) -> list[int]:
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


def any_of(x):
    return [x, "s", None][0]


kept = [1, 2]
print(itself(1), two(any_of(3)), two(True), three(any_of(4)), texts(1), texts(0), mixed(1, "s"), shared(kept, 5), kept)
