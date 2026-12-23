"""Classes deriving from an instance of a generic class: inherited fields and methods in the base's
type arguments, overrides called through the base, super(), generic classes below generic ones."""
from typing import Self


class Box[T]:
    cap = 4
    tags = ["box"]

    def __init__(self, item: T) -> None:
        self.item = item
        self.log: list[T] = [item]

    def get(self) -> T:
        return self.item

    def put(self, item: T) -> None:
        self.item = item
        self.log.append(item)

    def swap(self, other: "Box[T]") -> None:
        mine = self.item
        self.put(other.get())
        other.put(mine)

    def with_item(self, item: T) -> Self:
        self.put(item)
        return self

    @property
    def size(self) -> int:
        return len(self.log)

    @staticmethod
    def kind() -> str:
        return "box"

    def show(self) -> str:
        return f"{type(self).__name__}:{self.kind()}:{self.size}"

    @classmethod
    def info(cls) -> str:
        return f"{cls.__name__} {cls.cap} {cls.tags} {cls.kind()}"

    def is_int(self) -> bool:
        return type(self) is IntBox

    def same(self) -> "Box[T]":
        return self


class IntBox(Box[int]):
    cap = 5
    tags = ["int", "box"]

    def double(self) -> int:
        self.item *= 2
        self.item += 1
        return self.item + self.get()

    def put(self, item: int) -> None:
        super().put(item + 100)

    @staticmethod
    def kind() -> str:
        return "int box"


class Named(Box[str]):
    def __init__(self, name: str, n: int) -> None:
        super().__init__(name * n)
        self.n = n

    def get(self) -> str:
        return "<" + super().get() + ">"


class Deep(IntBox):
    def get(self) -> int:
        return -self.item


class Stack[T](Box[T]):
    """a generic class below a generic one"""

    def __init__(self, item: T, limit: int = 3) -> None:
        super().__init__(item)
        self.limit = limit

    def push(self, item: T) -> bool:
        if self.size >= self.limit:
            return False
        self.put(item)
        return True

    def all(self) -> list[T]:
        return self.log


class Pairs[K, V](Box[tuple[K, V]]):
    def key(self) -> K:
        return self.item[0]

    def value(self) -> V:
        return self.get()[1]


class Lists[U](Stack[list[U]]):
    def first(self) -> U:
        return self.item[0]


class Words(Lists[str]):
    def join(self) -> str:
        return " ".join(self.item)


class Item:
    def __init__(self, w: int) -> None:
        self.w = w


class ItemBox(Box[Item]):
    def weight(self) -> int:
        return self.item.w + sum([i.w for i in self.log])


class Fault[T](Exception):
    def __init__(self, value: T) -> None:
        super().__init__("fault")
        self.value = value


class IntFault(Fault[int]):
    pass


def total(boxes: list[Box[int]]) -> int:
    n = 0
    for b in boxes:
        n += b.get()
    return n


def first[T](b: Box[T]) -> T:
    return b.get()


def main() -> None:
    b = IntBox(4)
    print(b.get(), b.item + 1, b.double(), b.size, b.show())
    b.put(5)
    print(b.log, b.with_item(6).double(), b.show())
    boxes: list[Box[int]] = [Box(1), b, Deep(7)]
    for x in boxes:
        x.put(10)
        print(x.show(), x.get(), isinstance(x, IntBox), type(x) is Deep)
    print(total(boxes), first(boxes[2]))
    boxes[0].swap(b)
    print(boxes[0].get(), b.get())
    n = Named("ab", 2)
    print(n.get(), n.item, n.n, n.show(), Named.kind(), IntBox.kind())
    s = Stack("a")
    print(s.push("b"), s.push("c"), s.push("d"), s.all(), s.limit, s.show())
    t: Stack[int] = Stack(1, limit=9)
    print(t.push(2), t.all(), sum(t.log))
    p = Pairs(("k", 2.5))
    print(p.key() + "!", p.value() * 2, p.show())
    w = Words(["x", "y"])
    w.push(["p", "q", "r"])
    print(w.first(), w.join(), w.all(), w.limit)
    print(ItemBox(Item(3)).weight())
    print(IntBox.info(), IntBox(1).info(), Box("a").info(), Deep(1).cap, Named("a", 1).tags)
    print([x.is_int() for x in boxes], IntBox(2).same().get(), Deep(3).same().show())
    try:
        raise IntFault(41)
    except IntFault as e:
        print(e, e.value + 1)


if __name__ == "__main__":
    main()
