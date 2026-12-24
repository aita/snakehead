"""Indexes that relations between values prove (docs/design/relations.md): every index, divisor,
count and pop() of this file is proven, so tests/relations/proven.txt lists no index that keeps
its check."""


def between(xs: list[int], lo: int, hi: int) -> int:
    if 0 <= lo and lo < hi and hi <= len(xs):
        return xs[lo] + xs[hi - 1]
    return 0


def guard(xs: list[int], i: int) -> int:
    if i < 0 or i >= len(xs):
        return -1
    return xs[i]


def asserted(xs: list[int], i: int) -> int:
    assert 0 <= i < len(xs) - 1
    return xs[i] + xs[i + 1]


def bisect(xs: list[int], x: int) -> int:
    lo, hi = 0, len(xs)
    while lo < hi:
        mid = (lo + hi) // 2
        if xs[mid] < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def bisect_closed(xs: list[int], x: int) -> int:
    lo = 0
    hi = len(xs) - 1
    while lo <= hi:
        mid = lo + (hi - lo) // 2
        if xs[mid] == x:
            return mid
        if xs[mid] < x:
            lo = mid + 1
        else:
            hi = mid - 1
    return -1


def insertion_sort(xs: list[int]) -> None:
    for i in range(1, len(xs)):
        x = xs[i]
        j = i - 1
        while j >= 0 and xs[j] > x:
            xs[j + 1] = xs[j]
            j -= 1
        xs[j + 1] = x


def two_pointers(xs: list[int], total: int) -> bool:
    i = 0
    j = len(xs) - 1
    while i < j:
        s = xs[i] + xs[j]
        if s == total:
            return True
        if s < total:
            i += 1
        else:
            j -= 1
    return False


def merge(xs: list[int], ys: list[int]) -> list[int]:
    out: list[int] = []
    i = j = 0
    while i < len(xs) and j < len(ys):
        if xs[i] <= ys[j]:
            out.append(xs[i])
            i += 1
        else:
            out.append(ys[j])
            j += 1
    while i < len(xs):
        out.append(xs[i])
        i += 1
    while j < len(ys):
        out.append(ys[j])
        j += 1
    return out


def partition(xs: list[int], lo: int, hi: int) -> int:
    assert 0 <= lo and lo < hi and hi <= len(xs)
    pivot = xs[hi - 1]
    k = lo
    for i in range(lo, hi - 1):
        if xs[i] < pivot:
            xs[i], xs[k] = xs[k], xs[i]
            k += 1
    xs[k], xs[hi - 1] = xs[hi - 1], xs[k]
    return k


def sift_down(xs: list[int], i: int, n: int) -> None:
    assert 0 <= i and n <= len(xs)
    while 2 * i + 1 < n:
        child = 2 * i + 1
        if child + 1 < n and xs[child + 1] > xs[child]:
            child += 1
        if xs[i] >= xs[child]:
            return
        xs[i], xs[child] = xs[child], xs[i]
        i = child


def heap_sort(xs: list[int]) -> None:
    n = len(xs)
    for i in range(n // 2 - 1, -1, -1):
        sift_down(xs, i, n)


def enumerated(xs: list[int]) -> int:
    t = 0
    for i, x in enumerate(xs):
        if i > 0:
            t += x - xs[i - 1]
    return t


def stepped(xs: list[int]) -> int:
    t = 0
    for i in range(0, len(xs) - 1, 2):
        t += xs[i] * xs[i + 1]
    return t


def table(n: int) -> int:
    best = [0] * (n + 1)
    for i in range(1, n + 1):
        best[i] = best[i - 1] + best[i // 2]
    return len(best)


def ring(xs: list[int], k: int) -> int:
    if len(xs) == 0:
        return 0
    return xs[k % len(xs)]


def bucket(words: list[str]) -> list[int]:
    counts = [0] * 16
    for w in words:
        counts[len(w) % 16] += 1
        counts[len(w) & 15] += 1
    return counts


def stack(xs: list[int]) -> int:
    todo = list(xs)
    t = 0
    while todo:
        t += todo[0]
        t += todo.pop()
    return t


def pushed(n: int) -> list[int]:
    xs = [1]
    for i in range(n):
        xs.append(xs[i] + 1)
    return xs


def last(xs: list[int]) -> int:
    if not xs:
        return 0
    return xs[-1] + xs[len(xs) - 1]


def clamp(xs: list[int], i: int) -> int:
    n = len(xs)
    if n == 0:
        return 0
    if i < 0:
        i = 0
    if i >= n:
        i = n - 1
    return xs[i] + xs[max(0, min(i, n - 1))]


def average(xs: list[int]) -> int:
    if len(xs) > 0:
        return sum(xs) // len(xs)
    return 0


def shifted(x: int, n: int) -> int:
    if n >= 0:
        return x >> n
    return x << -n


def first_word(s: str) -> str:
    return s.strip().split(" ")[0]


class Buffer:
    def __init__(self, data: list[int]) -> None:
        self.data = data
        self.pos = 0

    def take(self) -> int:
        if 0 <= self.pos < len(self.data):
            x = self.data[self.pos]
            self.pos += 1
            return x
        return -1

    def total(self) -> int:
        t = 0
        for i in range(len(self.data)):
            t += self.data[i]
        return t


def main() -> None:
    xs = [5, 3, 8, 1, 9, 2, 7]
    print(between(xs, 1, 3), guard(xs, 9), asserted(xs, 2))
    heap_sort(xs)
    print(xs)
    print(partition(xs, 0, len(xs)), xs)
    insertion_sort(xs)
    print(xs, bisect(xs, 7), bisect_closed(xs, 8), two_pointers(xs, 10))
    print(merge(xs, [4, 6]), enumerated(xs), stepped(xs), table(9), ring(xs, 100))
    print(bucket(["a", "bc"]), stack(xs), pushed(4), last(xs), clamp(xs, 99), average(xs), shifted(5, 1), first_word(" a b"))
    b = Buffer(xs)
    print(b.take(), b.total())


if __name__ == "__main__":
    main()
