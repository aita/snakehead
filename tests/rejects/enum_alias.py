# error: 7:5: OFF has the same value as STOPPED: Enum aliases are not supported
from enum import Enum


class State(Enum):
    STOPPED = 0
    OFF = 0
