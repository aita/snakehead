# expect-helper
"""Reads flgl_a.total through current(), called at its top."""
import flgl_a


def current() -> int:
    return flgl_a.total


print(current())
