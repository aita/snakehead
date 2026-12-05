"""Runs apply(one), keeps later as a value, then imports ap_a before binding K."""
from typing import Callable


def one() -> int:
    return 1


def later() -> int:
    return K


def apply(f: Callable[[], int]) -> int:
    return f()


x: int = apply(one)
hooks: list[Callable[[], int]] = [later]
import ap_a  # noqa: E402,F401

K: int = 5
print(x, hooks[0]())
