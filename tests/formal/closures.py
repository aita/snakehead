# Function values, defunctionalised: each kind (a closure with the outer locals it captures, a
# lambda, a module function as a value) is a class whose fields are the captured values, and a
# call of a value a virtual call over the kinds of its Callable type, each to the kind's
# function taking the object first ("add (value)").
from typing import Callable


def apply(f: Callable[[int], int], x: int) -> int:
    return f(x)


def twice(x: int) -> int:
    return x * 2


def adder(k: int) -> int:
    def add(x: int) -> int:
        return x + k

    return apply(add, 10)


def scaled(xs: list[int], k: int) -> list[int]:
    return [apply(lambda x: x * k, x) for x in xs]


def main() -> None:
    double = lambda n: n * 2
    print(double(21), apply(twice, 5), adder(3), len(scaled([1, 2], 3)))


main()
