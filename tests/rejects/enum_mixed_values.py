# error: 7:12: an Enum's values must be all ints or all strs yet
from enum import Enum


class Mode(Enum):
    FAST = 1
    SAFE = "safe"
