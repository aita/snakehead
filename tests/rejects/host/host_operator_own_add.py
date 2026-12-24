# error: 6:5: Vec.__add__ is not virtual
from vectors import Vec


class Probe(Vec):
    def __add__(self, other: Vec) -> Vec:
        return other
