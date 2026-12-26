# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An attribute stored on a function: not supported yet, and no AttributeError, which CPython does not raise there.


def f():
    return 1


class C:
    def m(self):
        return 1


def stored(v, n):
    try:
        setattr(v, n, 3)
    except AttributeError:
        return "AttributeError"
    except TypeError:
        pass
    return "taken, or refused by name"


print(
    stored(f, "data"),
    stored(C().m, "data") == stored(f, "data"),
    stored(lambda: 1, "data"),
)
