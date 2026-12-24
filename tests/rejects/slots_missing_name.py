# error: 6:9: z is not in the __slots__ of P: assigning it raises AttributeError
class P:
    __slots__ = ("x",)
    def __init__(self) -> None:
        self.x = 1
        self.z = 2


print(P().x)
