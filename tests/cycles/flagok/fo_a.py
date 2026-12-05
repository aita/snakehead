"""Assigns total inside an if, then imports fo_b, whose top reads it."""
if len("ab") == 2:
    total = 20
else:
    total = 0
import fo_b  # noqa: E402

print("fo_a: end", fo_b.seen)
