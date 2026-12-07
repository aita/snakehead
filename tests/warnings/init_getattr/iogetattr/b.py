"""Reads a's X while a is at its import of b: a's __getattr__ answers."""
from iogetattr import a

print(a.X)
from iogetattr.a import X  # noqa: E402

print(X)
