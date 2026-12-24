"""What @noraise and @noalloc accept because relations between values prove it (docs/design/relations.md):
indexes, divisions, shifts and pop() that cannot raise, and int operations whose range follows from
a length."""
from snakehead.pragma import noalloc, noraise
from snakehead.types import i32


@noraise
@noalloc
def bisect(xs: list[int], x: int) -> int:
    lo, hi = 0, len(xs)
    while lo < hi:
        mid = (lo + hi) // 2
        if xs[mid] < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


@noraise
@noalloc
def between(xs: list[int], lo: int, hi: int) -> int:
    if 0 <= lo and lo < hi and hi <= len(xs):
        return xs[lo]
    return -1


@noraise
@noalloc
def insertion_sort(xs: list[i32]) -> None:
    for i in range(1, len(xs)):
        x = xs[i]
        j = i - 1
        while j >= 0 and xs[j] > x:
            xs[j + 1] = xs[j]
            j -= 1
        xs[j + 1] = x


@noraise
@noalloc
def count_positive(xs: list[int]) -> int:
    n = 0
    i = 0
    while i < len(xs):
        if xs[i] > 0:
            n += 1
        i += 1
    return n


@noraise
def rotate(xs: list[int], k: int) -> list[int]:
    out = [0 for _ in xs]
    for i in range(len(xs)):
        out[(i + k) % len(xs)] = xs[i]
    return out


@noraise
def drain(xs: list[int]) -> int:
    t = 0
    while xs:
        t += xs.pop()
    return t


@noraise
def spread(total: int, parts: int) -> int:
    if parts <= 0:
        return 0
    return total // parts + total % parts + (total >> parts)


class Ring:
    def __init__(self, size: int) -> None:
        self.items = [0] * size
        self.at = 0

    @noraise
    def push(self, x: int) -> None:
        if 0 <= self.at < len(self.items):
            self.items[self.at] = x
            self.at = (self.at + 1) % len(self.items)


def caught(xs: list[int], i: int) -> int:
    """An index that is not proven still raises, and one after it is."""
    try:
        first = xs[i]
        return first + xs[i]
    except IndexError as e:
        print("caught", e)
        return -1


def changed(xs: list[int], ys: list[int]) -> int:
    """ys may be xs: its length is not known after the pop()."""
    t = 0
    for i in range(len(ys)):
        xs.pop()
        try:
            t += ys[i]
        except IndexError:
            t += 100
    return t


def main() -> None:
    xs = [1, 3, 5, 7, 9]
    print([bisect(xs, x) for x in range(11)], bisect([], 3))
    print(between(xs, 1, 4), between(xs, 4, 4), between(xs, 0, 99), between(xs, -1, 2))
    ys = [i32(x) for x in (5, -2, 9, 0, 5)]
    insertion_sort(ys)
    print(ys, count_positive([1, -1, 2]))
    print(rotate(xs, 2), rotate(xs, -7), rotate([], 3))
    print(drain([1, 2, 3]), drain([]), spread(100, 7), spread(1, 0), spread(10**30, 7))
    r = Ring(3)
    for i in range(5):
        r.push(i)
    print(r.items, r.at)
    print(caught(xs, 2), caught(xs, -1), caught(xs, 5))
    same = [1, 2, 3, 4]
    print(changed(same, same), changed([1, 2, 3], [4, 5, 6]))


if __name__ == "__main__":
    main()
