"""A user function's constrained type parameter given a bool and an int takes their join, as for
the standard library's (mypy binds int): the bool is converted, with a cpython-diff warning
(SPEC.md 8.1 item 14's kind). Only results that are the same in CPython are printed."""


def same[T: (bool, int)](a: T, b: T) -> bool:
    return a == b


def both[T: (int, float)](a: T, b: T) -> T:
    return a + b


print(same(True, 1), same(3, True), same(2, 2), same(True, False))
print(both(True, 2), both(1, 2.5), both(True, 0.5), both(2, 3))
