# SPDX-License-Identifier: MIT
# The order of what an expression evaluates, where the runtime calls an object's __eq__, __hash__,
# __str__, __repr__ or __format__ among the operands: left to right, whatever the C++ compiler does.
from dataclasses import dataclass

LOG: list[str] = []
COUNT: dict[str, int] = {"n": 0}


def tick(s: str) -> int:
    LOG.append(s)
    COUNT["n"] += 1
    return COUNT["n"]


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        tick(f"eq{self.n}")
        return isinstance(other, K) and self.n == other.n

    def __hash__(self) -> int:
        tick(f"hash{self.n}")
        return 1

    def __str__(self) -> str:
        return f"str{self.n}:{tick('str')}"

    def __repr__(self) -> str:
        return f"repr{self.n}:{tick('repr')}"

    def __format__(self, spec: str) -> str:
        return f"fmt{self.n}:{tick('fmt')}"


@dataclass
class D:
    k: K


@dataclass(frozen=True)
class F:
    k: K


def now() -> int:
    return COUNT["n"]


def size(xs: list[str]) -> int:
    return len(xs)


def ints(a: int, b: int, c: int) -> str:
    return f"{a} {b} {c}"


def strs(a: str, b: str, c: str) -> str:
    return a + "|" + b + "|" + c


def bools(a: bool, b: int, c: bool, d: int) -> str:
    return f"{a} {b} {c} {d}"


def main() -> None:
    a, b = K(1), K(2)
    d = {a: 1, b: 2}
    s = {a, b}
    xs = [a, b]
    print(bools(a == b, now(), a != b, now()))
    print(bools(a in xs, now(), b in d, now()), bools(b in s, now(), a in d, now()))
    print(ints(d[b], now(), d[a]), ints(now(), d.get(b, 0), now()))
    print(ints(len(LOG), hash(a), len(LOG)))
    print(strs(str(a), str(now()), str(b)))
    print(strs(repr(a), str(len(LOG)), f"{b}"))
    print(strs(f"{a}", f"{now()}", f"{a!r}"))
    print(strs("%s" % a, str(now()), "{}".format(b)))
    print(strs(str(xs), str(now()), str(d)))
    print(strs(str((a, 1)), str(now()), f"{xs}"))
    print(now() + d[a] * 100 + now(), len(LOG) - len(str(a)) - len(LOG))
    print([now(), d[b], now()], (now(), a == a, now(), a == K(1), now()))
    print(bools(D(a) == D(b), now(), xs == [b, a], now()))
    print(ints(xs.index(b), now(), xs.count(a)), d.pop(b), now(), len(d))
    print(F(a) == F(b), now(), {F(a), F(b)} == {F(b)}, now())
    print(size(LOG), str(a), size(LOG), sep=",")
    print(now() < d[a] < now(), str(a) + str(b) + str(now()), str(now()) + str(a))
    t = now(), str(a), now()
    u = [str(a), str(now())]
    print(t, u, str(a) == str(now()), f"{now()} {a} {now()} {str(a)} {now()}")
    print(ints(now(), len(s & {b}), now()))
    print(LOG)


main()


def more() -> None:
    """Operations that raise nothing and give a plain value: nothing but their level says they run code."""
    LOG.clear()
    a, b, c = K(1), K(2), K(3)
    d = {a: 1, b: 2}
    s = {a, b}
    print(d.get(a, 0), COUNT["n"], d.get(c, 0), COUNT["n"], len(LOG))
    print(len(LOG), a in s, len(LOG), b in d, len(LOG), a == b, len(LOG), a != b, len(LOG))
    print(ints(len(LOG), len(s | {c}), len(LOG)), ints(d.setdefault(c, 5), len(LOG), d.setdefault(c, 6)))
    print(ints(len(LOG), len([x for x in s_of(a, b)]), len(LOG)))
    print(len(LOG) + len(str(a)) * 1000 + len(LOG), len(LOG) - len(f"{b}") - len(LOG) * 1000)
    print(bools({a: 1} == {a: 1}, len(LOG), {a: a} == {a: b}, len(LOG)), bools([a] == [b], len(LOG), (a, 1) == (a, 1), len(LOG)))
    print(ints(d.pop(c, 9), len(LOG), d.pop(c, 9)), len({a, b, c}), len(LOG), len({a: 1, b: 2}), len(LOG))
    print(LOG)


def s_of(a: K, b: K) -> list[int]:
    return [a.n, b.n]


more()
