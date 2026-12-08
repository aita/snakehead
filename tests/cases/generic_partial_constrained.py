"""Only some type parameters constrained: C++ has no partial specialisation of a
function template, so the function is written as overloads, one per combination of the
constrained parameters, with the unconstrained ones still template parameters; the function
template forwards to the overload the constrained types pick, so calls (and a function value,
which names its type arguments) stay as they are."""

from collections.abc import Callable


def twice[T: (int, float), U](x: T, y: U) -> T:
    return x * 2


def total[T: (int, float), U](xs: list[T], y: U) -> T:
    t = xs[0] * 2
    for x in xs:
        t = t + x
    return t


def countdown[T: (int, float), U](x: T, tag: U) -> int:
    if x <= 0:
        return 0
    return 1 + countdown(x - 1, tag)


def scaled[T: (int, float), U: (int, float), V](x: T, k: U, y: V) -> tuple[float, V]:
    return (x * k * 1.0, y)


def bumped[T: (int, float), U](x: T, extra: U, base: int = 10) -> T:
    return x * 2 + base


def withargs[T: (int, float)](x: T, *rest: int) -> T:
    return x * 2 + rest[0]


def append_twice[T: (int, float), U](x: T, y: U, out: list[T]) -> None:
    out.append(x * 2)


def closed[T: (int, float), U](xs: list[T], y: U) -> list[T]:
    f: Callable[[T], T] = lambda v: v * 3
    return [f(x) for x in xs]


def keep[T: (int, float), U](x: T, y: U) -> U:
    return y


def main() -> None:
    print(twice(3, "a"), twice(1.5, 2))
    print(total([1, 2, 3], "z"), total([0.5, 1.5], 9))
    print(countdown(3, "a"), countdown(2.5, 7))
    print(scaled(2, 3, "q"), scaled(1.5, 2, 5))
    print(bumped(3, "z"), bumped(1.5, 2, base=4))
    print(withargs(3, 4), withargs(1.5, 2))
    out: list[int] = []
    append_twice(4, "w", out)
    print(out)
    out2: list[float] = []
    append_twice(0.5, 9, out2)
    print(out2)
    print(closed([1, 2], "q"), closed([0.5, 1.0], 9))
    print(keep(1, [2, 3]), keep(2.5, ("q",)))
    g: Callable[[int, str], int] = countdown
    print(g(2, "b"))
    h: Callable[[int, str], int] = twice
    print(h(5, "c"))


if __name__ == "__main__":
    main()
