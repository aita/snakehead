# expect: RuntimeError: dictionary changed size during iteration
# expect-not: still running
# expect-line: 14
# expect-cpython: RuntimeError
"""A generator whose try iterates a dict a closure grows (review): the RuntimeError, which
`except KeyError` does not catch, leaves the generator at once (the safety net in a generator
body), as CPython raises it."""
import sys
from collections.abc import Callable, Iterator


def gen(d: dict[int, int], grow: Callable[[], None]) -> Iterator[int]:
    try:
        for k in d:
            grow()
    except KeyError:
        print("KeyError")
    print("after try: still running", file=sys.stderr)
    yield 1


def main() -> None:
    d: dict[int, int] = {1: 1}

    def grow() -> None:
        d[len(d) + 100] = 0

    for x in gen(d, grow):
        print("got", x)
    print("done")


if __name__ == "__main__":
    main()
