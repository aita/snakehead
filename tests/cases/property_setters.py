"""Properties with a setter: assigned, `op=`, in __init__, inherited, overridden (a virtual call
through the base), a setter that raises, setattr() with a constant name."""
from dataclasses import dataclass


class Thermostat:
    def __init__(self, celsius: float) -> None:
        self._c = 0.0
        self.writes = 0
        self.celsius = celsius

    @property
    def celsius(self) -> float:
        return self._c

    @celsius.setter
    def celsius(self, value: float) -> None:
        """checked"""
        if value < -273.15:
            raise ValueError("below absolute zero: " + str(value))
        self._c = value
        self.writes += 1

    @property
    def fahrenheit(self) -> float:
        return self.celsius * 9 / 5 + 32

    @fahrenheit.setter
    def fahrenheit(self, value: float) -> None:
        self.celsius = (value - 32) * 5 / 9


class Limited(Thermostat):
    @property
    def celsius(self) -> float:
        return min(self._c, 100.0)

    @celsius.setter
    def celsius(self, value: float) -> None:
        print("set", value)
        self._c = value * 2

    @property
    def raw(self) -> float:
        return super().celsius


@dataclass
class Account:
    owner: str
    cents: int = 0

    @property
    def tags(self) -> list[str]:
        return self.owner.split(",")

    @tags.setter
    def tags(self, value: list[str]) -> None:
        self.owner = ",".join(value)

    @property
    def euros(self) -> int:
        return self.cents // 100

    @euros.setter
    def euros(self, n: int) -> None:
        self.cents = n * 100


def note(s: str, a: Account) -> Account:
    print("eval", s)
    return a


def five() -> int:
    print("five")
    return 5


def main() -> None:
    t = Thermostat(20.0)
    t.celsius = 25
    t.celsius += 5.0
    print(t.celsius, t.fahrenheit, t.writes)
    t.fahrenheit = 212.0
    print(t.celsius, t.writes)
    try:
        t.celsius = -300.0
    except ValueError as e:
        print("ValueError", e)
    print(t.celsius)
    both: list[Thermostat] = [Thermostat(1.0), Limited(30.0)]
    for b in both:
        b.celsius = 60.0
        b.fahrenheit = 50.0
        print(b.celsius, b._c)
    lim = Limited(80.0)
    print(lim.celsius, lim.raw)
    a = Account("ann")
    a.euros = five()
    a.euros += 2
    print(a, a.euros)
    note("target", a).euros = five()
    note("aug", a).euros -= five()
    a.tags = a.tags + ["bob"]
    print(a, a.tags)
    setattr(a, "euros", 9)
    print(a.cents, getattr(a, "euros"), hasattr(a, "euros"))
    a.euros, a.owner = 3, "carl"
    print(a)


if __name__ == "__main__":
    main()
