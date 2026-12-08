"""A local narrowed by `is not None` (or isinstance()) that a nested function sets to None through
`nonlocal` (Python's typing does not see the call): read again where it is used, so that an
attribute read is CPython's AttributeError, catchable."""


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Big(Node):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.w = v * 2


def none_again() -> None:
    n: Node | None = Node(1)

    def clear() -> None:
        nonlocal n
        n = None

    if n is not None:
        print(n.v)
        clear()
        try:
            print(n.v)
        except AttributeError as e:
            print("AttributeError:", e)


def subclass_again() -> None:
    m: Node | None = Big(2)

    def clear() -> None:
        nonlocal m
        m = None

    if isinstance(m, Big):
        print(m.w)
        clear()
        try:
            print(m.w)
        except AttributeError as e:
            print("AttributeError:", e)


def union_again() -> None:
    u: int | str = 3

    def change() -> None:
        nonlocal u
        u = "three"

    if isinstance(u, int):
        print(u + 1)
        change()
    print(u)


def main() -> None:
    none_again()
    subclass_again()
    union_again()


if __name__ == "__main__":
    main()
