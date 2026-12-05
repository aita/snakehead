"""The cycle's first module: Part is bound before the import that enters the cycle."""
print("ring_a: start")


class Part:
    def __init__(self, n: int) -> None:
        self.n = n

    def weight(self) -> int:
        return self.n


import ring_b  # noqa: E402  (after Part: ring_c's top derives from it)

SCALE = 10


def make() -> ring_b.Gear:
    return ring_b.Gear(3)


def total() -> int:
    return ring_b.count()


def describe(p: Part) -> str:
    return "weight " + str(p.weight())


print("ring_a: end")
