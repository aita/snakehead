"""A module of the program that loads another at its top, which calls its functions before its variables have values."""

import importlib
import sys


def reader() -> int:
    return X


def unseen() -> int:
    return Y


class Late:
    def get(self) -> int:
        return X + 1


sys.path.insert(0, sys.argv[1])
importlib.import_module("reads_early")
X: int = 1
Y = 2
print("top", reader(), unseen(), Late().get())
