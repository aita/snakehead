# error: 7:5: _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
import random


class Dice(random.Random):
    @property
    def _index(self) -> int:
        return 3
