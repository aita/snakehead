"""Runtime type information across modules: classes deriving from another module's,
isinstance() and `type(x) is C` downcasts to them, type(x) printed (<class 'creatures.Dog'>,
<class '__main__.Cat'>) and its names, and hasattr(), getattr() and setattr() with constant
names, answered statically or from the descriptor. Dataclasses deriving across modules
(their repr names the object's own class, without its module; == compares classes first), a
ClassVar as an attribute, and a NamedTuple's type."""
from dataclasses import dataclass

import creatures
from creatures import Animal, Badge, Dog, Puppy, Spot, Tag, kind, tricks_of


class Cat(Animal):
    def __init__(self, name: str, lives: int) -> None:
        super().__init__(name)
        self.lives = lives

    def sound(self) -> str:
        return "meow"


class Lion(Cat):
    def __init__(self, name: str) -> None:
        super().__init__(name, 9)
        self.mane = True


def describe(a: Animal) -> str:
    if isinstance(a, Lion):
        return f"{a.name} the lion, mane {a.mane}, {a.lives} lives"
    if isinstance(a, creatures.Puppy):
        return f"{a.name} the puppy, {a.age_weeks} weeks"
    if type(a) is Dog:
        return f"{a.name} the dog, {a.tricks} tricks"
    if isinstance(a, Cat):
        return f"{a.name} the cat, {a.lives} lives"
    return a.name


def attributes(a: Animal) -> None:
    # the class has it: answered when compiling
    print(hasattr(a, "name"), getattr(a, "name"))
    # only subclasses have it: from the descriptor
    if hasattr(a, "lives"):
        print("lives:", a.lives)
    print("tricks:", getattr(a, "tricks", -1), hasattr(a, "mane"), hasattr(a, "age_weeks"))
    if isinstance(a, Cat):
        setattr(a, "lives", a.lives - 1)
        print("now", getattr(a, "lives"))
    setattr(a, "name", a.name.upper())


@dataclass
class Medal(Badge):
    metal: str = "gold"


def tags() -> None:
    all_tags: list[Tag] = [Tag("a"), Badge("b", 2), Medal("c", 3, "silver")]
    for t in all_tags:
        print(t, type(t), t == Badge("b", 2), hasattr(t, "KIND"), getattr(t, "KIND"))
        if isinstance(t, Medal):
            print("medal", t.metal, t.level)
        elif isinstance(t, Badge):
            print("badge", t.level)
        print(hasattr(t, "level"), getattr(t, "level", 0), hasattr(t, "metal"))
    s = Spot(1, 2)
    print(s, type(s), type(s) is Spot, hasattr(s, "y"), getattr(s, "x"), Spot.__module__)


def main() -> None:
    zoo: list[Animal] = [Dog("rex", 3), Puppy("bit"), Cat("tom", 7), Lion("leo"), Animal("blob")]
    for a in zoo:
        print(describe(a), "|", a.sound(), "|", tricks_of(a), "|", kind(a))
        print(type(a), type(a).__name__, type(a) is Cat, isinstance(a, Dog))
        attributes(a)
        print(a.name)
    leo = zoo[3]
    print(getattr(leo, "mane"))
    print(Dog.__module__, Cat.__module__, Lion.__qualname__)
    tags()


if __name__ == "__main__":
    main()
