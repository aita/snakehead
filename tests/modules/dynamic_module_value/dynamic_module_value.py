# snakehead: mode=python
"""A module of the program's as a value: its variables are read each time, and another module's read of it is the same object."""
import helper
import other


def use(m):
    m.bump()
    m.bump(5, twice=True)
    print(m.count, helper.count, m.Box().v, m.Box(7).v, list(m.gen()), m.Box is helper.Box)
    print(isinstance(m.Box(), helper.Box), m is other.held(), other.count_of(m))


use(helper)
for name in ("count", "bump", "missing"):
    print(name, hasattr(helper if name else None, name))
