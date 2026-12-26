"""A module variable whose type is written alone, `x: T`, and which a later statement of the module's top assigns."""

from contextlib import nullcontext


class Node:
    def __init__(self, name: str) -> None:
        self.name = name


size: int
current: "Node | None"
ratio: float
cache: dict[str, list[int]]
mode: str
left: int
right: str
opened: int

if len("abc") > 5:
    size = 1
else:
    size = 2
current = None
ratio = 2.0
try:
    cache = {"a": [int("7")]}
except ValueError:
    cache = {}
for i in range(2):
    mode = f"mode {i}"
mode = "last"
left, right = 1, "s"
with nullcontext(3) as opened:
    print(opened)


def label() -> str:
    if current is None:
        return "nobody"
    return current.name


def add(key: str, n: int) -> None:
    cache.setdefault(key, []).append(n)


def grow() -> None:
    global size
    size += 1


print(size, label(), ratio / 4, cache, mode, left, right, opened)
current = Node("kim")
add("a", 2)
add("b", 3)
grow()
print(size, label(), cache)
