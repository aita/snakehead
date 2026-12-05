"""Closes the cycle: imports tw_a, still initialising."""
import tw_a


def g() -> int:
    return tw_a.y + 1
