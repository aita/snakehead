"""A range() loop of a generator at the edge of 64 bits, inside a try and with a yield in it."""

from collections.abc import Iterator


def cut(n: int) -> Iterator[int]:
    total = 0
    try:
        for i in range(2**63 - 3, n):
            total += 1
            if total > 100:
                break
    except OverflowError:
        yield -1
    yield total


def inside(n: int) -> Iterator[int]:
    for i in range(2**63 - 3, n):
        yield i
    print("end")


def main() -> None:
    print(list(cut(2**63 - 1)))
    print(list(cut(2**70)))
    try:
        for x in inside(2**63):
            print(x)
        for x in inside(2**66):
            print(x)
            if x > 2**63 + 3:
                break
    except OverflowError as e:
        print("OverflowError", e)


main()
