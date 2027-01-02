# SPDX-License-Identifier: MIT
# snakehead: mode=python
class Reg:
    def __init__(self, s):
        self.write = s.append
        self.add = 5


class Out:
    def write(self, s: str, /) -> int:
        print(s[s.index('"level"'):], end="")
        return len(s)


class Counter:
    def __init__(self):
        self.k = 0

    def add(self, n: int = 1) -> int:
        self.k += n
        return self.k


class Odd(Counter):
    def __init__(self):
        super().__init__()
        self.sub = 3

    def sub(self, n: int = 1, *, by: int = 2) -> int:
        return n * by


class Up:
    def twice(self, n: int = 1, *, by: int = 2) -> int:
        return n * by



def nothing(n=5, by=7):
    return n + by


def patch2(o):
    o.twice = nothing
