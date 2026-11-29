# error: 8:9: label is a read-only property of the host class Labeled: a field of a subclass cannot hide it
from shapes import Labeled


class Hero(Labeled):
    def __init__(self) -> None:
        super().__init__()
        self.label = 3
