# snakehead: mode=python
# `other: object` of an __eq__ of dynamic code is any value: its body is run for each, as CPython runs it.


class Named:
    def __init__(self, name):
        self.name = name

    def __eq__(self, other: object) -> bool:
        if isinstance(other, Named):
            return self.name == other.name
        if isinstance(other, int):
            return len(self.name) == other
        return isinstance(other, str) and other == self.name

    def __hash__(self) -> int:
        return hash(self.name)


class Louder(Named):
    def __eq__(self, other: object) -> bool:
        print("asked of", type(other).__name__)
        return super().__eq__(other)

    def __hash__(self) -> int:
        return hash(self.name)


class Declines:
    def __eq__(self, other: object) -> bool:
        if not isinstance(other, str):
            return NotImplemented
        return other == "yes"


def ask(x, values):
    print([x == v for v in values], [v == x for v in values], [x != v for v in values])


values = ["one", "two", 3, 3.0, None, (1, 2), [1], Named("one")]
x = Named("one")
ask(x, values)
print(x == "one", "one" == x, x != "one", x == 3, x == Named("two"))
print(x in ["two", "one"], x in {"one": 1}, "one" in {x: 1}, {"one": 7}[x], x in {"one"}, [None, "one"].index(x), ["one", x].count("one"))
ask(Louder("one"), ["one", 3, None])
print(Louder("two") in ["one", "two"])
d = Declines()
ask(d, ["yes", "no", 1, None, d])
