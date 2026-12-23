# error: 12:5: get overrides Box.get with a different signature
"""An override has the base's signature in the base's type arguments (mypy: incompatible with
supertype "Box")."""


class Box[T]:
    def get(self, x: T) -> T:
        return x


class IntBox(Box[int]):
    def get(self, x: str) -> int:
        return len(x)


print(IntBox().get("a"))
