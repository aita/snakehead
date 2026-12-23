# SPDX-License-Identifier: MIT
"""Fields whose types a call later in the program fills: functions and methods that read them are
written, and checked, before anything makes an object of the class."""


class Ship:
    def __init__(self, name, speed):
        self.name, self.speed = name, speed
        self.total = speed + 1

    def label(self):
        return self.name + "!"

    def double(self) -> int:
        return self.speed * 2


class Fleet:
    def __init__(self, first):
        self.first = first
        self.count = 1

    def lead(self):
        return self.first.label()

    def reach(self) -> int:
        return self.first.speed + self.first.double() + self.count


def describe(s: Ship) -> str:
    return s.name


def total(s: Ship):
    return s.total


def leads(f: Fleet) -> str:
    return f.lead() + describe(f.first)


def main() -> None:
    s = Ship("Ark", 3)
    f = Fleet(s)
    print(describe(s), total(s), s.double(), f.reach(), leads(f))


if __name__ == "__main__":
    main()
