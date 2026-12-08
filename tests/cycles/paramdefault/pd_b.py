"""A function whose default reads pd_a.x: evaluated when the def statement runs, while pd_a is
still initialising."""
import pd_a


def f(n: int = pd_a.x) -> int:
    return n
