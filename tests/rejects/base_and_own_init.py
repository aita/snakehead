# error: 8:5: B.__init__ must call super().__init__(...) at its top level, as A has an __init__
class A:
    def __init__(self, v: int) -> None:
        self.v = v


class B(A):
    def __init__(self, flag: bool) -> None:
        self.w = 2
        if flag:
            super().__init__(1)
