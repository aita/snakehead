# expect-helper
"""Calls owfr_b.f() at its top, before it binds X."""
import owfr_b

print(owfr_b.f())
X: int = 1
