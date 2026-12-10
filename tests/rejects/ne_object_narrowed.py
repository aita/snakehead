# error: 8:22: Argument 1 of "__ne__" is incompatible with supertype "object"; supertype defines the argument type as "object"
class Base:
    def __init__(self, v: int) -> None:
        self.v = v


class Typed(Base):
    def __ne__(self, other: Base) -> bool:
        return self.v != other.v


print(Typed(1) != Base(2))
