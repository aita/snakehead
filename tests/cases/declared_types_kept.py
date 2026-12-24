# SPDX-License-Identifier: MIT
# A field assigned a comprehension takes the type it is declared with ([[] for _ in range(n)]); a for
# loop over a variable of a wider type (v: str | None, `for v in ["a"]`) assigns it at each step.
class Grid:
    def __init__(self, w: int, h: int) -> None:
        self.rows: list[list[int]] = [[] for _ in range(h)]
        self.by: dict[str, list[int]] = {}
        self.fs: list[float] = []
        self.opt: list[int] | None = None
        self.sets: list[set[int]] = []
        self.w = w

    def reset(self, n: int) -> None:
        self.rows = [[] for _ in range(n)]
        self.by = {str(i): [] for i in range(n)}
        self.fs = [i * 0.5 for i in range(n)]
        self.opt = [i for i in range(n)]
        self.sets = [set() for _ in range(n)]


class Shape:
    pass


class Sq(Shape):
    def area(self) -> int:
        return 4


def loops(v: str | None, x: int | str, s: Shape) -> None:
    for v in ["a", "b"]:
        if v == "a":
            continue
        print(v.upper())
    print(v)
    for x in [1, 2]:
        print(x + 1)
        if x == 2:
            break
    print(x)
    for s in [Sq(), Sq()]:
        print(isinstance(s, Sq))
    for v in {"k": 1}:
        for v in ["in"]:
            v = None
        print(v)
    for x in range(2):
        x = str(x)
        print(x + "!")


g = Grid(1, 2)
g.rows[0].append(5)
print(g.rows)
g.reset(3)
g.rows[1].append(6)
g.by["2"].append(7)
g.sets[0].add(1)
print(g.rows, g.by, g.fs, g.opt, g.sets)
loops(None, 5, Shape())
