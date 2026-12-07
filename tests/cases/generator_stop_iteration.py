"""StopIteration is a real exception (SPEC.md 4.2): next(g) raises it, and one that leaves a
generator's body becomes RuntimeError("generator raised StopIteration") at run time, with it as
its cause and context (PEP 479): from a function the generator calls, an explicit raise, and
throw(). Caught inside the generator, it does not; a method of the program may raise it."""
from collections.abc import Generator, Iterator


class Counter:
    def __init__(self, n: int) -> None:
        self.i = 0
        self.n = n

    def step(self) -> int:
        if self.i >= self.n:
            raise StopIteration
        self.i += 1
        return self.i


def helper(it: Iterator[int]) -> int:
    return next(it)


def through_a_call() -> Iterator[int]:
    it = iter([1])
    yield helper(it)
    yield helper(it)


def explicit() -> Iterator[int]:
    yield 1
    raise StopIteration("explicit")


def thrown() -> Generator[int, None, None]:
    yield 1
    yield 2


def kept() -> Iterator[int]:
    it = iter([5])
    while True:
        try:
            v = next(it)
        except StopIteration:
            print("kept caught it")
            return
        yield v


def counting(c: Counter) -> Iterator[int]:
    while True:
        try:
            v = c.step()
        except StopIteration:
            return
        yield v


def main() -> None:
    try:
        for x in through_a_call():
            print(x)
    except RuntimeError as e:
        print("RuntimeError:", e, "| cause", type(e.__cause__).__name__, "| context",
              e.__context__ is e.__cause__, e.__suppress_context__)

    try:
        for x in explicit():
            print(x)
    except RuntimeError as e:
        print("RuntimeError:", e, "| cause", repr(e.__cause__))

    t = thrown()
    print(next(t))
    try:
        t.throw(StopIteration("in"))
    except RuntimeError as e:
        print("RuntimeError:", e, "| cause", repr(e.__cause__))
    try:
        next(t)
    except StopIteration:
        print("thrown is finished")

    for x in kept():
        print(x)

    c = Counter(2)
    print(c.step(), c.step())
    try:
        c.step()
    except StopIteration:
        print("the counter is done")
    print(list(counting(Counter(3))))

    it = iter([1])
    next(it)
    try:
        next(it)
    except StopIteration as s:
        print("StopIteration", repr(s))


if __name__ == "__main__":
    main()
