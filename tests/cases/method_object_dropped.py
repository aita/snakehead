"""A method whose object nothing else holds while it runs: its fields are read after collections."""


class Holder:
    def __init__(self) -> None:
        self.node: Node | None = None


class Node:
    def __init__(self, holder: Holder, name: str) -> None:
        self.holder = holder
        self.name = name + "!"
        self.items = [1, 2, 3]

    def leave(self) -> str:
        self.holder.node = None
        junk = [[i] for i in range(50)]
        more = [str(i) + self.name for i in range(3)]
        return f"{len(junk)} {more} {self.items}"

    def twice(self) -> int:
        a = self.grown(1)
        b = self.grown(a)
        return a + b + len(self.items)

    def grown(self, k: int) -> int:
        self.items = self.items + [k] * 3
        return len(self.items)


def main() -> None:
    h = Holder()
    h.node = Node(h, "a")
    print(h.node.leave())
    print(Node(h, "b").leave(), Node(h, "c").twice(), Node(h, "d").twice())


main()
