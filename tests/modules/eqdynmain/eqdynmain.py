# snakehead: mode=python
# SPDX-License-Identifier: MIT
# Dynamic code's == of a typed class's object and a value of another type, also in containers
from numtyped import Num, Sub


def same(a, b):
    return a == b, a != b, b == a


n = Num(2)
print(
    same(n, 2),
    same(n, 2.0),
    same(n, 3),
    same(n, "x"),
    same(n, Num(2)),
    same(n, None),
    same(n, True),
)
print(same(Sub(2), 2), n in [1, 2], 2 in [n], [n] == [2], (n, 1) == (2, 1))
d = {n: "n"}
print(
    2 in d,
    d.get(2),
    d.get(Num(2)),
    {"k": n} == {"k": 2.0},
    [1, 2].index(n),
    [n, 3].count(2),
    (n, "a") != (2, "a"),
)
print({n, 2} == {n}, len({n, 2}), max([n, Num(2)], key=lambda x: x.n) == 2)
