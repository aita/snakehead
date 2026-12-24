"""`if x:` and the like of an optional narrow it wherever `is not None` does; `x or y` whose value
goes back into one of its operands."""


class Node:
    def __init__(self, name: str, next: "Node | None") -> None:
        self.name = name
        self.next = next


def give(s: str | None) -> str | None:
    print("give", s)
    return s


def names(n: Node | None) -> list[str]:
    out: list[str] = []
    while n:
        out.append(n.name)
        n = n.next
    return out


def second(n: Node | None) -> str:
    if n and n.next and n.next.name:
        return n.next.name
    return "none"


def text(s: str | None) -> str:
    assert s
    return s.upper()


def size(s: str | None) -> int:
    return len(s) if s else -1


def early(s: str | None, k: int | None) -> int:
    if not s or not k:
        return 0
    return len(s) * k


def picked(xs: list[str | None]) -> list[str]:
    return [x.upper() for x in xs if x]


def main() -> None:
    n = Node("a", Node("b", None))
    print(names(n), names(None), second(n), second(n.next), second(None))
    print(text("x"), size("abc"), size(None), size(""), early("ab", 3), early("", 3), early("ab", None))
    try:
        text("")
    except AssertionError:
        print("assert")
    print(picked(["a", None, "", "b"]))
    r = "old"
    r = give(None) or r
    r = give("new") or r
    print(r)
    k = 3
    k = k and k - 1
    k = 0 or k
    print(k)
    last: str | None = "z"
    last = last and give(last + "!")
    print(last)


if __name__ == "__main__":
    main()
