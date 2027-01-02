# snakehead: mode=python
"""Variables of dynamic modules of import cycles, read before they are bound: CPython's NameError and AttributeError."""
import dyna
import dynb
import dync

print(dyna.f(), dynb.f(), dync.f(), dyna.g())
