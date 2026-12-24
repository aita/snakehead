# error: 6:5: Probe.__radd__: the host class Vec has a __add__
from vectors import Vec


class Probe(Vec):
    def __radd__(self, other: Vec) -> Vec:
        return other
