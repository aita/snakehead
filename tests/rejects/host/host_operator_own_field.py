# error: 8:9: eq: the host class Vec has a C++ method of that name
from vectors import Vec


class Probe(Vec):
    def __init__(self) -> None:
        super().__init__()
        self.eq = 1
