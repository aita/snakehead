"""Python names whose C++ spellings once met: each pair is two variables of one scope.

A reserved name moves its leading underscores to the end (__x -> x__, _X -> X_) and a keyword
takes a trailing underscore (type -> type_); the names those forms could meet are escaped.
"""

from typing import Final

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


def main() -> None:
    pairs()
    nested()
    print(params(1, 2), _OFFSET, OFFSET_, _Foo(), Foo_())


if __name__ == "__main__":
    main()
