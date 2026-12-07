"""A module with its own __getattr__ (PEP 562) answers a name it has not bound yet (D1):
the reads below do not always fail, so no warning (CPython prints 7, 7, then 1)."""
import iogetattr.a

print(iogetattr.a.X)
