# error: 8:5: methods in an Enum are not supported yet
from enum import Enum


class State(Enum):
    ON = 1

    def label(self) -> str:
        return "on"
