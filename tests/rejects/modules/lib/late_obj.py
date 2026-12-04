"""A module with variables, which rejects in tests/rejects/modules import."""


class Obj:
    def __init__(self) -> None:
        self.v = 7


P = Obj()
N: int = 0
