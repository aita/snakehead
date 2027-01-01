# snakehead: mode=python
# The __init_subclass__ of a class of another module, whose name the import gives another.
import hooked_base
from hooked_base import Plugin, seen
from hooked_base import Plugin as Renamed


class A(Plugin):
    pass


class B(hooked_base.Plugin, kind=1):
    pass


class C(B):
    pass


class D(Renamed, other=2):
    pass


print(seen)
