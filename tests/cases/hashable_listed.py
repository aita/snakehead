"""hash(x) of a type parameter in a generic class: an open one, and one of a list of types."""
class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    def __hash__(self) -> int:
        return hash(self.x)

    def code(self) -> int:
        return hash(self.x)


class Two[A: (str, bytes)]:
    def __init__(self, x: A) -> None:
        self.x: A = x

    def __hash__(self) -> int:
        return hash(self.x) ^ 1

    def code(self) -> int:
        return hash(self.x)


print(hash(Box(1)), Box(2).code(), Box("a").code() == hash("a"), hash(Box("a")) == hash("a"))
print(hash(Two("a")) == hash("a") ^ 1, Two(b"a").code() == hash(b"a"))
print(hash(Two(b"a")) == hash(b"a") ^ 1)
