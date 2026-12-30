"""Dataclass fields outside __init__ (init=False) with no default, which __post_init__ assigns on every path."""

from collections.abc import Callable
from dataclasses import dataclass, field, fields, replace


@dataclass
class Post:
    title: str
    slug: str = field(init=False)
    words: int = 0

    def __post_init__(self) -> None:
        self.slug = self.title.lower().replace(" ", "-")


@dataclass
class Branches:
    n: int
    kind: str = field(init=False)
    half: float = field(init=False, repr=False)

    def __post_init__(self) -> None:
        if self.n < 0:
            raise ValueError("negative")
        elif self.n % 2 == 0:
            self.kind = "even"
        else:
            self.kind = "odd"
        self.half = self.n / 2


@dataclass
class ByMethod:
    """A method called with self before the field is there: a read of it raises, as in CPython."""

    name: str
    key: str = field(init=False)

    def __post_init__(self) -> None:
        self.key = self.make_key()

    def make_key(self) -> str:
        try:
            print("before", self.key)
        except AttributeError as e:
            print(e)
        return self.name[:1]


@dataclass
class Base:
    a: int
    twice: int = field(init=False)

    def __post_init__(self) -> None:
        self.twice = self.a * 2


@dataclass
class Derived(Base):
    b: int
    total: int = field(init=False)

    def __post_init__(self) -> None:
        super().__post_init__()
        self.total = self.twice + self.b


@dataclass
class Plain(Base):
    c: int = 5


@dataclass
class Early(Base):
    log: list[str] = field(default_factory=list)

    def __post_init__(self) -> None:
        self.note()
        super().__post_init__()
        self.note()

    def note(self) -> None:
        try:
            self.log.append(f"twice {self.twice}")
        except AttributeError as e:
            self.log.append(str(e))


@dataclass
class Order:
    flip: bool
    x: int = field(init=False)
    y: int = field(init=False)
    last: int = 9

    def __post_init__(self) -> None:
        if self.flip:
            self.y = 1
            self.x = 2
        else:
            self.x = 3
            self.y = 4


@dataclass(order=True)
class Ranked:
    rank: int = field(init=False)
    name: str = field(compare=False)
    make: Callable[[], int] = field(init=False, repr=False, compare=False)

    def __post_init__(self) -> None:
        self.rank = -len(self.name)
        self.make = lambda: self.rank * 2


print(Post("Hello Big World"), Post("a").slug, replace(Post("A b"), title="C d"))
print([f.name for f in fields(Post("t"))], Post("q") == Post("q"), Post("q") == Post("Q"))
for n in (4, 7):
    print(Branches(n), Branches(n).half)
try:
    Branches(-1)
except ValueError as e:
    print(e)
print(ByMethod("joe"))
print(Derived(1, 2), Plain(3), Early(4))
post = Post("x")
derived = Derived(1, 2)
plain = Plain(3)
print([k for k in vars(post)], [k for k in vars(derived)], [k for k in vars(plain)])
for flip in (True, False):
    order = Order(flip)
    print([k for k in vars(order)], order)
print(sorted([Ranked("abc"), Ranked("a"), Ranked("abcdef")]), Ranked("ab").make())
