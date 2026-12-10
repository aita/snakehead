# error: 6:22: Argument 1 of "__eq__" is incompatible with supertype "object"
class Base:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: "Base") -> bool:
        return self.v == other.v


print(Base(1) == Base(2))
