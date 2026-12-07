"""A generator a module global holds, closed at the program's end, whose finally raises: the
report CPython writes at finalization, without source lines."""
from collections.abc import Iterator


def gen() -> Iterator[int]:
    try:
        yield 1
    finally:
        d: dict[str, int] = {}
        print(d["k"])


def main() -> None:
    g = gen()
    print(next(g))
    keep.append(g)


keep: list[Iterator[int]] = []

if __name__ == "__main__":
    main()
