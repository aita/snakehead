# error: 7:9: narrowed before indexing it
from typing import Any


def f(xs: list[Any]) -> None:
    v = xs[0]
    w = v[1]
    del w


def main() -> None:
    f([1])


if __name__ == "__main__":
    main()
