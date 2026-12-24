# SPDX-License-Identifier: MIT
# str() and repr() of an exception whose args hold objects: by the __str__ and __repr__ of their class,
# which may raise.
from dataclasses import dataclass


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"K<{self.n}>"

    def __hash__(self) -> int:
        return self.n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, K) and o.n == self.n


class SK(K):
    def __repr__(self) -> str:
        return f"SK<{self.n}>"


class T:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        return f"T:{self.n}"

    def __repr__(self) -> str:
        return f"T<{self.n}>"


@dataclass(frozen=True)
class P:
    x: int
    k: K


class MyErr(Exception):
    pass


class Bad:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        if self.n > 1:
            raise LookupError("no text")
        KEPT.append(self)
        return f"Bad{self.n}"


KEPT: list[Bad] = []


class Deep(T):
    def __repr__(self) -> str:
        return "Deep"


class Own(Exception):
    def __init__(self, k: K, m: int) -> None:
        self.m = m


def bad(n: int, how: int) -> str:
    e: Exception = ValueError(Bad(n))
    if how >= 3:
        e = RuntimeError("a", Bad(n))
    try:
        if how == 0 or how == 3:
            return str(e)
        if how == 1 or how == 4:
            return repr(e)
        return f"{e} {e!r}"
    except LookupError as x:
        return f"raised {x}"


def maybe(k: K | None) -> Exception:
    return MyErr(k, "end")


def held(xs: list[int]) -> list[MyErr]:
    return [MyErr(T(x)) for x in xs]


def main() -> None:
    es: list[BaseException] = [KeyError(K(1)), ValueError(K(2)), ValueError(K(3), 4), MyErr(SK(5)), MyErr(P(6, K(7)), "z"),
        ValueError(T(1)), ValueError(T(2), 1), KeyError(T(3)), ValueError([K(8), SK(9)]), ValueError({"k": K(10)}),
        ValueError(Deep(11)), MyErr(Deep(12), 0), Own(K(13), 1), Own(SK(14), 1), MyErr(ValueError(K(15))), maybe(None), maybe(SK(16))]
    for e in es:
        print(str(e), "|", repr(e), "|", f"{e} {e!r}")
    for h in held([1, 2]):
        print(h, repr(h))
    try:
        d: dict[K, int] = {}
        print(d[K(4)])
    except KeyError as e2:
        print(e2, repr(e2))
    for n in range(1, 3):
        for how in range(5):
            print(n, how, bad(n, how))
    print([b.n for b in KEPT])


main()
