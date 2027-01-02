# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Generators of dynamic code that yield nothing but None: as values, sent to and thrown into."""


def waits():
    try:
        yield
    except ValueError as e:
        print("caught", e)
        yield
    print("after")


def nested():
    try:
        raise KeyError("k")
    except KeyError:
        try:
            yield
        except ValueError:
            pass
        raise


g = waits()
print(next(g))
print(g.throw(ValueError("v")))
print(list(g))
n = nested()
print(n.send(None))
try:
    n.throw(ValueError())
except KeyError as e:
    print("KeyError", e)
held = [waits(), nested()]
print([next(x) for x in held])
held[0].close()
