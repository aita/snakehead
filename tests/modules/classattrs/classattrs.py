"""Attributes of classes of another module, assigned here through the class."""

import registry
from registry import Low as L, Reg, total
from sizes import Box


class Mine(Reg):
    names = ["m"]


Reg.count += 5
L.count = 7
registry.Reg.count += 1
Mine.names = Mine.names + ["n"]
print(Reg.count, L.count, total(), Reg().bump(), L().bump(), Mine().names, Reg.names)


def low() -> int:
    if Reg.limit is not None:
        return Reg.limit + 1
    return 0


print(low())
Reg.limit = None
print(low(), Reg().limit, Mine.limit)
a, Reg.count = 1, 9
print(a, Reg.count)


class Near(registry.Conf):
    level = 3


c = registry.make()
m = Near()
c.level = 8
m.name = "near"
print(c.level, m.level, registry.Conf().level, c.name, m.name, registry.Conf.name)
print(c.text(), m.text(), registry.make().text())
print(Box.side, Box.area, Box().names)
