# error: 7:5: the field _index_below of Dice has the name of a private method of Snakehead's own random.Random, which it would replace
# snakehead: dynamic
import random


class Dice(random.Random):
    _index_below = 3
