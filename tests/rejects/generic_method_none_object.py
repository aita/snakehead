# error: 20:9: this call of first binds T to Node, which its parameter x
# A generic method's T | None with T bound to an object (the argument is a Node | None).
class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def first[T](self, x: T | None) -> T | None:
        return x


def mk(n: int) -> Node | None:
    if n > 1:
        return Node(n)
    return None


def main() -> None:
    r = Box().first(mk(3))
    print(r is None)


if __name__ == "__main__":
    main()
