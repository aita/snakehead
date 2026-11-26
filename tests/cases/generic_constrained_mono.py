"""Constrained generics checked once per constraint (D4): operators with constants,
methods and built-ins of each constraint's type, the template specialised for each."""

from collections.abc import Callable


def double[T: (int, float)](x: T) -> T:
    return x * 2


def halve[T: (int, float)](x: T) -> float:
    return x / 2


def shout[S: (str, int)](x: S) -> str:
    return str(x) + "!"


def total[T: (int, float)](xs: list[T]) -> T:
    t = xs[0] - xs[0]
    for x in xs:
        t = t + x
    return t


def scaled[T: (int, float), U: (int, float)](x: T, k: U) -> float:
    return x * k * 1.0


def rem3[T: (int, float)](x: T) -> T:
    return x % 3


def countdown[T: (int, float)](x: T) -> int:
    if x <= 0:
        return 0
    return 1 + countdown(x - 1)


def main() -> None:
    print(double(21), double(1.25))
    print(halve(7), halve(7.0))
    print(shout("hi"), shout(3))
    print(total([1, 2, 3]), total([0.5, 0.25]))
    print(scaled(2, 3), scaled(2.5, 2), scaled(1, 0.5), scaled(0.5, 0.5))
    print(countdown(3), countdown(2.5))
    print(rem3(10), rem3(-7.5))
    g: Callable[[int], int] = double
    print(g(4))


if __name__ == "__main__":
    main()
