"""Constant conditions and statements no path reaches (docs/design/hir-opt.md, simplify)."""

from collections.abc import Callable, Iterator

DEBUG = False


def said(x: str, answer: bool) -> bool:
    print("said", x)
    return answer


def conditions(n: int) -> str:
    if True:
        n += 1
    else:
        n = -1
    if not True:
        return "never"
    while False:
        n += 100
    if said("a", True) and True and said("b", n > 3):
        n += 10
    if said("c", False) or True or said("d", True):
        n += 20
    if said("e", True) and False and said("f", True):
        n += 40
    if False or said("g", True):
        n += 80
    word = "yes" if True else "no"
    return f"{word} {n}"


def jumps(xs: list[int]) -> int:
    total = 0
    for x in xs:
        if x == 2:
            continue
            total += 1000
        if x == 5:
            break
            print("never")
        total += x
    else:
        return -total
    try:
        if total > 3:
            raise ValueError("large")
            total = 0
    except ValueError as e:
        return len(str(e))
        print("never")
    return total


def nothing() -> Iterator[int]:
    return
    yield 1


def one() -> Iterator[int]:
    if True:
        yield 1
    if False:
        yield 2
    while False:
        yield 3


def nested() -> Callable[[int], int]:
    def twice(x: int) -> int:
        return 2 * x

    return twice


def scaled[T: (int, float)](x: T, n: int) -> T:
    """What only the second instance raises, after the first one's return."""
    if not False:
        return x * 2 + n
    return x


def filled[T: (int, float)](x: T, n: int) -> T:
    y = x
    for i in range(n):
        while not False:
            y = y + x
            if i >= 0:
                break
    return y


def instances() -> None:
    print(scaled(1, 10**20), scaled(1.5, 3), filled(2, 3), filled(0.5, 3))
    for n in (4, 10**400):
        try:
            print(scaled(0.5, n))
        except OverflowError as e:
            print("OverflowError", e)


def main() -> None:
    instances()
    print(conditions(1), "/", conditions(3))
    print(jumps([1, 2, 3]), jumps([1, 5]), jumps([4, 5]))
    print(list(nothing()), list(one()), nested()(4))
    if DEBUG:
        print("debug")
    print([x for x in range(5) if True], [x for x in range(5) if x > 2 or False])


if __name__ == "__main__":
    main()
