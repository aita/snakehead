"""Generators as values: next(g) and next(g, default), a loop over a generator held in a
variable, send() and the value of a yield, a generator's return value, throw() and close()
by hand (before it starts, while suspended, after it finished), except GeneratorExit by name,
yield from (what the outer generator is sent, thrown or closed with passed on, and the inner
one's return value), generator methods (one a subclass overrides), and recursion through a
generator."""
from collections.abc import Generator, Iterator


class Stop(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def count(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield i


def averager() -> Generator[float, float, int]:
    total = 0.0
    n = 0
    avg = 0.0
    while True:
        x = yield avg
        if x is None or x < 0:   # (None when next() resumes it)
            break
        total += x
        n += 1
        avg = total / n
    return n


def guarded() -> Generator[str, None, None]:
    try:
        yield "first"
        yield "second"
    except Stop as e:
        print("caught", e.code)
        yield "recovered"
    finally:
        print("guarded finally")


def stubborn() -> Generator[int, None, None]:
    try:
        yield 1
        yield 2
    except GeneratorExit as ge:
        print("exit seen")
        raise


def delegating() -> Generator[float, float, None]:
    n = yield from averager()
    print("averaged", n)
    yield -1.0


def inner_catch() -> Iterator[int]:
    try:
        yield 1
    except Stop as e:
        print("inner caught", e.code)
        yield 2


def outer_catch() -> Generator[int, None, None]:
    yield from inner_catch()
    yield 3


def outer_close() -> Generator[int, None, None]:
    try:
        yield from stubborn()
    finally:
        print("outer finally")


def chain(a: list[int], b: list[int]) -> Iterator[int]:
    yield from count(len(a))
    for x in b:
        yield x


def countdown(n: int) -> Iterator[int]:
    if n > 0:
        yield n
        yield from countdown(n - 1)


def leaves(n: int) -> Iterator[str]:
    if n == 0:
        yield "leaf"
        return
    for s in leaves(n - 1):
        yield s + "<"
    yield str(n)


class Tree:
    def __init__(self, value: int, kids: list["Tree"]) -> None:
        self.value = value
        self.kids = kids

    def walk(self) -> Iterator[int]:
        yield self.value
        for k in self.kids:
            yield from k.walk()

    def lines(self, depth: int) -> Iterator[str]:
        yield "  " * depth + str(self.value)
        for k in self.kids:
            for line in k.lines(depth + 1):
                yield line


class Shape:
    def corners(self) -> Iterator[int]:
        yield 0


class Square(Shape):
    def corners(self) -> Iterator[int]:
        for i in range(4):
            yield i * 90


def fib() -> Iterator[int]:
    a = 0
    b = 1
    while True:
        yield a
        a, b = b, a + b


def squares() -> Generator[int, None, str]:
    for i in range(3):
        yield i * i
    return "squared"


def main() -> None:
    g = count(4)
    print(next(g), next(g))
    for x in g:
        print("rest", x)
    print(next(g, -1))
    try:
        next(g)
    except StopIteration:
        print("stopped")

    avg = averager()
    print(next(avg))
    print(avg.send(10.0))
    print(avg.send(20.0))
    try:
        avg.send(-1.0)
    except StopIteration:
        print("averager done")

    gd = guarded()
    print(next(gd))
    print(gd.throw(Stop(7)))
    gd.close()
    gd.close()
    try:
        guarded().throw(Stop(1))
    except Stop as e:
        print("unstarted throw", e.code)
    fresh = guarded()
    fresh.close()
    print(next(fresh, "nothing"))
    done = count(1)
    for _ in done:
        pass
    try:
        done.throw(Stop(2))
    except Stop as e:
        print("finished throw", e.code)

    s = stubborn()
    print(next(s))
    s.close()
    s.close()

    d = delegating()
    print(next(d))
    print(d.send(4.0))
    print(d.send(-1.0))

    o = outer_catch()
    print(next(o))
    print(o.throw(Stop(2)))
    print(next(o))
    oc = outer_close()
    print(next(oc))
    oc.close()

    for v in chain([5, 6], [7]):
        print("chain", v)
    for c in countdown(3):
        print("countdown", c)
    for leaf in leaves(2):
        print("leaves", leaf)

    t = Tree(1, [Tree(2, [Tree(3, [])]), Tree(4, [])])
    for v in t.walk():
        print("walk", v)
    for line in t.lines(0):
        print(line)
    shapes: list[Shape] = [Shape(), Square()]
    for sh in shapes:
        for c in sh.corners():
            print("corner", c)
    fb = fib()
    print([next(fb) for _ in range(10)])
    it: Iterator[int] = squares()
    for v in it:
        print("squares", v)


if __name__ == "__main__":
    main()
