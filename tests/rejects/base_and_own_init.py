# error: 7:1: calling the base's __init__ is not supported yet
class A:
    def __init__(self, v: int) -> None:
        self.v = v


class B(A):
    def __init__(self) -> None:
        self.w = 2
