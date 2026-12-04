"""super().m(...): an override calling the method of its base (or of a class further
up), with arguments and results, from a method a base class calls (virtually), through
several levels, in a dunder method, and in a generator method; the base's method runs as
itself, not as the override."""
from collections.abc import Iterator


class Entity:
    def __init__(self, name: str) -> None:
        self.name = name
        self.log: list[str] = []

    def update(self, dt: float) -> float:
        self.log.append(f"Entity.update {dt}")
        return dt

    def describe(self) -> str:
        return f"entity {self.name}"

    def tick(self) -> None:
        # a virtual call: the subclass's update runs, which calls up the chain
        self.update(0.5)

    def __str__(self) -> str:
        return f"<{self.name}>"

    def parts(self) -> Iterator[str]:
        yield "base"


class Mover(Entity):
    def __init__(self, name: str, speed: float) -> None:
        super().__init__(name)
        self.speed = speed

    def update(self, dt: float) -> float:
        moved = super().update(dt * self.speed)
        self.log.append(f"Mover.update {moved}")
        return moved

    def __str__(self) -> str:
        return "mover " + super().__str__()

    def parts(self) -> Iterator[str]:
        yield from super().parts()
        yield "mover"


class Player(Mover):
    def update(self, dt: float) -> float:
        r = super().update(dt=dt)
        self.log.append("Player.update")
        return r * 2.0

    def describe(self) -> str:
        # a method Mover does not define: Entity's
        return "player, " + super().describe()

    def lines(self) -> list[str]:
        # in a comprehension (inlined, PEP 709), and as a generator expression's first iterable
        # (evaluated in the method)
        a = [super().describe() + str(i) for i in range(2)]
        b = sorted(p for p in super().parts())
        return a + b


def main() -> None:
    print(Player("p", 1.0).lines())
    p = Player("ann", 3.0)
    print(p.update(1.0))
    p.tick()
    print(p.log)
    print(p.describe())
    print(str(p), f"{p}")
    for part in p.parts():
        print(part)
    m: Entity = Mover("bob", 2.0)
    print(m.update(0.25), m.log)


if __name__ == "__main__":
    main()
