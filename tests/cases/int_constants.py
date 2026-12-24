"""Int constants past the small ints, in every place an int goes: each is one object of the
program's data, which evaluating the constant does not make (@noalloc says so), and is a machine
integer where it is compared."""
from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from typing import Final, NamedTuple

from snakehead.pragma import noalloc

TOP: Final = 9223372036854775807
LOW: Final = -9223372036854775808
MID: Final = 1 << 62
g = 9223372036854775806


@dataclass
class P:
    x: int = 9223372036854775807
    ys: list[int] = field(default_factory=list)


class N(NamedTuple):
    a: int
    b: int = 5000000000000000000


class C:
    k: int = 9223372036854775805

    def __init__(self, n: int = 9223372036854775804) -> None:
        self.n = n


def ret() -> int:
    return 9223372036854775807


def ret_const() -> int:
    return MID


def opt(b: bool) -> int | None:
    return TOP if b else None


def either(b: bool, n: int) -> int:
    x = TOP if b else n
    return x


def default(n: int = LOW) -> int:
    return n


def aug(n: int) -> int:
    n += 9223372036854775807
    n -= LOW
    n *= MID
    n |= TOP
    n ^= 9223372036854775801
    n //= 6000000000000000000
    return n


def local(n: int) -> int:
    m = TOP
    for i in range(n):
        m = m * 3 % 9000000000000000000
        if i == 7:
            m = LOW
    return m


def shows(n: int) -> str:
    xs = [TOP, n, LOW]
    ys = [9223372036854775807] * 2
    t = (TOP, 1)
    d = {TOP: 1, 2: LOW}
    d[MID] = TOP
    s = {TOP, n}
    zs = [TOP for _ in range(2)]
    xs[1] = 9223372036854775803
    xs.insert(0, MID)
    xs[0:1] = [TOP, TOP]
    return f"{xs} {ys} {t} {d} {sorted(s)} {zs} {TOP} {MID:x}"


def fns(n: int) -> list[int]:
    return [max(n, TOP), min(n, LOW), abs(LOW), -LOW, ~TOP, divmod(TOP, n)[0], pow(MID, 2), sum([n], TOP), hash(TOP),
            n + TOP, TOP - n, TOP, int(str(TOP)), (n * TOP) >> 3, n & TOP]


def lam(n: int) -> int:
    f: Callable[[int], int] = lambda a: a + TOP
    h: Callable[[], int] = lambda: LOW
    return f(n) - h()


def gen(n: int) -> Iterator[int]:
    for _ in range(n):
        yield TOP
    yield LOW


def cmps(n: int, xs: list[int], d: dict[int, int]) -> list[bool]:
    return [n < TOP, TOP > n, n == LOW, LOW <= n <= TOP, TOP in xs, TOP in d, n in (1, 2), n != MID, xs[0] == TOP]


def getters(d: dict[int, int]) -> int:
    return d.get(TOP, LOW) + d.setdefault(LOW, TOP) + d.pop(MID, TOP)


def obj() -> object:
    return TOP


@noalloc
def held(c: C, xs: list[int]) -> bool:
    c.n = 9223372036854775807
    xs[0] = 2**100
    xs[1] = -MID - 1
    return c.n < TOP or xs[1] < LOW


def main() -> None:
    global g
    print(P(), P(TOP), N(TOP), C().n, C().k, C(TOP).n, ret(), ret_const(), opt(True), opt(False), either(True, 1), default())
    print(aug(5), aug(TOP), local(3), local(12), shows(4))
    print(fns(3), lam(4), list(gen(2)), cmps(5, [TOP], {TOP: 1}), cmps(TOP, [3], {}))
    print(getters({TOP: 4}), getters({}), isinstance(obj(), int), g)
    g = TOP
    print(g)
    match g:
        case 9223372036854775807:
            print("top")
        case _:
            print("other")
    c = C()
    xs = [0, 0]
    print(held(c, xs), c.n, xs)
    a, b = TOP, LOW
    a, b = b, a
    print(a, b)


main()
