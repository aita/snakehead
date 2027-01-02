class Shape:
    def __init__(self, n: int) -> None:
        self.n = n
class Circle(Shape):
    pass
class Square(Shape):
    pass
def size(xs: list[int]) -> int:
    return len(xs)
def strs(xs: list[str]) -> int:
    return len(xs)
def bools(xs: list[bool]) -> int:
    return len(xs)
def sort(xs: list[int]) -> None:
    xs.sort()
def circles(xs: list[Circle]) -> int:
    return len(xs)
def shapes(xs: list[Shape]) -> int:
    return len(xs)
def turn(xs: list[Shape]) -> None:
    xs.reverse()
def maybe(xs: list[int | None]) -> int:
    return sum(1 for x in xs if x is None)
def maybes(xs: list[int | None]) -> None:
    xs.append(None)
def either(xs: list[int | str]) -> int:
    return len(xs)
def pairs(xs: list[tuple[int, str]]) -> int:
    return len(xs)
def rows(xs: list[list[int]]) -> int:
    return sum(len(x) for x in xs)
class Keep:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs
class KeepMaybe:
    def __init__(self, xs: list[int | None]) -> None:
        self.xs = xs
