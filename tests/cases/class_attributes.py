"""Class attributes the program assigns through the class that binds them (`C.count += 1`), read
through the class, its subclasses and objects."""

from typing import ClassVar


class Counter:
    made = 0
    total: ClassVar[float] = 0.5
    last: "Counter | None" = None
    names: list[str] = []
    label = "x"
    big = made + 1

    def __init__(self, n: int) -> None:
        self.n = n
        Counter.made += 1
        Counter.total += n
        Counter.last = self

    @classmethod
    def count(cls) -> int:
        return cls.made

    @staticmethod
    def reset() -> None:
        Counter.made = 0
        Counter.label = Counter.label + "!"
        Counter.names = ["r"]


class Sub(Counter):
    pass


class Own(Counter):
    made = 100

    def __init__(self) -> None:
        super().__init__(3)
        Own.made += 10


print(Counter.made, Counter.big)
c = Counter(4)
s = Sub(5)
print(
    Counter.made, Sub.made, s.made, c.made, Counter.count(), Sub.count(), Counter.total
)
o = Own()
print(Own.made, o.made, Own.count(), Counter.made)
if Counter.last is not None:
    print(Counter.last.n)
Counter.reset()
print(Counter.made, Counter.label, Counter.names, Own.made, o.label)
Counter.names.append("q")
for i in range(3):
    Counter.made += i
print(s.names, Counter.made)


class Cell[T]:
    made = 0

    def __init__(self, v: T) -> None:
        self.v = v
        Cell.made += 1


class Low(Counter):
    label = "low"

    def show(self) -> str:
        return self.label


def clear() -> None:
    Counter.last = None
    Low.label = "changed"


def kept() -> str:
    Counter.last = Counter(1)
    text = "none"
    if Counter.last is not None:
        clear()
        try:
            text = str(Counter.last.n)
        except AttributeError as e:
            text = str(e)
    return text


Cell(1)
Cell("a")
print(Cell.made)
low = Low(1)
print(low.show(), kept(), low.show(), Counter.label, Low.count())
Counter.made = Counter.total = 3
print(Counter.made, Counter.total > 2.5)
first, Counter.label = "f", "g"
print(first, Counter.label)
