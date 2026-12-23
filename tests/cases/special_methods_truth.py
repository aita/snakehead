"""The truth of objects with a __len__ (and of a T | None of them), and more uses of collections."""

from collections import deque, Counter, defaultdict


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __len__(self) -> int:
        return self.n


class B(A):
    def __len__(self) -> int:
        return self.n * 2


def pick(a: A | None) -> int:
    if not a:
        return -1
    return len(a)


def loud(a: A) -> A:
    print("loud")
    return a


def opt(d: deque[int] | None) -> str:
    return "yes" if d else "no"


def main() -> None:
    xs: list[A] = [A(1), B(2), A(0)]
    print([len(x) for x in xs], [pick(x) for x in xs], pick(None))
    print(1 if loud(xs[0]) else 2, bool(loud(xs[2])))
    x = xs[0]
    if x and len(x) > 0:
        print("and")
    while x:
        x.n -= 1
    print(opt(None), opt(deque()), opt(deque([1])))
    d: deque[int] = deque(maxlen=2)
    for i in range(5):
        d.append(i)
        assert len(d) <= 2
    print(d)
    grid: defaultdict[tuple[int, int], int] = defaultdict(int)
    grid[0, 1] += 2
    grid[0, 1] -= 1
    print(grid[0, 1], (0, 1) in grid, (9, 9) in grid)
    f: defaultdict[str, float] = defaultdict(float)
    f["a"] += 1.5
    print(f)
    c = Counter(len(w) for w in ["a", "bb", "cc"])
    print(c.most_common(1)[0][0], c)


main()
