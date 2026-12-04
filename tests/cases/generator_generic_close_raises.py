"""A generic generator whose finally raises while a loop that let go of it closes it: CPython
reports the exception as ignored, at the line of the raise, and goes on. A generic class's
member functions are defined after it, so MSVC's dev build does not inline the finally into
next() and report the raise at the line of the call, the try:."""
from collections.abc import Iterator


class Oops(Exception):
    pass


def fragile[T](x: T) -> Iterator[T]:
    try:
        yield x
        yield x
    finally:
        print("fragile finally")
        raise Oops()


def main() -> None:
    for n in fragile(3):
        print(n)
        break
    for s in fragile("a"):
        print(s)
        break
    print("went on")


if __name__ == "__main__":
    main()
