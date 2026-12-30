"""A module variable that a test in a function narrows, whether or not that function may assign it: a read after the
test is checked again where a call, or the module's top between a generator's steps, may have changed it."""

from collections.abc import Iterator


class Node:
    def __init__(self, name: str) -> None:
        self.name = name


current: Node | None = None
limit: int | None = None
value: int | str = 1


def label() -> str:
    if current is None:
        return "nobody"
    return current.name


def short() -> str:
    return current.name if current is not None else "-"


def size(n: int) -> int:
    if limit is not None and n > limit:
        return limit
    return n


def kind() -> str:
    if isinstance(value, int):
        return f"int {value + 1}"
    return "str " + value


def put(node: Node | None) -> None:
    global current
    current = node


def after_call() -> str:
    if current is None:
        return "nobody"
    before = current.name
    put(None)
    try:
        return before + current.name
    except AttributeError as e:
        return f"{before}, then {e}"


def steps() -> Iterator[str]:
    if limit is None:
        yield "no limit"
        return
    yield f"limit {limit}"
    yield "changed" if limit is None else f"still {limit + 1}"


print(label(), short(), size(9), kind(), list(steps()))
current = Node("kim")
limit = 5
value = "v"
print(label(), short(), size(9), size(2), kind())
walk = steps()
print(next(walk))
limit = None
print(next(walk))
print(after_call(), label())
