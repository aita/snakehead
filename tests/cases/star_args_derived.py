"""A list or a tuple of a derived class spread into *args of its base: the items are read into the
call's own tuple, so what the function gets is no list[Base] that is a list[Derived] elsewhere."""


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def says(self) -> str:
        return self.name + " says nothing"


class Cat(Animal):
    def __init__(self, name: str, lives: int) -> None:
        super().__init__(name)
        self.lives = lives

    def says(self) -> str:
        return f"{self.name} says meow ({self.lives})"


class Kitten(Cat):
    pass


def chorus(*animals: Animal, end: str = ".") -> str:
    return ", ".join([a.says() for a in animals]) + end


def kept(*animals: Animal) -> tuple[Animal, ...]:
    return animals


def another(cats: list[Cat], name: str) -> Cat:
    cats.append(Cat(name, 1))
    return cats[-1]


def passed_on(*cats: Cat) -> str:
    return chorus(*cats, end="!")


class Zoo:
    def __init__(self, *animals: Animal) -> None:
        self.animals = list(animals)


def main() -> None:
    cats = [Cat("Tom", 9), Kitten("Kit", 8)]
    print(chorus(*cats))
    print(chorus(Animal("Ant"), *cats, *[Kitten("Mia", 7)], end="?"))
    held = kept(*cats)
    cats.append(Cat("Sue", 5))
    print(len(held), len(cats), held[0] is cats[0])
    print(chorus(*cats, another(cats, "Pip")))   # Pip once: the list was read before
    print(passed_on(*cats))
    pair = (Cat("Ann", 1), Kitten("Bob", 2))
    print(chorus(*pair), len(Zoo(*cats).animals))
    for a in held:
        if isinstance(a, Cat):
            print(a.lives)


if __name__ == "__main__":
    main()
