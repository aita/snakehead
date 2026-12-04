"""A generic function's parameter that is a union with None of a type variable or of a list of
it (T | None, list[T] | None): the argument binds the member that is not None, None binds
nothing, and an argument that is itself a union with None binds its other members. A
type parameter bound to a union (int | str, int | None) makes T | None one flat union.
"""


def opt[T](x: T | None, d: T) -> T:
    if x is None:
        return d
    return x


def lst[T](xs: list[T] | None, d: T) -> T:
    if xs is None or not xs:
        return d
    return xs[0]


def maybe(n: int) -> int | None:
    if n > 2:
        return n * 10
    return None


def first[T](x: T | None) -> T | None:
    return x


def later[T](d: T, x: T | None) -> T:
    if x is None:
        return d
    return x


def is_or_s(n: int) -> int | str:
    if n > 1:
        return n
    return "a"


def is_s_or_none(n: int) -> int | str | None:
    if n > 2:
        return n
    if n > 0:
        return "s"
    return None


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


def maybe_node(n: int) -> Node | None:
    if n > 2:
        return Node(n)
    return None


def node_text(n: Node | None) -> str:
    if n is None:
        return "none"
    return "node " + str(n.v)


def main() -> None:
    print(opt(3, 4))
    print(opt(None, "z"))
    print(opt("a", "b"))
    print(opt(maybe(5), 7), opt(maybe(1), 7))
    print(lst([5], 0))
    print(lst(None, 1.5))
    empty: list[str] = []
    print(lst(empty, "empty"))
    words: list[str] | None = ["x", "y"]
    print(lst(words, "none"))
    print(opt(is_or_s(2), is_or_s(1)), opt(is_or_s(0), is_or_s(5)))
    print(first(is_or_s(2)), first(is_or_s(0)))
    print(later(maybe(1), maybe(5)), later(maybe(1), maybe(0)))
    print(node_text(later(maybe_node(1), maybe_node(5))), node_text(later(maybe_node(4), maybe_node(0))))
    print(node_text(first(maybe_node(3))), node_text(first(maybe_node(0))))
    print(opt(is_s_or_none(3), 0), opt(is_s_or_none(1), 0), opt(is_s_or_none(0), "d"))


if __name__ == "__main__":
    main()
