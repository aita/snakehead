"""Has a __getattr__, then imports b before it binds X."""


def __getattr__(name: str) -> int:
    return 7


import iogetattr.b  # noqa: E402,F401

X: int = 1
