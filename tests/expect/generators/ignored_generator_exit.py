# expect: RuntimeError: generator ignored GeneratorExit
"""A loop that lets go of a generator closes it; a generator that yields again instead of
finishing is reported as CPython reports it ("Exception ignored while closing generator"),
and the program goes on. CPython's report also names the line where the loop let go, which
Snakehead's does not, so this is not a case compared with CPython. The program then faults on
purpose, so that it stops unsuccessfully as this test needs."""
from collections.abc import Iterator


def stubborn() -> Iterator[int]:
    try:
        yield 1
    finally:
        yield 2


def main() -> None:
    for n in stubborn():
        print(n)
        break
    print("went on")
    empty: list[int] = []
    print(empty[0])


if __name__ == "__main__":
    main()
