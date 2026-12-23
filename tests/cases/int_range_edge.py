"""range() loops whose bounds pass 64 bits when they start: a counter that is the variable itself
runs as a RangeLoop then (its body lowered a second time with the variable an int), in both
directions, with continue, break and return, nested, and in a generator (where the counter is
the variable only for bounds proven 64-bit)."""
from collections.abc import Iterator


def walk(a: int, b: int) -> int:
    total = 0
    for i in range(a, b):
        if i % 3 == 0:
            continue
        total += i % 1000
        if total > 10**6:
            break
    return total


def down(a: int, b: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, -2):
        out.append(i)
    return out


def nested(n: int, m: int) -> int:
    s = 0
    for i in range(n):
        for j in range(m - 3, m):
            s += (j - m) * (i + 1)
    return s


def gen(a: int, b: int) -> Iterator[int]:
    for i in range(a, b):
        yield i


def early(a: int, b: int) -> int:
    for i in range(a, b):
        if i > 2**63:
            return i
    return -1


def main() -> None:
    edge = 2**63
    print(walk(edge - 5, edge + 5), walk(0, 10), walk(edge + 1, edge + 4))
    print(down(-edge + 3, -edge - 4), down(5, 0))
    print(nested(3, edge + 2), nested(2, 10))
    print(list(gen(edge - 2, edge + 2)), list(gen(1, 3)))
    print(early(edge - 1, edge + 10), early(0, 5))
    print(walk(-(2**70), -(2**70) + 4))


main()
