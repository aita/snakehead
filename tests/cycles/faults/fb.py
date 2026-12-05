"""Imports fa back; pick_b is generic too."""
import fa


def pick_b[T](xs: list[T], i: int) -> T:
    if i >= len(xs):
        raise IndexError("pick_b: no such item")
    return fa.pick_a(xs, 0)
