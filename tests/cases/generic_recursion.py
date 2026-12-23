# Generic functions on a cycle of calls whose instances are finitely many: type parameters
# passed on or swapped, a fixed type in place of one, a larger type off the cycle; and one
# whose instances would have no end, which nothing calls.
from collections.abc import Callable


def swap[A, B](a: A, b: B, n: int) -> int:
    if n == 0:
        return size([a]) + 2 * size([b, b])
    return swap(b, a, n - 1) + 1


def fixed[A](a: A, n: int) -> str:
    if n == 0:
        return str(n)
    return "." + fixed([1], n - 1)


def larger[T](x: T, n: int) -> int:
    if n == 0:
        return size([x, x])
    return larger(x, n - 1)


def size[T](xs: list[T]) -> int:
    if not xs:
        return 0
    return 1 + size(xs[1:])


def even[T](x: T, n: int) -> bool:
    if n == 0:
        return True
    return odd(x, n - 1)


def odd[T](x: T, n: int) -> bool:
    if n == 0:
        return False
    return even(x, n - 1)


def never[T](x: T, n: int) -> int:
    if n == 0:
        return 0
    return never([x], n - 1)


def apply[T](f: Callable[[T], T], x: T, n: int) -> T:
    def again(y: T, k: int) -> T:
        if k == 0:
            return y
        return again(f(y), k - 1)

    return again(x, n)


class Node[T]:
    def __init__(self, x: T, next: "Node[T] | None") -> None:
        self.x = x
        self.next = next

    def count(self) -> int:
        if self.next is None:
            return 1
        return 1 + self.next.count()

    def wrap(self) -> "Node[list[T]]":
        return Node([self.x], None)

    def of[U](self, y: U) -> "Node[tuple[T, U]]":
        return Node((self.x, y), None)


def main() -> None:
    print(swap(1, "a", 3), swap(1, "a", 4), fixed("x", 3), larger(1.5, 2))
    print(even("e", 4), odd(1, 4), apply(lambda v: v * 2, 3, 4))
    n = Node(1, Node(2, None))
    print(n.count(), n.wrap().wrap().x, n.of("y").of(2.5).x)


main()
