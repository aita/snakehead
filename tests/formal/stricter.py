# The verified checker is stricter than the compiler here: a handler starts knowing no
# narrowing, so n.value in the handler is rejected (mypy accepts it: the body does not assign n).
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
