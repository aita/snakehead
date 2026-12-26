# The None test of a field, and which reads after it are tested again: those that something may have changed meanwhile raise where
# they must, and the others give the value.
from collections.abc import Iterator


class Box:
    def __init__(self) -> None:
        self.items: list[int] | None = None
        self.name: str | None = None
        self.next: Box | None = None

    def clear(self) -> None:
        self.items = None
        self.next = None

    def add(self, x: int) -> int:
        if self.items is None:
            self.items = [x]
        else:
            self.items.append(x)
            if len(self.items) > 3:
                self.items = self.items[1:]
                self.items.append(len(self.items))
        return len(self.items) + self.items[0]

    def total(self) -> int:
        if self.items is None:
            return 0
        n = 0
        for i in range(len(self.items)):
            n += self.items[i]
        while len(self.items) > 5:
            self.items.pop()
        return n

    def chain(self) -> int:
        if self.next is None or self.next.items is None:
            return -1
        return len(self.next.items) + (0 if self.next.name is None else len(self.next.name))

    def both(self) -> str:
        return self.name + self.name if self.name is not None and len(self.name) < 5 else "-"




b = Box()
print([b.add(i) for i in range(6)], b.total(), b.chain(), b.both())
b.name = "ab"
b.next = b
print(b.chain(), b.both())


def drop(b: Box) -> None:
    b.items = None


def after_call(b: Box) -> int:
    if b.items is not None:
        n = len(b.items)
        b.clear()
        try:
            return n + len(b.items)
        except TypeError as e:
            print("TypeError")
            return -n
    return 0


def by_other(a: Box, b: Box) -> int:
    # (a and b may be one object)
    if a.items is not None:
        drop(b)
        try:
            return len(a.items)
        except TypeError:
            print("TypeError")
            return -1
    return 0


def walk(b: Box) -> Iterator[int]:
    if b.items is not None:
        yield len(b.items)
        try:
            yield len(b.items)
        except TypeError:
            print("TypeError")
            yield -1


def nested(b: Box) -> int:
    def lose() -> None:
        b.items = None

    if b.items is not None:
        n = len(b.items)
        lose()
        try:
            return n + len(b.items)
        except TypeError:
            print("TypeError")
            return -n
    return 0


def in_loop(b: Box) -> int:
    n = 0
    if b.items is not None:
        for i in range(3):
            try:
                n += len(b.items)
            except TypeError:
                print("TypeError", i)
            if i == 1:
                drop(b)
    return n


def by_except(b: Box, x: int) -> int:
    if b.items is not None:
        try:
            if x == 0:
                drop(b)
            return 10 // x + len(b.items)
        except ZeroDivisionError:
            try:
                return len(b.items)
            except TypeError:
                print("TypeError")
                return -1
    return 0


class Loud:
    def __init__(self, b: Box) -> None:
        self.b = b

    def __eq__(self, other: object) -> bool:
        self.b.items = None
        return True

    def __len__(self) -> int:
        self.b.items = None
        return 1

    def __str__(self) -> str:
        self.b.items = None
        return "loud"


def by_operator(b: Box, k: int) -> int:
    x = Loud(b)
    if b.items is not None:
        n = len(b.items)
        if k == 0:
            n += x == x
        elif k == 1:
            n += 1 if x else 0
        elif k == 2:
            n += len(f"{x}")
        elif k == 3:
            n += [x].count(Loud(b))
        try:
            return n + len(b.items)
        except TypeError:
            print("TypeError", k)
            return -n
    return 0


def full() -> Box:
    b = Box()
    b.items = [1, 2, 3]
    return b


print(after_call(full()), nested(full()), in_loop(full()), by_except(full(), 0), by_except(full(), 2))
f = full()
print(by_other(f, f), by_other(full(), full()))
f = full()
for x in walk(f):
    print(x)
    f.items = None
print([by_operator(full(), k) for k in range(5)])
