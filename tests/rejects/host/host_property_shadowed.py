# error: 8:9: area is a read-only property of the host class Point: a field of a subclass cannot hide it
from shapes import Labeled


class Hero(Labeled):
    def __init__(self) -> None:
        super().__init__()
        self.area = 3
