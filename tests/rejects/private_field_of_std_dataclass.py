# error: 8:5: the field _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
import random
from dataclasses import dataclass


@dataclass(init=False)
class Dice(random.Random):
    _index: int = 3
