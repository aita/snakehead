# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object made by the class of an object that may be anything: its __init__ takes what the call gives.
class Num:
    def __init__(self, n):
        self.n = n

    def __lt__(self, o):
        return other_way(o, self)


def other_way(a, b):
    made = type(a)(str(b.n))
    return made.n > str(a.n)


print([q.n for q in sorted([Num(3), Num(1), Num(2)])])
xs = [1, "a", Num(3)]
for x in xs:
    print(type(x)("7") if not isinstance(x, Num) else type(x)("7").n)
