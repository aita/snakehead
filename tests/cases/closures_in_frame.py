"""Closures that outlive nothing live in the frame of the function making them (Closure_frames); the others, which something
keeps, are on the heap. What each prints is the same."""

from collections.abc import Callable, Iterator


class Node:
    def __init__(self, n: int, next: "Node | None") -> None:
        self.n = n
        self.next = next


def chain(n: int) -> Node | None:
    r: Node | None = None
    for i in range(n):
        r = Node(i, r)
    return r


def total(l: Node | None) -> int:
    t = 0
    while l is not None:
        t += l.n
        l = l.next
    return t


def each[T](xs: list[T], f: Callable[[T], None]) -> None:
    for x in xs:
        f(x)


def mapped[A, B](xs: list[A], f: Callable[[A], B]) -> list[B]:
    out: list[B] = []
    each(xs, lambda x: out.append(f(x)))
    return out


kept: list[Callable[[int], int]] = []


def keep(f: Callable[[int], int]) -> None:
    kept.append(f)


def keep_far(f: Callable[[int], int], deep: int) -> None:
    g = f
    if deep == 0:
        keep(g)
    else:
        keep_far(g, deep - 1)


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x))


# held by what is called alone: each makes garbage while the closure is the only one to hold its node
def lent(n: int) -> int:
    node = chain(n)

    def add(x: int) -> int:
        chain(20)
        return x + total(node)

    both = add

    def more(x: int) -> int:
        return both(x) + twice(add, x)

    return sum(mapped([1, 2, 3], more)) + twice(more, 1)


def returned(n: int) -> Callable[[int], int]:
    node = chain(n)
    f: Callable[[int], int] = lambda x: x + total(node)
    print(f(0))
    return f


def given_far(n: int) -> None:
    node = chain(n)
    keep_far(lambda x: x * total(node), 3)


def in_a_loop(n: int) -> list[int]:
    out: list[int] = []
    last: Callable[[int], int] | None = None
    for i in range(n):
        node = chain(i)

        def f(x: int, node: Node | None = node) -> int:
            return x + total(node)

        # the one of the turn before is still held
        if last is not None:
            out.append(last(100))
        last = f
        k = i * 10
        out.extend(mapped([1, 2], lambda x: x + k))
    return out


def in_a_while(n: int) -> int:
    s = 0
    f: Callable[[int], int] = lambda x: x
    while f(n) > 0:
        n -= 1
        m = n
        f = lambda x: m - 1
        s += twice(f, 3)
    return s


def grown(n: int) -> int:
    # each holds the one before
    f: Callable[[int], int] = lambda x: x
    for i in range(n):
        f = added(f, i)
    return f(0)


def added(f: Callable[[int], int], i: int) -> Callable[[int], int]:
    return lambda x: f(x) + i


def counted(xs: list[int]) -> int:
    n = 0

    def see(x: int) -> None:
        nonlocal n
        n += x

    each(xs, see)
    return n


def yielding(xs: list[int], k: int) -> Iterator[int]:
    f = lambda x: x * k
    for x in xs:
        yield twice(f, x)


def nested(n: int, f: Callable[[int], int]) -> int:
    if n == 0:
        return f(1)
    node = chain(n)
    return nested(n - 1, lambda x: f(x) + total(node))


class Holder:
    def __init__(self, base: int) -> None:
        self.base = base
        self.f: Callable[[int], int] = lambda x: x

    def sums(self, xs: list[int]) -> list[int]:
        return mapped(xs, lambda x: x + self.base)

    def hold(self, k: int) -> None:
        g = lambda x: x + k + self.base
        self.f = g


def test_all() -> None:
    print([lent(n) for n in range(5)])
    fs = [returned(n) for n in range(4)]
    for n in range(4):
        given_far(n)
    print([f(1) for f in fs], [f(2) for f in kept])
    print(in_a_loop(6), in_a_while(7), grown(8))
    print(counted([1, 2, 3]), list(yielding([1, 2], 3)), nested(30, lambda x: x))
    h = Holder(5)
    h.hold(2)
    print(h.sums([1, 2]), h.f(1))


if __name__ == "__main__":
    test_all()
