"""Imports its sibling b before it binds LIMIT."""
from impk import b

LIMIT: int = 10
print(b.limit())
