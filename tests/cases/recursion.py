"""Recursion: functions and methods on a cycle of the call graph count their
depth (snakehead::recursion_guard), others pay nothing."""


class Tree:
    def __init__(self, depth: int) -> None:
        self.depth = depth
        self.left: Tree | None = None
        self.right: Tree | None = None

    def size(self) -> int:
        n = 1
        left = self.left
        if left is not None:
            n += left.size()
        right = self.right
        if right is not None:
            n += right.size()
        return n


def build(depth: int) -> Tree:
    t = Tree(depth)
    if depth > 0:
        t.left = build(depth - 1)
        t.right = build(depth - 1)
    return t


def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


def is_even(n: int) -> bool:
    if n == 0:
        return True
    return is_odd(n - 1)


def is_odd(n: int) -> bool:
    if n == 0:
        return False
    return is_even(n - 1)


def square(n: int) -> int:
    return n * n


def main() -> None:
    print(fib(20), is_even(10), is_odd(7), square(9))
    print(build(6).size())


if __name__ == "__main__":
    main()
