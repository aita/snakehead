"""A @contextmanager function that raises after its yield: its frame has the function's name."""
from collections.abc import Iterator
from contextlib import contextmanager


@contextmanager
def tag(name: str) -> Iterator[None]:
    print("<" + name + ">")
    yield
    d: dict[str, int] = {}
    print(d[name])


def main() -> None:
    with tag("b"):
        print("x")


if __name__ == "__main__":
    main()
