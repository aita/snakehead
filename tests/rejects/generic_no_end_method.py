# error: 9:37: passes Box.deep a type made from its own type parameter T


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    def deep(self, n: int) -> int:
        return 0 if n == 0 else 1 + Box([self.x]).deep(n - 1)


print(Box(1).deep(3))
