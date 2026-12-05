# expect-helper
"""Calls area() at its top, which reads atsh_a.SIZE."""
import atsh_a


def area() -> int:
    return atsh_a.SIZE * atsh_a.SIZE


print(area())
