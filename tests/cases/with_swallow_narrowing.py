"""What a `with` body narrows holds after it only where its __exit__ cannot swallow the exception
that left the body before the narrowing was done."""
from types import TracebackType


class Guard:
    def __init__(self, quiet: bool) -> None:
        self.quiet = quiet

    def __enter__(self) -> "Guard":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> bool:
        return self.quiet


class Node:
    def __init__(self, n: int | None) -> None:
        self.n = n


def raised(v: int | None) -> None:
    with Guard(True):
        if v is None:
            raise ValueError("none")
        print("in", v + 1)
    if isinstance(v, int):
        print("int", v)
    else:
        print("none", v)


def asserted(v: int | None) -> str:
    with Guard(True), Guard(False):
        assert v is not None
    return "none" if v is None else str(v)


def field(x: Node) -> str:
    with Guard(True):
        if x.n is None:
            raise ValueError("field")
    return "none" if x.n is None else str(x.n)


raised(None)
raised(3)
print(asserted(None), asserted(4), field(Node(None)), field(Node(5)))
