# error: 7:14: deriving from a generic class is not supported yet
class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item


class IntBox(Box[int]):
    pass
