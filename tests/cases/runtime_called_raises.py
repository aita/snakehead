# SPDX-License-Identifier: MIT
"""Exceptions of the program's own raised by the methods the runtime calls: comparing, hashing, making
texts and sorting. The operation that called one raises it, and leaves its container as it was."""

from dataclasses import dataclass


class Bad(Exception):
    pass


class K:
    def __init__(self, n: int, bad: bool = False) -> None:
        self.n = n
        self.bad = bad

    def __eq__(self, o: object) -> bool:
        if isinstance(o, K):
            if self.bad or o.bad:
                raise Bad(f"eq {self.n} {o.n}")
            return self.n == o.n
        return False

    def __hash__(self) -> int:
        if self.n < 0:
            raise Bad(f"hash {self.n}")
        return 1

    def __repr__(self) -> str:
        if self.bad:
            raise Bad(f"repr {self.n}")
        return f"K({self.n})"

    def __lt__(self, o: "K") -> bool:
        if self.bad or o.bad:
            raise Bad(f"lt {self.n}")
        return self.n < o.n


@dataclass(frozen=True)
class V:
    x: float

    def __add__(self, o: "V") -> "V":
        if o.x < 0:
            raise Bad(f"add {o.x}")
        return V(self.x + o.x)


@dataclass
class D:
    k: K
    m: int


def index(ks: list[K], k: K) -> int:
    try:
        return ks.index(k)
    except Bad as e:
        print("index", e)
        return -1
    finally:
        print("finally")


def has(ks: list[K], k: K) -> bool:
    return k in ks


def text(ks: list[K]) -> str:
    return f"<{ks}>"


def main() -> None:
    a = K(1)
    b = K(2, True)
    c = K(-3)
    try:
        print(a == b)
    except Bad as e:
        print("eq", e)
    print(index([a], b), index([a], a))
    try:
        print(has([a, K(5)], b))
    except Bad as e:
        print("in", e)
    d: dict[K, int] = {a: 1}
    try:
        d[b] = 2
    except Bad as e:
        print("set", e, len(d), d)
    try:
        d[c] = 2
    except Bad as e:
        print("hash", e, len(d))
    try:
        print(d.get(b, 0))
    except Bad as e:
        print("get", e)
    try:
        del d[b]
    except Bad as e:
        print("del", e, d)
    s = {a}
    try:
        s.add(b)
    except Bad as e:
        print("sadd", e, len(s))
    try:
        t = {b, a}
        print(len(t))
    except Bad as e:
        print("setdisplay", e)
    try:
        print([a, b])
    except Bad as e:
        print("repr", e)
    try:
        print(text([a, b]))
    except Bad as e:
        print("fstr", e)
    try:
        print(D(b, 1))
    except Bad as e:
        print("dc", e)
    try:
        print([a] == [b], (a, 1) == (b, 1))
    except Bad as e:
        print("leq", e)
    try:
        print(D(a, 1) == D(b, 1))
    except Bad as e:
        print("deq", e)
    ks = [K(3), b, a]
    try:
        ks.sort()
    except Bad as e:
        print("sort", e, len(ks))
    try:
        print(min(ks))
    except Bad as e:
        print("min", e)
    try:
        ks.remove(b)
    except Bad as e:
        print("remove", e, len(ks))
    try:
        print(V(1.0) + V(-1.0))
    except Bad as e:
        print("add", e)
    for i in range(3):
        try:
            d[K(i, i == 1)] = i
        except Bad as e:
            print(i, e)
            continue
    print(d)
    print(ks[0], end="; ")
    print([b])


main()
