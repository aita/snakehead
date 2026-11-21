"""Locals: where each is declared, and narrowing of `T | None`.

- declared at its first assignment when every use is in that block;
- declared before an if chain that assigns it in every branch;
- tuples returned as std::pair and unpacked by a structured binding;
- a loop variable used after its loop;
- `x is not None` narrows x in the if and in a while.
"""


class Node:
    def __init__(self, value: int) -> None:
        self.value = value
        self.next: Node | None = None


def sign(x: int) -> str:
    if x < 0:
        word = "negative"
    elif x == 0:
        word = "zero"
    else:
        word = "positive"
    return word


def bounds(xs: list[int]) -> tuple[int, int]:
    lo = xs[0]
    hi = xs[0]
    for x in xs:
        if x < lo:
            lo = x
        if x > hi:
            hi = x
    return lo, hi


def last_even(xs: list[int]) -> int:
    x = -1
    for x in xs:
        if x % 2 == 0:
            break
    return x


def chain(n: int) -> Node:
    head = Node(0)
    cur = head
    for i in range(1, n):
        nxt = Node(i)
        cur.next = nxt
        cur = nxt
    return head


def total(node: Node | None) -> int:
    s = 0
    while node is not None:
        s += node.value
        node = node.next
    return s


def first_value(node: Node | None) -> int:
    if node is not None:
        return node.value
    return -1


def main() -> None:
    print(sign(-3), sign(0), sign(8))
    lo, hi = bounds([4, -2, 9, 0])
    print(lo, hi, last_even([1, 3, 4, 5]))
    print(total(chain(5)), total(None), first_value(None), first_value(chain(2)))


if __name__ == "__main__":
    main()
