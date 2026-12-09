"""A dataclass(init=False)'s own __init__ may leave a field unset: CPython's object has no such
attribute (a class attribute where the field has a constant default), so a read, the generated
__repr__ and __eq__ raise AttributeError until something assigns it, and vars() lists the fields
set on the object, in the order it set them. The compiled object checks the field's bit like a
late field, and vars() reads the object's record of the fields it set."""
from dataclasses import dataclass, field


@dataclass(init=False)
class Temp:
    celsius: float
    label: str = "t"
    count: int = field(default=0, init=False)
    tags: list[str] = field(default_factory=list)

    def __init__(self, celsius: float) -> None:
        self.celsius = celsius

    def describe(self) -> str:
        return "temp " + str(self.celsius) + " " + self.label


def main() -> None:
    t = Temp(20.0)
    print(t.celsius, t.label, t.count, t.describe())
    try:
        print(t.tags)
    except AttributeError as e:
        print("read:", e)
    try:
        print(repr(t))
    except AttributeError as e:
        print("repr:", e)
    keys: list[str] = []
    for k, val in vars(t).items():
        keys.append(k)
    print(keys)
    t.label = "z"
    keys2: list[str] = []
    for k, val in vars(t).items():
        keys2.append(k)
    print(keys2)
    t.tags = ["a", "b"]
    print(t.tags, repr(t))
    v = Temp(20.0)
    v.label = "z"
    v.tags = ["a", "b"]
    print(t == v)
    u = Temp(1.0)
    try:
        print(u == t)
    except AttributeError as e:
        print("eq:", e)
    u.label = "z"
    u.tags = ["a", "b"]
    print(u == t, repr(u))


if __name__ == "__main__":
    main()
