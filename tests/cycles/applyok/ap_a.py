"""Calls a str -> str value while ap_b is still initialising."""
from typing import Callable

import ap_b


def shout(s: str) -> str:
    return s + "!"


def twice(g: Callable[[str], str]) -> str:
    return g(g("a"))


print("a sees", ap_b.x, twice(shout))
