# SPDX-License-Identifier: MIT
from collections.abc import Callable


def late() -> Callable[[], int]:
    x = 1
    f = lambda: x * 10
    x = 2
    return f


def loop_cells() -> list[Callable[[], int]]:
    out: list[Callable[[], int]] = []
    for i in range(3):
        out.append(lambda: i)
    return out


def fact_maker() -> Callable[[int], int]:
    def fact(n: int) -> int:
        return 1 if n <= 1 else n * fact(n - 1)

    return fact


def param_cell(n: int) -> Callable[[], int]:
    def bump() -> int:
        nonlocal n
        n += 1
        return n

    return bump


def raiser() -> Callable[[], None]:
    def boom() -> None:
        raise ValueError("boom")

    return boom


def main() -> None:
    print(late()())
    print([f() for f in loop_cells()])
    print(fact_maker()(10))
    b = param_cell(5)
    print(b(), b())
    try:
        raiser()()
    except ValueError as e:
        print("caught", e)
    print(sorted([3, 1, 2], key=lambda v: -v))
    names = ["bob", "Al", "carla", "dee", "Ed"]
    print(sorted(names, key=lambda s: s.lower()), sorted(names, key=len, reverse=True))
    names.sort(key=lambda s: len(s))
    print(names)
    print(min(names, key=len), max(names, key=len), max([1.5, -3.0], key=abs))
    empty: list[str] = []
    print(max(empty, key=len, default="none"))
    def bad_key(s: str) -> int:
        raise KeyError(s)
    try:
        sorted(names, key=bad_key)
    except KeyError as e:
        print("key raised", e)
    raiser()()


main()
