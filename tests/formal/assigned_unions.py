# A local of a union narrowed by its last assignment (formal/theories/Typing.v, assign_narrow): until the
# next one; what a test then contradicts never runs (live), and says nothing after it (implied).


from typing import TypeIs


class Node:
    def __init__(self, n: int, nxt: "Node | None") -> None:
        self.n = n
        self.nxt = nxt


def assigned(v: int | str, c: bool) -> int:
    v = 3
    if c:
        v = "abc"
        return len(v)
    v += 1
    return v + 1


def never(v: int | str | None) -> int:
    v = 5
    if v is None:
        return 0
    if isinstance(v, str):
        return len(v)
    return v


def filled(v: int | None) -> int:  # an int after both ways
    if v is None:
        v = 6
    return v


def made(n: int) -> int:
    node: Node | None = None
    total = 0
    for i in range(n):
        node = Node(i, node)
        total += node.n
    return total if node is None else total + node.n


def until_none(s: str) -> int:
    last: str | None = None
    last = s
    n = len(last)
    while last is not None:
        n += 1
        last = None
    return n


def containers(ys: list[int] | None, t: tuple[int, int] | None, d: dict[str, int] | None) -> int:
    ys = [7]
    ys.append(1)
    t = (1, 2)
    d = {"a": 1}
    if len(ys) > 4:
        ys = None
    return t[0] + d["a"] + (0 if ys is None else ys[1])


def grown(ys: list[int] | None) -> int:
    if ys is not None:
        ys = ys + [7]
        ys.append(2)
        return len(ys)
    return 0


class Tree:
    def __init__(self, n: int) -> None:
        self.n = n


class Oak(Tree):
    pass


def of_family(n: int) -> int:  # an object of a class with subclasses: not None
    tree: Tree | None = None
    tree = Tree(n)
    return tree.n


def is_short(v: object) -> TypeIs[str]:
    return isinstance(v, str) and len(v) < 4


def told(v: int | str) -> int:  # the call is tested, then the test narrows
    if is_short(v):
        return len(v)
    return v + 1


def main() -> None:
    print(assigned(1, True), assigned("x", False), never(None), filled(None), filled(2), made(4), until_none("abc"))
    print(containers(None, None, None), grown([1]))
    print(of_family(3), Oak(4).n, told("abc"), told(6))


main()
