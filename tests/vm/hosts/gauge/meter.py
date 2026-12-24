"""Host classes from the VM (tests/vm_test.py), against gauge.hpp (gauge.pyi), and with CPython
against its twin gauge.py:

- objects made with the host's constructor, its defaults filled in, and by a host function;
- fields of values read, written and augmented; methods with an int, a float and a str;
- properties: read, written through the host's setter, which reports a ValueError;
- objects in a list and in a host object's reference (Panel.main), alive across collections;
- a script class that takes the host class's constructor over, given a str and an int that are no literals;
- identity, None from a host method, an object passed to a host function.
"""
from gauge import Dial, Panel, Plate, make_dial, sum_levels


class NamePlate(Plate):
    """One without an __init__ of its own: the host class's constructor makes it."""

    def framed(self) -> str:
        return f"[{self.text()}]"


def churn(n: int) -> int:
    # garbage between the objects kept, so that collections run while they are held; dropped
    # a hundred at a time, so that it stays garbage (all 20000 at once are a MiB, more than the
    # mini collector's arena of corpus_test --gc-mini)
    out: list[str] = []
    made = 0
    for i in range(n):
        out.append("x" * (i % 50))
        if len(out) == 100:
            made += len(out)
            out = []
    return made + len(out)


def plates(names: list[str]) -> None:
    for i, name in enumerate(names):
        print(NamePlate(name, i + len(names)).framed(), end=" ")
    print(NamePlate("last").framed(), NamePlate().text(), Plate(names[0], 7).text())


def main() -> None:
    plates(["fuel", "oil"])
    d = Dial()
    print(d.level, d.ticks, d.armed, d.limit, d.over)
    e = Dial(12.5, True)
    print(e.level, e.armed, e.over, e.scaled(2.0), e.label("e"), d.label("d"))
    e.tick(3)
    e.tick(4)
    e.ticks += 10
    e.level -= 0.5
    d.armed = True
    print(e.ticks, e.level, d.armed)
    e.limit = 20.0
    e.limit *= 2.0
    print(e.limit, e.over)
    try:
        e.limit = -1.0
    except ValueError as err:
        print("ValueError:", err)
    print(e.limit)

    p = Panel()
    print(p.size, p.dial() is None)
    p.attach(e)
    held = p.dial()
    print(p.size, held is e, held.ticks if held is not None else -1)
    m = make_dial(7.0)
    print(m.armed, sum_levels(m, e))

    dials = [Dial(float(i)) for i in range(200)]
    panels: list[Panel] = []
    for i in range(50):
        q = Panel()
        q.attach(make_dial(float(i) * 0.5))
        panels.append(q)
    print(churn(20000))
    total = 0.0
    for x in dials:
        total += x.level
    for q in panels:
        got = q.dial()
        if got is not None:
            total += got.level
    print(total)
    try:
        d.limit = 0.0
    except ValueError as err:
        print("again:", err)
    d.limit = 0.0
    print("not reached")


main()
