# What a builtin that takes all of an iterator's elements walks is found before its other arguments
# are evaluated, also where they bind the name, the attribute or the bound to another value.
from collections.abc import Iterator

N = 3


def set_n(v: int) -> int:
    global N
    N = v
    return 0


class H:
    def __init__(self) -> None:
        self.xs = [1, 2, 3]

    def swap(self) -> int:
        self.xs = [10, 20]
        return 0


def main() -> None:
    h = H()
    print(sum((x for x in h.xs), h.swap()))
    print(max((x for x in range(N)), default=set_n(6)))
    h = H()
    print(sorted(iter(h.xs), reverse=h.swap() == 1))
    h = H()
    print(sorted(reversed(h.xs), reverse=h.swap() == 1))
    h = H()
    print(sorted(map(lambda x: x + 1, h.xs), reverse=h.swap() == 1))
    ys = [1, 2]

    def put() -> int:
        nonlocal ys
        ys = [7]
        return 0

    print(sum((y for y in ys), put()))


main()

def grow(d: dict[int, int]) -> int:
    d[9] = 9
    return 0


d = {1: 1, 2: 2}
try:
    print(sum((k for k in d.keys()), grow(d)))
except RuntimeError as e:
    print(e)
d = {1: 1, 2: 2}
try:
    print(sum((k for k in d), grow(d)))
except RuntimeError as e:
    print(e)
