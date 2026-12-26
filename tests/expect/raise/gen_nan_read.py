# expect: ValueError
# expect-not: still running
"""A nan key read inside a generator raises ValueError (Snakehead's own: CPython finds a nan by
its object, so it raises KeyError), which `except KeyError` does not catch (review)."""
import sys
from collections.abc import Iterator


def read(d: dict[float, int], k: float) -> Iterator[int]:
    try:
        v = d[k]
        print(v)
    except KeyError:
        print("KeyError")
    print("read: after try, still running", file=sys.stderr)
    yield 1


def main() -> None:
    d: dict[float, int] = {1.0: 1}
    for x in read(d, float("nan")):
        print("got", x)


if __name__ == "__main__":
    main()
