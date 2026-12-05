# expect-helper
"""Imports flgl_b, then assigns total in both branches of an if."""
import flgl_b  # noqa: F401

if len("abc") == 3:
    total = 30
else:
    total = 0
print("flgl_a: total", total)
