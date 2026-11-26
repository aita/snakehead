"""Closures sharing a loop variable, a with or except target, an unpacking target and an
assigned parameter: each lives in one cell, so a closure reads it as it is when it runs."""

from collections.abc import Callable
from types import TracebackType


def loop_lambdas() -> list[Callable[[], int]]:
    out: list[Callable[[], int]] = []
    for i in range(3):
        out.append(lambda: i * 10)
    return out


def loop_over_list(words: list[str]) -> list[Callable[[], str]]:
    out: list[Callable[[], str]] = []
    for w in words:
        out.append(lambda: w.upper())
    return out


def loop_pairs(pairs: list[tuple[str, int]]) -> Callable[[], str]:
    last: Callable[[], str] = lambda: "none"
    for name, n in pairs:
        last = lambda: f"{name}={n}"
    return last


def seen_while_looping() -> list[int]:
    got: list[int] = []
    for i in range(4):
        def peek() -> int:
            return i
        got.append(peek())
    return got


def counter(n: int) -> Callable[[], int]:
    def bump() -> int:
        nonlocal n
        n += 1
        return n
    return bump


def rebound_parameter(n: int) -> Callable[[], int]:
    get: Callable[[], int] = lambda: n * 2
    n = n + 5
    return get


def unpacked() -> Callable[[], int]:
    a, b = 1, 2
    get: Callable[[], int] = lambda: a + b
    a, b = 10, 20
    return get


class Box:
    def __init__(self, label: str) -> None:
        self.label = label

    def __enter__(self) -> "Box":
        print("enter", self.label)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.label)


def with_targets() -> Callable[[], str]:
    get: Callable[[], str] = lambda: "none"
    for label in ["a", "b"]:
        with Box(label) as b:
            get = lambda: b.label
    return get


class Oops(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def fail(code: int) -> None:
    raise Oops(code)


def except_targets() -> list[int]:
    got: list[int] = []
    for k in range(2):
        try:
            fail(k + 7)
        except Oops as e:
            read: Callable[[], int] = lambda: e.code
            got.append(read())
    return got


def counted() -> int:
    total = 0
    def add(k: int) -> None:
        nonlocal total
        total += k
    for j in range(5):
        add(j)
        if j == 3:
            break
    return total


def main() -> None:
    print([f() for f in loop_lambdas()])
    print([f() for f in loop_over_list(["x", "y", "z"])])
    print(loop_pairs([("a", 1), ("b", 2)])())
    print(seen_while_looping())
    c = counter(5)
    c()
    print(c(), c())
    print(rebound_parameter(1)())
    print(unpacked()())
    print(with_targets()())
    print(except_targets())
    print(counted())


if __name__ == "__main__":
    main()
