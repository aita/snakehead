# expect-helper
"""Calls owim_b.f() at its top, before it binds X."""
import owim_b

print(owim_b.f())
X: int = 1
