"""Generic classes (class Box[T]): fields and methods in the type parameters, instances
annotated Box[int] or inferred from the constructor's arguments, a generic dataclass, a
generic class of two parameters, generic functions taking instances, a generic method of a
generic class, a frozen generic dataclass. The last call pops an empty stack (IndexError)."""
from collections.abc import Callable
from dataclasses import dataclass


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item
        self.history: list[T] = [item]

    def get(self) -> T:
        return self.item

    def put(self, item: T) -> None:
        self.item = item
        self.history.append(item)

    def apply(self, f: Callable[[T], T]) -> None:
        self.put(f(self.item))

    def pair_with[U](self, other: U) -> tuple[T, U]:
        return (self.item, other)

    def copy(self) -> "Box[T]":
        return Box(self.item)


class Stack[T]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def push(self, x: T) -> None:
        self.items.append(x)

    def pop(self) -> T:
        return self.items.pop()

    def size(self) -> int:
        return len(self.items)


@dataclass
class Pair[K, V]:
    key: K
    value: V
    count: int = 0


@dataclass
class Unit:
    name: str


def unbox[T](b: Box[T]) -> T:
    return b.get()


def fill[T](s: Stack[T], xs: list[T]) -> Stack[T]:
    for x in xs:
        s.push(x)
    return s


def main() -> None:
    b = Box(3)
    b.put(4)
    b.apply(lambda x: x * 10)
    print(b.get(), b.history, unbox(b))
    s: Box[str] = Box("hi")
    s.put(s.get() + "!")
    print(s.get(), s.history, s.pair_with(2.5), b.pair_with("z"))
    c = b.copy()
    c.put(1)
    print(b.get(), c.get())
    u = Box(Unit("orc"))
    print(u.get().name, u.get())
    st: Stack[float] = Stack()
    st.push(1.5)
    st.push(2.5)
    print(st.size(), st.pop(), st.size())
    ints = fill(Stack[int](), [1, 2, 3])
    print(ints.pop(), ints.items)
    p = Pair("a", 1)
    q: Pair[str, list[int]] = Pair("xs", [1, 2], 5)
    q.value.append(3)
    print(p, q, p.key, q.value, q.count)
    print(Tagged[int](3).tag.s)
    mark = Mark[str](3)
    print(mark, mark.same("a"), Mark[float](4).same(1.5))
    empty: Stack[str] = Stack()
    print(empty.pop())


class Tagged[T]:
    # __init__ constructs a class defined later, whose fields are inferred in the middle of
    # this body: T stays in scope after it
    def __init__(self, v: T) -> None:
        self.tag = Tag("x")
        self.v: T = v


class Tag:
    def __init__(self, s: str) -> None:
        self.s = s


# a frozen generic dataclass of value fields: a value struct template
@dataclass(frozen=True)
class Mark[T]:
    n: int

    def same(self, x: T) -> T:
        return x


if __name__ == "__main__":
    main()
