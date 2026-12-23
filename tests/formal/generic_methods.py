# Methods of generic classes, each checked once with the class's type parameters abstract: in its
# body Box[T] is a class of its own, whichever class of the program has the fields in an
# instance. A method that names an instance of a larger type is checked per instance: every
# method of a class's instance is one for the slice, so that these have no end.


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x
        self.n = 0

    def swap(self, x: T) -> T:
        old = self.x
        self.x = x
        self.n += 1
        return old

    def both(self, o: "Box[T]") -> list[T]:
        return [self.swap(o.x), o.get()]

    def get(self) -> T:
        return self.x

    def wrap(self) -> "Box[list[T]]":
        return Box([self.x])

    def of[U](self, y: U) -> "Box[U]":
        return Box(y)


class Node[T]:
    def __init__(self, x: T, next: "Node[T] | None") -> None:
        self.x = x
        self.next = next

    def last(self) -> T:
        n = self
        while n.next is not None:
            n = n.next
        return n.x


def open_[T](b: Box[T]) -> T:
    return b.get()


def renew[T](x: T) -> T:
    return open_(Box(x))


def main() -> None:
    a = Box(1)
    b = Box("x")
    print(a.swap(2), b.swap("y"), a.both(Box(5)), a.wrap().get(), a.of("k").get(), a.n)
    print(Node(1, Node(2, None)).last(), renew(3), renew("r"))


main()
