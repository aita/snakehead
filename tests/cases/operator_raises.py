# The operators of a class may raise an exception of the program's
import json
from collections import Counter


class Mismatch(Exception):
    pass


class Money:
    def __init__(self, amount: int, unit: str) -> None:
        self.amount = amount
        self.unit = unit

    def __add__(self, other: "Money") -> "Money":
        if self.unit != other.unit:
            raise Mismatch(f"{self.unit} + {other.unit}")
        return Money(self.amount + other.amount, self.unit)

    def __sub__(self, other: "Money") -> "Money":
        if self.unit != other.unit:
            raise Mismatch(f"{self.unit} - {other.unit}")
        return Money(self.amount - other.amount, self.unit)

    def __mul__(self, other: "Money") -> int:
        raise Mismatch("*")


class Tagged(Money):
    def __add__(self, other: Money) -> Money:
        if other.amount == 0:
            raise Mismatch("nothing to add")
        return Money(self.amount + other.amount, "tagged")


def total(parts: list[Money]) -> Money:
    out = parts[0]
    for p in parts[1:]:
        out += p
    return out


def show(parts: list[Money]) -> None:
    try:
        t = total(parts)
        print(t.amount, t.unit, (t - parts[0]).amount)
    except Mismatch as e:
        print("mismatch:", e)
    finally:
        print("done")


yen = Money(100, "JPY")
show([yen, Money(5, "JPY"), Money(7, "JPY")])
show([yen, Money(5, "USD"), Money(7, "JPY")])
show([Tagged(1, "JPY"), Money(0, "JPY")])
show([Tagged(1, "JPY"), Money(2, "USD")])
try:
    print(yen * yen)
except Mismatch as e:
    print(e)

# Counter's, in a program with generators that raise (json's)
a = Counter("abca")
b = Counter("bcd")
print(json.dumps({"a": a["a"]}), sorted((a + b).items()), sorted((a - b).items()))
