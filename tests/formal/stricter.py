# A handler keeps the narrowing of the locals the try body does not assign, as mypy's: n.value in
# the handler is accepted. (The verified checker was stricter once: a handler knew nothing.)
from dataclasses import dataclass


@dataclass
class Node:
    value: int
    next: "Node | None"


def g(n: Node | None) -> int:
    if n is not None:
        try:
            return n.value
        except Exception:
            return n.value
    return 0


def main() -> None:
    print(g(Node(1, None)))


main()
