# error: 8:5: B.__init__ must call super().__init__(...) first, as A has an __init__
class A:
    def __init__(self, v: int) -> None:
        self.v = v


class B(A):
    def __init__(self) -> None:
        self.w = 2
        super().__init__(1)
