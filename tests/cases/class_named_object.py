# A class with the name of the runtime's own base of every class, in the fields and the methods of another.
from dataclasses import dataclass


@dataclass
class Object:
    n: int


@dataclass
class Holder:
    o: Object
    more: list[Object]

    def first(self) -> Object:
        return self.more[0]


h = Holder(Object(1), [Object(2)])
print(h, h.first().n + h.o.n)
