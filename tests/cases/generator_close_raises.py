"""A generator whose finally raises while a loop that let go of it closes it: CPython
reports the exception as ignored and goes on, and so does snakehead; an exception leaving the
loop stays the one that propagates."""
from collections.abc import Iterator


class Oops(Exception):
    pass


class Stop(Exception):
    pass


def fragile() -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("fragile finally")
        raise Oops()


def main() -> None:
    for n in fragile():
        print(n)
        break
    print("went on")
    try:
        for n in fragile():
            print(n)
            raise Stop()
    except Stop:
        print("stop, not oops")


if __name__ == "__main__":
    main()
