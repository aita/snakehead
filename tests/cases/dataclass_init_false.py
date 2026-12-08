"""@dataclass(init=False): the class writes its own __init__; the fields are what
fields()/repr/eq see, and no __init__ is generated. Without its own __init__ it is rejected
(tests/rejects/dataclass_init_false.py)."""
from dataclasses import dataclass


@dataclass(init=False)
class Temp:
    celsius: float

    def __init__(self, celsius: float) -> None:
        self.celsius = celsius

    def fahrenheit(self) -> float:
        return self.celsius * 9.0 / 5.0 + 32.0


@dataclass(init=False)
class Range:
    low: int
    high: int

    def __init__(self, high: int) -> None:
        if high < 0:
            raise ValueError("negative")
        self.low = 0
        self.high = high

    def size(self) -> int:
        return self.high - self.low


def main() -> None:
    t = Temp(100.0)
    print(t, t.fahrenheit())
    print(t == Temp(100.0), t == Temp(0.0))
    r = Range(5)
    print(r, r.size())
    try:
        Range(-1)
    except ValueError as e:
        print("caught", e)
    # repr/eq generated, fields of the class's own __init__
    x = Range(3)
    y = Range(3)
    print(x, y, x == y, x == r)


if __name__ == "__main__":
    main()
