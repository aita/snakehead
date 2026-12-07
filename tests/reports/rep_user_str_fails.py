"""The report when the class's own __str__ raises: CPython's "<exception str() failed>" on the
last line, for the exception and for its context; an empty str gives the class alone. A closed
generator's ignored exception (the unraisable report at the program's end) uses the class's
__str__ too."""
from collections.abc import Iterator


class Quiet(Exception):
    def __str__(self) -> str:
        return ""


class Broken(Exception):
    def __str__(self) -> str:
        d: dict[str, str] = {}
        return d["missing"]


class Shown(Exception):
    def __str__(self) -> str:
        return "shown at the end"


def gen() -> Iterator[int]:
    try:
        yield 1
    finally:
        raise Shown()


def fail(k: int) -> None:
    if k == 0:
        raise Quiet("never shown")
    raise Broken("nor this")


def main() -> None:
    g = gen()
    print(next(g))
    keep.append(g)
    try:
        fail(0)
    except Quiet as q:
        print(repr(str(q)))
        fail(1)


keep: list[Iterator[int]] = []

if __name__ == "__main__":
    main()
