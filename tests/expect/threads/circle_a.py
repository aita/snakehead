# expect-helper
"""Imports circle_b inside a function its top calls, as circle_b imports this one."""

name = "a"


def other() -> str:
    import circle_b

    return circle_b.name


seen = other()
