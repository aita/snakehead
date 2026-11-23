# error: 7:10: the generic class Box needs its type arguments here: Box[T]
class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item


def f(b: Box) -> None:
    pass
