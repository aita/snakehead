# A field read as not None, whose place is given another value while the operands after it are evaluated
class Box:
    def __init__(self) -> None:
        self.items: list[int] | None = [1, 2, 3]
        self.name: str | None = "ab"
        self.next: Box | None = None
        self.n = 1

    def swap(self) -> int:
        self.items = [10, 20, 30]
        self.name = "xyz"
        self.next = Box2()
        return 1

    def appended(self) -> str:
        if self.items is None:
            return "-"
        old = self.items
        self.items.append(self.swap())
        return f"{old} {self.items}"

    def read(self) -> int:
        if self.items is None:
            return -1
        return self.items[self.swap()]

    def stored(self) -> str:
        if self.items is None:
            return "-"
        old = self.items
        self.items[self.swap()] = 5
        return f"{old} {self.items}"

    def added(self) -> int:
        if self.items is None:
            return -1
        return len(self.items) + self.items[0] * self.swap() + len([0] * self.swap())

    def text(self) -> str:
        if self.name is None:
            return "-"
        return self.name + "!" * self.swap()

    def compared(self) -> bool:
        return self.name is not None and self.name == "ab" * self.swap()

    def tuple_(self) -> tuple[str, int, str]:
        if self.name is None:
            return ("", 0, "")
        return (self.name, self.swap(), "z")

    def of_next(self) -> int:
        if self.next is None:
            return -1
        return self.next.n + self.swap()

    def set_next(self) -> int:
        if self.next is None:
            return -1
        old = self.next
        self.next.n = self.swap() + 6
        return old.n

    def given(self) -> str:
        if self.items is None or self.name is None:
            return "-"
        return both(self.items, self.name, self.swap())

    def aug(self) -> str:
        if self.items is None:
            return "-"
        old = self.items
        self.items[0] += self.swap()
        return f"{old} {self.items}"


class Box2(Box):
    pass


def both(xs: list[int], name: str, n: int) -> str:
    return f"{xs} {name} {n}"


def box() -> Box:
    b = Box()
    b.next = Box()
    return b


print(box().appended(), box().read(), box().stored(), box().added(), box().text(), box().compared(), box().tuple_())
print(box().of_next(), box().set_next(), box().given(), box().aug())
