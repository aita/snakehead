# error: 12:13: Quiet.score overrides the host's Hook.score, which its stub claims @noraise (gate.pyi, line 30), but this raises Boom
from gate import Hook


class Boom(Exception):
    pass


class Quiet(Hook):
    def score(self, n: int) -> int:
        if n < 0:
            raise Boom()
        return n
