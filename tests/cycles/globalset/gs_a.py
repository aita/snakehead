"""Defines setx(), imports gs_b, then assigns x."""


def setx() -> None:
    global x
    x = 5


import gs_b  # noqa: E402

print("gs_a: imported gs_b", gs_b.SEEN)
x: int = 1
