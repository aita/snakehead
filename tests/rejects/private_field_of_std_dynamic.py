# error: 11:5: the field _index of Dice has the name of a private field of Snakehead's own random.Random, which it would replace: not supported yet, give it another name
# snakehead: dynamic
import random


class Dice(random.Random):
    pass


def f(d):
    d._index = 3


f(Dice(1))
