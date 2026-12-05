"""What the fault model rejected (SPEC.md 4.1 before), compared with CPython now that the
runtime's errors are exceptions (C1): `except Exception` around code whose operations
raise, `except IndexError` and the like, the built-in classes raised with any arguments, an
override that raises what the method it overrides does not, and `except AttributeError`
around a computed getattr()."""
from typing import Any


class E(Exception):
    pass


class A:
    def __init__(self) -> None:
        self.n = 1

    def val(self) -> int:
        return 1


class B(A):
    def val(self) -> int:
        if self.n > 0:
            raise E()
        return 2


def first(xs: list[int]) -> int:
    try:
        return xs[0]
    except Exception:
        return 0


def double(d: dict[int, int]) -> None:
    # gaining keys while iterating raises RuntimeError
    try:
        for k in d:
            if k < 10:
                d[k * 10] = 0
    except Exception:
        print("caught")


def third(xs: list[int]) -> int:
    try:
        return xs[3]
    except IndexError:
        return 0


def ratio(a: float, b: float) -> float:
    try:
        return a / b
    except Exception:
        return 0.0


def check(n: int) -> int:
    if n < 0:
        raise ValueError("negative")
    return n


def guarded(n: int) -> int:
    try:
        return check(n)
    except Exception:
        return 0


def sign(n: int) -> int:
    try:
        if n < 0:
            raise ValueError("negative")
    except ValueError:
        return 0
    return n


def typed() -> int:
    try:
        raise TypeError("no")
    except TypeError:
        return 0


def lookup_error() -> str:
    try:
        raise LookupError("bad")
    except LookupError:
        return "lookup"


def not_str(n: int) -> str:
    try:
        raise ValueError(n)
    except ValueError:
        return "int argument"


def two_args(n: int) -> str:
    try:
        raise ValueError("bad", n)
    except ValueError:
        return "two arguments"


def call_val(a: A) -> int:
    try:
        return a.val()
    except E:
        return -1


def attribute(a: A, name: str) -> None:
    try:
        v: Any = getattr(a, name)
    except AttributeError:
        v = None
    print(v is None)


def main() -> None:
    empty = [4]
    empty.clear()
    print(first(empty), first([4]))
    double({1: 1})
    print(third([1, 2]), third([1, 2, 3, 4]))
    print(ratio(1.0, 0.0), ratio(1.0, 4.0))
    print(guarded(-1), guarded(5))
    print(sign(-3), sign(3))
    print(typed())
    print(lookup_error())
    print(not_str(3), two_args(4))
    print(call_val(A()), call_val(B()))
    attribute(A(), "n")
    attribute(A(), "m")


if __name__ == "__main__":
    main()
