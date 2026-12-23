"""Below an instance of a generic class: locals and parameters named as inherited members, fields
read in __init__ after super().__init__(), methods and __enter__ that give Self, and such objects as
arguments of generic functions."""
from types import TracebackType
from typing import Self


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item
        self.items: list[T] = [item]

    def size(self) -> int:
        return len(self.items)

    def me(self) -> Self:
        return self

    def when(self, k: bool) -> Self | None:
        return self if k else None

    def __enter__(self) -> Self:
        return self

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        self.items.clear()


class IntBox(Box[int]):
    def set(self, item: int) -> int:
        self.item = item
        size = self.size()
        return size

    def add(self, x: int) -> int:
        items = self.items
        items.append(x)
        return len(items)


class Late(Box[int]):
    def __init__(self) -> None:
        super().__init__(1)
        self.next = self.item + 1
        self.after = self.next + len(self.items)


class Below[U](Box[U]):
    def get(self) -> U:
        return self.me().item

    def again(self) -> Self:
        return self.me()

    def set(self, item: U) -> None:
        self.item = item


class Text(Below[str]):
    pass


class Pair[A, B](Box[B]):
    def __init__(self, a: A, b: B) -> None:
        super().__init__(b)
        self.a = a


def swap_in[T](c: Box[T], x: T) -> T:
    old = c.item
    c.item = x
    return old


def first[T](cs: list[Box[T]]) -> T:
    return cs[0].item


def value_or[T](c: Box[T] | None, d: T) -> T:
    return c.item if c is not None else d


b = IntBox(1)
print(b.set(5), b.item, b.add(3), b.items)
late = Late()
print(late.next, late.after)

print(Below(1).me().item, Below("a").me().get(), Text("z").me().again().me().item)
t = Text("q")
t.set("r")
print(t.get())
maybe = Below(2).when(True)
if maybe is not None:
    print(maybe.get(), Below(2).when(False) is None)
with Below(5) as w:
    print(w.get(), w.items)
print(w.items)
with Text("in") as tw:
    print(tw.again().get())


def held() -> int:
    with IntBox(8) as ib:
        return ib.set(9) + ib.item


print(held())

print(swap_in(IntBox(1), 2), swap_in(Pair("a", 2.5), 1.5), value_or(IntBox(3), 4))
boxes: list[Box[int]] = [IntBox(7)]
print(first(boxes))
