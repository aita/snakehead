"""RecursionError, caught (SPEC.md 4.3; C1 part 4): every activation of the program's code
counts its depth (SNK_ENTER), so the error is raised at the call that would be the 1001st (201st
on WebAssembly), pending like any other exception, and the frames it leaves put their depth
back. A plain recursion reaches CPython 3.14's depth (the module's top and main count, as its
frames do; corpus_test.py pins WebAssembly's); other shapes print only that they caught it (8.1)."""
from collections.abc import Callable, Generator, Iterator

reached = 0


def down(n: int) -> int:
    global reached
    reached = n
    return down(n + 1) + 1


def plain() -> None:
    try:
        down(0)
    except RecursionError:
        print("caught at", reached)
    try:
        down(0)
    except RecursionError as e:
        print("again at", reached, type(e).__name__)


class Walker:
    def __init__(self) -> None:
        self.steps = 0

    def walk(self, n: int) -> int:
        self.steps += 1
        return self.walk(n + 1) + 1


def method() -> None:
    w = Walker()
    try:
        w.walk(0)
    except RecursionError:
        print("method caught", w.steps > 100)
    w.steps = 0
    try:
        w.walk(0)
    except RuntimeError:
        print("method caught as RuntimeError", w.steps > 100)


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def via(n: int) -> int:
    return apply(via, n + 1)


def through_value() -> None:
    try:
        apply(via, 0)
    except RecursionError:
        print("function value caught")
    try:
        apply(lambda n: via(n), 0)
    except RecursionError:
        print("lambda caught")


def cleanup() -> None:
    log: list[str] = []

    def deep(n: int) -> int:
        try:
            return deep(n + 1)
        finally:
            if n == 0:
                log.append("finally at 0")

    try:
        deep(0)
    except RecursionError:
        print("cleanup caught", log)


def counting(n: int) -> Iterator[int]:
    yield n
    yield from counting(n + 1)


def generators() -> None:
    last = 0
    try:
        for v in counting(0):
            last = v
    except RecursionError:
        print("generator caught", last > 100)


def key(n: int) -> int:
    return down(0) if n == 2 else n


def key_function() -> None:
    try:
        print(sorted([3, 2, 1], key=key))
    except RecursionError:
        print("key caught")
    print(sorted([3, 1, 4], key=lambda n: -n))


class Deep:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return "Deep" + str(down(0) if self.n == 2 else self.n)

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Deep) and down(0) == other.n

    def __hash__(self) -> int:
        return 7


def dunders() -> None:
    try:
        print([Deep(1), Deep(2), Deep(3)])
    except RecursionError:
        print("repr caught")
    d = {Deep(1): "one"}
    try:
        print(Deep(5) in d)
    except RecursionError:
        print("eq caught")
    print([Deep(1)])


def closing() -> Generator[int, None, None]:
    try:
        yield 1
        yield 2
    finally:
        print("closed, then", helper(3))


def helper(n: int) -> int:
    return n * 2


def close_runs_code() -> None:
    g = closing()
    print(next(g))
    g.close()


def main() -> None:
    plain()
    method()
    through_value()
    cleanup()
    generators()
    key_function()
    dunders()
    close_runs_code()
    print("after", helper(4))


main()
