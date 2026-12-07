"""A key function that raises (review): list.sort leaves the list as it was, with or without
reverse=, as CPython does; sorted, min and max let the exception out and change nothing. And
__exit__ returning a call of a None function."""
from types import TracebackType


def key(n: int) -> int:
    if n == 2:
        raise ValueError("no key for 2")
    return -n


def deep(n: int) -> int:
    return deep(n + 1)


def deep_key(n: int) -> int:
    return deep(0) if n == 1 else n


def sorts() -> None:
    xs = [3, 2, 1, 4]
    try:
        xs.sort(key=key)
    except ValueError:
        print("sort: ValueError", xs)
    try:
        xs.sort(key=key, reverse=True)
    except ValueError:
        print("sort reverse: ValueError", xs)
    try:
        xs.sort(key=deep_key)
    except RecursionError:
        print("sort deep:", xs)
    try:
        print(sorted(xs, key=key))
    except ValueError:
        print("sorted: ValueError", xs)
    try:
        print(min(xs, key=key))
    except ValueError:
        print("min: ValueError")
    try:
        print(max(5, 2, 7, key=key))
    except ValueError:
        print("max: ValueError")
    xs.sort(key=lambda n: -n)
    print("sorted after", xs)


def note(s: str) -> None:
    print("note", s)


class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        return note("exit")


def exits() -> None:
    with Quiet():
        print("in")


def main() -> None:
    sorts()
    exits()


main()
