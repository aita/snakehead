# error: 6:5: Probe.eq: the host class Vec has a C++ method of that name
from vectors import Vec


class Probe(Vec):
    def eq(self, other: Vec) -> bool:
        return True
