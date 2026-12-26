# error: 8:9: the field _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
import random


class Dice(random.Random):
    def __init__(self) -> None:
        super().__init__(1)
        self._index = "mine"
