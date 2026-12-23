"""Constants of a class under the name of a field a base's objects have, or of the class itself, and
reads of the class in __init__ before every field is set."""

from dataclasses import dataclass


class A:
    def __init__(self) -> None:
        self.x = 1


class B(A):
    x = 2

    def get(self) -> int:
        return self.x


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class IB(Box[int]):
    v = 9

    def get(self) -> int:
        return self.v


b = B()

print(b.x, B.x, b.get(), IB(4).v, IB.v, IB(3).get())
b.x = 5

print(b.x, B.x)


@dataclass
class Entry:
    a: int
    b: int = 3


class Low(Entry):
    b = 4


print(Low(1, 9).b, Low.b)


class Tag:
    made = 0

    def __init__(self) -> None:
        self.id = type(self).next_id()

    @classmethod
    def next_id(cls) -> int:
        Tag.made += 1
        return Tag.made


print(Tag().id, Tag().id)


class Own:
    Own = 13


print(Own.Own)
