"""Generators dropped while suspended inside a try/finally or a with (SPEC.md 5.2 A8, G1):
CPython closes each as its last reference goes, Snakehead when the collector reclaims it or, in a
stand-alone program, when main returns (8.1 item 1). Nothing is printed after main returns here,
so the two print the same: main's locals closed the last made first, then what a module global
still holds (only one: CPython's free-threaded build clears a module's globals in no fixed
order); a with's __exit__ sees GeneratorExit; a generator inside another closes with it; one that a dropped generator holds is closed after it (here the
first made of main's: made later, CPython would close it before the others); one that never
started, or finished, runs nothing; a finally that raises is reported and dropped."""
from collections.abc import Iterator
from types import TracebackType
from typing import Literal


class Scope:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> Literal[False]:
        print("exit", self.name, isinstance(exc, GeneratorExit))
        return False


def counted(name: str) -> Iterator[int]:
    try:
        for i in range(10):
            yield i
    finally:
        print("finally", name)


def scoped(name: str) -> Iterator[int]:
    print("start", name)
    with Scope(name):
        yield 1
        yield 2
    print("never", name)


def outer(name: str) -> Iterator[int]:
    try:
        yield from counted(name + ".inner")
    finally:
        print("finally", name)


def looping(name: str) -> Iterator[int]:
    try:
        for x in counted(name + ".loop"):
            yield x
    finally:
        print("finally", name)


def holder(name: str) -> Iterator[int]:
    held = counted(name + ".held")
    print("held", next(held, -1))
    try:
        yield 1
    finally:
        print("finally", name)


def caught(name: str) -> Iterator[int]:
    try:
        yield 1
    except GeneratorExit:
        print("GeneratorExit in", name)
        raise


def fragile() -> Iterator[int]:
    try:
        yield 1
    finally:
        print("fragile finally")
        raise ValueError("fragile")


first = counted("global first")


def main() -> None:
    print(next(first))
    h = holder("holder")
    print(next(h))
    unstarted = counted("unstarted")
    done = counted("done")
    for _ in done:
        pass
    print("made", len([unstarted]))
    a = counted("a")
    print(next(a), next(a))
    s = scoped("s")
    print(next(s))
    o = outer("o")
    print(next(o))
    lp = looping("lp")
    print(next(lp))
    c = caught("c")
    print(next(c))
    f = fragile()
    print(next(f))
    g = counted("loop value")
    last = -1
    for x in g:
        last = x
        if x == 2:
            break
    print("left the loop at", last)
    print("main ends")


if __name__ == "__main__":
    main()
