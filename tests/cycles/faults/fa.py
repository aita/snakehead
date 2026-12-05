"""Imports fb, which imports this module back; pick_a is generic (inline in the cycle's unit)."""
import fb


def pick_a[T](xs: list[T], i: int) -> T:
    if i >= len(xs):
        raise IndexError("pick_a: no such item")
    return xs[i]


def via_b(i: int) -> str:
    return fb.pick_b(["x"], i)
