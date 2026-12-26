# error: 8:9: the field _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
# snakehead: dynamic
import random


class Dice(random.Random):
    def reset(self):
        self._index = 3


Dice(1).reset()
