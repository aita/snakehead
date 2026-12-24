# error: 2:11: a default of a type parameter (T = ..., PEP 696) is not supported yet: write the type where the class is named
class Box[T = int]:
    def __init__(self, x: T) -> None:
        self.x = x


print(Box(1).x)
