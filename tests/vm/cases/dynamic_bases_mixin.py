# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class of dynamic code with several bases: methods of each, isinstance() and match on each."""
class Named:
    label = "named"

    def name(self):
        return type(self).__name__ + ":" + self.label


class Loud:
    def shout(self):
        return self.name().upper() + "!"

    def both(self):
        return "loud"


class Dog(Named, Loud):
    def __init__(self, n):
        self.n = n


class Cat(Loud, Named):
    label = "cat"

    def both(self):
        return "cat+" + super().both()


d = Dog(3)
print(d.name(), d.shout(), d.both(), d.n)
c = Cat()
print(c.name(), c.shout(), c.both())
print([isinstance(x, Loud) for x in (d, c)], isinstance(d, Named), isinstance(d, Loud), isinstance(c, (int, Named)), isinstance(d, Cat))
print(issubclass(Dog, Loud), issubclass(Dog, Named), issubclass(Named, Loud), isinstance(Named(), Loud))
for x in [d, c, Named(), Loud()]:
    match x:
        case Named():
            print("Named", x.name())
        case Loud():
            print("Loud")
