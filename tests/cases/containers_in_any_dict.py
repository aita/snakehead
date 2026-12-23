"""Lists, dicts and tuples as the values of a dict whose keys are enum members or tuples, and lists
in a tuple in a union, which stay the same lists."""

from enum import Enum


class E(Enum):
    A = 1
    B = 2


def t(n: int, xs: list[int]) -> tuple[list[int], int] | None:
    return (xs, n) if n else None


def f(
    n: int, xs: list[E], m: dict[int, E]
) -> tuple[list[E], dict[int, E]] | list[tuple[E, ...]] | None:
    if n == 0:
        return None
    if n == 1:
        return [(E.A,), (E.A, E.B)]
    return (xs, m)


def values() -> None:
    xs = [1]
    p = t(1, xs)
    if p is not None:
        p[0].append(2)
        ys, k = p
        ys.append(3)
    print(xs, p)
    d: dict[E, list[E]] = {E.A: [E.B]}
    print(d, d == {E.A: [E.B]}, d[E.A], list(d.values()), list(d.items()))
    e: dict[tuple[int, int], list[tuple[int, str]]] = {(1, 2): [(3, "x")]}
    print(e, e == {(1, 2): [(3, "x")]}, e.get((1, 2)))
    f: dict[E, dict[str, E]] = {E.A: {"k": E.B}}
    print(f, f == {E.A: {"k": E.B}}, f[E.A])
    g: dict[float, tuple[E, bool]] = {1.5: (E.A, True)}
    print(g, g[1.5], [g], {"a": g})
    s = {(E.A, 1), (E.B, 2)}
    print(len(s), (E.A, 1) in s, frozenset([E.A]) == frozenset([E.A]))
    i: dict[E, list[int]] = {E.A: [1]}
    i[E.A].append(2)
    print(i)


def tuples() -> None:
    d: dict[E, tuple[dict[str, int], list[E], int]] = {E.A: ({"k": 1}, [E.B], 2)}
    x = d[E.A]
    x[0]["j"] = 3
    x[1].append(E.A)
    print(d, x)
    for k, v in d.items():
        v[1].append(E.B)
        print(k, v)
    print(d[E.A][1], d == {E.A: ({"k": 1, "j": 3}, [E.B, E.A, E.B], 2)})
    ys = [E.A]
    m = {1: E.B}
    r = f(2, ys, m)
    if isinstance(r, tuple):
        r[0].append(E.B)
        r[1][2] = E.A
    print(
        r, ys, m, f(1, ys, m), f(0, ys, m), f(1, ys, m) == f(1, ys, m), r == f(2, ys, m)
    )


values()
tuples()
