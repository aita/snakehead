# expect-helper
"""Imports imsh_b before it defines late."""
print("imsh_a: start")
import imsh_b  # noqa: E402,F401


def late() -> int:
    return 1
