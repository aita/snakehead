# SPDX-License-Identifier: MIT
# What a test showed of a value, after a call that may have changed it.
from collections.abc import Callable, Iterator


class A:
    def __init__(self, v: int) -> None:
        self.v: int | None = v
        self.u: int | str = v
        self.next: "A | None" = None

    def clear(self) -> int:
        self.v = None
        self.u = "s"
        self.next = None
        return 1

    def name(self) -> str:
        return "A"


class B(A):
    def name(self) -> str:
        return "B" + str(self.v)

    def only(self) -> int:
        return 5


class H:
    def __init__(self, a: A) -> None:
        self.a = a


def val(a: A) -> int | None:
    return a.v


def uni(a: A) -> int | str:
    return a.u


def n1(a: A, f: Callable[[], int]) -> str:
    if a.v is not None:
        x = a.v + 1
        y = f()
        z = val(a)
        return f"{x} {y} {z}"
    return "none"


def n2(a: A) -> str:
    if isinstance(a.u, int):
        x = a.u * 2
        a.clear()
        return f"{x} {uni(a)}"
    return "str " + a.u


def n3(a: A | None, k: int) -> str:
    while a is not None:
        if k == 0:
            a = None
            continue
        k -= 1
        a = a.next
    return "end"


def nm(h: H) -> str:
    return h.a.name()


def n4(h: H, f: Callable[[], int]) -> str:
    if isinstance(h.a, B):
        x = h.a.only()
        f()
        return f"{x} {nm(h)}"
    return h.a.name()


def n5(x: int | str | None) -> str:
    if x is None:
        return "i"
    if isinstance(x, str):
        y = x
        x = len(x)
        return y + str(x)
    x = x + 1
    return str(x)


def n6(xs: list[int | None]) -> int:
    t = 0
    for i in range(len(xs)):
        x = xs[i]
        if x is None:
            xs[i] = 1
            continue
        xs[i] = None
        t += x
        w = xs[i]
        t += 100 if w is None else w
    return t


def n7(a: A) -> Iterator[int]:
    while a.v is not None:
        yield a.v
        if a.v is not None:
            a.v += 1


def n8(d: dict[str, int | None]) -> list[str]:
    out: list[str] = []
    for k in list(d):
        v = d[k]
        if v is not None and v > 1:
            d[k] = None
            out.append(f"{k}{v}{d[k]}")
        elif v is not None and v != 0:
            out.append("one")
        else:
            out.append(str(v))
    return out


def n9(a: int | str, b: int | str) -> str:
    if isinstance(a, int) and isinstance(b, int):
        return str(a + b)
    if isinstance(a, str) and isinstance(b, str):
        return a + b
    return "mixed" if isinstance(a, int) == isinstance(b, str) else "?"


def n10(v: int | str | list[int]) -> str:
    match v:
        case int():
            v = "now " + str(v)
        case str():
            v = [len(v)]
        case _:
            v = sum(v)
    return repr(v)


def main() -> None:
    a = A(4)
    print(n1(a, a.clear), n1(a, a.clear))
    print(n2(A(3)), n2(a))
    p, q = A(1), A(2)
    p.next = q
    print(n3(p, 5), n3(p, 1), n3(None, 1))
    h = H(B(6))

    def swap() -> int:
        h.a = B(7)
        return 1

    print(n4(h, swap), n4(H(A(1)), swap))
    print(n5(None), n5("abc"), n5(8))
    print(n6([1, None, 3, None]))
    r = A(1)
    g = n7(r)
    print(next(g), next(g))
    r.clear()
    print(list(g))
    print(n8({"a": 1, "b": 2, "c": None, "d": 0}))
    print(n9(1, 2), n9("a", "b"), n9(1, "b"), n9("a", 2))
    print(n10(1), n10("abc"), n10([1, 2]))

    def swap2() -> int:
        h.a = A(9)
        return 1

    try:
        print(n4(h, swap2))
    except (AttributeError, TypeError) as e:
        print(type(e).__name__)


main()
