# error: 10:11: operators on a value of a type parameter are not supported
"""A generator with only some type parameters constrained: each combination is a
specialisation of the generator's class template, which C++ can only fully specialise, so this
shape is not supported yet (a function with only some constrained works, as overloads)."""

from collections.abc import Iterator


def doubles[T: (int, float), U](x: T, y: U) -> Iterator[T]:
    yield x * 2


def main() -> None:
    for v in doubles(2, "a"):
        print(v)
    for v in doubles(1.5, 3):
        print(v)


if __name__ == "__main__":
    main()
