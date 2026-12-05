"""Imports its sibling b before it binds LIMIT, then calls b's functions again."""
from pc import b

LIMIT: int = 7
print("a: end", b.load(), b.read())
