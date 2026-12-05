# expect-helper
"""Defines setx(), imports glst_b, then assigns x."""


def setx() -> None:
    global x
    x = 5


import glst_b  # noqa: E402,F401

x: int = 1
