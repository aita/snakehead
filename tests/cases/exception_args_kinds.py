# SPDX-License-Identifier: MIT
"""The text of exceptions with args of each kind, by the class and by the operation that raises, and
of one nothing catches: on a board the code of such texts is linked for what a program raises."""


class Odd(Exception):
    pass


def fail(k: int) -> None:
    if k == 0:
        raise KeyError("a")
    if k == 1:
        raise ValueError(5)
    if k == 2:
        raise ValueError("a", 1)
    if k == 3:
        raise KeyError(2, 3)
    if k == 4:
        raise Odd(1.5, None)
    if k == 5:
        print({"x": 1}["it's"])
    if k == 6:
        print({1: 1}[2])
    if k == 7:
        raise KeyError(4)
    if k == 8:
        d: dict[int, int] = {}
        d.popitem()
    if k == 9:
        raise ValueError("")
    if k == 10:
        raise KeyError("")


def main() -> None:
    for k in range(11):
        try:
            fail(k)
        except Exception as e:
            print(k, str(e), repr(e))
    raise KeyError("last", 1)


if __name__ == "__main__":
    main()
