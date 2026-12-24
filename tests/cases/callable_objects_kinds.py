"""Objects with a __call__: abstract, generic and generator ones, given to a generic function, and bound."""
from typing import Callable, Iterator
from abc import ABC, abstractmethod
class Op(ABC):
    @abstractmethod
    def __call__(self, a: int, b: int) -> int: ...
class Plus(Op):
    def __call__(self, a: int, b: int) -> int:
        return a + b
class Times(Op):
    def __call__(self, a: int, b: int) -> int:
        return a * b
class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v
    def __call__(self) -> T:
        return self.v
    def get(self) -> T:
        return self.v
class Gen:
    def __call__(self, n: int) -> Iterator[int]:
        yield n
        yield n + 1
def each[T, R](f: Callable[[T], R], xs: list[T]) -> list[R]:
    return [f(x) for x in xs]
class Dbl:
    def __call__(self, x: int) -> str:
        return str(x * 2)
    def items(self) -> Iterator[int]:
        yield 1
class E1(Exception):
    def why(self) -> str:
        return "e1"
class E2(Exception):
    def why(self) -> str:
        return "e2"
class Prop:
    @property
    def w(self) -> int:
        return 3
    def items(self) -> Iterator[int]:
        yield 2
def g(x: Dbl | Prop) -> None:
    for i in x.items():
        print(i)
    print([i for i in x.items()], sum(x.items()))
def main() -> None:
    ops: dict[str, Op] = {"+": Plus(), "*": Times()}
    for k, op in ops.items():
        print(k, op(3, 4), ops[k](5, 6))
    print(Box(3)(), Box("a")(), Box([1])())
    print(list(Gen()(4)))
    print(each(Dbl(), [1, 2]))
    g(Dbl()); g(Prop())
    b: Box[int] | Dbl = Box(4)
    if not isinstance(b, Dbl):
        print(b())
    d = Dbl()
    f: Callable[[int], str] = d
    fs: Callable[[int], str] | None = d
    if fs is not None:
        print(f(1), fs(2))
    h = Dbl().__call__
    print(h(3))
main()
