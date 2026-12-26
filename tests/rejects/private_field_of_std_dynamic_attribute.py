# error: 7:5: the field _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace
# snakehead: dynamic
import random


class Dice(random.Random):
    _index = 3
