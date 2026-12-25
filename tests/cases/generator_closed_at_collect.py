"""A generator dropped inside its try or with runs its cleanups at gc.collect(), at the latest."""

import gc
from collections.abc import Iterator

log: list[str] = []


class C:
    def __init__(self, n: str) -> None:
        self.n = n

    def __enter__(self) -> str:
        return self.n

    def __exit__(self, a: object, b: object, c: object) -> None:
        print("exit", self.n)


def inner(n: int) -> Iterator[int]:
    try:
        yield n
        yield n
    finally:
        log.append(f"inner{n}")


def g(n: int) -> Iterator[int]:
    with C(f"c{n}"):
        try:
            yield from inner(n)
        finally:
            log.append(f"g{n}")
            for i in inner(n + 10):
                break


def bad() -> Iterator[int]:
    try:
        yield 1
    finally:
        log.append("bad")


def plain() -> Iterator[int]:
    yield 1
    yield 2


def use(k: int) -> None:
    its = [g(i) for i in range(k)]
    for it in its:
        next(it)
    b = bad()
    next(b)
    p = plain()
    next(p)   # (the VM's collector may still see the last generator that ran)


def deep(n: int) -> int:
    if n == 0:
        use(1)
        gc.collect()
        x = len(log)
        return x
    s = "s" * n
    r = deep(n - 1)
    return r + len(s)


use(1)
gc.collect()
print(sorted(log))
log.clear()
print(deep(5), sorted(log))
for i in range(3):
    n = len(log)
    use(2)
    gc.collect()
    print(len(log) - n)
