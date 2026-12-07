"""Imports b before it binds LIMIT."""
print("a: start")
import ioimp.b  # noqa: E402,F401

LIMIT: int = 10
