"""cls(...) of a base's class method, on subclasses whose __init__ takes other types than the
base's: the values they take, and TypeError for the others."""


class Animal:
    def __init__(self) -> None:
        self.legs = 4


class Bird(Animal):
    def __init__(self) -> None:
        super().__init__()
        self.wings = 2


class Tag:
    def __init__(self, value: int | str | None, animal: Animal | None = None, scale: int = 1) -> None:
        self.value = value
        self.animal = animal
        self.scale = scale

    @classmethod
    def of(cls, value: int | str | None) -> "Tag":
        return cls(value)

    @classmethod
    def held(cls, value: int | str | None, animal: Animal | None) -> "Tag":
        return cls(value, animal=animal)

    @classmethod
    def scaled(cls, n: int) -> "Tag":
        return cls(n, None, n * 2)

    def show(self) -> str:
        legs = self.animal.legs if self.animal is not None else 0
        return f"{type(self).__name__} {self.value} {legs} {self.scale}"


class Text(Tag):
    def __init__(self, value: str, animal: Animal | None = None, scale: int = 5) -> None:
        super().__init__(value + "!", animal, scale)


class Number(Tag):
    def __init__(self, value: int | None, animal: Bird | None = None, scale: int = 3) -> None:
        wings = animal.wings if animal is not None else 0
        super().__init__(-value if value is not None else None, animal, scale + wings)


class Listed(Tag):
    def __init__(self, value: list[int], animal: Animal | None = None, scale: int = 1) -> None:
        super().__init__(sum(value))


class Problem(Exception):
    @classmethod
    def of(cls, text: str) -> "Problem":
        return cls(text)


class Named(Problem):
    def __init__(self, name: str) -> None:
        super().__init__("named " + name)


def tried(kind: Tag, value: int | str | None) -> str:
    try:
        return kind.of(value).show()
    except TypeError:
        return type(kind).__name__ + " refuses"


kinds: list[Tag] = [Tag(0), Text("t"), Number(1), Listed([1, 2])]
values: list[int | str | None] = [1, "s"]
for kind in kinds:
    for value in values:
        print(tried(kind, value))
print(tried(kinds[0], None), tried(kinds[2], None))
for kind in kinds[:3]:
    print(kind.held("a" if type(kind) is not Number else 7, Bird()).show())
    print(kind.held("a" if type(kind) is not Number else 7, None).show())
print(kinds[0].scaled(3).show(), kinds[2].scaled(3).show())
problems: list[Problem] = [Problem("p"), Named("n")]
for p in problems:
    print(repr(p.of("x")))
