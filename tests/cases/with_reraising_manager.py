from collections.abc import Iterator
from contextlib import contextmanager, suppress


def boom(n: int) -> int:
    if n > 1:
        raise ValueError("boom")
    return n


def a(x: int | str, n: int) -> str:
    if isinstance(x, int):
        with suppress(ValueError):
            x = "s"
            boom(n)
            x = 3
        return "?" if isinstance(x, str) else str(x + 1)
    return x


def b(x: int | None, n: int) -> int:
    if x is not None:
        with suppress(ValueError):
            x += boom(n)
            if n == 0:
                x = 100
            boom(n + 1)
        return x + 1
    return 0


@contextmanager
def logged(name: str) -> Iterator[str]:
    try:
        yield name
    except ValueError as e:
        print("value", e)
        raise RuntimeError(name) from e
    except Exception:
        raise
    finally:
        print("end", name)


def c(n: int) -> int:
    with logged("c"):
        return boom(n) + 10


def d(n: int) -> int:
    with logged("d") as s:
        k = boom(n)
    return k + len(s)


print(a(1, 1), a(1, 2), a("t", 0), b(5, 0), b(5, 1), b(5, 2), b(None, 0))
print(c(1), d(1))
for f in (c, d):
    try:
        f(2)
    except RuntimeError as e:
        print(repr(e), repr(e.__cause__))
