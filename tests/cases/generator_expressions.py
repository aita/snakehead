"""yield and yield from inside larger expressions: as an argument, an operand, an item of a
list or a dict, in an f-string, an augmented assignment to a local, a field and an item (the
target read before the generator suspends), a field assignment, a return, an if and a while
condition, a for loop's iterable, a with item, a raise; and what Python evaluates before the
suspension (a field another caller changes while the generator waits) read before it. What a
yield gives is an `S | None` (None when next() resumes it): val() and text() narrow it where an
`S` is needed."""
from collections.abc import Generator
from types import TracebackType


class Box:
    def __init__(self) -> None:
        self.n = 0
        self.items: list[int] = []
        self.label = "box"


class Shout(Exception):
    def __init__(self, text: str) -> None:
        super().__init__()
        self.text = text


class Manager:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> str:
        print("enter", self.name)
        return self.name

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.name)


def val(x: int | None) -> int:
    if x is None:
        raise TypeError("sent nothing")
    return x


def text(x: str | None) -> str:
    if x is None:
        raise TypeError("sent nothing")
    return x


def show(a: int, b: int, c: int) -> str:
    return f"show({a}, {b}, {c})"


def summer(box: Box) -> Generator[int, int, int]:
    total = 0
    # an operand and an augmented assignment to a local
    total += val((yield 1)) * 2
    print("total", total)
    # the field is read before the yield: the caller changes it while it waits
    s = show(box.n, val((yield 2)), box.n)
    print(s)
    # a list, a dict and an f-string
    xs = [box.n, val((yield 3)), 10]
    d = {"a": val((yield 4)), "b": box.n}
    print(xs, d, f"got {(yield 5)} with {box.label}")
    # an augmented assignment to a field and to an item: read before the yield
    box.n += val((yield 6))
    box.items[0] += val((yield 7))
    print("box", box.n, box.items)
    # an assignment to a field
    box.label = f"label{(yield 8)}"
    print(box.label)
    # a condition
    if val((yield 9)) > 5:
        print("big")
    else:
        print("small")
    # a while condition, evaluated before each test
    while (yield 10) != 0:
        print("again")
    # a for loop's iterable
    for v in range(val((yield 11))):
        print("v", v)
    return total + val((yield 12))


def inner(n: int) -> Generator[int, int, int]:
    got = yield n
    return val(got) * 10


def outer() -> Generator[int, int, str]:
    # yield from inside an expression: its return value
    a = 1 + (yield from inner(7))
    b = str((yield from inner(8)))
    print("outer", a, b)
    return f"{a}:{b}"


def with_raise() -> Generator[str, str, None]:
    with Manager(text((yield "name"))) as m:
        print("in", m)
    try:
        raise Shout(text((yield "text")))
    except Shout as e:
        print("caught", e.text)


def calls(box: Box) -> Generator[int, int, None]:
    # a method of a field: the receiver read before the yield
    box.items.append(val((yield 1)))
    print(box.items)
    print(len([(yield 2), (yield 3)]))


def main() -> None:
    box = Box()
    box.items.append(100)
    g = summer(box)
    print(next(g))
    print(g.send(4))
    box.n = 1
    print(g.send(50))
    box.n = 2
    print(g.send(60))
    box.n = 3
    print(g.send(70))
    print(g.send(80))
    box.n = 40
    print(g.send(5))
    box.n = 1000
    print(g.send(3))
    box.items[0] = 500
    print(g.send(9))
    print(g.send(7))
    print(g.send(2))
    print(g.send(1))
    print(g.send(0))
    print(g.send(3))
    try:
        g.send(1)
    except StopIteration:
        print("done")

    o = outer()
    print(next(o))
    print(o.send(3))
    try:
        o.send(4)
    except StopIteration:
        print("outer done")

    w = with_raise()
    print(next(w))
    print(w.send("cm"))
    try:
        w.send("loud")
    except StopIteration:
        print("with done")

    c = calls(Box())
    print(next(c))
    print(c.send(5))
    print(c.send(6))
    try:
        c.send(7)
    except StopIteration:
        print("calls done")


if __name__ == "__main__":
    main()
