# SPDX-License-Identifier: MIT
"""A name given twice in one unpacking (`_, x, _ = f()`): the last value stays, as in CPython."""


class Noisy:
    def __init__(self, name: str) -> None:
        self.name = name


def three(n: int) -> tuple[int, str, float]:
    print("three", n)
    return n, str(n), n / 2


def ints() -> tuple[int, int, int]:
    return 1, 2, 3


_, x, _ = ints()
print(x, _)
first, first = "a", "b"
print(first)


def locals_() -> None:
    a, b, a = ints()
    print(a, b)
    a, b, a = b, a, a + 10
    print(a, b)
    _, name, _ = three(4)
    print(name, _)
    q, q = 7, 8
    print(q)


def loops() -> None:
    total = 0
    for a, _, _ in [ints(), (4, 5, 6)]:
        total += a + _
    print(total)
    for i, (n, _, _) in enumerate([ints(), (4, 5, 6)]):
        print(i, n, _)
    print([m for _, m, _ in [ints(), (4, 5, 6)]])
    print({k: k for _, _, k in [ints(), (4, 5, 6)]})
    print(sum(m for _, m, _ in [ints()]))
    for w, w in {"a": "b", "c": "d"}.items():
        print(w)


def nested() -> None:
    k, (k, m), k = 1, (2, 3), 4
    print(k, m)
    o, o = Noisy("one"), Noisy("two")
    print(o.name)


locals_()
loops()
nested()
