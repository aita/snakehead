"""A freed object in a debug build: the driver (poison_run.cpp; run.py under CPython)
keeps a raw pointer to an object no root holds, across two collections, against the
collector's contract, and reads it. Snakehead's builds with the runtime's debug checks
(SNAKEHEAD_DEBUG: the dev profile, and --release --debug-checks) fill a freed cell past its free-list link with
0xdb, so the stale read sees the pattern instead of the dead object's fields."""


class Sample:
    def __init__(self, n: int) -> None:
        self.a = n
        self.b = n * 2
        self.c = n * 3


def make(n: int) -> Sample:
    return Sample(n)
