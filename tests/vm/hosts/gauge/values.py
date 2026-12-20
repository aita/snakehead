"""Host functions and methods as values (tests/vm_test.py): passed, stored and called later."""
from collections.abc import Callable

from gauge import Dial, make_dial, sum_levels


def apply(f: Callable[[float], Dial], xs: list[float]) -> list[Dial]:
    return [f(x) for x in xs]


def main() -> None:
    made = apply(make_dial, [1.0, 2.5, 4.0])
    print([d.level for d in made])
    add: Callable[[Dial, Dial], float] = sum_levels
    print(add(made[0], made[2]))
    d = made[1]
    first = d.scaled
    d = Dial(9.0)
    print(first(2.0), d.scaled(2.0))
    d = Dial(3.0)
    scale = d.scaled
    tick = d.tick
    for i in range(3):
        tick(i + 1)
    print(scale(2.0), d.ticks)
    labels = [Dial(float(i)).label for i in range(3)]
    print([f("dial ") for f in labels])
    ops: dict[str, Callable[[float], float]] = {"double": d.scaled, "half": Dial(0.5).scaled}
    for name, op in ops.items():
        print(name, op(10.0))


main()
