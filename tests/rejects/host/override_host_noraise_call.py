# error: 15:16: Quiet.score overrides the host's Hook.score, which its stub claims @noraise (gate.pyi, line 30), but this calls pick, which may raise IndexError
from gate import Hook


def pick(xs: list[int], n: int) -> int:
    return xs[n]


class Middle(Hook):
    pass


class Quiet(Middle):
    def score(self, n: int) -> int:
        return pick([1, 2], n)
