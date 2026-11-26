# error: 12:5: S would be int, which does not meet its bound Shape
class Shape:
    pass


class Gallery[S: Shape]:
    def __init__(self, first: S) -> None:
        self.first = first


def h() -> None:
    Gallery(3)
