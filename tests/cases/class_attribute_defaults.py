"""Attributes of the class that objects are given one of their own of (`self.x = v` over a class
body's `x = 0`): an object reads its own where it has one, else its class's."""


class Base:
    count = 0
    label = "base"
    scale: float = 1.5
    owner: "Base | None" = None
    sides = 1

    def __init__(self) -> None:
        self.count = self.count + 1
        self.seen = self.label

    def rename(self, s: str) -> None:
        self.label = s

    def add(self, n: int) -> None:
        self.count += n

    def show(self) -> str:
        return f"{type(self).__name__} {self.count} {self.label} {self.scale} {self.sides} {self.owner is None}"


class Low(Base):
    label = "low"
    count = 10
    sides = 2


class Quiet(Base):
    def __init__(self) -> None:
        self.label = "early"
        super().__init__()


a, b, q = Base(), Low(), Quiet()
print(a.show(), b.show(), q.show(), q.seen, b.seen)
b.rename("B")
a.add(5)
b.add(7)
a.scale = 2.5
b.owner = a
print(a.show(), b.show(), Base.count, Low.count, Base.label, Low.label)
print(Low().show(), type(b).label)
b.owner.label = "through"
print(
    a.label,
    hasattr(a, "label"),
    hasattr(q, "scale"),
    getattr(q, "scale"),
    getattr(b, "label", "none"),
)
setattr(q, "sides", 9)
print(q.sides, Quiet.sides, Quiet().sides)
xs = [a, b]
xs[1].sides = 77
print([x.sides for x in xs])
