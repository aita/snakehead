"""`object` as an annotation is the Any-like top type (SPEC.md 8.1 item 30): parameters, variables,
type arguments and returns, narrowed with isinstance."""
from typing import Any


class N:
    def __enter__(self) -> int:
        return 1

    def __exit__(self, et: type[BaseException] | None, ev: BaseException | None, tb: object) -> None:
        pass


def f(x: object) -> str:
    if isinstance(x, int):
        return "int " + str(x + 1)
    if isinstance(x, str):
        return "str " + x
    return "other"


def g(xs: list[object]) -> int:
    return len(xs)


def h(a: Any) -> object:
    return a


y: object = 3
with N() as n:
    print(n)
print(f(1), f("a"), f(1.5), g([1, "b"]), f(h(4)), f(y))
