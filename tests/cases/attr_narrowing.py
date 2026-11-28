"""Narrowing attribute reads (item 3): field paths through more than one object
(`self.mid.leaf is not None`, isinstance of `m.body.shape`), and fields of a Literal or Enum
type narrowed by `==`, `in` and `!=`, while nothing that could change the field comes between
the test and the use."""
from enum import Enum
from typing import Literal, assert_never

class Gear(Enum):
    LOW = 1
    HIGH = 2


class Shape:
    def area(self) -> float:
        return 0.0


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


class Leaf:
    def __init__(self, v: int) -> None:
        self.v = v


class Mid:
    def __init__(self, leaf: Leaf | None) -> None:
        self.leaf = leaf
        self.tag: int | str = "mid"


class Body:
    def __init__(self, shape: Shape) -> None:
        self.shape = shape


class Config:
    def __init__(self, mode: Literal["run", "swim", "walk"], gear: Gear) -> None:
        self.mode: Literal["run", "swim", "walk"] = mode
        self.gear = gear


class Top:
    def __init__(self, leaf: Leaf | None, mode: Literal["run", "swim", "walk"]) -> None:
        self.mid = Mid(leaf)
        self.body = Body(Circle(2.0))
        self.cfg = Config(mode, Gear.HIGH)
        self.mode: Literal["run", "swim", "walk"] = mode

    def leaf_value(self) -> int:
        if self.mid.leaf is not None:
            return self.mid.leaf.v
        return -1

    def leaf_or_zero(self) -> int:
        if self.mid.leaf is None:
            return 0
        return self.mid.leaf.v * 10

    def radius(self) -> float:
        if isinstance(self.body.shape, Circle):
            return self.body.shape.r
        return 0.0

    def tag_length(self) -> int:
        if isinstance(self.mid.tag, str):
            return len(self.mid.tag)
        return self.mid.tag

    def speed(self) -> int:
        if self.mode == "walk":
            return walk_speed(self.mode)
        elif self.mode == "run":
            return 8
        elif self.mode == "swim":
            return 2
        else:
            assert_never(self.mode)

    def deep_speed(self) -> int:
        if self.cfg.mode in ("walk", "run"):
            return on_land(self.cfg.mode)
        return 1

    def gear_name(self) -> str:
        if self.cfg.gear == Gear.LOW:
            return low_name(self.cfg.gear)
        return "high"

    def not_swimming(self) -> str:
        if self.mode != "swim":
            return land_name(self.mode)
        return "wet"


def walk_speed(m: Literal["walk"]) -> int:
    return len(m)


def on_land(m: Literal["run", "walk"]) -> int:
    return len(m) * 2


def low_name(g: Literal[Gear.LOW]) -> str:
    return g.name.lower()


def land_name(m: Literal["run", "walk"]) -> str:
    return m.upper()


def early(t: Top) -> str:
    if t.mode == "swim":
        return "swim"
    return land_name(t.mode)


def through_union(x: Mid | int) -> int:
    # a path through a union narrowed to one member
    if isinstance(x, Mid):
        if x.leaf is not None:
            return x.leaf.v
        return 0
    return x


def chained(t: Top) -> int:
    # each operand under what the ones before narrow
    if t.mid.leaf is not None and t.mid.leaf.v > 2:
        return t.mid.leaf.v
    return 0


class Node:
    def __init__(self, v: int, next: "Node | None") -> None:
        self.v = v
        self.next = next


class Cursor:
    def __init__(self, at: Node) -> None:
        self.at = at

    def walk_to_end(self) -> int:
        # a path in a while test, tested again each pass after the assignment
        while self.at.next is not None:
            self.at = self.at.next
        return self.at.v


def leaf_else(t: Top) -> int:
    if t.mid.leaf is None:
        return -1
    else:
        return t.mid.leaf.v


def assigned_path(t: Top) -> int:
    # an assignment narrows the path
    t.mid.leaf = Leaf(8)
    return t.mid.leaf.v


def survives_plain_code(t: Top, xs: list[int]) -> str:
    # print() of a str and len() of a list run no code of the program's
    if t.mode == "walk":
        print("walking")
        n = len(xs) + 1
        print(str(n), len(xs))
        return land_name(t.mode) + str(n)
    return "-"


def one_constant(t: Top) -> int:
    if t.mode in ("walk",):
        return walk_speed(t.mode)
    return 0


def leaving_branch_runs_code(t: Top) -> str:
    # the branch that leaves runs code; what holds after the if is the other branch's
    if t.mode == "swim":
        print("swimming", t.leaf_value())
        return "s"
    return land_name(t.mode)


def elif_after_call(t: Top) -> int:
    # the else branch does not run after the body's call
    if t.mode == "swim":
        t.mid.leaf = None
        return t.leaf_value()
    elif t.mode == "run":
        return 8
    else:
        return walk_speed(t.mode)


def show(t: Top) -> None:
    print(t.leaf_value(), t.leaf_or_zero(), t.radius(), t.tag_length())
    print(t.speed(), t.deep_speed(), t.gear_name(), t.not_swimming(), early(t), chained(t))
    if t.mid.leaf is not None:
        print("leaf", t.mid.leaf.v + 1)
    t.cfg.gear = Gear.LOW
    print(t.gear_name(), through_union(t.mid), through_union(5))


def more(t: Top) -> None:
    print(leaf_else(t), survives_plain_code(t, [1, 2]), one_constant(t))
    print(leaving_branch_runs_code(t), elif_after_call(t), assigned_path(t))


def main() -> None:
    for t in [Top(Leaf(3), "walk"), Top(None, "run"), Top(Leaf(7), "swim")]:
        show(t)
        more(t)
    print(Cursor(Node(1, Node(2, Node(3, None)))).walk_to_end())


if __name__ == "__main__":
    main()
