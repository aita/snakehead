"""The fields that __init__ assigns below its top level, on every path: an if's branches, a try and its handler, the
cases of a match, a with, a loop's else, on either side of super().__init__(). A field that a path leaves by a `return`
may be unset (AttributeError, as in CPython), and vars() lists the fields in the order the path taken assigned them."""


class Tag:
    def __init__(self, label: str | None) -> None:
        if label is None:
            self.label = "?"
        else:
            self.label = label


class Parsed:
    def __init__(self, text: str) -> None:
        self.text = text
        try:
            self.value = int(text)
        except ValueError:
            self.value = -1
        if self.value > 100:
            raise ValueError("too large")
        elif self.value > 10:
            self.size: str = "big"
            self.show()
        elif self.value >= 0:
            self.size = "small"
        else:
            self.size = "none"

    def show(self) -> None:
        print("show", self.text, self.value, self.size)


class Swapped:
    def __init__(self, flip: bool) -> None:
        if flip:
            self.a = 1
            self.b = 2
        else:
            self.b = 3
            self.a = 4
        self.c = 5


class Early:
    def __init__(self, n: int) -> None:
        if n > 0:
            self.n = n
            return
        else:
            self.n = 0
        self.rest = 7


def attrs(o: Swapped) -> str:
    return ",".join([k for k in vars(o)])


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.hook()

    def hook(self) -> None:
        print("base hook")


class Child(Base):
    def __init__(self, n: int, name: str | None) -> None:
        if name is not None:
            super().__init__(n)
            self.name = name
        else:
            self.name = "none"
            super().__init__(n + 1)

    def hook(self) -> None:
        try:
            print("child hook", self.name)
        except AttributeError as e:
            print(e)


class Kind:
    def __init__(self, v: int | str | None) -> None:
        match v:
            case int():
                self.kind = "int"
                self.v = str(v)
            case str():
                self.kind = "str"
                self.v = v
            case None:
                self.kind = "none"
                self.v = ""
        self.tail = [self.v]


class Quiet:
    def __enter__(self) -> None:
        print("enter")

    def __exit__(self, kind: object, exc: object, tb: object) -> None:
        print("exit")


class Scan:
    def __init__(self, xs: list[int]) -> None:
        with Quiet():
            self.first = xs[0]
        while True:
            self.last = xs.pop()
            if self.last < 10:
                break
        for x in xs:
            if x == 3:
                self.found = True
                break
        else:
            self.found = False


class Either[T]:
    def __init__(self, a: T | None, b: T) -> None:
        if a is None:
            self.v = b
        else:
            self.v = a


class Pair:
    def __init__(self, p: tuple[int, int] | None) -> None:
        if p is not None:
            self.a, self.b = p
        else:
            self.a = self.b = 0
        self.a += 1


print(Tag(None).label, Tag("x").label)
for t in ("7", "50", "zz"):
    p = Parsed(t)
    print(p.value, p.size)
try:
    Parsed("500")
except ValueError as e:
    print(e)
print(attrs(Swapped(True)))
print(attrs(Swapped(False)))
print(Early(0).rest, Early(3).n)
try:
    print(Early(3).rest)
except AttributeError as e:
    print(e)
print(Child(1, "x").n, Child(1, None).n)
values: list[int | str | None] = [1, "s", None]
for v in values:
    m = Kind(v)
    print(m.kind, m.v, m.tail)
w = Scan([1, 3, 5, 50])
print(w.first, w.last, w.found)
print(Either(None, 3).v, Either("a", "b").v)
pair = Pair((3, 4))
print(pair.a, pair.b, Pair(None).a)
