# error: 9:5: _index_below of Dice has the name of a private method of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
import random


class Dice(random.Random):
    def _randbelow(self, n: int) -> int:   # CPython's has it too: overridden as there
        return n - 1

    def _index_below(self, n: int) -> int:
        return 0


print(Dice(1).randrange(6))
