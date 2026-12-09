"""Python names whose C++ spellings once met: each pair is two variables of one scope.

A name with one leading underscore and a capital moves it to the end (_X -> X_) and a keyword
takes a trailing underscore (type -> type_); the names those forms could meet, and the names C++
reserves (__x, a__b, x__), are escaped to snk_u_ and the name without "__". The names
the compiler composes from a class's name hold no "__" either: a private class (_Shape is
Shape_ in C++) and its descriptor and tables, an Enum's, a generator method's struct.
"""

from dataclasses import dataclass
from enum import Enum
from typing import Final, Iterator

_OFFSET: Final = 3
OFFSET_: Final = 4


def pairs() -> None:
    __x = 1
    x__ = 2
    _X = 3
    X_ = 4
    __y_ = 5
    ___y = 6
    __z__ = 7
    z____ = 8
    type = 9
    type_ = 10
    _NULL = 11
    NULL = 12
    NULL_ = 13
    _ = 14
    __ = 15
    _w = 16
    w_ = 17
    __1 = 18
    case = 19
    case_ = 20
    print(__x, x__, _X, X_, __y_, ___y, __z__, z____)
    print(type, type_, _NULL, NULL, NULL_, _, __, _w, w_)
    print(__1, case, case_)


def nested() -> None:
    # shadowing in C++ would read the wrong variable
    __n = 1
    n__ = 2

    def inner() -> int:
        return __n * 10 + n__

    print(inner())


def params(__a: int, a__: int) -> int:
    return __a * 100 + a__


def _Foo() -> int:
    return 1


def Foo_() -> int:
    return 2


def escapes() -> None:
    # the escaped forms (snk_u_ and the name spelled without "__") as a program's names
    __x = 1
    snk_u_ZuZux = 2
    a__b = 3
    a_Zub = 4
    snk_u_a_Zub = 5
    Z__ = 6
    ZZ_Zu = 7
    snk_h_x = 8
    snk_ret_ = 9
    __init__ = 10
    print(__x, snk_u_ZuZux, a__b, a_Zub, snk_u_a_Zub, Z__, ZZ_Zu, snk_h_x, snk_ret_, __init__)


@dataclass
class _Shape:
    type: int
    _side: int

    def _area(self) -> int:
        return self._side * self._side

    def _corners(self) -> Iterator[int]:
        yield self.type
        yield self._area()


class _Color(Enum):
    RED = 1
    GREEN = 2


def classes() -> None:
    s = _Shape(4, 3)
    print(s, s._area(), [k for k in s._corners()], type(s).__name__)
    print(_Color.GREEN, _Color.RED is _Color.GREEN, [c.name for c in _Color])


def main() -> None:
    pairs()
    nested()
    print(params(1, 2), _OFFSET, OFFSET_, _Foo(), Foo_())
    escapes()
    classes()


if __name__ == "__main__":
    main()
