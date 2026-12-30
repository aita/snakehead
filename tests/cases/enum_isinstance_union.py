# SPDX-License-Identifier: MIT
"""isinstance(x, int) of a union that has an IntEnum or a bool, isinstance(x, str) of one that has a StrEnum."""

from enum import IntEnum, StrEnum, IntFlag


class K(IntEnum):
    A = 1


class S(StrEnum):
    A = "a"


class G(IntFlag):
    A = 1


def i(n: K | int | str) -> str:
    return "int" if isinstance(n, int) else "no"


def j(n: S | int | str) -> str:
    return "str" if isinstance(n, str) else "no"


def g(n: G | int | str) -> str:
    return "int" if isinstance(n, int) else "no"


def b(n: int | str) -> str:
    return "int" if isinstance(n, int) else "no"


def k(n: K | str) -> str:
    return "int" if isinstance(n, int) else "no"


def m(n: bool | str) -> str:
    if isinstance(n, int):
        return str(n + 1)
    return "no"


def v(n: K | int | str) -> int:
    match n:
        case int():
            return 1
        case _:
            return 2


print(i(K.A), i(1), i("a"), j(S.A), j(1), j("a"), g(G.A), g(1), b(1), b("a"))
print(k(K.A), k("a"), m(True), m("a"))
print(v(K.A), v(1), v("a"))
