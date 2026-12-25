class Node:
    def __init__(self, v: int, next: "Node | None") -> None:
        self.v = v
        self.next = next


def total(w: Node | None) -> int:
    n = 0
    while w is not None:
        n += w.v
        w = w.next
    return n


def last(w: Node | None, name: str | None, k: int | None) -> str:
    if w is not None and w.next is not None:
        return last(w.next, name, k)
    if name is not None and k is not None and 0 < k < 10:
        return name * k
    if not name:
        return "none"
    a, b = name, k or 1
    return a if w is None else f"{a}{b}"


def find(d: dict[str, list[int]], key: str) -> int | None:
    xs = d.get(key)
    if xs is None or len(xs) == 0:
        return None
    return xs[-1]


print(total(Node(1, Node(2, None))), last(Node(1, None), "x", 3), find({"a": [1, 2]}, "a"))
