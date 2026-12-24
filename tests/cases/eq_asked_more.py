# SPDX-License-Identifier: MIT
# The same with a conversion first, through super(), in a class below, of two classes, of unions, in a list, and one that raises
class Num:
    """Answers for an int, a float, another Num and a Str."""

    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        other = convert(other)
        if other is None:
            return NotImplemented
        print("Num.eq", end=" ")
        return self.n == other.n

    def __hash__(self) -> int:
        return hash(self.n)


class Sub(Num):
    def __eq__(self, other: object) -> bool:
        print("Sub.eq", end=" ")
        if isinstance(other, str):
            return other == "sub"
        return super().__eq__(other)


class Below(Num):
    pass


class Text:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, other: object) -> bool:
        print("Text.eq", end=" ")
        if isinstance(other, Num):
            return str(other.n) == self.s
        if isinstance(other, str):
            return self.s == other
        if isinstance(other, Text):
            return self.s == other.s
        return NotImplemented


class Never:
    def __eq__(self, other: object) -> bool:
        return isinstance(other, Never)


class Raises:
    def __eq__(self, other: object) -> bool:
        if isinstance(other, int):
            raise ValueError("no ints")
        return NotImplemented


def convert(x: object) -> Num | None:
    if isinstance(x, Num):
        return x
    if isinstance(x, bool):
        return Num(1 if x else 0)
    if isinstance(x, int):
        return Num(x)
    return None


def either(x: Num | int, y: Num | int) -> bool:
    return x == y


def maybe(x: Num | str | None, y: int | None) -> bool:
    return x != y


n, s, t = Num(3), Sub(3), Text("3")
print(n == 3, 3 == n, n == 4, n != 3, n == "3", n == 3.0, n == True, Num(1) == True)
print(
    s == 3, s == "sub", "sub" == s, s != "sub", s == n, n == s, s == 2.5, Below(3) == 3
)
nums: list[Num] = [n, s, Below(5)]
print([x == 3 for x in nums], 3 in nums, 5 in nums, 7 not in nums, "sub" in nums)
print(
    n == t,
    t == n,
    t == "3",
    "3" == t,
    t != 5,
    t == Text("3"),
    n == Never(),
    Never() == n,
    Never() == 3,
)
print(either(n, 3), either(3, n), either(3, 3), either(n, Num(3)), either(4, n))
print(
    maybe(n, 3),
    maybe(None, None),
    maybe("a", None),
    maybe("a", 3),
    maybe(None, 3),
    maybe(n, None),
)
try:
    print(Raises() == 1)
except ValueError as e:
    print(e)
print(Raises() == "x")


class Counts:
    def __init__(self) -> None:
        self.asked = 0

    def __eq__(self, other: object) -> bool:
        self.asked = self.asked + 1
        if not isinstance(other, Counts):
            return NotImplemented
        return True


class Plain:
    pass


class Always:
    def __eq__(self, other: object) -> bool:
        return True


def same(a: Always | Plain, b: Always | Plain) -> bool:
    return a == b


c = Counts()
print(c == Plain(), Plain() != c, c.asked)
p = Plain()
print(same(Always(), p), same(p, Always()), same(p, p), same(p, Plain()))
