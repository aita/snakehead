# error: 28:16: show is claimed @noraise (line 25), but this may raise IndexError
# f"{x}" runs the default __format__, which runs the default __str__, which runs __repr__: what
# Evil.__repr__ raises reaches show through all three.
from collections import deque

from snakehead.pragma import noraise


class Evil:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __repr__(self) -> str:
        return str(self.xs[3])


class Node:
    def __init__(self) -> None:
        self.kids: deque[Evil] = deque()

    def __repr__(self) -> str:
        return f"Node({self.kids})"


@noraise
def show(n: Node) -> str:
    try:
        return repr(n)
    except ValueError as e:
        return "value"


def main() -> None:
    n = Node()
    n.kids.append(Evil([1]))
    try:
        print(show(n))
    except IndexError as e:
        print("escaped", e)
    print("end")


main()
