"""A constrained generic class's methods keep what their locals hold while a collection runs in what
they call."""


class Node:
    def __init__(self, text: str, next: "Node | None") -> None:
        self.text = text
        self.next = next


def churn(n: int) -> int:
    kept: list[Node] = []
    for i in range(n):
        kept.append(Node("n" + str(i), None))
    return len(kept)


class Joiner[T: (str, bytes)]:
    def __init__(self, sep: T) -> None:
        self.sep: T = sep

    def parts(self, x: T, k: int) -> tuple[list[T], Node]:
        out: list[T] = []
        chain = Node("first", None)
        for i in range(k):
            chain = Node("link" + str(i), chain)
            out.append(x + self.sep)
            churn(20)
        return out, chain

    def length(self, x: T, k: int) -> int:
        out, chain = self.parts(x, k)
        churn(20)
        n = 0
        node: Node | None = chain
        while node is not None:
            n += len(node.text)
            node = node.next
        return n + sum([len(y) for y in out])


def main() -> None:
    print(Joiner("-").length("abc", 12))
    print(Joiner(b"-").length(b"abc", 12))


if __name__ == "__main__":
    main()
