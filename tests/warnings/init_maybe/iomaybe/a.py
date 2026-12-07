"""Imports b before it binds LIMIT; then, after a call that might import c first, imports c
before it binds SCALE."""
import iomaybe.b  # noqa: F401

LIMIT: int = 10
from iomaybe.setup import prepare  # noqa: E402

prepare()
import iomaybe.c  # noqa: E402,F401

SCALE: int = 2
