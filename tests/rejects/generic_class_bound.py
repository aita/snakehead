# error: 11:18: Gallery[int]: int does not meet the bound or constraints of S
class Shape:
    pass


class Gallery[S: Shape]:
    def __init__(self, first: S) -> None:
        self.first = first


def f(g: Gallery[int]) -> None:
    pass
